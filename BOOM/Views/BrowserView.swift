import SwiftUI

enum BrowserAnchor: Hashable {
    case top, activity
}

struct BrowserView: View {
    @Environment(Library.self) private var store
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("sort") private var sort = "最近添加"
    @AppStorage("list") private var list = false
    @FocusState private var focused: Bool

    private func books(for tab: SectionTab, query: BookSearch) -> [Book] {
        let filtered = store.shelf.books.filter { book in
            guard !book.volumes.isEmpty else { return false }
            if tab == .search { return book.matches(query) }
            return store.group.map { book.groups.contains($0) } ?? true
        }
        return filtered.sorted { a, b in
            switch sort {
            case "书名": return a.info.title.localizedStandardCompare(b.info.title) == .orderedAscending
            case "最近阅读": return (a.last?.lastRead ?? .distantPast) > (b.last?.lastRead ?? .distantPast)
            default: return a.added > b.added
            }
        }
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
            Text(tab.rawValue).miFont(20, .semibold)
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
                Menu {
                    Button("从本机添加…") { store.choose() }
                    Button("从云添加…") { store.panel = .cloudImport(nil) }
                } label: { headerIcon("Import") }
                .frame(width: 40).help("添加漫画").accessibilityLabel("添加漫画")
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
                Menu {
                    Picker("排序", selection: $sort) {
                        ForEach(Preferences.sortOptions, id: \.self) { Text($0) }
                    }.pickerStyle(.inline)
                } label: { headerIcon("Sort") }
                    .frame(width: 40).help("排序").accessibilityLabel("排序")
                Menu {
                    Picker("显示方式", selection: $list) {
                        Text("封面网格").tag(false)
                        Text("列表").tag(true)
                    }.pickerStyle(.inline)
                    Button("管理分组") { store.panel = .groups }
                    Button("设置…") { store.panel = .settings }
                } label: { headerIcon("LibraryMenu") }
                    .frame(width: 40).help("显示选项").accessibilityLabel("显示选项")
            }
        }
        .padding(.trailing, 10).buttonStyle(.plain).menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
    }

    private func headerIcon(_ name: String) -> some View {
        headerControl {
            if let source = NSImage(named: name) {
                // Borderless menus use the image itself as their label.
                let color = NSColor(white: scheme == .dark ? 0.86 : 0.13, alpha: 1)
                let image = NSImage(size: source.size, flipped: false) { rect in
                    source.draw(in: rect)
                    color.setFill()
                    rect.fill(using: .sourceIn)
                    return true
                }
                Image(nsImage: image).renderingMode(.original).accessibilityHidden(true)
            }
        }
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
            }.padding(.trailing, 18)
            VStack(spacing: 10) {
                groupButton(nil)
                ForEach(store.shelf.groups, id: \.self) { groupButton($0) }
            }
        }.buttonStyle(.plain).padding(.bottom, 28)
    }

    private func groupButton(_ group: String?) -> some View {
        let active = store.group == group
        return Button { store.group = group } label: {
            Text(group ?? "全部").miFont(13, active ? .semibold : .regular).lineLimit(1)
                .foregroundStyle(active ? Color.white : .secondary)
                .padding(.leading, 14).frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                .background(active ? Color.boom : .clear, in: Capsule()).contentShape(Capsule())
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
