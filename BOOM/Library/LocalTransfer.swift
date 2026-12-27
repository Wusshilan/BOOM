import Foundation
import Network

final class LocalTransfer {
    enum Event {
        case ready([URL])
        case received(URL)
        case failed(String)
    }

    private let queue = DispatchQueue(label: "BOOM.LocalTransfer")
    private let listener: NWListener
    private let root: URL
    private let addresses: [LocalAddress]
    private let path = "/" + UUID().uuidString.lowercased() + "/"
    private let notify: (Event) -> Void
    private var clients = [UUID: Client]()
    private var files = [URL]()
    private var bytes = 0
    private var stopped = false
    private static let fileLimit = 4 * 1024 * 1024 * 1024
    private static let sessionLimit = 20 * 1024 * 1024 * 1024
    private static let headerLimit = 16 * 1024
    private static let separator = Data([13, 10, 13, 10])

    init(root: URL, notify: @escaping (Event) -> Void) throws {
        addresses = Self.localAddresses()
        guard !addresses.isEmpty else { throw ReadingIssue("没有可用的局域网 IPv4 地址，请连接 Wi-Fi 或以太网。") }
        self.root = root
        self.notify = notify
        listener = try NWListener(using: .tcp)
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { connection.cancel(); return }
            accept(connection)
        }
        listener.stateUpdateHandler = { [weak self] state in
            guard let self, !stopped else { return }
            switch state {
            case .ready:
                guard let port = listener.port else { return }
                let links = addresses.compactMap { URL(string: "http://\($0.host):\(port.rawValue)\(self.path)") }
                notify(.ready(links))
            case let .failed(error), let .waiting(error):
                notify(.failed("无法开启局域网传书。\(error.localizedDescription)"))
            default: break
            }
        }
        listener.start(queue: queue)
    }

    func stop(keeping kept: Set<URL> = []) {
        queue.async { [self] in
            guard !stopped else { return }
            stopped = true
            listener.cancel()
            for client in Array(clients.values) { close(client) }
            for file in files where !kept.contains(file) { Self.remove(file) }
            files.removeAll()
        }
    }

    private func accept(_ connection: NWConnection) {
        guard !stopped, clients.count < 8, case let .hostPort(host, _) = connection.endpoint,
              let peer = Self.ipv4(host), addresses.contains(where: { $0.contains(peer) }) else {
            connection.cancel()
            return
        }
        let client = Client(connection, timer: DispatchSource.makeTimerSource(queue: queue))
        clients[client.id] = client
        client.timer.setEventHandler { [weak self, weak client] in
            if let client { self?.close(client) }
        }
        client.timer.schedule(deadline: .now() + 30)
        client.timer.activate()
        connection.start(queue: queue)
        receive(client)
    }

    private func receive(_ client: Client) {
        client.connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self, weak client] data, _, ended, error in
            guard let self, let client, clients[client.id] != nil else { return }
            guard error == nil else { close(client); return }
            client.timer.schedule(deadline: .now() + 30)
            if let data, !data.isEmpty {
                if client.output != nil { write(data, to: client) }
                else { readHeader(data, from: client) }
            }
            guard clients[client.id] != nil, !client.responding else { return }
            if ended { close(client) }
            else { receive(client) }
        }
    }

    private func readHeader(_ data: Data, from client: Client) {
        client.header.append(data)
        guard let end = client.header.range(of: Self.separator) else {
            if client.header.count > Self.headerLimit { respond("431 Request Header Fields Too Large", to: client) }
            return
        }
        guard end.lowerBound <= Self.headerLimit,
              let header = String(data: client.header[..<end.lowerBound], encoding: .utf8) else {
            respond("400 Bad Request", to: client); return
        }
        let lines = header.components(separatedBy: "\r\n")
        let request = lines[0].split(separator: " ")
        guard request.count == 3, request[2] == "HTTP/1.1" || request[2] == "HTTP/1.0" else {
            respond("400 Bad Request", to: client); return
        }
        if request[0] == "GET", request[1] == path {
            respond("200 OK", body: Self.page, type: "text/html; charset=utf-8", to: client)
            return
        }
        guard request[0] == "POST", request[1] == path + "upload" else {
            respond("404 Not Found", to: client); return
        }
        var headers = [String: String]()
        for line in lines.dropFirst() {
            let pair = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard pair.count == 2, headers.updateValue(pair[1].trimmingCharacters(in: .whitespaces),
                                                      forKey: pair[0].lowercased()) == nil else {
                respond("400 Bad Request", to: client); return
            }
        }
        guard headers["transfer-encoding"] == nil, let value = headers["content-length"],
              value.utf8.allSatisfy({ (48...57).contains($0) }), let length = Int(value), length > 0,
              let name = headers["x-boom-filename"]?.removingPercentEncoding, Self.supports(name) else {
            respond("400 Bad Request", body: "请选择支持的漫画文件。", to: client); return
        }
        let active = clients.values.filter { $0.file != nil }
        let reserved = active.reduce(0) { $0 + $1.length }
        guard length <= Self.fileLimit, bytes + reserved + length <= Self.sessionLimit, files.count + active.count < 100 else {
            respond("413 Content Too Large", body: "已达到单文件 4 GB 或本次传输上限。", to: client); return
        }
        let folder = root.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let file = folder.appending(component: name, directoryHint: .notDirectory)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            guard FileManager.default.createFile(atPath: file.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
            client.output = try FileHandle(forWritingTo: file)
            client.file = file
            client.length = length
            client.remaining = length
            let body = Data(client.header[end.upperBound...])
            client.header.removeAll()
            write(body, to: client)
        } catch {
            Self.remove(file)
            respond("507 Insufficient Storage", body: "Mac 无法保存文件。", to: client)
        }
    }

    private func write(_ data: Data, to client: Client) {
        guard let output = client.output, let file = client.file, data.count <= client.remaining else {
            respond("400 Bad Request", to: client); return
        }
        do {
            try output.write(contentsOf: data)
            client.remaining -= data.count
            guard client.remaining == 0 else { return }
            try output.close()
            client.output = nil
            client.file = nil
            files.append(file)
            bytes += client.length
            notify(.received(file))
            respond("201 Created", to: client)
        } catch {
            respond("507 Insufficient Storage", body: "Mac 无法写入完整文件。", to: client)
        }
    }

    private func respond(_ status: String, body: String = "", type: String = "text/plain; charset=utf-8", to client: Client) {
        client.responding = true
        let head = ["HTTP/1.1 \(status)", "Content-Type: \(type)", "Content-Length: \(body.utf8.count)",
                    "Connection: close", "Cache-Control: no-store", "Referrer-Policy: no-referrer",
                    "X-Content-Type-Options: nosniff",
                    "Content-Security-Policy: default-src 'none'; img-src data:; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src 'self'; form-action 'none'; frame-ancestors 'none'; base-uri 'none'"].joined(separator: "\r\n")
        client.connection.send(content: Data((head + "\r\n\r\n" + body).utf8), completion: .contentProcessed { [weak self, weak client] _ in
            if let client { self?.close(client) }
        })
    }

    private func close(_ client: Client) {
        guard clients.removeValue(forKey: client.id) != nil else { return }
        client.timer.cancel()
        client.connection.cancel()
        try? client.output?.close()
        if let file = client.file { Self.remove(file) }
    }

    private static func remove(_ file: URL) {
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
    }

    private static func supports(_ name: String) -> Bool {
        guard !name.isEmpty, name.utf8.count <= 255, !name.hasPrefix("."),
              !name.contains("/"), !name.contains("\\"), !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        else { return false }
        return ComicSource.formats.contains((name as NSString).pathExtension.lowercased()) || ComicSource.isImage(name)
    }

    private struct LocalAddress {
        let host: String
        let address: UInt32
        let mask: UInt32

        func contains(_ peer: UInt32) -> Bool { peer & mask == address & mask }
    }

    private static func ipv4(_ host: NWEndpoint.Host) -> UInt32? {
        let address: IPv4Address
        switch host {
        case let .ipv4(value): address = value
        case let .ipv6(value):
            guard let mapped = value.asIPv4 else { return nil }
            address = mapped
        default: return nil
        }
        return address.rawValue.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
    }

    private static func localAddresses() -> [LocalAddress] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let list else { return [] }
        defer { freeifaddrs(list) }
        var addresses = [LocalAddress]()
        for item in sequence(first: list, next: { $0.pointee.ifa_next }) {
            let interface = item.pointee
            let name = String(cString: interface.ifa_name)
            guard name.hasPrefix("en") || name.hasPrefix("bridge"), interface.ifa_flags & UInt32(IFF_UP | IFF_RUNNING) == UInt32(IFF_UP | IFF_RUNNING),
                  let ip = interface.ifa_addr, let mask = interface.ifa_netmask, ip.pointee.sa_family == AF_INET else { continue }
            var raw = ip.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
            let subnet = mask.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
            let host = withUnsafeBytes(of: &raw) { $0.map(String.init).joined(separator: ".") }
            guard raw.s_addr != 0, subnet != 0, !addresses.contains(where: { $0.host == host }) else { continue }
            addresses.append(LocalAddress(host: host, address: raw.s_addr, mask: subnet))
        }
        return addresses
    }

    private final class Client {
        let id = UUID()
        let connection: NWConnection
        let timer: DispatchSourceTimer
        var header = Data()
        var output: FileHandle?
        var file: URL?
        var length = 0
        var remaining = 0
        var responding = false

        init(_ connection: NWConnection, timer: DispatchSourceTimer) {
            self.connection = connection
            self.timer = timer
        }
    }

    private static let logo = Bundle.main.url(forResource: "TransferLogo", withExtension: "png")
        .flatMap { try? Data(contentsOf: $0) }
        .map { "<img src=\"data:image/png;base64,\($0.base64EncodedString())\" alt=\"BOOM!\" width=\"72\" height=\"72\">" }
        ?? "<span class=\"brand\">BOOM!</span>"

    private static let page = #"""
    <!doctype html>
    <html lang="zh-Hans">
    <head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <meta name="color-scheme" content="light dark">
    <title>局域网传书 - BOOM!</title>
    <style>
    :root {
        color-scheme: light dark;
        --page: #f5f5f7;
        --text: #1d1d1f;
        --muted: #59595f;
        --error: #b32029;
        font: 16px/1.5 -apple-system, BlinkMacSystemFont, 'PingFang SC', system-ui, sans-serif;
    }
    @media (prefers-color-scheme: dark) {
        :root { --page: #161617; --text: #f5f5f7; --muted: #b0b0b6; --error: #ff9da2; }
    }
    *, *::before, *::after { box-sizing: border-box; }
    [hidden] { display: none !important; }
    body {
        min-height: 100vh; min-height: 100svh; margin: 0;
        display: grid; grid-template-rows: auto 1fr auto;
        color: var(--text); background: var(--page); text-align: center;
    }
    header { padding: clamp(36px, 8vh, 84px) 16px 0; }
    header img { display: block; margin: 0 auto; object-fit: contain; }
    .brand { font-weight: 800; font-size: 26px; }
    main { width: min(100%, 460px); margin: auto; padding: 44px 24px; }
    button { font: inherit; cursor: pointer; }
    button:focus-visible { outline: 3px solid #459fff; outline-offset: 4px; }
    button:disabled { cursor: default; opacity: .55; }
    .picker {
        width: 100%; min-height: 112px; padding: 20px; border-radius: 16px;
        border: 1px solid #ffffff32; background: #222221; color: #fff8eb;
        display: flex; align-items: center; justify-content: space-between; gap: 16px; text-align: start;
    }
    .picker:hover:enabled, .picker[data-dragging] { background: #3a3936; }
    .picker strong { display: block; font-size: 20px; }
    .picker small { color: #dedad0; font-size: 13px; }
    .picker-icon {
        flex: none; width: 42px; height: 42px; border-radius: 50%; border: 1px solid #ffffff50;
        display: grid; place-items: center; font-size: 24px; line-height: 1;
    }
    .queue { margin: 8px 0 0; padding: 0; list-style: none; text-align: start; }
    .queue li {
        display: grid; grid-template-columns: minmax(0, 1fr) auto; gap: 3px 12px;
        padding: 8px 4px; font-size: 13px;
    }
    .file-name, .file-error { overflow-wrap: anywhere; }
    .file-state { color: var(--muted); }
    .file-error { grid-column: 1 / -1; color: var(--error); }
    progress { display: block; width: 100%; height: 8px; margin-top: 12px; accent-color: #0071e3; }
    .send {
        min-height: 44px; margin-top: 22px; padding: 8px 24px; border-radius: 999px;
        border: 0; background: #0068d1; color: white; font-weight: 600;
    }
    .send:hover:enabled { background: #005bb9; }
    #status, footer { color: var(--muted); font-size: 13px; }
    #status { margin: 14px 0 0; }
    footer { padding: 0 16px 24px; }
    </style>
    </head>
    <body>
    <header>\#(logo)</header>
    <main aria-label="局域网传书">
        <div aria-label="上传漫画文件">
            <input id="files" type="file" multiple hidden>
            <button class="picker" id="picker" type="button">
                <span><strong>上传漫画文件</strong><small>可多选 · 单个文件最大 4 GB</small></span>
                <span class="picker-icon" aria-hidden="true">↑</span>
            </button>
            <ul class="queue" id="queue" aria-label="传输文件" hidden></ul>
            <progress id="progress" value="0" max="1" aria-label="当前文件传输进度" hidden></progress>
        </div>
        <button class="send" id="send" type="button" disabled>发送到 Mac</button>
        <p id="status" role="status">发送时请保持 Mac 上的传书窗口打开，传完后在 BOOM! 里确认导入。</p>
    </main>
    <footer><small>Copyright © 2026 Ryan Gee. All rights reserved.</small></footer>
    <script>
    const files = document.querySelector('#files');
    const picker = document.querySelector('#picker');
    const queue = document.querySelector('#queue');
    const send = document.querySelector('#send');
    const progress = document.querySelector('#progress');
    const status = document.querySelector('#status');
    let items = [];
    let sending = false;
    let dragDepth = 0;

    function select(selection) {
        if (sending || !selection.length) return;
        items = Array.from(selection, file => {
            const row = document.createElement('li');
            const name = document.createElement('span');
            name.className = 'file-name';
            name.textContent = file.name;
            const state = document.createElement('span');
            state.className = 'file-state';
            state.textContent = '待发送';
            const error = document.createElement('span');
            error.className = 'file-error';
            error.hidden = true;
            row.append(name, state, error);
            return {file, row, state, error, sent: false};
        });
        queue.replaceChildren(...items.map(item => item.row));
        queue.hidden = false;
        status.textContent = '已选择 ' + items.length + ' 个文件';
        send.textContent = '发送到 Mac';
        send.disabled = false;
    }

    picker.onclick = () => files.click();
    files.onchange = () => {
        select(files.files);
        files.value = '';
    };
    picker.addEventListener('dragenter', event => {
        if (!Array.from(event.dataTransfer.types).includes('Files')) return;
        event.preventDefault();
        if (!sending && ++dragDepth === 1) picker.setAttribute('data-dragging', '');
    });
    picker.addEventListener('dragover', event => {
        if (!Array.from(event.dataTransfer.types).includes('Files')) return;
        event.preventDefault();
        event.dataTransfer.dropEffect = sending ? 'none' : 'copy';
    });
    picker.addEventListener('dragleave', () => {
        dragDepth = Math.max(0, dragDepth - 1);
        if (!dragDepth) picker.removeAttribute('data-dragging');
    });
    picker.addEventListener('drop', event => {
        event.preventDefault();
        dragDepth = 0;
        picker.removeAttribute('data-dragging');
        select(event.dataTransfer.files);
    });

    function upload(file) {
        return new Promise((resolve, reject) => {
            const request = new XMLHttpRequest();
            request.open('POST', 'upload');
            request.setRequestHeader('X-BOOM-Filename', encodeURIComponent(file.name));
            request.upload.onprogress = event => {
                if (event.lengthComputable) progress.value = event.loaded / event.total;
            };
            request.onload = () => request.status === 201 ? resolve() : reject(request.responseText || 'Mac 拒绝了此文件。');
            request.onerror = () => reject('连接中断。请确认 Mac 上的传书窗口仍打开。');
            request.send(file);
        });
    }

    send.onclick = async () => {
        const pending = items.filter(item => !item.sent);
        if (sending || !pending.length) return;
        sending = picker.disabled = send.disabled = true;
        send.textContent = '发送中…';
        progress.hidden = false;
        try {
            for (const [index, item] of pending.entries()) {
                status.textContent = '正在发送 ' + (index + 1) + ' / ' + pending.length;
                item.error.hidden = true;
                item.state.textContent = '发送中';
                progress.value = 0;
                try {
                    await upload(item.file);
                    item.sent = true;
                    item.state.textContent = '已发送';
                } catch (error) {
                    item.state.textContent = '发送失败';
                    item.error.textContent = error;
                    item.error.hidden = false;
                }
            }
        } finally {
            const sentCount = items.filter(item => item.sent).length;
            const failedCount = items.length - sentCount;
            progress.hidden = true;
            sending = picker.disabled = false;
            send.disabled = failedCount === 0;
            send.textContent = failedCount ? '重试失败文件' : '发送完成';
            status.textContent = failedCount
                ? '已发送 ' + sentCount + ' 个，失败 ' + failedCount + ' 个'
                : '已发送 ' + sentCount + ' 个文件，请在 Mac 上确认导入。';
        }
    };
    </script>
    </body>
    </html>
    """#
}
