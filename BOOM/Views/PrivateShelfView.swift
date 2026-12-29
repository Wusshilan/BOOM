import SwiftUI
import UniformTypeIdentifiers

struct PrivateShelfView: View {
    @Environment(Library.self) private var store

    var body: some View {
        Group {
            if let library = store.privateLibrary {
                PrivateBooks(library: library)
            } else {
                PrivateGate()
                    .id(store.privateLockRevision)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.background)
            }
        }
    }
}

private struct PrivateGate: View {
    @Environment(Library.self) private var store
    @State private var existing: Int?
    @State private var ready = false
    @State private var pin = ""
    @State private var proposedPIN: String?
    @State private var error: String?
    @State private var resetting = false
    @FocusState private var focused: Bool

    private var creating: Bool { existing == nil }
    private var valid: Bool {
        guard ready else { return false }
        if let count = existing ?? proposedPIN?.utf8.count { return pin.utf8.count == count }
        return PrivateVault.valid(pin)
    }
    private var inputLabel: LocalizedStringKey {
        if proposedPIN != nil { return "再次输入密码" }
        return creating ? "输入 4 或 6 位数字" : "输入数字密码"
    }
    private var actionTitle: LocalizedStringKey {
        if creating { return proposedPIN == nil ? "继续" : "设置密码" }
        return "解锁"
    }
    private var backTitle: LocalizedStringKey {
        if proposedPIN != nil { return "上一步" }
        return "返回普通书库"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(creating && ready ? "设置隐私书库密码" : "隐私书库")
                .miFont(20, .semibold)
            if store.privateWorking {
                ProgressView("正在处理漫画…")
                Button(backTitle, action: goBack).keyboardShortcut(.cancelAction)
            } else {
                if ready {
                    pinField(inputLabel, text: $pin, length: existing ?? proposedPIN?.utf8.count ?? 6)
                        .focused($focused)
                    if let error { Text(error).font(.callout).foregroundStyle(.secondary) }
                    HStack {
                        Button(actionTitle, action: submit)
                            .buttonStyle(.glassCapsuleProminent).keyboardShortcut(.defaultAction).disabled(!valid)
                        Button(backTitle, action: goBack).buttonStyle(.glassCapsule).keyboardShortcut(.cancelAction)
                    }
                    if creating {
                        Text("忘记密码后，只能清空书库重设。")
                            .font(.callout).foregroundStyle(.secondary)
                    } else {
                        Button("忘记密码？") { resetting = true }.buttonStyle(.link)
                    }
                } else {
                    if let error { Text(error).font(.callout).foregroundStyle(.secondary) }
                    Button(backTitle, action: goBack).keyboardShortcut(.cancelAction)
                }
            }
        }
        .frame(width: 260, alignment: .leading)
        .padding(24)
        .onAppear(perform: refresh)
        .confirmationDialog("清空隐私书库？", isPresented: $resetting) {
            Button("清空隐私书库", role: .destructive, action: reset)
        } message: {
            Text("隐私书库内的书籍、书签、笔记和阅读进度将永久删除。普通书库不受影响。")
        }
    }

    private func refresh() {
        do {
            existing = try store.vault.pinLength()
            if existing == nil, FileManager.default.fileExists(atPath: store.vault.root.path) { existing = 6 }
            ready = true
            focused = true
        } catch { self.error = error.localizedDescription }
    }

    private func goBack() {
        if proposedPIN != nil {
            proposedPIN = nil
            pin = ""
            error = nil
            focused = true
        } else {
            store.leavePrivateShelf()
        }
    }

    private func submit() {
        guard valid, !store.privateWorking else { return }
        let input = pin
        pin = ""
        error = nil
        if creating {
            guard let proposedPIN else {
                self.proposedPIN = input
                focused = true
                return
            }
            guard input == proposedPIN else {
                error = "两次密码不一致，请再次输入。"
                focused = true
                return
            }
        }
        do {
            try store.openPrivateShelf(pin: input, create: creating)
            proposedPIN = nil
        } catch {
            self.error = error.localizedDescription
            focused = true
        }
    }

    private func reset() {
        do {
            try store.vault.reset()
            pin = ""
            proposedPIN = nil
            error = nil
            refresh()
        } catch { self.error = error.localizedDescription }
    }
}

