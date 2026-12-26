import CryptoKit
import SwiftUI

struct CloudSettings: Codable {
    var connections = [WebDAVConnection]()
    var syncConnection: UUID?
}

extension Library {
    private var cloudSettingsURL: URL { directory.appending(path: "Cloud.json") }

    func loadCloudSettings() {
        guard FileManager.default.fileExists(atPath: cloudSettingsURL.path) else { return }
        do { cloudSettings = try JSONDecoder().decode(CloudSettings.self, from: Data(contentsOf: cloudSettingsURL)) }
        catch { cloudStatus = "无法读取云盘设置。" }
    }

    func saveCloudSettings(_ settings: CloudSettings) throws {
        try JSONEncoder().encode(settings).write(to: cloudSettingsURL, options: .atomic)
        cloudSettings = settings
    }

    func connectCloud(name: String, address: String, username: String, password: String) async throws {
        let location = try WebDAV.location(address: address, username: username)
        guard !password.isEmpty else { throw ReadingIssue("请输入应用密码。") }
        _ = try await WebDAV(location: location, password: password).list()
        try Task.checkCancellation()
        var settings = cloudSettings
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var connection = settings.connections.first { $0.location == location }
            ?? WebDAVConnection(name: "", location: location)
        connection.name = label.isEmpty ? location.server.host ?? "WebDAV" : label
        try CloudPassword.save(password, for: connection.id)
        if let index = settings.connections.firstIndex(where: { $0.id == connection.id }) {
            settings.connections[index] = connection
        } else { settings.connections.append(connection) }
        try saveCloudSettings(settings)
    }

    func disconnectCloud(_ id: UUID) throws {
        var settings = cloudSettings
        settings.connections.removeAll { $0.id == id }
        if settings.syncConnection == id { settings.syncConnection = nil }
        try saveCloudSettings(settings)
        CloudPassword.remove(id)
        if settings.syncConnection == nil { syncTask?.cancel() }
    }

    func webDAV(_ connection: WebDAVConnection) throws -> WebDAV {
        WebDAV(location: connection.location, password: try CloudPassword.read(connection.id))
    }

    func cloudCacheURL(_ id: UUID, file: CloudFile) -> URL {
        let safe = WebDAV.validComponent(file.name) ? file.name : "漫画"
        let identity = [file.location.server.absoluteString, file.location.username] + file.path
        let digest = SHA256.hash(data: Data(identity.joined(separator: "\u{0}").utf8))
        let key = digest.map { String(format: "%02x", $0) }.joined()
        return directory.appending(path: "CloudCache", directoryHint: .isDirectory)
            .appending(component: id.uuidString, directoryHint: .isDirectory)
            .appending(component: key, directoryHint: .isDirectory)
            .appending(component: safe, directoryHint: .notDirectory)
    }

    func prepareCloudFile(_ volume: Volume, cancelTransfer: Bool = false) async throws {
        guard let file = volume.cloud, !FileManager.default.fileExists(atPath: volume.url.path) else { return }
        guard let connection = cloudSettings.connections.first(where: { $0.location == file.location }) else {
            throw ReadingIssue("请在设置中连接这卷漫画所在的云盘。")
        }
        if let current = cloudDownloads[volume.url] { return try await current.value }
        let client = try webDAV(connection)
        let transfer = Task { try await client.download(file.path, to: volume.url) }
        cloudDownloads[volume.url] = transfer
        defer { cloudDownloads[volume.url] = nil }
        try await withTaskCancellationHandler {
            try await transfer.value
        } onCancel: {
            if cancelTransfer { transfer.cancel() }
        }
    }

    func cacheCloudFile(_ volume: Volume) {
        guard cloudTask == nil else { return }
        busy = true
        busyLabel = "正在下载漫画…"
        cloudTask = Task {
            defer { if !Task.isCancelled { finishCloudTask() } }
            do { try await prepareCloudFile(volume, cancelTransfer: true) }
            catch { if !Task.isCancelled { message = error.localizedDescription } }
        }
    }

    func releaseCloudFile(_ volume: Volume) {
        guard volume.cloud != nil, reading != volume.id, !busy else { return }
        Task {
            await PageCache.shared.reset()
            guard reading != volume.id, !busy else { return }
            removeCloudCache(volume)
        }
    }

    func removeCloudCache(_ volume: Volume) {
        guard let file = volume.cloud else { return }
        let url = cloudCacheURL(volume.id, file: file)
        do { try FileManager.default.removeItem(at: url) }
        catch let error as CocoaError where error.code == .fileNoSuchFile { }
        catch { message = error.localizedDescription }
    }

    private func finishCloudTask() {
        busy = false
        busyLabel = "正在读取漫画…"
        cloudTask = nil
    }

    func importCloud(_ entries: [WebDAVEntry], from connection: WebDAVConnection, addingTo: UUID?) {
        guard !entries.isEmpty, !busy else { return }
        let client: WebDAV
        do { client = try webDAV(connection) }
        catch { message = error.localizedDescription; return }
        let existing = Set(shelf.books.flatMap(\.volumes).compactMap(\.cloud))
        closeReader()
        panel = nil
        busy = true
        busyLabel = "正在下载漫画并生成封面…"
        cloudTask = Task {
            defer { if !Task.isCancelled { finishCloudTask() } }
            var batch = ImportBatch()
            batch.appendTo = addingTo
            for entry in entries {
                guard !Task.isCancelled else { break }
                let source = CloudFile(location: connection.location, path: entry.path)
                if existing.contains(source) {
                    batch.warnings.append("已跳过重复文件 · \(entry.name)")
                    continue
                }
                let id = UUID()
                let url = cloudCacheURL(id, file: source)
                do {
                    try await client.download(source.path, to: url)
                    let group = entry.path.dropLast().last ?? connection.name
                    if batch.rootName.isEmpty { batch.rootName = group }
                    var item = try await Task.detached { try Candidate(url, group: group) }.value
                    try Task.checkCancellation()
                    item.volume.id = id
                    item.volume.cloud = source
                    batch.items.append(item)
                } catch {
                    try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
                    if !Task.isCancelled { batch.warnings.append("\(entry.name) · \(error.localizedDescription)") }
                }
            }
            if Task.isCancelled {
                discardCloudImport(batch)
                return
            }
            panel = .importing(batch)
        }
    }

    func discardCloudImport(_ batch: ImportBatch) {
        let retained = Set(shelf.books.flatMap(\.volumes).map(\.id))
        for item in batch.items where !retained.contains(item.id) {
            if item.volume.cloud != nil { try? FileManager.default.removeItem(at: item.volume.url.deletingLastPathComponent()) }
        }
    }
}
