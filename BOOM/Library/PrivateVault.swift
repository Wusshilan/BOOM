import CryptoKit
import Foundation
import Security

final class PrivateVault {
    private struct Credential: Codable {
        let secret: Data
        var pinTag: Data
        var length: Int
        var failures = 0
        var retryAt: Date? = nil
    }

    let root: URL
    private let files = FileManager.default
    private var account: String { root.standardizedFileURL.path }
    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "app.boom.localreader.private-shelf.v1",
         kSecAttrAccount as String: account,
         kSecAttrSynchronizable as String: false]
    }

    init(directory: URL) { root = directory.appending(path: "PrivateShelf", directoryHint: .isDirectory) }

    func pinLength() throws -> Int? { try credential()?.length }

    func create(_ pin: String) throws -> PrivateSession {
        guard Self.valid(pin), try credential() == nil, !files.fileExists(atPath: root.path) else {
            throw ReadingIssue("无法设置隐私书库密码。")
        }
        let key = SymmetricKey(size: .bits256)
        let secret = key.withUnsafeBytes { Data($0) }
        let session = PrivateSession(root: root, secret: secret)
        try files.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            var directory = root
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try directory.setResourceValues(values)
            try session.save(Shelf())
            try save(Credential(secret: secret, pinTag: Self.tag(pin, secret), length: pin.utf8.count), adding: true)
        } catch {
            try? files.removeItem(at: root)
            throw error
        }
        return session
    }

    func unlock(_ pin: String) throws -> PrivateSession {
        let record = try verify(pin)
        return PrivateSession(root: root, secret: record.secret)
    }

    func change(_ current: String, to pin: String) throws {
        guard Self.valid(pin) else { throw ReadingIssue("请输入 4 位或 6 位数字密码。") }
        var record = try verify(current)
        record.pinTag = Self.tag(pin, record.secret)
        record.length = pin.utf8.count
        try save(record)
    }

    func reset() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw keychainError(status) }
        if files.fileExists(atPath: root.path) { try files.removeItem(at: root) }
    }

    private func verify(_ pin: String) throws -> Credential {
        guard var record = try credential() else { throw ReadingIssue("找不到隐私书库密码。") }
        if let retryAt = record.retryAt, retryAt > Date() {
            throw ReadingIssue("请在 \(Int(ceil(retryAt.timeIntervalSinceNow))) 秒后再试。")
        }
        let key = SymmetricKey(data: record.secret)
        guard pin.utf8.count == record.length,
              HMAC<SHA256>.isValidAuthenticationCode(record.pinTag, authenticating: Self.pinData(pin), using: key) else {
            record.failures = min(record.failures + 1, 11)
            if record.failures >= 5 {
                record.retryAt = Date().addingTimeInterval(min(900, 30 * pow(2, Double(record.failures - 5))))
            }
            try save(record)
            throw ReadingIssue(record.retryAt == nil ? "密码不正确。" : "尝试次数过多，请稍后再试。")
        }
        if record.failures != 0 {
            record.failures = 0
            record.retryAt = nil
            try save(record)
        }
        return record
    }

    private func credential() throws -> Credential? {
        var lookup = query
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw keychainError(status) }
        return try JSONDecoder().decode(Credential.self, from: data)
    }

    private func save(_ record: Credential, adding: Bool = false) throws {
        let data = try JSONEncoder().encode(record)
        let status: OSStatus
        if adding {
            var attributes = query
            attributes[kSecValueData as String] = data
            status = SecItemAdd(attributes as CFDictionary, nil)
        } else {
            status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        }
        guard status == errSecSuccess else { throw keychainError(status) }
    }

    private func keychainError(_ status: OSStatus) -> ReadingIssue {
        ReadingIssue("无法访问系统钥匙串（\(status)）。")
    }

    static func valid(_ pin: String) -> Bool {
        [4, 6].contains(pin.utf8.count) && pin.utf8.allSatisfy { (48...57).contains($0) }
    }

    private static func pinData(_ pin: String) -> Data { Data(("BOOM private PIN v1:" + pin).utf8) }

    private static func tag(_ pin: String, _ secret: Data) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: pinData(pin), using: SymmetricKey(data: secret)))
    }
}

final class PrivateSession: @unchecked Sendable {
    private struct Payload: Codable {
        // An empty list denotes a single file. Folder pages keep their original order and names.
        let pages: [String]
    }

    private let root: URL
    private let lock = NSLock()
    private var secret: SymmetricKey?
    private let files = FileManager.default

    init(root: URL, secret: Data) {
        self.root = root
        self.secret = SymmetricKey(data: secret)
    }

    func revoke() { lock.withLock { secret = nil } }

    func load() throws -> Shelf { try JSONDecoder().decode(Shelf.self, from: read("index.sealed")) }

    func save(_ shelf: Shelf) throws { try write(JSONEncoder().encode(shelf), to: "index.sealed") }

    func cover(_ id: UUID) -> Data? { try? read("\(id.uuidString)/cover") }

