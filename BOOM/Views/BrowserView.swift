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
        let destination = sourceIndex < targetIndex ? targetIndex - 1 : targetIndex
        guard destination != sourceIndex else { return }
        _ = withAnimation(reduceMotion ? nil : .spring(duration: 0.32, bounce: 0.14)) {
            store.save { shelf in
                let moved = shelf.books.remove(at: sourceIndex)
                shelf.books.insert(moved, at: destination)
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
              let targetIndex = store.shelf.groups.firstIndex(of: target) else { return }
        let destination = sourceIndex < targetIndex ? targetIndex - 1 : targetIndex
        guard destination != sourceIndex else { return }
        _ = withAnimation(reduceMotion ? nil : .spring(duration: 0.32, bounce: 0.14)) {
            store.save { shelf in
                let moved = shelf.groups.remove(at: sourceIndex)
                shelf.groups.insert(moved, at: destination)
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

    private var pageBackground: Color {
        scheme == .dark ? Color(white: 0.09) : Color(white: store.tab == .home ? 1 : 249 / 255)
    }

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
                .browserEdgeFade(over: pageBackground)
                .contentShape(Rectangle())
            }
        }
        .padding(.leading, 16).padding(.trailing, 42)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(pageBackground)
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
                            .boomGlassEffect(in: RoundedRectangle(cornerRadius: 18))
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
        let contentSize = CGSize(width: size.width,
                                 height: max(0, size.height - BrowserScrollEdge.top - BrowserScrollEdge.bottom))
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header(for: tab).frame(minHeight: 40).browserEdgeBlur()
                    page(tab, size: contentSize, proxy: proxy)
                }
                .frame(maxWidth: .infinity, minHeight: contentSize.height, alignment: .topLeading)
                .id(BrowserAnchor.top)
            }
            .browserScrollViewport()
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
        let contentHeight = max(0, size.height - 54)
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
                    Group {
                        if store.metadataProgress != nil {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise").font(.system(size: 16, weight: .medium))
                        }
                    }.shelfHeaderControl()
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
        Glyph(name)
            .foregroundStyle(Color(white: scheme == .dark ? 0.86 : 0.13))
            .shelfHeaderControl()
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
        case .display: 3
        }
        return VStack(spacing: 2) {
            switch menu {
            case .add:
                menuRow("从本机添加", index: 0) { store.choose() }
                menuRow("从云添加", index: 1) { store.panel = .cloudImport(nil) }
                menuRow("局域网传书", index: 2) { store.panel = .localTransfer }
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
                menuRow("管理分组", index: 0) { store.panel = .groups }
                menuRow("设置", index: 1) { store.panel = .settings }
                Divider().padding(.vertical, 3)
                menuRow("隐私书库", index: 2) { store.showPrivateShelf() }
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

    private var groups: some View {
        VStack(spacing: 8) {
            HStack(spacing: 0) {
                Text("分组").miFont(13, .semibold).browserEdgeBlur().padding(.leading, 12)
                Spacer()
                Button { store.panel = .groups } label: { Glyph("AddGroup").frame(width: 26, height: 25) }
                    .browserEdgeBlur()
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
            Text(group ?? AppText.string("全部")).miFont(13, active ? .semibold : .regular)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(active ? Color.white : .secondary)
                .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 4)
                .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                .background(active ? Color.boom : .clear, in: Capsule()).contentShape(Capsule())
                .browserEdgeBlur()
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
                    Glyph("Query").browserEdgeBlur()
                    TextField("搜索书库，支持拼音与首字母", text: $store.query)
                        .textFieldStyle(.plain).miFont(13).focused($focused)
                        .onSubmit { store.recordSearch() }
                    if !store.query.isEmpty {
                        Button { store.query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .foregroundStyle(.secondary).accessibilityLabel("清除搜索词")
                            .browserEdgeBlur()
                    }
                }
                .padding(.horizontal, 16).frame(minHeight: 34)
                .background { Capsule().fill(Color.card).browserEdgeBlur() }
                .padding(.bottom, 27)
                HStack {
                    Text("近期搜索记录").miFont(14, .medium)
                    Spacer()
                    Button("清除") { store.save { $0.searches.removeAll() } }
                        .disabled(store.shelf.searches.isEmpty).foregroundStyle(.secondary)
                }.padding(.horizontal, 6).frame(minHeight: 26).browserEdgeBlur()
                Image("Divider").resizable().frame(height: 1)
                    .foregroundStyle(Color.secondary.opacity(0.15)).browserEdgeBlur()
                VStack(spacing: 0) {
                    ForEach(store.shelf.searches, id: \.self) { term in
                        Button {
                            store.query = term
                            store.recordSearch()
                        } label: {
                            HStack(spacing: 4) {
                                Glyph("History").foregroundStyle(.secondary)
                                Text(term).fixedSize(horizontal: false, vertical: true)
                                Spacer()
                            }.padding(.leading, 16).frame(minHeight: 32).contentShape(Rectangle())
                                .browserEdgeBlur()
                        }
                    }
                }.padding(.top, 6)
            }.miFont(13).frame(width: min(363, width * 0.405)).buttonStyle(.plain)
            if query.text.isEmpty {
                Text("输入搜索词以搜索").foregroundStyle(.secondary).miFont(13, .medium)
                    .browserEdgeBlur()
                    .frame(maxWidth: .infinity, minHeight: min(363, height))
            } else {
                VStack(alignment: .leading, spacing: 13) {
                    Text("以下是 “\(query.text)” 的搜索结果").miFont(13)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 8).frame(minHeight: 34)
                        .browserEdgeBlur()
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
                        Label("导入漫画", systemImage: "plus")
                            .miFont(13, .medium)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 15)
                            .frame(minHeight: 32)
                            .background(Color.boom, in: Capsule())
                            .contentShape(Capsule())
                    }.buttonStyle(ReaderPressStyle())
                    Button("从云添加") { store.panel = .cloudImport(nil) }
                    Button("局域网传书") { store.panel = .localTransfer }
                    Text("或将文件、文件夹拖到这里").foregroundStyle(.secondary)
                }
            }.browserEdgeBlur().frame(maxWidth: .infinity, minHeight: max(0, minHeight))
        } else {
            ShelfBookGrid(list: list) {
                ForEach(results) { book in
                    Button {
                        if isSearch { store.recordSearch() }
                        store.panel = .book(book.id)
                    } label: {
                        BookCell(book: book, list: list, query: query).browserEdgeBlur()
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
                        Button("从本机追加卷册") { store.choose(addingTo: book.id) }
                        Button("从云追加卷册") { store.panel = .cloudImport(book.id) }
                        Button("编辑与匹配书籍信息") { store.panel = .edit(book.id) }
                        if store.canQueueForSync(book) {
                            Button("加入云同步") { store.syncBook(book) }
                        }
                        if book.current.cloud == nil {
                            Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([book.current.url]) }
                        }
                    }
                }
            }
        }
    }
}

