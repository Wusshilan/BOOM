import Foundation
import Network

final class BaiduOAuthCallback: @unchecked Sendable {
    enum Event: Sendable {
        case ready
        case code(String)
    }

    let events: AsyncThrowingStream<Event, Error>
    private let stream: AsyncThrowingStream<Event, Error>.Continuation
    private let listener: NWListener
    private let state: String
    private let queue = DispatchQueue(label: "BOOM.BaiduOAuthCallback")
    private var clients = [UUID: NWConnection]()
    private var stopped = false
    private var received = false

    init(state: String) throws {
        self.state = state
        (events, stream) = AsyncThrowingStream.makeStream()
        let port = NWEndpoint.Port(rawValue: UInt16(BaiduNetdisk.redirectURL.port!))!
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: port)
        do { listener = try NWListener(using: parameters) }
        catch { throw ReadingIssue("无法开启百度网盘授权回调，请检查本机端口 8787 是否被占用。") }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { connection.cancel(); return }
            accept(connection)
        }
        listener.stateUpdateHandler = { [weak self] status in
            guard let self, !stopped else { return }
            switch status {
            case .ready: stream.yield(.ready)
            case .waiting, .failed: finish(ReadingIssue("无法开启百度网盘授权回调，请检查本机端口 8787 是否被占用。"))
            default: break
            }
        }
        listener.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 180) { [weak self] in
            self?.finish(ReadingIssue("等待百度网盘授权超时，请重试。"))
        }
    }

    func stop() { queue.async { [self] in finish() } }

    private func finish(_ error: Error? = nil) {
        guard !stopped else { return }
        stopped = true
        listener.cancel()
        for connection in clients.values { connection.cancel() }
        clients.removeAll()
        stream.finish(throwing: error)
    }

    private func close(_ id: UUID) { clients.removeValue(forKey: id)?.cancel() }

    private func accept(_ connection: NWConnection) {
        guard !stopped, !received, clients.count < 8 else { connection.cancel(); return }
        let id = UUID()
        clients[id] = connection
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 10) { [weak self] in self?.close(id) }
        receive(id, Data())
    }

    private func receive(_ id: UUID, _ previous: Data) {
        clients[id]?.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] bytes, _, complete, error in
            guard let self, clients[id] != nil else { return }
            guard error == nil, !received, let bytes else { close(id); return }
            let data = previous + bytes
            if let end = data.range(of: Data([13, 10, 13, 10])), end.lowerBound <= 8192,
               let header = String(data: data[..<end.lowerBound], encoding: .utf8) {
                handle(header, from: id)
            } else if complete || data.count >= 8192 { close(id) }
            else { receive(id, data) }
        }
    }

    private func handle(_ header: String, from id: UUID) {
        let lines = header.components(separatedBy: "\r\n")
        let request = lines[0].split(separator: " ")
        let hosts = lines.dropFirst().compactMap { line -> String? in
            guard line.lowercased().hasPrefix("host:") else { return nil }
            return line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        }
        guard request.count == 3, request[0] == "GET", hosts == ["127.0.0.1:8787"],
              let url = URLComponents(string: String(request[1])), url.scheme == nil, url.host == nil,
              url.percentEncodedPath == BaiduNetdisk.redirectURL.path else {
            respond(to: id, status: "404 Not Found", body: "Not found")
            return
        }
        let query = Dictionary(grouping: url.queryItems ?? [], by: \.name)
        guard query["state"]?.count == 1, query["state"]?.first?.value == state else {
            respond(to: id, status: "400 Bad Request", body: "Invalid authorization callback")
            return
        }
        if query["error"]?.count == 1, query["code"] == nil {
            received = true
            respond(to: id, status: "200 OK", body: "授权已取消。请返回 BOOM!。") { [weak self] in
                self?.finish(ReadingIssue("百度网盘授权已取消。"))
            }
        } else if query["error"] == nil, query["code"]?.count == 1,
                  let code = query["code"]?.first?.value, !code.isEmpty, code.utf8.count <= 2048 {
            received = true
            respond(to: id, status: "200 OK", body: "已收到授权回调。请返回 BOOM! 完成连接。") { [weak self] in
                self?.stream.yield(.code(code))
                self?.finish()
            }
        } else { respond(to: id, status: "400 Bad Request", body: "Invalid authorization callback") }
    }

    private func respond(to id: UUID, status: String, body: String, completion: (() -> Void)? = nil) {
        let response = "HTTP/1.1 \(status)\r\nContent-Type: text/plain; charset=utf-8\r\n"
            + "Content-Length: \(body.utf8.count)\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\n\r\n" + body
        clients[id]?.send(content: Data(response.utf8), completion: .contentProcessed { [weak self] _ in
            self?.close(id)
            completion?()
        })
    }
}
