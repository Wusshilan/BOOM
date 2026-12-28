import Foundation
import Security

struct WebDAVConnection: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var name: String
    let location: WebDAVLocation
    var credentialID: UUID? = nil

    var passwordID: UUID { credentialID ?? id }
}

struct CloudEntry: Identifiable, Sendable {
    let path: [String]
    let directory: Bool
    var fileID: Int64? = nil
    var id: [String] { path }
    var name: String { path.last ?? "" }
}

enum CloudCredentialIssue: LocalizedError {
    case webDAVPasswordUnavailable, webDAVPasswordRejected
    case baiduAuthorizationUnavailable, baiduAuthorizationExpired, baiduAuthorizationRejected

    var errorDescription: String? {
        switch self {
        case .webDAVPasswordUnavailable: "无法读取应用密码，请在云盘设置中重新输入。"
        case .webDAVPasswordRejected: "账号或应用密码无效。"
        case .baiduAuthorizationUnavailable: "无法读取百度网盘授权，请在云盘设置中重新授权。"
        case .baiduAuthorizationExpired: "百度网盘授权已过期，请重新授权。"
        case .baiduAuthorizationRejected: "百度网盘授权已失效，请重新授权。"
        }
    }
}

enum CloudPassword {
    static let webDAV = "app.boom.localreader.webdav"
    static let baidu = "app.boom.localreader.baidu"