struct PrivateBookSelection: View {
    @Environment(Library.self) private var store
    @State private var selected = Set<UUID>()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PanelTitle("移入隐私书库", showsCloseButton: !store.privateWorking)
            if store.shelf.books.isEmpty {
                ContentUnavailableView("书库是空的", systemImage: "books.vertical")
            } else {
                List(store.shelf.books) { book in
                    let restriction = store.privateMoveRestriction(book)
                    VStack(alignment: .leading, spacing: 3) {
                        Toggle(isOn: Binding(get: { selected.contains(book.id) }, set: { checked in
                            if checked { selected.insert(book.id) }
                            else { selected.remove(book.id) }
                        })) {
                            Text(book.info.title)
                        }.toggleStyle(.checkbox).disabled(restriction != nil)
                        if let restriction {
                            Text(LocalizedStringKey(restriction)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .listStyle(.inset)
                .disabled(store.privateWorking)
            }
            HStack {
                if store.privateWorking {
                    ProgressView().controlSize(.small)
                } else if !store.shelf.books.isEmpty {
                    Text("移入后，访达中的外部原文件仍保留。")
                        .miFont(12).foregroundStyle(.secondary)
                }
                Spacer()
                Button("取消") { store.panel = nil }.disabled(store.privateWorking)
                Button("移入", action: moveSelection)
                    .buttonStyle(.glassCapsuleProminent)
                    .disabled(selected.isEmpty || store.privateWorking)
            }
        }
    }

    private func moveSelection() {
        guard let library = store.privateLibrary else { return }
        let selection = selected
        BookAIPreload.shared.stop(for: selection)
        Task {
            do {
                try await store.moveToPrivateShelf(selection)
                if store.privateLibrary === library, case .privateSelection = store.panel { store.panel = nil }
            } catch {
                if store.privateLibrary === library { store.message = error.localizedDescription }
            }
        }
    }
}

private struct PrivateBooks: View {
    @Environment(Library.self) private var store
    @Environment(\.colorScheme) private var scheme
    let library: Library
    @State private var list = UserDefaults.standard.bool(forKey: "list")
    @State private var selecting = false
    @State private var selected = Set<UUID>()
    @State private var openedBook: UUID?
    @State private var changing = false
    @State private var restoring = false

    private let scrollMargins = EdgeInsets(top: 18, leading: 0, bottom: 20, trailing: 0)
    private var books: [Book] { library.shelf.books.filter { !$0.volumes.isEmpty } }
    private var pageBackground: Color { scheme == .dark ? Color(white: 0.09) : Color(white: 249 / 255) }

    var body: some View {
        HStack(alignment: .top, spacing: 32) {
            Button { store.leavePrivateShelf() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 48, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("返回普通书库")
            .accessibilityLabel("返回普通书库")
            VStack(alignment: .leading, spacing: 0) {
                header.frame(minHeight: 40)
                if books.isEmpty {
                    Text("隐私书库暂无漫画")
                        .miFont(13).foregroundStyle(.secondary)
                        .padding(.top, 12)
                } else {
                    ScrollView {
                        ShelfBookGrid(list: list) {
                            ForEach(books) { book in bookTile(book) }
                        }
                    }
                    .browserScrollViewport(margins: scrollMargins)
                    .browserEdgeFade(over: pageBackground, margins: scrollMargins)
                    .disabled(store.privateWorking)
                    .environment(library)
                }
            }
        }
        .padding(.leading, 16).padding(.trailing, 42)
        .padding(.top, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(pageBackground)
        .onExitCommand {
            if selecting { finishSelection() }
            else { store.leavePrivateShelf() }
        }
        .confirmationDialog("移回普通书库？", isPresented: $restoring) {
            Button("移回普通书库") {
                Task {
                    do { try await store.moveFromPrivateShelf(selected); finishSelection() }
                    catch { if store.privateLibrary === library { store.message = error.localizedDescription } }
                }
            }
        } message: { Text("所选漫画将重新出现在普通书库、搜索和最近阅读中。") }
    }

    private var header: some View {
        HStack(spacing: 0) {
            Text("隐私书库").miFont(20, .semibold)
            Spacer()
            if store.privateWorking {
                ProgressView().controlSize(.small).padding(.trailing, 12)
            }
            if selecting {
                Text("已选 \(selected.count) 项").miFont(12).foregroundStyle(.secondary).padding(.trailing, 12)
                Button("移回普通书库") { restoring = true }
                    .buttonStyle(.glassCapsuleProminent).disabled(selected.isEmpty || store.privateWorking)
                Button("完成", action: finishSelection)
                    .buttonStyle(.glassCapsule).padding(.leading, 8).disabled(store.privateWorking)
            } else {
                Button(action: chooseFiles) { toolbarIcon("Import").shelfHeaderControl() }
                    .buttonStyle(.plain).accessibilityLabel("导入漫画").help("导入漫画")
                    .disabled(store.privateWorking)
                Menu {
                    Picker("显示方式", selection: $list) {
                        Text("封面网格").tag(false)
                        Text("列表").tag(true)
                    }
                    .pickerStyle(.inline)
                } label: { toolbarIcon("Sort") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .shelfHeaderControl()
                    .accessibilityLabel("显示方式").help("显示方式")
                Menu {
                    Button("移入隐私书库…") { store.showPrivateSelection() }
                    Button("选择漫画") { selecting = true }.disabled(books.isEmpty)
                    Button("更改密码") { changing = true }
                } label: { toolbarIcon("LibraryMenu") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .shelfHeaderControl()
                    .accessibilityLabel("隐私书库菜单").help("菜单")
                    .disabled(store.privateWorking)
                    .popover(isPresented: $changing, arrowEdge: .top) { ChangePrivatePIN() }
            }
        }
        .padding(.trailing, 10)
    }

    private func toolbarIcon(_ name: String) -> some View {
        Glyph(name)
            .foregroundStyle(Color(white: scheme == .dark ? 0.86 : 0.13))
            .scaleEffect(0.9)
    }

    private func bookTile(_ book: Book) -> some View {
        let marked = selected.contains(book.id)
        let showingActions = Binding(get: { openedBook == book.id }, set: { showing in
            if !showing, openedBook == book.id { openedBook = nil }
        })
        return Button {
            if selecting {
                if marked { selected.remove(book.id) }
                else { selected.insert(book.id) }
            } else { openedBook = book.id }
        } label: {
            BookCell(book: book, list: list)
                .overlay(alignment: .topTrailing) {
                    if selecting {
                        Image(systemName: marked ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(marked ? Color.boom : .primary)
                            .padding(4)
                            .background(.regularMaterial, in: Circle())
                            .padding(5)
                            .accessibilityHidden(true)
                    }
                }
                .browserEdgeBlur(margins: scrollMargins)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(marked ? .isSelected : [])
        .popover(isPresented: showingActions, arrowEdge: .top) { bookActions(book) }
        .contextMenu {
            if !selecting {
                Button("继续阅读") { library.open(book.current) }
                Button("选择漫画") { selecting = true; selected.insert(book.id) }
            }
        }
    }

    private func bookActions(_ book: Book) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            BookTitle(info: book.info, size: 16, maxLogoWidth: 74, weight: .semibold)
            Button("继续阅读") { read(book.current) }.buttonStyle(.glassCapsuleProminent)
            if book.volumes.count > 1 {
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(book.volumes) { volume in
                            Button { read(volume) } label: {
                                Text(volume.name).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                            }.buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: 220)
            }
        }
        .frame(width: 220, alignment: .leading)
        .padding(16)
    }

    private func read(_ volume: Volume) {
        openedBook = nil
        library.open(volume)
    }

    private func finishSelection() {
        selecting = false
        selected.removeAll()
    }

    private func chooseFiles() {
        guard let window = NSApp.mainWindow else { return }
        let picker = NSOpenPanel()
        picker.prompt = AppText.string("导入")
        picker.message = AppText.string("漫画会加密导入隐私书库，原始文件仍保留在原位置。")
        picker.canChooseDirectories = true
        picker.allowsMultipleSelection = true
        picker.allowedContentTypes = [.folder, .image] + ComicSource.formats.compactMap { UTType(filenameExtension: $0) }
        picker.beginSheetModal(for: window) { response in
            guard response == .OK, store.privateLibrary === library else { return }
            Task {
                do { try await store.importPrivately(picker.urls) }
                catch { if store.privateLibrary === library { store.message = error.localizedDescription } }
            }
        }
    }
}

private struct ChangePrivatePIN: View {
    @Environment(Library.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var current = ""
    @State private var next = ""
    @State private var confirmation = ""
    @State private var length = 6
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("更改密码").font(.headline)
            pinField("当前密码", text: $current, length: 6)
            Picker("新密码位数", selection: $length) {
                Text("4 位").tag(4)
                Text("6 位").tag(6)
            }.pickerStyle(.segmented)
            pinField("新密码", text: $next, length: length)
            pinField("再次输入新密码", text: $confirmation, length: length)
            if let error { Text(error).foregroundStyle(.secondary) }
            Button("保存密码") {
                do { try store.vault.change(current, to: next); dismiss() }
                catch { self.error = error.localizedDescription; current = "" }
            }.buttonStyle(.borderedProminent).disabled(!PrivateVault.valid(current) || next.utf8.count != length || next != confirmation)
        }.padding(18).frame(width: 260)
            .onChange(of: length) { next = ""; confirmation = "" }
    }
}

private func pinField(_ label: LocalizedStringKey, text: Binding<String>, length: Int) -> some View {
    SecureField(label, text: text)
        .textFieldStyle(.roundedBorder)
        .frame(width: 220)
        .onChange(of: text.wrappedValue) { _, value in
            text.wrappedValue = String(value.filter { $0.isASCII && $0.isNumber }.prefix(length))
        }
}