    func stage(_ volume: Volume, cover: Data?) throws -> Volume {
        let id = volume.id.uuidString
        let folder = root.appending(path: id)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        do {
            let isDirectory = try volume.url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
            var pages = [String]()
            if isDirectory {
                let images = try files.contentsOfDirectory(at: volume.url, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
                    .filter { ComicSource.isImage($0.path) && !$0.hasDirectoryPath }
                    .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
                for (index, file) in images.enumerated() {
                    try store(file, at: "\(id)/\(index)")
                    pages.append(file.lastPathComponent)
                }
            } else { try store(volume.url, at: "\(id)/0") }
            try write(JSONEncoder().encode(Payload(pages: pages)), to: "\(id)/manifest")
            if let cover { try write(cover, to: "\(id)/cover") }
            var result = volume
            // The synthetic path only exists in the encrypted index and in memory.
            result.url = URL(fileURLWithPath: "/\(id)/" + volume.url.lastPathComponent, isDirectory: isDirectory)
            result.cloud = nil
            return result
        } catch {
            try? files.removeItem(at: folder)
            throw error
        }
    }

    func saveCover(_ data: Data, id: UUID) throws {
        try files.createDirectory(at: root.appending(path: id.uuidString), withIntermediateDirectories: true)
        try write(data, to: "\(id.uuidString)/cover")
    }

    func remove(_ ids: Set<UUID>) {
        for id in ids { try? files.removeItem(at: root.appending(path: id.uuidString)) }
    }

    func removeUnreferenced(in shelf: Shelf) throws {
        let ids = Set(shelf.books.flatMap { [$0.id] + $0.volumes.map(\.id) })
        for folder in try files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
            if let id = UUID(uuidString: folder.lastPathComponent), !ids.contains(id) { try files.removeItem(at: folder) }
        }
    }

    func source(_ volume: Volume) throws -> ComicSource {
        let id = volume.id.uuidString
        let payload = try JSONDecoder().decode(Payload.self, from: read("\(id)/manifest"))
        if payload.pages.isEmpty { return try ComicSource(volume.url, bytes: readFile("\(id)/0")) }
        return try ComicSource(volume.url, pageCount: payload.pages.count) { [self] page in
            try readFile("\(id)/\(page)")
        }
    }

    func restore(_ volume: Volume, in folder: URL) throws -> Volume {
        let id = volume.id.uuidString
        let payload = try JSONDecoder().decode(Payload.self, from: read("\(id)/manifest"))
        let destination = folder.appending(component: volume.url.lastPathComponent, directoryHint: payload.pages.isEmpty ? .notDirectory : .isDirectory)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        if payload.pages.isEmpty { try restoreFile("\(id)/0", to: destination) }
        else {
            try files.createDirectory(at: destination, withIntermediateDirectories: false)
            for (index, name) in payload.pages.enumerated() {
                try restoreFile("\(id)/\(index)", to: destination.appending(component: name))
            }
        }
        var result = volume
        result.url = destination
        return result
    }

    private func key() throws -> SymmetricKey {
        guard let key = lock.withLock({ secret }) else { throw ReadingIssue("隐私书库已锁定。") }
        return key
    }

    private func seal(_ data: Data, for label: String) throws -> Data {
        guard let sealed = try AES.GCM.seal(data, using: key(), authenticating: Data(label.utf8)).combined else {
            throw ReadingIssue("无法加密隐私书库数据。")
        }
        return sealed
    }

    private func open(_ data: Data, for label: String) throws -> Data {
        try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key(), authenticating: Data(label.utf8))
    }

    private func write(_ data: Data, to path: String) throws {
        try seal(data, for: path).write(to: root.appending(path: path), options: .atomic)
    }

    private func read(_ path: String) throws -> Data {
        try open(Data(contentsOf: root.appending(path: path)), for: path)
    }

    private let chunkSize = 4 * 1024 * 1024

    private func store(_ url: URL, at path: String) throws {
        let source = try FileHandle(forReadingFrom: url)
        defer { try? source.close() }
        let destination = root.appending(path: path)
        try Data().write(to: destination)
        let target = try FileHandle(forWritingTo: destination)
        defer { try? target.close() }
        var index = 0
        while true {
            try Task.checkCancellation()
            let bytes = try source.read(upToCount: chunkSize) ?? Data()
            let sealed = try seal(bytes, for: "\(path):\(index)")
            var size = UInt32(sealed.count).bigEndian
            try withUnsafeBytes(of: &size) { try target.write(contentsOf: Data($0)) }
            try target.write(contentsOf: sealed)
            if bytes.isEmpty { break }
            index += 1
        }
        try target.synchronize()
    }

    private func readChunks(_ path: String, consume: (Data) throws -> Void) throws {
        let source = try FileHandle(forReadingFrom: root.appending(path: path))
        defer { try? source.close() }
        var index = 0
        while true {
            try Task.checkCancellation()
            guard let size = try source.read(upToCount: 4), size.count == 4 else { throw CocoaError(.fileReadCorruptFile) }
            let count = size.reduce(0) { ($0 << 8) | Int($1) }
            guard (28...(chunkSize + 28)).contains(count),
                  let sealed = try source.read(upToCount: count), sealed.count == count else { throw CocoaError(.fileReadCorruptFile) }
            let bytes = try open(sealed, for: "\(path):\(index)")
            if bytes.isEmpty {
                guard (try source.read(upToCount: 1) ?? Data()).isEmpty else { throw CocoaError(.fileReadCorruptFile) }
                return
            }
            try consume(bytes)
            index += 1
        }
    }

    private func readFile(_ path: String) throws -> Data {
        var bytes = Data()
        try readChunks(path) { bytes.append($0) }
        return bytes
    }

    private func restoreFile(_ path: String, to destination: URL) throws {
        try Data().write(to: destination, options: .withoutOverwriting)
        let file = try FileHandle(forWritingTo: destination)
        defer { try? file.close() }
        try readChunks(path) { try file.write(contentsOf: $0) }
        try file.synchronize()
    }
}
