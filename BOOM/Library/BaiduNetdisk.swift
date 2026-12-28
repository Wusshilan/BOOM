import AppKit
import Foundation

struct BaiduConnection: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let account: Int64
    let name: String
    let directories: [[String]]
}

struct BaiduCredential: Codable, Sendable {
    let token: String
    let expires: Date

    func validate() throws {
        guard expires > Date() else { throw CloudCredentialIssue.baiduAuthorizationExpired }
    }
}

struct BaiduNetdisk: Sendable {
    static let redirect = "http://127.0.0.1:8787/baidu/oauth"
    static let redirectURL = URL(string: redirect)!
    private static let origin = "https://pan.baidu.com"
    private static let session = URLSession(configuration: .ephemeral, delegate: Redirects(), delegateQueue: nil)

    let credential: BaiduCredential

    @MainActor static func authorize(key: String, secret: String) async throws -> (BaiduCredential, [[String]]) {
        let state = UUID().uuidString + UUID().uuidString
        let callback = try BaiduOAuthCallback(state: state)
        defer { callback.stop() }
        let url = makeURL("/union/oauth/authorize", [
            "client_id": key, "redirect_uri": redirect, "response_type": "code",
            "scope": "basic,netdisk", "authorization_type": "directory", "state": state
        ])
        var code: String?
        for try await event in callback.events {
            switch event {
            case .ready:
                try Task.checkCancellation()
                guard NSWorkspace.shared.open(url) else { throw ReadingIssue("无法打开浏览器进行百度网盘授权。") }
            case let .code(value): code = value
            }
        }
        try Task.checkCancellation()
        guard let code else { throw ReadingIssue("未收到百度网盘授权回调。") }
        let response: TokenResponse = try await fetch("/xpan/oauth/get", [
            "method": "token", "client_id": key, "client_secret": secret,
            "redirect_uri": redirect, "code": code, "state": state
        ])
        return try response.connection()
    }

    func account() async throws -> (id: Int64, name: String) {
        let response: AccountResponse = try await request("nas", ["method": "uinfo"])
        guard let id = response.uk, id > 0 else { throw ReadingIssue("无法识别已授权的百度网盘账号。") }
        return (id, response.netdisk_name ?? "")
    }

    func list(_ path: [String], in connection: BaiduConnection) async throws -> [CloudEntry] {
        try credential.validate()
        guard connection.directories.contains(where: { path.starts(with: $0) }) else {
            let children = Set(connection.directories.filter { $0.starts(with: path) && $0.count > path.count }
                .map { Array($0.prefix(path.count + 1)) })
            return children.map { CloudEntry(path: $0, directory: true) }.sorted(by: Self.entryOrder)
        }

        let limit = 500
        var start = 0
        var entries = [[String]: CloudEntry]()
        while true {
            let result: ListResponse = try await request("file", [
                "method": "list", "dir": "/" + path.joined(separator: "/"), "start": String(start), "limit": String(limit)
            ])
            let files = result.list ?? []
            var added = false
            for file in files {
                guard let components = Self.pathComponents(file.path), components.count == path.count + 1,
                      components.starts(with: path), file.isdir == 1 || file.fs_id > 0 else { continue }
                let entry = CloudEntry(path: components, directory: file.isdir == 1, fileID: file.fs_id)
                if entries.updateValue(entry, forKey: components) == nil { added = true }
            }
            if files.count < limit { break }
            guard added else { throw ReadingIssue("百度网盘返回了重复的目录分页，请重试。") }
            start += files.count
        }
        return entries.values.sorted(by: Self.entryOrder)
    }

