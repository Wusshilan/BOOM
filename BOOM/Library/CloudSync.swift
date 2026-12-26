import Foundation

extension Library {
    func selectSyncConnection(_ id: UUID?) {
        guard id != cloudSettings.syncConnection else { return }
        if id == nil {
            var settings = cloudSettings
            settings.syncConnection = nil
            do {
                try saveCloudSettings(settings)
                syncTask?.cancel()
                cloudStatus = nil
            } catch { cloudStatus = error.localizedDescription }
            return
        }
        guard !syncing, let connection = cloudSettings.connections.first(where: { $0.id == id }) else { return }
        syncing = true
        cloudStatus = "正在验证云盘写入权限…"
        syncTask = Task {
            defer { syncing = false; syncTask = nil }
            do {
                let client = try webDAV(connection)
                let state = shelfSync.flatMap { $0.location == connection.location ? $0 : nil }
                    ?? ShelfSync(location: connection.location)
                try await client.createDirectory([ShelfSync.folder])
                try await client.createDirectory(ShelfSync.devices)
                try await client.createDirectory(ShelfSync.files)
                try await client.createDirectory(ShelfSync.covers)
                let payload = try JSONEncoder().encode(state.outgoing)
                // Each installation owns its replica. Connecting a read-only source never creates one.
                if state.pending == nil {
                    try await client.put(payload, at: state.replicaPath)
                    guard try await client.data(state.replicaPath) == payload else {
                        throw ReadingIssue("无法读回同步验证文件。")
                    }
                }
                try Task.checkCancellation()
                guard cloudSettings.connections.contains(connection), persist(shelf, sync: state) else { return }
                var settings = cloudSettings
                settings.syncConnection = id
                try saveCloudSettings(settings)
                cloudStatus = "已开启书库同步。"
                lastSyncAttempt = .distantPast
            } catch {
                if !Task.isCancelled { cloudStatus = error.localizedDescription }
            }
        }
    }

    func canQueueForSync(_ book: Book) -> Bool {
        cloudSettings.syncConnection != nil && shelfSync?.selected.contains(book.id) == false
    }

    func syncBook(_ book: Book) {
        guard canQueueForSync(book), var state = shelfSync else { return }
        let files = FileManager.default
        for volume in book.volumes where volume.cloud == nil {
            var folder: ObjCBool = false
            guard files.fileExists(atPath: volume.url.path, isDirectory: &folder), !folder.boolValue else {
                message = "请先定位原文件。首版同步支持单文件漫画。"
                return
            }
        }
        let previous = state.selected
        state.selected.insert(book.id)
        state.record(previous: shelf, current: shelf, force: state.selected.subtracting(previous))
        if persist(shelf, sync: state) { requestSync() }
    }

