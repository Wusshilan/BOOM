import SwiftUI

struct CloudPreferences: View {
    @Environment(Library.self) private var store
    @State private var adding = false
    @State private var editing: WebDAVConnection?
    @State private var removing: WebDAVConnection?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("云盘连接").miFont(14, .semibold)
                Spacer()
                Button("添加 WebDAV…") { adding = true }
            }
            if store.cloudSettings.connections.isEmpty {
                Text("连接后可在「添加漫画」中选择「从云添加」。").foregroundStyle(.secondary)
            }
            ForEach(store.cloudSettings.connections) { connection in
                HStack {
                    Image(systemName: "externaldrive.connected.to.line.below")
                    VStack(alignment: .leading, spacing: 3) {
                        Text(connection.name).miFont(13, .semibold)
                        Text(connection.location.server.host ?? "WebDAV").miFont(11).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("更新密码…") { editing = connection }
                    Button("断开…", role: .destructive) { removing = connection }
                }.padding(10).background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
            }
            Divider()
            Picker("书库同步", selection: Binding(get: { store.cloudSettings.syncConnection }, set: { store.selectSyncConnection($0) })) {
                Text("不同步").tag(nil as UUID?)
                ForEach(store.cloudSettings.connections) { Text($0.name).tag(Optional($0.id)) }
            }
            Text("选择同步位置后，可在书籍菜单中选择要同步的漫画。")
                .miFont(11).foregroundStyle(.secondary)
            HStack {
                if store.syncing { ProgressView().controlSize(.small) }
                if let status = store.cloudStatus { Text(status).foregroundStyle(.secondary).textSelection(.enabled) }
                Spacer()
                if store.cloudSettings.syncConnection != nil {
                    Button("立即同步") { store.requestSync() }.disabled(store.syncing)
                }
            }
        }
        .sheet(isPresented: $adding) { CloudConnectionForm() }
        .sheet(item: $editing) { connection in CloudConnectionForm(connection: connection) }
        .confirmationDialog("断开云盘连接？", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("断开", role: .destructive) {
                if let removing {
                    do { try store.disconnectCloud(removing.id) }
                    catch { store.message = error.localizedDescription }
                }
                removing = nil
            }
        } message: {
            Text("重新连接后可以继续下载这个云盘里的漫画。")
        }
    }
}