    func download(_ file: CloudFile, in connection: BaiduConnection, to destination: URL) async throws {
        guard let remote = file.baidu, remote.account == connection.account, remote.fileID > 0,
              connection.directories.contains(where: { file.path.starts(with: $0) }) else {
            throw ReadingIssue("该漫画所在目录尚未获得百度网盘授权。")
        }
        let result: MetadataResponse = try await request("multimedia", [
            "method": "filemetas", "fsids": "[\(remote.fileID)]", "dlink": "1"
        ])
        guard let metadata = result.list?.first(where: { $0.fs_id == remote.fileID }),
              let link = metadata.dlink, let url = URL(string: link), Self.isBaiduHTTPS(url),
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw ReadingIssue("百度网盘未返回可用的漫画下载链接。")
        }
        // Preserve the encoded CDN URL, including any signature already in its query.
        var token = URLComponents()
        token.queryItems = [URLQueryItem(name: "access_token", value: credential.token)]
        if let encoded = token.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B") {
            parts.percentEncodedQuery = [parts.percentEncodedQuery, encoded].compactMap { $0 }.joined(separator: "&")
        }
        guard let downloadURL = parts.url else { throw ReadingIssue("百度网盘下载链接无效。") }
        var request = URLRequest(url: downloadURL, timeoutInterval: 60)
        request.setValue("pan.baidu.com", forHTTPHeaderField: "User-Agent")
        let (temporary, response) = try await Self.network { try await Self.session.download(for: request) }
        let files = FileManager.default
        defer { try? files.removeItem(at: temporary) }
        try Self.checkHTTP(response)
        if let size = metadata.size {
            let attributes = try files.attributesOfItem(atPath: temporary.path)
            guard (attributes[.size] as? NSNumber)?.int64Value == size else {
                throw ReadingIssue("百度网盘下载不完整，请重试。")
            }
        }
        try Task.checkCancellation()
        try files.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        do { try files.moveItem(at: temporary, to: destination) }
        catch let error as CocoaError where error.code == .fileWriteFileExists { }
    }

    private func request<Response: Decodable & BaiduResponse>(_ resource: String, _ query: [String: String]) async throws -> Response {
        try credential.validate()
        var query = query
        query["access_token"] = credential.token
        return try await Self.fetch("/rest/2.0/xpan/" + resource, query)
    }

    private static func fetch<Response: Decodable & BaiduResponse>(_ path: String, _ query: [String: String]) async throws -> Response {
        let request = URLRequest(url: makeURL(path, query), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        let (data, response) = try await network { try await session.data(for: request) }
        try checkHTTP(response)
        guard let envelope = try? JSONDecoder().decode(Response.self, from: data) else {
            throw ReadingIssue("无法读取百度网盘的接口响应。")
        }
        if let code = envelope.errno, code != 0 {
            if code == -6 { throw CloudCredentialIssue.baiduAuthorizationRejected }
            throw ReadingIssue("百度网盘请求失败（错误 \(code)）。")
        }
        return envelope
    }

    private static func network<T>(_ operation: () async throws -> T) async throws -> T {
        do { return try await operation() }
        catch {
            try Task.checkCancellation()
            // URLSession errors can contain an OAuth URL with credentials.
            throw ReadingIssue("无法连接百度网盘，请检查网络后重试。")
        }
    }

    private static func checkHTTP(_ response: URLResponse) throws {
        guard let status = (response as? HTTPURLResponse)?.statusCode else {
            throw ReadingIssue("百度网盘返回了无效响应。")
        }
        guard status == 200 else { throw ReadingIssue("百度网盘请求失败（HTTP \(status)）。") }
    }

    private static func makeURL(_ path: String, _ query: [String: String]) -> URL {
        var parts = URLComponents(string: origin + path)!
        parts.queryItems = query.sorted(by: { $0.key < $1.key }).map { URLQueryItem(name: $0.key, value: $0.value) }
        parts.percentEncodedQuery = parts.percentEncodedQuery?
            .replacingOccurrences(of: "+", with: "%2B")
            .replacingOccurrences(of: "/", with: "%2F")
        return parts.url!
    }

    private static func pathComponents(_ path: String) -> [String]? {
        let parts = path.split(separator: "/").map(String.init)
        return path.hasPrefix("/") && parts.allSatisfy(WebDAV.validComponent) ? parts : nil
    }

    private static func entryOrder(_ lhs: CloudEntry, _ rhs: CloudEntry) -> Bool {
        if lhs.directory != rhs.directory { return lhs.directory }
        return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
    }

    private static func isBaiduHTTPS(_ url: URL) -> Bool {
        guard url.scheme == "https", url.user == nil, url.password == nil,
              let host = url.host(percentEncoded: false)?.lowercased() else { return false }
        return ["baidu.com", "baidupcs.com", "baidubce.com"].contains { host == $0 || host.hasSuffix("." + $0) }
    }

    private final class Redirects: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            guard task.originalRequest?.value(forHTTPHeaderField: "User-Agent") == "pan.baidu.com",
                  let url = request.url, BaiduNetdisk.isBaiduHTTPS(url) else { completionHandler(nil); return }
            var request = request
            request.setValue("pan.baidu.com", forHTTPHeaderField: "User-Agent")
            completionHandler(request)
        }
    }

    struct TokenResponse: Decodable, BaiduResponse {
        let errno: Int?
        let data: TokenData?
        let legacy: TokenData
        let error: String?

        private enum CodingKeys: String, CodingKey { case errno, data, error }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            errno = try values.decodeIfPresent(Int.self, forKey: .errno)
            data = try values.decodeIfPresent(TokenData.self, forKey: .data)
            legacy = try TokenData(from: decoder)
            error = try values.decodeIfPresent(String.self, forKey: .error)
        }

        func connection() throws -> (BaiduCredential, [[String]]) {
            let credential = data?.access_token == nil ? legacy : (data ?? legacy)
            guard let token = credential.access_token, !token.isEmpty, let expires = credential.expires_in, expires > 0 else {
                switch error {
                case "invalid_client": throw ReadingIssue("百度网盘拒绝了应用凭证，请检查 AppKey 和 SecretKey。")
                case "invalid_grant": throw ReadingIssue("百度网盘授权码无效或已过期，请重新授权。")
                default: throw ReadingIssue("百度网盘未返回可用的授权凭证。")
                }
            }
            let reported = credential.authorized_paths ?? legacy.authorized_paths ?? []
            let paths = Set(reported.compactMap(BaiduNetdisk.pathComponents))
            let directories: [[String]]
            if paths.isEmpty {
                guard reported.isEmpty else { throw ReadingIssue("百度网盘返回了无法识别的授权目录。") }
                let scopes = (credential.scope ?? legacy.scope)?.split { $0 == "," || $0 == "+" || $0.isWhitespace } ?? []
                guard scopes.isEmpty || scopes.contains("netdisk") else { throw ReadingIssue("当前授权未包含百度网盘访问权限。") }
                // Some grants omit directory metadata. The server-side root listing must succeed before the connection is saved.
                directories = [[]]
            } else {
                directories = paths.sorted { $0.joined(separator: "/") < $1.joined(separator: "/") }
            }
            return (BaiduCredential(token: token, expires: Date().addingTimeInterval(expires)), directories)
        }
    }

    struct TokenData: Decodable {
        let access_token: String?
        let expires_in: TimeInterval?
        let authorized_paths: [String]?
        let scope: String?
    }

    private struct AccountResponse: Decodable, BaiduResponse {
        let errno: Int?
        let uk: Int64?
        let netdisk_name: String?
    }

    private struct ListResponse: Decodable, BaiduResponse {
        struct File: Decodable {
            let path: String
            let isdir: Int
            let fs_id: Int64
        }
        let errno: Int?
        let list: [File]?
    }

    private struct MetadataResponse: Decodable, BaiduResponse {
        struct File: Decodable {
            let fs_id: Int64
            let size: Int64?
            let dlink: String?
        }
        let errno: Int?
        let list: [File]?
    }
}

private protocol BaiduResponse {
    var errno: Int? { get }
}
