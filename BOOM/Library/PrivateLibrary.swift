import Foundation

extension Library {
    var vault: PrivateVault { PrivateVault(directory: directory) }

    func showPrivateShelf() {
        guard !privateWorking else { return }
        closeReader()
        privateScreen = true
    }

    func showPrivateSelection() {
        guard privateScreen, privateLibrary != nil, !privateWorking, panel == nil else { return }
        panel = .privateSelection
    }

    func leavePrivateShelf() {
        lockPrivateShelf()
        privateScreen = false
    }

    func lockPrivateShelf() {
        cancelPrivateWork?()
        if case .privateSelection = panel { panel = nil }
        if privateScreen { privateLockRevision += 1 }
        guard let library = privateLibrary else { return }
        library.endPrivateSession()
        privateLibrary = nil
        let cache = library.pageCache
        Task { await cache.close() }
    }

    func openPrivateShelf(pin: String, create: Bool) throws {
        guard privateScreen, !privateWorking, privateLibrary == nil else { return }
        let session = try (create ? vault.create(pin) : vault.unlock(pin))
        do {
            let library = try Library(session: session, directory: vault.root)
            try finishPrivateMove(in: library)
            privateLibrary = library
        } catch {
            session.revoke()
            throw error
        }
    }

    func importPrivately(_ urls: [URL]) async throws {
        guard let library = privateLibrary, let session = library.privateSession, !privateWorking else { return }
        privateWorking = true
        defer {
            cancelPrivateWork = nil
            privateWorking = false
        }
        let ordinaryFiles = Set(shelf.books.flatMap { $0.volumes.map(\.url) })
        let worker = Task.detached(priority: .userInitiated) {
            let batch = ImportBatch.scan(urls, existing: ordinaryFiles)
            try Task.checkCancellation()
            guard batch.warnings.isEmpty else { throw ReadingIssue("部分选中文件无法读取，或已在普通书库中。已有漫画可通过「移入隐私书库」处理。") }
            var ids = Set<UUID>()
            do {
                let books = try batch.items.map { item in
                    let volume = try session.stage(item.volume, cover: item.cover)
                    ids.insert(volume.id)
                    var info = volume.info
                    info.title = item.title
                    return (Book(info: info, volumes: [volume]), item.rtl)
                }
                return (books, ids)
            } catch {
                session.remove(ids)
                throw error
            }
        }
        cancelPrivateWork = { worker.cancel() }
        let (imported, ids) = try await worker.value
        let books = imported.map { book, rtl in
            var result = book
            result.volumes[0].separateCover = UserDefaults.standard.object(forKey: "defaultSeparateCover") as? Bool ?? true
            Preferences.applyDefaults(to: &result, fileRTL: rtl)
            return result
        }
        guard privateLibrary === library, library.save({ $0.books.append(contentsOf: books) }) else {
            session.remove(ids)
            throw ReadingIssue("未能保存导入的漫画。")
        }
    }

