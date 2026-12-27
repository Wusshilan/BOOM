import SwiftUI

enum BrowserAnchor: Hashable {
    case top, activity
}

private enum LibraryMenu: Hashable {
    case add, sort, display
}

private struct LibraryMenuAnchors: PreferenceKey {
    static let defaultValue: [LibraryMenu: Anchor<CGRect>] = [:]

    static func reduce(value: inout [LibraryMenu: Anchor<CGRect>], nextValue: () -> [LibraryMenu: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { _, newest in newest })
    }
}

private struct BookReorderDelegate: DropDelegate {
    let book: Book
    let store: Library
    @Binding var draggingBook: UUID?
    let reduceMotion: Bool

    func dropEntered(info: DropInfo) {
        guard let source = draggingBook, source != book.id,
              let sourceIndex = store.shelf.books.firstIndex(where: { $0.id == source }),
              let targetIndex = store.shelf.books.firstIndex(where: { $0.id == book.id }) else { return }
        _ = withAnimation(reduceMotion ? nil : .spring(duration: 0.32, bounce: 0.14)) {
            store.save { shelf in
                let moved = shelf.books.remove(at: sourceIndex)
                let destination = sourceIndex < targetIndex ? targetIndex - 1 : targetIndex
                shelf.books.insert(moved, at: min(destination, shelf.books.count))
            }
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        draggingBook = nil
        return true
    }
}

private struct GroupReorderDelegate: DropDelegate {
    let group: String?
    let store: Library
    @Binding var draggingGroup: String?
    let reduceMotion: Bool

    func dropEntered(info: DropInfo) {
        guard let source = draggingGroup, let target = group, source != target,
              let sourceIndex = store.shelf.groups.firstIndex(of: source),
              store.shelf.groups.contains(target) else { return }
        _ = withAnimation(reduceMotion ? nil : .spring(duration: 0.32, bounce: 0.14)) {
            store.save { shelf in
                let moved = shelf.groups.remove(at: sourceIndex)
                let targetIndex = shelf.groups.firstIndex(of: target) ?? shelf.groups.count
                let destination = sourceIndex < targetIndex ? targetIndex - 1 : targetIndex
                shelf.groups.insert(moved, at: min(destination, shelf.groups.count))
            }
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        draggingGroup = nil
        return true
    }
}

struct BrowserView: View {
    @Environment(Library.self) private var store
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("sort") private var sort = "最近添加"
    @AppStorage("list") private var list = false
    @AppStorage("descending") private var descending = true
    @FocusState private var focused: Bool
    @State private var openMenu: LibraryMenu?
    @State private var draggingBook: UUID?
    @State private var draggingGroup: String?
    @FocusState private var focusedMenuButton: LibraryMenu?
    @FocusState private var focusedMenuRow: Int?

    private func books(for tab: SectionTab, query: BookSearch) -> [Book] {
        let filtered = store.shelf.books.filter { book in
            guard !book.volumes.isEmpty else { return false }
            if tab == .search { return book.matches(query) }
            return store.group.map { book.groups.contains($0) } ?? true
        }
        let sorted = filtered.sorted { a, b in
            let comparison: ComparisonResult
            switch sort {
            case "书名": comparison = a.info.title.localizedStandardCompare(b.info.title)
            case "最近阅读": comparison = (a.last?.lastRead ?? .distantPast).compare(b.last?.lastRead ?? .distantPast)
            default: comparison = a.added.compare(b.added)
            }
            return descending ? comparison == .orderedDescending : comparison == .orderedAscending
        }
        return sort == "手动" && tab == .books ? store.shelf.books.filter(filtered.contains) : sorted
    }