private struct CloudConnectionForm: View {
    @Environment(Library.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var address: String
    @State private var username: String
    @State private var password = ""
    @State private var problem: String?
    @State private var connectionTask: Task<Void, Never>?
    let connection: WebDAVConnection?

    init(connection: WebDAVConnection? = nil) {
        self.connection = connection
        _name = State(initialValue: connection?.name ?? "")
        _address = State(initialValue: connection?.location.server.absoluteString ?? "")
        _username = State(initialValue: connection?.location.username ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(LocalizedStringKey(connection == nil ? "连接 WebDAV" : "更新应用密码")).miFont(19, .semibold)
            if connection == nil {
                Button("使用 123 云盘地址") {
                    if name.isEmpty { name = "123 云盘" }
                    address = "https://webdav.123pan.cn/webdav"
                }
                TextField("名称", text: $name, prompt: Text("例如，家里的 NAS"))
                TextField("服务器地址", text: $address, prompt: Text("https://"))
                TextField("账号", text: $username)
            }
            SecureField("应用密码", text: $password)
            if let problem { Text(problem).foregroundStyle(.red).textSelection(.enabled) }
            HStack {
                if connectionTask != nil { ProgressView().controlSize(.small) }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(connection == nil ? "连接" : "保存") { connect() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(connectionTask != nil || address.isEmpty || username.isEmpty || password.isEmpty)
            }
        }.padding(24).frame(width: 420)
            .onDisappear { connectionTask?.cancel() }
    }

    private func connect() {
        problem = nil
        connectionTask = Task {
            defer { connectionTask = nil }
            do {
                try await store.connectCloud(name: name, address: address, username: username, password: password)
                password = ""
                dismiss()
            } catch {
                if !Task.isCancelled { problem = error.localizedDescription }
            }
        }
    }
}

struct CloudBrowser: View {
    @Environment(Library.self) private var store
    let destination: UUID?
    @State private var sourceID: UUID?
    @State private var path = [String]()
    @State private var entries = [WebDAVEntry]()
    @State private var selected = [[String]: WebDAVEntry]()
    @State private var loading = false
    @State private var problem: String?
    @State private var reload = 0
    @State private var adding = false

    private var connection: WebDAVConnection? { store.cloudSettings.connections.first { $0.id == sourceID } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PanelTitle("从云添加")
            if store.cloudSettings.connections.isEmpty {
                ContentUnavailableView {
                    Label("尚未连接云盘", systemImage: "cloud")
                } actions: {
                    Button("连接 WebDAV…") { adding = true }.buttonStyle(.glassCapsuleProminent)
                }.frame(maxHeight: .infinity)
            } else {
                HStack {
                    Picker("云盘", selection: $sourceID) {
                        ForEach(store.cloudSettings.connections) { Text($0.name).tag(Optional($0.id)) }
                    }.fixedSize()
                    Spacer()
                    Button { reload += 1 } label: { Image(systemName: "arrow.clockwise") }
                        .accessibilityLabel("刷新目录").disabled(loading)
                }
                HStack {
                    Button { path.removeLast() } label: { Image(systemName: "chevron.up") }
                        .accessibilityLabel("上一级").disabled(path.isEmpty)
                    Text(path.isEmpty ? AppText.string("根目录") : path.joined(separator: " / "))
                        .lineLimit(1).truncationMode(.head)
                }
                if loading {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let problem {
                    ContentUnavailableView("无法读取目录", systemImage: "cloud.slash", description: Text(problem))
                } else if entries.isEmpty {
                    ContentUnavailableView("没有可添加的漫画", systemImage: "folder")
                } else {
                    List(entries) { entry in
                        if entry.directory {
                            Button { path = entry.path } label: {
                                HStack {
                                    Label(entry.name, systemImage: "folder")
                                    Spacer()
                                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        } else {
                            Toggle(isOn: Binding(get: { selected[entry.path] != nil }, set: {
                                selected[entry.path] = $0 ? entry : nil
                            })) { Label(entry.name, systemImage: "book.closed") }
                            .toggleStyle(.checkbox)
                        }
                    }.listStyle(.plain).scrollContentBackground(.hidden)
                }
                HStack {
                    if !selected.isEmpty { Button("清除选择") { selected.removeAll() } }
                    Spacer()
                    Button("继续（\(selected.count)）") {
                        guard let connection else { return }
                        let files = selected.values.sorted {
                            $0.path.joined(separator: "/").localizedStandardCompare($1.path.joined(separator: "/")) == .orderedAscending
                        }
                        store.importCloud(files, from: connection, addingTo: destination)
                    }.buttonStyle(.glassCapsuleProminent).keyboardShortcut(.defaultAction)
                        .disabled(selected.isEmpty)
                }
            }
        }
        .onChange(of: store.cloudSettings.connections, initial: true) { _, current in
            if !current.contains(where: { $0.id == sourceID }) { sourceID = current.first?.id }
        }
        .onChange(of: sourceID) { _, _ in path.removeAll(); selected.removeAll() }
        .task(id: Query(source: sourceID, path: path, reload: reload)) { await load() }
        .sheet(isPresented: $adding) { CloudConnectionForm() }
    }

    private struct Query: Equatable {
        let source: UUID?
        let path: [String]
        let reload: Int
    }

    private func load() async {
        guard let connection else { return }
        loading = true
        entries = []
        problem = nil
        defer { if !Task.isCancelled { loading = false } }
        do {
            let result = try await store.webDAV(connection).list(path)
            guard !Task.isCancelled else { return }
            entries = result.filter { entry in
                if entry.directory { return true }
                let ext = (entry.name as NSString).pathExtension.lowercased()
                return ComicSource.formats.contains(ext) || ComicSource.isImage(entry.name)
            }
        } catch {
            if !Task.isCancelled { problem = error.localizedDescription }
        }
    }
}
