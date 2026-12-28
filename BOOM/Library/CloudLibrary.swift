import CryptoKit
import SwiftUI

struct CloudSettings: Codable {
    var connections = [WebDAVConnection]()
    var baiduConnections: [BaiduConnection]?
    var syncConnection: UUID?

    var sources: [CloudConnection] {
        connections.map(CloudConnection.webDAV) + (baiduConnections ?? []).map(CloudConnection.baidu)
    }
}

enum CloudConnection: Identifiable, Equatable {
    case webDAV(WebDAVConnection)
    case baidu(BaiduConnection)

    var id: UUID {
        switch self {
        case let .webDAV(connection): connection.id
        case let .baidu(connection): connection.id
        }
    }

    var name: String {
        switch self {
        case let .webDAV(connection): connection.name
        case let .baidu(connection): connection.name
        }
    }

    func file(for entry: CloudEntry) -> CloudFile? {
        guard !entry.directory else { return nil }
        switch self {
        case let .webDAV(connection): return CloudFile(location: connection.location, path: entry.path)
        case let .baidu(connection):
            guard let id = entry.fileID, id > 0 else { return nil }
            return CloudFile(location: nil, path: entry.path, baidu: BaiduFile(account: connection.account, fileID: id))
        }
    }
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
        let previous = settings.connections.first { $0.location == location }
        var connection = previous ?? WebDAVConnection(name: "", location: location)
        connection.name = label.isEmpty ? location.server.host ?? "WebDAV" : label
        // A new item can be saved even when this build cannot update the previous item's access controls.
        if previous != nil { connection.credentialID = UUID() }
        try CloudPassword.save(password, for: connection.passwordID)
        if let index = settings.connections.firstIndex(where: { $0.id == connection.id }) {
            settings.connections[index] = connection
        } else { settings.connections.append(connection) }
        do { try saveCloudSettings(settings) }
        catch {
            CloudPassword.remove(connection.passwordID)
            throw error
        }
        if let previous { CloudPassword.remove(previous.passwordID) }
    }

    func disconnectCloud(_ id: UUID) throws {
        var settings = cloudSettings
        if settings.baiduConnections?.contains(where: { $0.id == id }) == true {
            settings.baiduConnections?.removeAll { $0.id == id }
            try saveCloudSettings(settings)
            CloudPassword.remove(id, service: CloudPassword.baidu)
            return
        }
        let connection = settings.connections.first { $0.id == id }
        settings.connections.removeAll { $0.id == id }
        if settings.syncConnection == id { settings.syncConnection = nil }
        try saveCloudSettings(settings)
        if let connection { CloudPassword.remove(connection.passwordID) }
        if settings.syncConnection == nil { syncTask?.cancel() }
    }

    func webDAV(_ connection: WebDAVConnection) throws -> WebDAV {
        WebDAV(location: connection.location, password: try CloudPassword.read(connection.passwordID))
    }

    func connectBaidu(key: String, secret: String, replacing account: Int64?) async throws -> UUID {
        let (credential, directories) = try await BaiduNetdisk.authorize(key: key, secret: secret)
        let client = BaiduNetdisk(credential: credential)
        let info = try await client.account()
        if let account, account != info.id { throw ReadingIssue("请使用原来的百度网盘账号重新授权。") }
        let connection = BaiduConnection(id: UUID(), account: info.id, name: info.name.isEmpty ? "百度网盘" : info.name,
                                         directories: directories)
        // Listing one actual directory verifies its permission before replacing a working connection.
        if let directory = directories.first { _ = try await client.list(directory, in: connection) }
        try Task.checkCancellation()
        var settings = cloudSettings
        var connections = settings.baiduConnections ?? []
        let previous = connections.first { $0.account == info.id }
        if let index = connections.firstIndex(where: { $0.account == info.id }) { connections[index] = connection }
        else { connections.append(connection) }
        settings.baiduConnections = connections
        let encoded = String(decoding: try JSONEncoder().encode(credential), as: UTF8.self)
        do { try CloudPassword.save(encoded, for: connection.id, service: CloudPassword.baidu) }
        catch { throw ReadingIssue("无法将百度网盘授权保存到钥匙串。") }
        do { try saveCloudSettings(settings) }
        catch {
            CloudPassword.remove(connection.id, service: CloudPassword.baidu)
            throw error
        }
        if let previous { CloudPassword.remove(previous.id, service: CloudPassword.baidu) }
        return connection.id
    }

    private func baidu(_ connection: BaiduConnection) throws -> BaiduNetdisk {
        guard let stored = try? CloudPassword.read(connection.id, service: CloudPassword.baidu),
              let credential = try? JSONDecoder().decode(BaiduCredential.self, from: Data(stored.utf8)) else {
            throw CloudCredentialIssue.baiduAuthorizationUnavailable
        }
        return BaiduNetdisk(credential: credential)
    }

    func listCloud(_ path: [String], from connection: CloudConnection) async throws -> [CloudEntry] {
        switch connection {
        case let .webDAV(connection): return try await webDAV(connection).list(path)
        case let .baidu(connection): return try await baidu(connection).list(path, in: connection)
        }
    }

    private func downloadCloud(_ file: CloudFile, to destination: URL) async throws {
        if let remote = file.baidu, let connection = cloudSettings.baiduConnections?.first(where: { $0.account == remote.account }) {
            try await baidu(connection).download(file, in: connection, to: destination)
        } else if let location = file.location, let connection = cloudSettings.connections.first(where: { $0.location == location }) {
            try await webDAV(connection).download(file.path, to: destination)
        } else {
            throw ReadingIssue("请在设置中连接这卷漫画所在的云盘。")
        }
    }

    func cloudCacheURL(_ id: UUID, file: CloudFile) -> URL {
        let safe = WebDAV.validComponent(file.name) ? file.name : "漫画"
        let identity: [String]
        if let remote = file.baidu { identity = ["baidu", String(remote.account), String(remote.fileID)] }
        else { identity = [file.location?.server.absoluteString ?? "", file.location?.username ?? ""] + file.path }
        let digest = SHA256.hash(data: Data(identity.joined(separator: "\u{0}").utf8))
        let key = digest.map { String(format: "%02x", $0) }.joined()
        return directory.appending(path: "CloudCache", directoryHint: .isDirectory)
            .appending(component: id.uuidString, directoryHint: .isDirectory)
            .appending(component: key, directoryHint: .isDirectory)
            .appending(component: safe, directoryHint: .notDirectory)
    }

    func prepareCloudFile(_ volume: Volume, cancelTransfer: Bool = false) async throws {
        guard let file = volume.cloud, !FileManager.default.fileExists(atPath: volume.url.path) else { return }
        if let current = cloudDownloads[volume.url] { return try await current.value }
        let transfer = Task { try await downloadCloud(file, to: volume.url) }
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
        busyLabel = "正在下载漫画"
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
        busyLabel = "正在读取漫画"
        cloudTask = nil
    }

    func importCloud(_ entries: [CloudEntry], from connection: CloudConnection, addingTo: UUID?) {
        guard !entries.isEmpty, !busy else { return }
        let existing = Set(shelf.books.flatMap(\.volumes).compactMap(\.cloud))
        let baiduFiles = Set(existing.compactMap(\.baidu))
        closeReader()
        panel = nil
        busy = true
        busyLabel = "正在下载漫画并生成封面"
        cloudTask = Task {
            defer { if !Task.isCancelled { finishCloudTask() } }
            var batch = ImportBatch()
            batch.appendTo = addingTo
            for entry in entries {
                guard !Task.isCancelled else { break }
                guard let source = connection.file(for: entry) else { continue }
                if existing.contains(source) || source.baidu.map(baiduFiles.contains) == true {
                    batch.warnings.append("已跳过重复文件 · \(entry.name)")
                    continue
                }
                let id = UUID()
                let url = cloudCacheURL(id, file: source)
                do {
                    try await downloadCloud(source, to: url)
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