    func moveToPrivateShelf(_ selected: Set<UUID>) async throws {
        guard let library = privateLibrary, let session = library.privateSession, !privateWorking else { throw CancellationError() }
        try finishPrivateMove(in: library)
        let books = shelf.books.filter { selected.contains($0.id) }
        guard !books.isEmpty, books.count == selected.count else { throw ReadingIssue("书库状态已变化，请重新选择漫画。") }
        for book in books {
            if let reason = privateMoveRestriction(book) { throw ReadingIssue(reason) }
        }
        let occupied = Set(library.shelf.books.map(\.id))
        guard selected.isDisjoint(with: occupied) else { throw ReadingIssue("所选漫画已存在于隐私书库。") }
        let directory = self.directory
        privateWorking = true
        defer {
            cancelPrivateWork = nil
            privateWorking = false
        }
        let worker = Task.detached(priority: .userInitiated) {
            var ids = Set<UUID>()
            do {
                let converted = try books.map { book in
                    var converted = book
                    converted.volumes = try book.volumes.map { volume in
                        let bytes = try Self.normalCover(volume.id, in: directory)
                        let file = try session.stage(volume, cover: bytes)
                        ids.insert(volume.id)
                        return file
                    }
                    if let bytes = try Self.normalCover(book.id, in: directory) {
                        ids.insert(book.id)
                        try session.saveCover(bytes, id: book.id)
                    }
                    return converted
                }
                return (converted, ids)
            } catch {
                session.remove(ids)
                throw error
            }
        }
        cancelPrivateWork = { worker.cancel() }
        let (converted, ids) = try await worker.value
        guard privateLibrary === library, shelf.books.filter({ selected.contains($0.id) }) == books,
              books.allSatisfy({ privateMoveRestriction($0) == nil }) else {
            session.remove(ids)
            throw ReadingIssue("书库状态已变化，请重新选择漫画。")
        }
        let volumes = Set(books.flatMap { $0.volumes.map(\.id) })
        let managed = books.flatMap(\.volumes).compactMap { Self.managedFolder($0.url, in: directory) }
        let sources = Set(books.flatMap(\.volumes).compactMap { Self.fileIdentity($0.url) })
        let readings = shelf.readings.filter { volumes.contains($0.volume) }
        let notes = shelf.pageThoughts?.filter { volumes.contains($0.key) }
        guard library.save({ data in
            data.books += converted
            data.readings += readings
            Self.mergeNotes(notes, into: &data)
            data.pendingPrivateMove = selected
        }) else {
            session.remove(ids)
            throw ReadingIssue("无法保存隐私书库。")
        }
        guard save({ data in
            Self.removeBooks(selected, volumes: volumes, from: &data)
            data.privateSourceIDs = (data.privateSourceIDs ?? []).union(sources)
            let aiFolders = selected.map { "AI Preloads/" + $0.uuidString }
            data.privateCleanup = PrivateCleanup(covers: selected.union(volumes), folders: Set(managed + aiFolders))
            data.searches.removeAll { term in books.contains { $0.matches(BookSearch(term)) } }
            let groups = Set(data.books.flatMap(\.groups))
            let migratedGroups = Set(books.flatMap(\.groups))
            data.groups.removeAll { migratedGroups.contains($0) && !groups.contains($0) }
        }) else { throw ReadingIssue("无法更新普通书库，请重试。") }
        try finishPrivateMove(in: library)
        await pageCache.reset()
    }

    func privateMoveRestriction(_ book: Book) -> String? {
        if book.volumes.contains(where: { $0.cloud != nil }) || shelfSync?.selected.contains(book.id) == true ||
            shelfSync?.outgoing.books[book.id] != nil || shelfSync?.merged.books[book.id] != nil {
            return "仅能移入未同步的本地漫画。"
        }
        if book.volumes.isEmpty || book.volumes.contains(where: { !FileManager.default.isReadableFile(atPath: $0.url.path) }) {
            return "原文件不可读取，请先重新定位。"
        }
        return nil
    }

    func finishPrivateCleanup() throws {
        guard let cleanup = shelf.privateCleanup else { return }
        let fm = FileManager.default
        let kept = Set(shelf.books.flatMap(\.volumes).compactMap { Self.managedFolder($0.url, in: directory) })
        let folders = cleanup.folders.filter(Self.isManagedCleanupPath)
        let paths = cleanup.covers.map { cover($0) } + Set(folders).subtracting(kept).map { directory.appending(path: $0) }
        for path in paths where fm.fileExists(atPath: path.path) { try fm.removeItem(at: path) }
        guard save({ $0.privateCleanup = nil }) else { throw ReadingIssue("无法完成隐私书库迁移清理。") }
    }

    private func finishPrivateMove(in library: Library) throws {
        try finishPrivateCleanup()
        guard let pending = library.shelf.pendingPrivateMove else { return }
        // If the public commit never happened, keep the original and roll back the encrypted copy.
        let originals = pending.intersection(shelf.books.map(\.id))
        let volumes = Set(library.shelf.books.filter { originals.contains($0.id) }.flatMap { $0.volumes.map(\.id) })
        guard library.save({ data in
            Self.removeBooks(originals, volumes: volumes, from: &data)
            data.pendingPrivateMove = nil
        }) else { throw ReadingIssue("无法完成隐私书库迁移。") }
        library.privateSession?.remove(originals.union(volumes))
    }