private struct BrowserScrollEdge: ViewModifier {
    static let top: CGFloat = 38
    static let bottom: CGFloat = 40
    static let viewport = "browserViewport"
    static let margins = EdgeInsets(top: top, leading: 0, bottom: bottom, trailing: 0)

    let margins: EdgeInsets
    @Environment(\.pixelLength) private var pixelLength

    static func fade(_ edge: VerticalEdge, over background: Color) -> some View {
        LinearGradient(stops: [
            .init(color: background, location: 0),
            .init(color: background.opacity(0.85), location: 0.18),
            .init(color: background.opacity(0.42), location: 0.46),
            .init(color: background.opacity(0.08), location: 0.76),
            .init(color: background.opacity(0), location: 1),
        ], startPoint: edge == .top ? .top : .bottom, endPoint: edge == .top ? .bottom : .top)
    }

    func body(content: Content) -> some View {
        let top = margins.top
        let bottom = margins.bottom
        let coordinateSpace = Self.viewport
        let sampleStep = pixelLength
        return content.visualEffect { effect, geometry in
            // The scroll view's named frame includes the content margins and matches the fade overlay.
            let viewport = geometry.bounds(of: .named(coordinateSpace)) ?? .zero
            let height = geometry.size.height
            let touchesTop = viewport.minY < height && viewport.minY + top > 0
            let touchesBottom = viewport.maxY > 0 && viewport.maxY - bottom < height
            let enabled = viewport.height > 0 && (touchesTop || touchesBottom)
            let bounds = Shader.Argument.float2(viewport.minY, viewport.maxY)
            let insets = Shader.Argument.float2(top, bottom)
            return effect
                .layerEffect(ShaderLibrary.browserEdgeGaussian(bounds, insets, .float(sampleStep), .float2(1, 0)),
                             maxSampleOffset: CGSize(width: 12, height: 0), isEnabled: enabled)
                .layerEffect(ShaderLibrary.browserEdgeGaussian(bounds, insets, .float(sampleStep), .float2(0, 1)),
                             maxSampleOffset: CGSize(width: 0, height: 12), isEnabled: enabled)
        }
    }
}

extension View {
    func browserEdgeBlur(margins: EdgeInsets = BrowserScrollEdge.margins) -> some View {
        modifier(BrowserScrollEdge(margins: margins))
    }

    func browserScrollViewport(margins: EdgeInsets = BrowserScrollEdge.margins) -> some View {
        contentMargins(.top, margins.top, for: .scrollContent)
            .contentMargins(.bottom, margins.bottom, for: .scrollContent)
            .coordinateSpace(name: BrowserScrollEdge.viewport)
    }

    func browserEdgeFade(over background: Color, margins: EdgeInsets = BrowserScrollEdge.margins) -> some View {
        overlay {
            VStack(spacing: 0) {
                BrowserScrollEdge.fade(.top, over: background).frame(height: margins.top)
                Spacer(minLength: 0)
                BrowserScrollEdge.fade(.bottom, over: background).frame(height: margins.bottom)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    func shelfHeaderControl() -> some View {
        frame(width: 40, height: 40).contentShape(Rectangle())
    }
}

struct ShelfBookGrid<Content: View>: View {
    let list: Bool
    @ViewBuilder var content: () -> Content

    var body: some View {
        LazyVGrid(columns: list ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: 96, maximum: 120), spacing: 24)],
                  alignment: .leading, spacing: list ? 12 : 8, content: content)
    }
}

struct BookCell: View {
    let book: Book
    let list: Bool
    var query = BookSearch("")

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