    var body: some View {
        let tabs = SectionTab.allCases
        let selected = tabs.firstIndex(of: store.tab) ?? 0
        HStack(alignment: .top, spacing: 32) {
            TabRail().padding(.top, 76)
            GeometryReader { viewport in
                VStack(spacing: 0) {
                    ForEach(tabs, id: \.self) { tab in
                        tabPage(tab, size: viewport.size)
                            .frame(width: viewport.size.width, height: viewport.size.height)
                            .allowsHitTesting(store.tab == tab)
                            .accessibilityHidden(store.tab != tab)
                    }
                }
                .offset(y: -CGFloat(selected) * viewport.size.height)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: store.tab)
                .frame(width: viewport.size.width, height: viewport.size.height, alignment: .top)
                .clipped()
                .contentShape(Rectangle())
            }
        }
        .padding(.leading, 16).padding(.trailing, 42)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(scheme == .dark ? Color(white: 0.09) : Color(white: store.tab == .home ? 1 : 249 / 255))
        .overlayPreferenceValue(LibraryMenuAnchors.self) { anchors in
            GeometryReader { geometry in
                ZStack(alignment: .topLeading) {
                    if openMenu != nil, store.tab == .books {
                        Color.clear.contentShape(Rectangle())
                            .onTapGesture { point in
                                let target = anchors.first { geometry[$0.value].contains(point) }?.key
                                setMenu(target == openMenu ? nil : target)
                            }
                            .accessibilityHidden(true)
                            .transition(.identity)
                    }
                    if let openMenu, let anchor = anchors[openMenu], store.tab == .books {
                        let button = geometry[anchor]
                        libraryMenu(openMenu)
                            .padding(8)
                            .frame(width: 192)
                            .glassEffect(.regular, in: .rect(cornerRadius: 18))
                            .id(openMenu)
                            .transition(GlassPresentation.transition(anchor: .topTrailing, offset: -8,
                                                                     reduceMotion: reduceMotion))
                            .padding(.leading, max(0, button.maxX - 192))
                            .padding(.top, button.maxY + 4)
                            .zIndex(1)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .animation(GlassPresentation.motion(opening: openMenu != nil, reduceMotion: reduceMotion), value: openMenu)
                .allowsHitTesting(openMenu != nil)
            }
        }
        .onChange(of: store.tab) { setMenu(nil) }
        .onChange(of: store.panel?.id) { setMenu(nil) }
        .onChange(of: store.busy) { if store.busy { setMenu(nil) } }
    }

    private func tabPage(_ tab: SectionTab, size: CGSize) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header(for: tab).frame(minHeight: 40).padding(.top, 22).id(BrowserAnchor.top)
                    page(tab, size: size, proxy: proxy)
                }
                .frame(maxWidth: .infinity, minHeight: size.height, alignment: .topLeading)
            }
            .scrollIndicators(.never)
            .defaultScrollAnchor(.top)
            .onChange(of: store.tab, initial: true) { _, active in
                if active == tab { proxy.scrollTo(BrowserAnchor.top, anchor: .top) }
                if tab == .search { focused = active == tab }
            }
            .onChange(of: store.group) {
                if tab == .books { proxy.scrollTo(BrowserAnchor.top, anchor: .top) }
            }
            .onChange(of: store.query) {
                if tab == .search { proxy.scrollTo(BrowserAnchor.top, anchor: .top) }
            }
            .onChange(of: store.focusSearch) {
                if tab == .search, store.tab == .search {
                    proxy.scrollTo(BrowserAnchor.top, anchor: .top)
                    focused = true
                }
            }
        }
    }

    @ViewBuilder private func page(_ tab: SectionTab, size: CGSize, proxy: ScrollViewProxy) -> some View {
        let contentHeight = max(0, size.height - 76)
        switch tab {
        case .home:
            Dashboard(width: max(0, size.width - 8)) {
                proxy.scrollTo(BrowserAnchor.activity, anchor: .top)
            }
        case .books:
            HStack(alignment: .top, spacing: 44) {
                groups.frame(width: 136)
                grid(for: .books, minHeight: contentHeight - 6).padding(.top, 6)
            }
        case .search:
            search(width: size.width, height: contentHeight)
        }
    }

    private func header(for tab: SectionTab) -> some View {
        HStack(spacing: 0) {
            Text(LocalizedStringKey(tab.rawValue)).miFont(20, .semibold)
            Spacer()
            if tab == .home {
                Button { store.panel = .settings } label: { headerIcon("Settings") }
                    .help("设置").accessibilityLabel("设置")
            } else if tab == .books {
                if let progress = store.metadataProgress {
                    Text("正在刮削 \(progress.finished) / \(progress.total)")
                        .miFont(11).monospacedDigit().foregroundStyle(.secondary).padding(.trailing, 6)
                } else if let status = store.metadataStatus {
                    Text(status).miFont(11).foregroundStyle(.secondary).padding(.trailing, 6)
                }
                menuButton(.add, icon: "Import", title: "添加漫画")
                Button { store.refreshBookMetadata() } label: {
                    headerControl {
                        if store.metadataProgress != nil {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise").font(.system(size: 16, weight: .medium))
                        }
                    }
                }
                .disabled(store.metadataProgress != nil || store.shelf.books.isEmpty)
                .help("刷新书库并刮削漫画资料").accessibilityLabel("刷新书库资料")
                menuButton(.sort, icon: "Sort", title: "排序")
                menuButton(.display, icon: "LibraryMenu", title: "菜单")
            }
        }
        .padding(.trailing, 10).buttonStyle(.plain)
    }

    private func headerIcon(_ name: String) -> some View {
        headerControl {
            Glyph(name).foregroundStyle(Color(white: scheme == .dark ? 0.86 : 0.13))
        }
    }

    private func menuButton(_ menu: LibraryMenu, icon: String, title: String) -> some View {
        Button { setMenu(openMenu == menu ? nil : menu) } label: { headerIcon(icon) }
            .focused($focusedMenuButton, equals: menu)
            .help(LocalizedStringKey(title)).accessibilityLabel(LocalizedStringKey(title))
            .accessibilityAddTraits(openMenu == menu ? .isSelected : [])
            .anchorPreference(key: LibraryMenuAnchors.self, value: .bounds) { [menu: $0] }
    }

    private func setMenu(_ menu: LibraryMenu?) {
        openMenu = menu
    }

    private func libraryMenu(_ menu: LibraryMenu) -> some View {
        let rowCount = switch menu {
        case .add: 3
        case .sort: Preferences.sortOptions.count + 4
        case .display: 4
        }
        return VStack(spacing: 2) {
            switch menu {
            case .add:
                menuRow("从本机添加…", index: 0) { store.choose() }
                menuRow("从云添加…", index: 1) { store.panel = .cloudImport(nil) }
                menuRow("局域网传书…", index: 2) { store.panel = .localTransfer }
            case .sort:
                menuRow("封面网格", index: 0, selected: !list) { list = false }
                menuRow("列表", index: 1, selected: list) { list = true }
                Divider().padding(.vertical, 3)
                ForEach(Array(Preferences.sortOptions.enumerated()), id: \.element) { index, option in
                    menuRow(option, index: index + 2, selected: sort == option) { sort = option }
                }
                Divider().padding(.vertical, 3)
                menuRow("正序", index: Preferences.sortOptions.count + 2, selected: !descending) { descending = false }
                menuRow("倒序", index: Preferences.sortOptions.count + 3, selected: descending) { descending = true }
            case .display:
                menuRow("封面网格", index: 0, selected: !list) { list = false }
                menuRow("列表", index: 1, selected: list) { list = true }
                Divider().padding(.vertical, 3)
                menuRow("管理分组", index: 2) { store.panel = .groups }
                menuRow("设置…", index: 3) { store.panel = .settings }
            }
        }
        .onAppear { focusedMenuRow = 0 }
        .onExitCommand {
            setMenu(nil)
            focusedMenuButton = menu
        }
        .onMoveCommand { direction in
            switch direction {
            case .up: focusedMenuRow = ((focusedMenuRow ?? 0) + rowCount - 1) % rowCount
            case .down: focusedMenuRow = ((focusedMenuRow ?? -1) + 1) % rowCount
            default: break
            }
        }
    }

    private func menuRow(_ title: String, index: Int, selected: Bool = false, action: @escaping () -> Void) -> some View {
        Button {
            setMenu(nil)
            action()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "checkmark").opacity(selected ? 1 : 0)
                    .frame(width: 14).accessibilityHidden(true)
                Text(LocalizedStringKey(title))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9).frame(minHeight: 30)
            .background(focusedMenuRow == index ? Color.primary.opacity(0.08) : .clear, in: .rect(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focused($focusedMenuRow, equals: index)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func headerControl<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content().frame(width: 40, height: 40).contentShape(Rectangle())
    }

    private var groups: some View {
        VStack(spacing: 8) {
            HStack(spacing: 0) {
                Text("分组").miFont(13, .semibold).padding(.leading, 12)
                Spacer()
                Button { store.panel = .groups } label: { Glyph("AddGroup").frame(width: 26, height: 25) }
                    .accessibilityLabel("添加分组")
                Menu {
                    Button("管理分组") { store.panel = .groups }
                    Button("按名称排列") { store.save { $0.groups.sort() } }
                } label: { Glyph("GroupsMenu").frame(width: 26, height: 25) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 26).accessibilityLabel("分组选项")
            }.padding(.trailing, 2)
            VStack(spacing: 10) {
                groupButton(nil)
                ForEach(store.shelf.groups, id: \.self) { groupButton($0) }
            }
        }.buttonStyle(.plain).padding(.bottom, 28)
    }

    private func groupButton(_ group: String?) -> some View {
        let active = store.group == group
        return Button { store.group = group } label: {
            Text(group ?? AppText.string("全部")).miFont(13, active ? .semibold : .regular).lineLimit(1)
                .foregroundStyle(active ? Color.white : .secondary)
                .padding(.leading, 14).frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                .background(active ? Color.boom : .clear, in: Capsule()).contentShape(Capsule())
            .onDrag {
                draggingGroup = group
                return NSItemProvider(object: (group ?? "") as NSString)
            }
            .onDrop(of: [.text], delegate: GroupReorderDelegate(
                group: group, store: store, draggingGroup: $draggingGroup, reduceMotion: reduceMotion
            ))
        }
    }

    private func search(width: CGFloat, height: CGFloat) -> some View {
        @Bindable var store = store
        let query = BookSearch(store.query)
        return HStack(alignment: .top, spacing: 42) {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Glyph("Query")
                    TextField("搜索书库，支持拼音与首字母", text: $store.query)
                        .textFieldStyle(.plain).miFont(13).focused($focused)
                        .onSubmit { store.recordSearch() }
                    if !store.query.isEmpty {
                        Button { store.query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .foregroundStyle(.secondary).accessibilityLabel("清除搜索词")
                    }
                }
                .padding(.horizontal, 16).frame(minHeight: 34).background(Color.card, in: Capsule())
                .padding(.bottom, 27)
                HStack {
                    Text("近期搜索记录").miFont(14, .medium)
                    Spacer()
                    Button("清除") { store.save { $0.searches.removeAll() } }
                        .disabled(store.shelf.searches.isEmpty).foregroundStyle(.secondary)
                }.padding(.horizontal, 6).frame(minHeight: 26)
                Image("Divider").resizable().frame(height: 1).foregroundStyle(Color.secondary.opacity(0.15))
                VStack(spacing: 0) {
                    ForEach(store.shelf.searches, id: \.self) { term in
                        Button {
                            store.query = term
                            store.recordSearch()
                        } label: {
                            HStack(spacing: 4) {
                                Glyph("History").foregroundStyle(.secondary)
                                Text(term).lineLimit(1)
                                Spacer()
                            }.padding(.leading, 16).frame(minHeight: 32).contentShape(Rectangle())
                        }
                    }
                }.padding(.top, 6)
            }.miFont(13).frame(width: min(363, width * 0.405)).buttonStyle(.plain).padding(.bottom, 28)
            if query.text.isEmpty {
                Text("输入搜索词以搜索").foregroundStyle(.secondary).miFont(13, .medium)
                    .frame(maxWidth: .infinity, minHeight: min(363, height))
            } else {
                VStack(alignment: .leading, spacing: 13) {
                    Text("以下是 “\(query.text)” 的搜索结果").miFont(13).lineLimit(1)
                        .padding(.leading, 8).frame(minHeight: 34)
                    grid(for: .search, minHeight: height - 47, query: query)
                }
            }
        }
    }

    @ViewBuilder private func grid(for tab: SectionTab, minHeight: CGFloat, query: BookSearch = BookSearch("")) -> some View {
        let results = books(for: tab, query: query)
        let isSearch = tab == .search
        if results.isEmpty {
            VStack(spacing: 16) {
                if isSearch {
                    Text("没有找到相关漫画").foregroundStyle(.secondary)
                } else {
                    Button { store.choose() } label: {
                        Label("导入漫画", systemImage: "plus").padding(.horizontal, 12)
                    }.buttonStyle(.glassCapsuleProminent).controlSize(.large)
                    Button("从云添加…") { store.panel = .cloudImport(nil) }
                    Button("局域网传书…") { store.panel = .localTransfer }
                    Text("或将文件、文件夹拖到这里").foregroundStyle(.secondary)
                }
            }.frame(maxWidth: .infinity, minHeight: max(0, minHeight))
        } else {
            LazyVGrid(columns: list ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: 96, maximum: 120), spacing: 24)],
                      alignment: .leading, spacing: list ? 12 : 8) {
                ForEach(results) { book in
                    Button {
                        if isSearch { store.recordSearch() }
                        store.panel = .book(book.id)
                    } label: {
                        BookCell(book: book, list: list, query: query)
                    }
                    .buttonStyle(.plain)
                    .onDrag {
                        draggingBook = book.id
                        sort = "手动"
                        return NSItemProvider(object: book.id.uuidString as NSString)
                    }
                    .onDrop(of: [.text], delegate: BookReorderDelegate(
                        book: book, store: store, draggingBook: $draggingBook, reduceMotion: reduceMotion
                    ))
                    .contextMenu {
                        Button("继续阅读") { store.open(book.current) }
                        Button("从本机追加卷册…") { store.choose(addingTo: book.id) }
                        Button("从云追加卷册…") { store.panel = .cloudImport(book.id) }
                        Button("编辑与匹配书籍信息") { store.panel = .edit(book.id) }
                        if store.canQueueForSync(book) {
                            Button("加入云同步") { store.syncBook(book) }
                        }
                        if book.current.cloud == nil {
                            Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([book.current.url]) }
                        }
                    }
                }
            }.padding(.bottom, 28)
        }
    }
}

private struct BookCell: View {
    let book: Book
    let list: Bool
    let query: BookSearch

    var body: some View {
        let info = book.info
        let source = info.publicationDisplayName ?? ""
        let subtitle = !query.text.isEmpty && query.matches(source) ? source : info.author
        let layout = list ? AnyLayout(HStackLayout(spacing: 16)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
        layout {
            Cover(volume: book.volumes[0], id: info.coverURL == nil ? nil : book.id)
                .aspectRatio(96 / 145, contentMode: .fit).frame(width: list ? 52 : nil)
            VStack(alignment: .leading, spacing: 3) {
                BookTitle(info: info, size: 13, maxLogoWidth: list ? 66 : 46)
                HStack(spacing: 2) {
                    Text(subtitle).lineLimit(1)
                        .foregroundStyle(!query.text.isEmpty && query.matches(subtitle) ? Color.boom : .secondary)
                    Spacer(minLength: 0)
                    Text("\(book.volumes.count)\(book.unit)").fixedSize().foregroundStyle(.secondary)
                }.miFont(11)
            }.padding(.horizontal, 2).padding(.bottom, 6)
        }.contentShape(Rectangle())
    }
}