    func moveFromPrivateShelf(_ selected: Set<UUID>) async throws {
        guard let library = privateLibrary, let session = library.privateSession, !privateWorking else { return }
        let books = library.shelf.books.filter { selected.contains($0.id) }
        let volumes = Set(books.flatMap { $0.volumes.map(\.id) })
        guard !books.isEmpty, selected.isDisjoint(with: shelf.books.map(\.id)) else {
            throw ReadingIssue("普通书库已存在所选漫画。")
        }
        try finishPrivateCleanup()
        let leaf = "Restored Comics/" + UUID().uuidString
        let folder = directory.appending(path: leaf)
        let candidateCovers = selected.union(volumes).filter { !FileManager.default.fileExists(atPath: cover($0).path) }
        guard save({ $0.privateCleanup = PrivateCleanup(covers: candidateCovers, folders: [leaf]) }) else {
            throw ReadingIssue("无法开始移回普通书库。")
        }
        privateWorking = true
        var committed = false
        defer {
            if !committed { try? finishPrivateCleanup() }
            cancelPrivateWork = nil
            privateWorking = false
        }
        let worker = Task.detached(priority: .userInitiated) {
            do {
                return try books.map { book in
                    var restored = book
                    restored.volumes = try book.volumes.map { try session.restore($0, in: folder.appending(path: $0.id.uuidString)) }
                    return restored
                }
            } catch {
                try? FileManager.default.removeItem(at: folder)
                throw error
            }
        }
        cancelPrivateWork = { worker.cancel() }
        let restored = try await worker.value
        guard privateLibrary === library, selected.isDisjoint(with: shelf.books.map(\.id)) else { throw CancellationError() }
        for id in selected.union(volumes) {
            if let bytes = session.cover(id) {
                let destination = cover(id)
                try bytes.write(to: destination, options: .withoutOverwriting)
            }
        }
        guard library.save({ $0.pendingPrivateMove = selected }) else { throw ReadingIssue("无法保存隐私书库。") }
        guard save({ data in
            data.books += restored
            data.privateCleanup = nil
            for group in restored.flatMap(\.groups).sorted() where !data.groups.contains(group) { data.groups.append(group) }
            data.readings += library.shelf.readings.filter { volumes.contains($0.volume) }
            Self.mergeNotes(library.shelf.pageThoughts?.filter { volumes.contains($0.key) }, into: &data)
        }) else { throw ReadingIssue("无法更新普通书库。") }
        committed = true
        try finishPrivateMove(in: library)
    }

    private nonisolated static func normalCover(_ id: UUID, in directory: URL) throws -> Data? {
        let path = directory.appending(path: id.uuidString + ".jpg")
        guard FileManager.default.fileExists(atPath: path.path) else { return nil }
        return try Data(contentsOf: path)
    }

    private nonisolated static func isManagedCleanupPath(_ path: String) -> Bool {
        let parts = path.components(separatedBy: "/")
        guard let folder = parts.first, ["LAN Imports", "Restored Comics", "AI Preloads"].contains(folder) else { return false }
        let validDepth = parts.count == 2 || (folder == "Restored Comics" && parts.count == 3)
        return validDepth && parts.dropFirst().allSatisfy { UUID(uuidString: $0) != nil }
    }

    private nonisolated static func managedFolder(_ url: URL, in directory: URL) -> String? {
        let parts = url.standardizedFileURL.pathComponents
        let base = directory.standardizedFileURL.pathComponents
        guard parts.starts(with: base), parts.count >= base.count + 3 else { return nil }
        let tail = Array(parts.dropFirst(base.count))
        guard ["LAN Imports", "Restored Comics"].contains(tail[0]), UUID(uuidString: tail[1]) != nil else { return nil }
        if tail[0] == "Restored Comics", tail.count >= 4, UUID(uuidString: tail[2]) != nil {
            return tail.prefix(3).joined(separator: "/")
        }
        return tail.prefix(2).joined(separator: "/")
    }

    nonisolated static func fileIdentity(_ url: URL) -> String? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let device = attributes[.systemNumber] as? NSNumber,
              let inode = attributes[.systemFileNumber] as? NSNumber,
              let created = attributes[.creationDate] as? Date else { return nil }
        return "\(device)-\(inode)-\(created.timeIntervalSinceReferenceDate)"
    }

    private static func mergeNotes(_ notes: [UUID: [Int: String]]?, into shelf: inout Shelf) {
        guard let notes, !notes.isEmpty else { return }
        shelf.pageThoughts = (shelf.pageThoughts ?? [:]).merging(notes) { _, new in new }
    }

    private static func removeBooks(_ books: Set<UUID>, volumes: Set<UUID>, from shelf: inout Shelf) {
        shelf.books.removeAll { books.contains($0.id) }
        shelf.readings.removeAll { volumes.contains($0.volume) }
        shelf.pageThoughts = shelf.pageThoughts?.filter { !volumes.contains($0.key) }
    }
}