    private static func query(_ id: UUID, service: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: id.uuidString]
    }

    static func read(_ id: UUID, service: String = webDAV) throws -> String {
        var lookup = query(id, service: service)
        lookup[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(lookup as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data, let password = String(data: data, encoding: .utf8) else {
            throw CloudCredentialIssue.webDAVPasswordUnavailable
        }
        return password
    }

    static func save(_ password: String, for id: UUID, service: String = webDAV) throws {
        let lookup = query(id, service: service)
        let data = Data(password.utf8)
        let status = SecItemUpdate(lookup as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecSuccess { return }
        if status == errSecItemNotFound {
            var item = lookup
            item[kSecValueData as String] = data
            if SecItemAdd(item as CFDictionary, nil) == errSecSuccess { return }
        }
        throw ReadingIssue("无法将应用密码保存到钥匙串。")
    }

    static func remove(_ id: UUID, service: String = webDAV) {
        SecItemDelete(query(id, service: service) as CFDictionary)
    }
}

struct WebDAV: Sendable {
    private let server: URL
    private let authorization: String
    private static let session = URLSession(configuration: .ephemeral, delegate: Redirects(), delegateQueue: nil)

    init(location: WebDAVLocation, password: String) {
        server = location.server
        authorization = "Basic " + Data("\(location.username):\(password)".utf8).base64EncodedString()
    }

    static func location(address: String, username: String) throws -> WebDAVLocation {
        let username = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !username.isEmpty, !username.contains(":"),
              var parts = URLComponents(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = parts.scheme?.lowercased(), let host = parts.host?.lowercased(), !host.isEmpty,
              scheme == "https" || (scheme == "http" && ["localhost", "127.0.0.1", "[::1]"].contains(host)),
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              let path = components(parts.percentEncodedPath) else {
            throw ReadingIssue("请输入完整的 HTTPS 服务器地址和账号。")
        }
        parts.scheme = scheme
        parts.host = host
        if scheme == "https", parts.port == 443 { parts.port = nil }
        parts.path = "/" + path.joined(separator: "/")
        guard let url = parts.url else { throw ReadingIssue("服务器地址无效。") }
        return WebDAVLocation(server: url, username: username)
    }

    private static func components(_ path: String) -> [String]? {
        let pieces = path.split(separator: "/")
        let decoded = pieces.compactMap { $0.removingPercentEncoding }
        return decoded.count == pieces.count && decoded.allSatisfy(validComponent) ? decoded : nil
    }

    static func validComponent(_ part: String) -> Bool {
        !part.isEmpty && part != "." && part != ".." && !part.contains("/") && !part.utf8.contains(0)
    }

    private func request(_ method: String, _ path: [String], directory: Bool = false) throws -> URLRequest {
        guard path.allSatisfy(Self.validComponent) else { throw ReadingIssue("云端文件路径无效。") }
        var url = path.reduce(server) { $0.appending(component: $1, directoryHint: .notDirectory) }
        if directory, !url.hasDirectoryPath { url = url.appending(path: "", directoryHint: .isDirectory) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 45)
        request.httpMethod = method
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        return request
    }

    @discardableResult private func check(_ response: URLResponse, allowed: Set<Int>) throws -> Int {
        guard let http = response as? HTTPURLResponse else { throw ReadingIssue("服务器返回了无效响应。") }
        let code = http.statusCode
        guard allowed.contains(code) else {
            switch code {
            case 401: throw CloudCredentialIssue.webDAVPasswordRejected
            case 403: throw ReadingIssue("云盘拒绝操作，请检查目录授权与账号权益。")
            case 404: throw ReadingIssue("找不到云端目录或文件。")
            case 301...308: throw ReadingIssue("服务器要求重定向，请填写最终的 WebDAV 地址。")
            case 507: throw ReadingIssue("云盘空间不足。")
            default: throw ReadingIssue("WebDAV 请求失败（HTTP \(code)）。")
            }
        }
        return code
    }

    func list(_ path: [String] = []) async throws -> [CloudEntry] {
        var request = try request("PROPFIND", path, directory: true)
        request.setValue("1", forHTTPHeaderField: "Depth")
        request.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(#"<d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/></d:prop></d:propfind>"#.utf8)
        let (data, response) = try await Self.session.data(for: request)
        try check(response, allowed: [207])
        let parser = XMLParser(data: data)
        let listing = WebDAVListing()
        parser.shouldProcessNamespaces = true
        parser.delegate = listing
        guard parser.parse(), listing.isListing,
              let root = Self.components(URLComponents(url: server, resolvingAgainstBaseURL: false)?.percentEncodedPath ?? "") else {
            throw ReadingIssue("无法读取 WebDAV 目录响应。")
        }
        let folder = root + path
        var seen = Set<[String]>()
        return listing.entries.compactMap { entry in
            guard let url = URL(string: entry.href, relativeTo: request.url)?.absoluteURL,
                  url.scheme == server.scheme, url.host == server.host, (url.port ?? 443) == (server.port ?? 443),
                  let encoded = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath,
                  let components = Self.components(encoded), components.starts(with: folder),
                  components.count == folder.count + 1 else { return nil }
            let relative = Array(components.dropFirst(root.count))
            guard seen.insert(relative).inserted else { return nil }
            return CloudEntry(path: relative, directory: entry.directory)
        }.sorted {
            if $0.directory != $1.directory { return $0.directory }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    func download(_ path: [String], to destination: URL) async throws {
        let (temporary, response) = try await Self.session.download(for: request("GET", path))
        let files = FileManager.default
        defer { try? files.removeItem(at: temporary) }
        try check(response, allowed: [200])
        try Task.checkCancellation()
        try files.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        do { try files.moveItem(at: temporary, to: destination) }
        catch let error as CocoaError where error.code == .fileWriteFileExists { }
    }

    func data(_ path: [String]) async throws -> Data {
        let (data, response) = try await Self.session.data(for: request("GET", path))
        try check(response, allowed: [200])
        return data
    }

    func createDirectory(_ path: [String]) async throws {
        let (_, response) = try await Self.session.data(for: request("MKCOL", path, directory: true))
        if try check(response, allowed: [201, 405]) == 405 { _ = try await list(path) }
    }

    func put(_ data: Data, at path: [String]) async throws {
        let (_, response) = try await Self.session.upload(for: request("PUT", path), from: data)
        try check(response, allowed: [200, 201, 204])
    }

    func put(file: URL, at path: [String]) async throws {
        let (_, response) = try await Self.session.upload(for: request("PUT", path), fromFile: file)
        try check(response, allowed: [200, 201, 204])
    }

    private final class Redirects: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            guard task.originalRequest?.httpMethod == "GET", request.url?.scheme == "https" else {
                completionHandler(nil)
                return
            }
            var safe = request
            if request.url?.host != response.url?.host || request.url?.port != response.url?.port {
                safe.setValue(nil, forHTTPHeaderField: "Authorization")
            }
            completionHandler(safe)
        }
    }
}

private final class WebDAVListing: NSObject, XMLParserDelegate {
    var entries = [(href: String, directory: Bool)]()
    var isListing = false
    private var elements = [String]()
    private var href = ""
    private var status = ""
    private var directory = false
    private var accepted = false
    private var successfulDirectory = false

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        elements.append(name)
        switch name {
        case "multistatus": isListing = elements.count == 1 && namespaceURI == "DAV:"
        case "response":
            href = ""
            accepted = false
            successfulDirectory = false
        case "propstat": directory = false; status = ""
        case "collection":
            if elements.suffix(3) == ["prop", "resourcetype", "collection"] { directory = true }
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if elements.suffix(2) == ["response", "href"] { href += string }
        if elements.suffix(2) == ["propstat", "status"] { status += string }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if name == "propstat", let code = status.split(whereSeparator: \.isWhitespace).dropFirst().first.flatMap({ Int($0) }),
           (200...299).contains(code) {
            accepted = true
            successfulDirectory = successfulDirectory || directory
        }
        if name == "response", accepted { entries.append((href.trimmingCharacters(in: .whitespacesAndNewlines), successfulDirectory)) }
        elements.removeLast()
    }
}