    func requestSync(automatic: Bool = false) {
        guard !syncing, let state = shelfSync, let id = cloudSettings.syncConnection,
              let connection = cloudSettings.connections.first(where: { $0.id == id && $0.location == state.location }) else { return }
        if automatic, Date().timeIntervalSince(lastSyncAttempt) < 45 { return }
        lastSyncAttempt = Date()
        syncing = true
        cloudStatus = "正在同步…"
        let localVolumes = Dictionary(shelf.books.flatMap(\.volumes).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        syncTask = Task {
            defer { syncing = false; syncTask = nil }
            do {
                let client = try webDAV(connection)
                if let pending = state.pending {
                    try await publish(state, localVolumes: localVolumes, client: client)
                    try Task.checkCancellation()
                    guard var current = shelfSync, current.device == state.device else { return }
                    current.published = pending
                    if current.pending == pending { current.pending = nil }
                    guard persist(shelf, sync: current) else { return }
                }
                // A remote page turn takes effect after the active reader and any editor close.
                if reading == nil, !busy, mayApplyIncoming {
                    var incoming = SyncSnapshot()
                    for entry in try await client.list(ShelfSync.devices) where !entry.directory &&
                        entry.name != state.replicaPath.last && UUID(uuidString: String(entry.name.dropLast(5))) != nil && entry.name.hasSuffix(".json") {
                        let snapshot = try JSONDecoder().decode(SyncSnapshot.self, from: await client.data(entry.path))
                        guard snapshot.format == 1 else { throw ReadingIssue("此书库由较新版本的 BOOM! 同步。") }
                        incoming.merge(snapshot)
                    }
                    try Task.checkCancellation()
                    if reading == nil, !busy, mayApplyIncoming { try await applyIncoming(incoming, state: state, client: client) }
                }
                cloudStatus = "上次同步 · \(Date().formatted(date: .omitted, time: .shortened))"
            } catch {
                if !Task.isCancelled { cloudStatus = "同步失败 · \(error.localizedDescription)" }
            }
        }
    }

    private var mayApplyIncoming: Bool {
        if case .settings = panel { return true }
        return panel == nil
    }

    private func publish(_ state: ShelfSync, localVolumes: [UUID: Volume], client: WebDAV) async throws {
        let changed = state.outgoing.books.values.filter { $0.version.time > (state.published?.time ?? .distantPast) }
        for record in changed {
            guard let book = record.value else { continue }
            for volume in book.volumes {
                guard let source = volume.cloud, source.location == state.location,
                      source.path.starts(with: ShelfSync.files), source.path.count == 4,
                      let local = localVolumes[volume.id], local.cloud == nil else { continue }
                let folder = Array(source.path.dropLast())
                try await client.createDirectory(folder)
                if try await !client.list(folder).contains(where: { $0.path == source.path && !$0.directory }) {
                    try await client.put(file: local.url, at: source.path)
                }
            }
            for id in [book.id] + book.volumes.map(\.id) where FileManager.default.fileExists(atPath: cover(id).path) {
                try await client.put(file: cover(id), at: ShelfSync.coverPath(id))
            }
        }
        try Task.checkCancellation()
        try await client.put(JSONEncoder().encode(state.outgoing), at: state.replicaPath)
    }

    private func applyIncoming(_ incoming: SyncSnapshot, state: ShelfSync, client: WebDAV) async throws {
        guard var current = shelfSync, current.device == state.device else { return }
        let previous = current.merged
        guard previous.hasNewValues(from: incoming) else { return }
        current.merged.merge(incoming)
        var updated = shelf
        current.materialize(&updated, cache: { id, file in cloudCacheURL(id, file: file) }, previous: previous)
        let synced = current.merged.books.compactMap { id, value in value.value == nil ? nil : id }
        current.selected.formUnion(synced.filter { id in updated.books.contains { $0.id == id } })
        current.selected = current.selected.filter { id in updated.books.contains { $0.id == id } }
        let previousVolumes = shelf.books.flatMap(\.volumes)
        guard persist(updated, sync: current) else { return }
        let retained = Set(updated.books.flatMap(\.volumes).map(\.id))
        for volume in previousVolumes where !retained.contains(volume.id) { removeCloudCache(volume) }
        let coverIDs = Set(updated.books.filter { current.selected.contains($0.id) }.flatMap { [$0.id] + $0.volumes.map(\.id) })
        let available = try await client.list(ShelfSync.covers)
        for entry in available where !entry.directory {
            guard let id = UUID(uuidString: String(entry.name.dropLast(4))), entry.name.hasSuffix(".jpg"),
                  coverIDs.contains(id), !FileManager.default.fileExists(atPath: cover(id).path) else { continue }
            try await client.download(entry.path, to: cover(id))
            cloudCoverRevision &+= 1
        }
    }
}

extension ShelfSync {
    static let covers = [folder, "covers"]
    static func coverPath(_ id: UUID) -> [String] { covers + [id.uuidString + ".jpg"] }
    var replicaPath: [String] { Self.devices + [device.uuidString + ".json"] }
}

extension SyncSnapshot {
    func hasNewValues(from other: Self) -> Bool {
        Self.hasNew(books, other.books) || Self.hasNew(progress, other.progress) ||
            Self.hasNew(bookmarks, other.bookmarks) || Self.hasNew(readings, other.readings)
    }

    private static func hasNew<K, V>(_ known: [K: SyncValue<V>], _ incoming: [K: SyncValue<V>]) -> Bool {
        incoming.contains { key, value in
            known[key].map { $0.version < value.version } ?? true
        }
    }
}
