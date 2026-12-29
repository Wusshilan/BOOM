import SwiftUI

struct BookDetails: View {
    private static let catalogEdgeDepth: CGFloat = 32

    private enum Section: String, CaseIterable {
        case catalog = "目录", annotations = "书签／想法", statistics = "阅读统计"
    }

    @Environment(Library.self) private var store
    @Environment(\.typeScale) private var typeScale
    @AppStorage("volumeGrid") private var grid = true
    @AppStorage("volumeLayoutButtonStyle") private var layoutButtonStyle = VolumeLayoutButtonStyle.icon
    @AppStorage("volumeDescending") private var descending = false
    @State private var section = Section.catalog
    @State private var selecting = false
    @State private var selection = Set<UUID>()
    @State private var confirmRemove = false
    @State private var showDetails = false
    @State private var selectedReadingDay: String?
    @State private var expandedReadingDay: String?
    @State private var readingDayLimit = 7
    let book: Book

    private var entries: [VolumeEntry] {
        let all = book.volumes.enumerated().map {
            VolumeEntry(volume: $1, label: book.label($1, index: $0))
        }
        return descending ? all.reversed() : all
    }

    var body: some View {
        GeometryReader { geo in
            let compact = geo.size.height < 465 || typeScale > 1.25
            VStack(alignment: .leading, spacing: compact ? 8 : 14) {
                header(compact: compact)
                Divider()
                HStack(spacing: 12) {
                    ReaderSegments(label: "作品详情", selection: $section,
                                   options: Section.allCases.map { ($0, $0.rawValue) }).fixedSize()
                    Spacer(minLength: 0)
                    if section == .catalog { catalogTools }
                }
                switch section {
                case .catalog:
                    VStack(alignment: .leading, spacing: compact ? 2 : 4) {
                        catalog(compactGrid: geo.size.height < 510)
                            .contentMargins(.vertical, Self.catalogEdgeDepth, for: .scrollContent)
                            .frame(maxHeight: .infinity)
                            .mask { catalogFade }
                            .id(descending)
                        footer
                    }
                case .annotations:
                    annotations
                case .statistics:
                    statistics
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private var credits: String {
        let info = book.info
        let original = info.original == info.title ? "" : info.original
        return [original, info.author]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var collection: String {
        let formats = Set(book.volumes.map(\.sourceFormat)).sorted().joined(separator: " / ")
        let finished = book.volumes.filter(\.completed).count
        let pages = book.volumes.reduce(0) { $0 + $1.count }
        return "\(book.volumes.count) \(book.unit) · \(pages) 页 · 已读 \(finished) \(book.unit) · \(formats)"
    }

    private var readingActivity: ReadingAnalytics.WorkActivity {
        ReadingAnalytics.WorkActivity(book: book, readings: store.shelf.readings)
    }

    private var bookmarkCount: Int { book.volumes.reduce(0) { $0 + $1.marks.count } }

    private var activity: String {
        "累计阅读 \(Reading.duration(readingActivity.seconds)) · \(bookmarkCount) 个书签"
    }

    private var dateLabel: String {
        if let date = book.last?.lastRead {
            return "最近阅读 " + date.formatted(date: .abbreviated, time: .shortened)
        }
        return "加入书库 " + book.added.formatted(date: .abbreviated, time: .omitted)
    }

    private func header(compact: Bool) -> some View {
        let current = book.current
        let action = current.completed ? "重读" : current.lastRead == nil ? "开始" : "继续"
        let width: CGFloat = compact ? 86 : 108
        let byline = credits
        let local = collection
        return HStack(alignment: .top, spacing: 20) {
            Cover(volume: book.volumes[0], id: book.info.coverURL == nil ? nil : book.id)
                .frame(width: width, height: width * 1.5)
                .shadow(color: .black.opacity(0.12), radius: 5, y: 3)
                .accessibilityLabel("作品封面")
            VStack(alignment: .leading, spacing: compact ? 5 : 8) {
                PanelTitle(book.info.title, bookInfo: book.info)
                if !byline.isEmpty {
                    Text(byline).miFont(13, .medium).lineLimit(1).help(byline)
                }
                Text(local).miFont(12).foregroundStyle(.secondary).lineLimit(1).help(local)
                if !book.info.summary.isEmpty {
                    Text(book.info.summary).miFont(12).lineLimit(compact ? 1 : 2)
                } else if !compact {
                    Text(dateLabel).miFont(12).foregroundStyle(.secondary)
                }
                HStack(spacing: 10) {
                    Button(action + book.label(current)) {
                        store.open(current, at: current.completed ? 0 : nil)
                    }.buttonStyle(.glassCapsuleProminent).keyboardShortcut(.defaultAction)
                    Button("编辑与匹配") { store.panel = .edit(book.id) }.buttonStyle(.glassCapsule)
                    groupMenu
                    Button(book.info.summary.isEmpty ? "详细信息" : "展开简介") { showDetails = true }
                        .buttonStyle(.link)
                        .popover(isPresented: $showDetails) { fullDetails.readerTypography() }
                }.padding(.top, 3)
            }
        }
    }

    private var fullDetails: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(book.info.title).miFont(18, .semibold)
                if book.info.original != book.info.title { detail("原名", book.info.original) }
                detail("作者", book.info.author)
                detail("首发刊物／平台", book.info.publicationDisplayName ?? "")
                detail("本地收藏", collection)
                detail("阅读数据", activity)
                detail("分组", book.groups.sorted().joined(separator: "、"))
                detail("入库时间", book.added.formatted(date: .abbreviated, time: .shortened))
                if let last = book.last, let date = last.lastRead {
                    detail("最近阅读", date.formatted(date: .abbreviated, time: .shortened))
                    detail("上次读到", "\(book.label(last)) · 第 \(last.page + 1) / \(last.count) 页")
                }
                if !book.info.summary.isEmpty {
                    Divider()
                    Text("内容简介").miFont(14, .semibold)
                    Text(book.info.summary).fixedSize(horizontal: false, vertical: true).lineSpacing(4)
                }
            }
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading).padding(20)
        }
        .frame(width: 410, height: 370)
        .boomGlassEffect(in: RoundedRectangle(cornerRadius: 20))
    }

    @ViewBuilder private func detail(_ label: String, _ value: String) -> some View {
        if !value.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(LocalizedStringKey(label)).foregroundStyle(.secondary).frame(width: 82, alignment: .leading)
                Text(value).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var groupMenu: some View {
        Menu {
            ForEach(store.shelf.groups, id: \.self) { group in
                Toggle(group, isOn: Binding(get: { book.groups.contains(group) }, set: { enabled in
                    var changed = book
                    if enabled { changed.groups.insert(group) } else { changed.groups.remove(group) }
                    store.edit(changed)
                }))
            }
            Button("管理分组") { store.panel = .groups }
        } label: { Text("分组").miFont(13) }.fixedSize()
    }

    private var catalogTools: some View {
        HStack(spacing: 12) {
            Button { descending.toggle() } label: {
                Label(LocalizedStringKey(descending ? "倒序" : "正序"), systemImage: descending ? "arrow.down" : "arrow.up")
                    .miFont(12, .medium)
            }.buttonStyle(.plain).help("切换目录顺序，保留阅读顺序")
            ReaderSegments(label: "目录排列", selection: $grid, options: [(true, "网格"), (false, "列表")],
                           systemImages: layoutButtonStyle == .text ? [] : ["square.grid.2x2", "list.bullet"],
                           showsTitles: layoutButtonStyle != .icon).fixedSize()
            Button(selecting ? "完成" : "选择") {
                if selecting { endSelection() } else { selecting = true }
            }.buttonStyle(.glassCapsule)
            if !selecting {
                Menu("追加") {
                    Button("从本机添加") { store.choose(addingTo: book.id) }
                    Button("从云添加") { store.panel = .cloudImport(book.id) }
                }.menuStyle(.borderlessButton).fixedSize()
            }
        }
    }

    private var annotations: some View {
        let thoughts = store.shelf.pageThoughts ?? [:]
        let annotatedVolumes = book.volumes.compactMap { volume -> (volume: Volume, pages: [Int])? in
            let notes = thoughts[volume.id] ?? [:]
            let pages = volume.marks.union(notes.keys).filter { (0..<volume.count).contains($0) }.sorted()
            return pages.isEmpty ? nil : (volume, pages)
        }

        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                ForEach(annotatedVolumes, id: \.volume.id) { entry in
                    Text(book.label(entry.volume)).miFont(13, .semibold)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(entry.pages, id: \.self) { page in
                        Button { store.open(entry.volume, at: page) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: entry.volume.marks.contains(page) ? "bookmark.fill" : "square.and.pencil")
                                    .foregroundStyle(Color.boom)
                                    .frame(width: 18)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("第 \(page + 1) 页").miFont(13, .medium)
                                    if let note = thoughts[entry.volume.id]?[page] {
                                        Text(verbatim: note).miFont(12).foregroundStyle(.secondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.forward").foregroundStyle(.secondary)
                                    .accessibilityHidden(true)
                            }
                            .multilineTextAlignment(.leading)
                            .padding(10)
                            .background(.primary.opacity(0.05), in: .rect(cornerRadius: 10))
                            .contentShape(.rect(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .overlay {
            if annotatedVolumes.isEmpty {
                Text("这部作品还没有书签或想法").miFont(13).foregroundStyle(.secondary)
            }
        }
    }

    private var statistics: some View {
        let activity = readingActivity
        let completed = book.volumes.filter(\.completed).count
        let last = book.last
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 115 * typeScale), spacing: 12, alignment: .topLeading)],
                          alignment: .leading, spacing: 12) {
                    statistic("累计阅读", Reading.duration(activity.seconds))
                    statistic("近 30 天阅读", Reading.duration(activity.last30DaysSeconds))
                    statistic("阅读天数", "\(activity.dailySeconds.count) 天")
                    statistic("每个阅读日平均", Reading.duration(activity.averageOnReadingDays))
                    statistic("书签", "\(bookmarkCount) 个")
                }
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    ProgressView(value: Double(completed), total: Double(max(1, book.volumes.count))) {
                        Text("完读进度").miFont(13, .semibold)
                    } currentValueLabel: {
                        Text("已读完 \(completed) / \(book.volumes.count) \(book.unit)")
                            .miFont(12).foregroundStyle(.secondary)
                    }
                    .tint(.boom)
                    if let last, let date = last.lastRead {
                        detail("最近阅读", date.formatted(date: .abbreviated, time: .shortened))
                        detail("上次读到", "\(book.label(last)) · 第 \(last.page + 1) / \(last.count) 页")
                    }
                }
                Divider()
                readingCalendar(activity)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func readingCalendar(_ activity: ReadingAnalytics.WorkActivity) -> some View {
        let days = selectedReadingDay.map { [$0] } ?? Array(activity.recentDays.prefix(readingDayLimit))
        let volumes = Dictionary(book.volumes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        return VStack(alignment: .leading, spacing: 12) {
            DashboardHeading("阅读日历")
            HStack(spacing: 12) {
                Text("近 12 周").miFont(11).foregroundStyle(.secondary)
                HStack(spacing: 3) {
                    ForEach([0.0, 450, 1350, 2700], id: \.self) { seconds in
                        RoundedRectangle(cornerRadius: 2).fill(Heatmap.shade(seconds)).frame(width: 8, height: 8)
                    }
                }
                .accessibilityHidden(true)
                .help("颜色越深，阅读时长越长")
            }
            Heatmap(totals: activity.dailySeconds, weeks: 12, selected: selectedReadingDay) { day in
                selectedReadingDay = selectedReadingDay == day ? nil : day
            }
            HStack {
                DashboardHeading("阅读记录")
                Spacer()
                if selectedReadingDay != nil {
                    Button("清除筛选") { selectedReadingDay = nil }.buttonStyle(.link).miFont(11)
                }
            }
            if days.isEmpty {
                Text("这部漫画还没有阅读记录").miFont(12).foregroundStyle(.secondary)
            }
            ForEach(days, id: \.self) { day in
                if let seconds = activity.dailySeconds[day] {
                    DisclosureGroup(isExpanded: Binding(
                        get: { selectedReadingDay == day || expandedReadingDay == day },
                        set: { expanded in
                            if !expanded, selectedReadingDay == day { selectedReadingDay = nil }
                            expandedReadingDay = expanded ? day : nil
                        }
                    )) {
                        ForEach(activity.volumes(on: day)) { entry in
                            if let volume = volumes[entry.volume] {
                                HStack(alignment: .firstTextBaseline) {
                                    Text(book.label(volume)).lineLimit(2)
                                    Spacer(minLength: 8)
                                    Text(Reading.duration(entry.seconds)).monospacedDigit()
                                }
                                .miFont(12).foregroundStyle(.secondary)
                                .padding(.vertical, 2)
                            }
                        }
                    } label: {
                        HStack {
                            Text(day).miFont(12, .semibold)
                            Spacer(minLength: 8)
                            Text(Reading.duration(seconds)).miFont(12, .medium)
                        }.monospacedDigit()
                    }
                } else {
                    Text(day).miFont(12, .semibold).monospacedDigit()
                    Text("所选范围内没有阅读记录").miFont(12).foregroundStyle(.secondary)
                }
            }
            if selectedReadingDay == nil && activity.recentDays.count > readingDayLimit {
                Button("显示更多记录") { readingDayLimit += 14 }.buttonStyle(.link).miFont(11)
            }
        }
    }

    private func statistic(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(LocalizedStringKey(title)).miFont(12).foregroundStyle(.secondary)
            Text(value).miFont(19, .semibold).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func catalog(compactGrid: Bool) -> some View {
        let items = entries
        let current = book.current.id
        if grid {
            let minimum = compactGrid ? max(175, 152 * typeScale) : max(105, 85 * typeScale)
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: minimum), spacing: 16)],
                          alignment: .leading, spacing: 16) {
                    ForEach(items) { entry in
                        cell(entry, current: current, compactGrid: compactGrid)
                    }
                }.padding(.horizontal, 5).padding(.vertical, 4)
            }
        } else {
            List {
                ForEach(items) { entry in
                    cell(entry, current: current)
                }.onMove { source, destination in
                    // Reordering is a permanent edit. Display sorting alone never changes reading order.
                    var visible = items.map(\.volume)
                    visible.move(fromOffsets: source, toOffset: destination)
                    var edited = book
                    edited.volumes = descending ? visible.reversed() : visible
                    store.edit(edited)
                }
            }.listStyle(.plain).scrollContentBackground(.hidden)
        }
    }

    private var catalogFade: some View {
        GeometryReader { geometry in
            let edge = min(0.5, Self.catalogEdgeDepth / max(1, geometry.size.height))
            LinearGradient(stops: [
                .init(color: .clear, location: 0),
                .init(color: .black.opacity(0.5), location: edge / 2),
                .init(color: .black, location: edge),
                .init(color: .black, location: 1 - edge),
                .init(color: .black.opacity(0.5), location: 1 - edge / 2),
                .init(color: .clear, location: 1),
            ], startPoint: .top, endPoint: .bottom)
        }
    }

    private func cell(_ entry: VolumeEntry, current: UUID, compactGrid: Bool = false) -> some View {
        VolumeCell(entry: entry, grid: grid, compactGrid: compactGrid, current: entry.id == current, selecting: selecting,
                   selected: selection.contains(entry.id)) {
            if selection.contains(entry.id) { selection.remove(entry.id) }
            else { selection.insert(entry.id) }
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if selecting {
                Text("已选 \(selection.count) 项").miFont(12)
                Spacer()
                Group {
                    Button("标为已读") { mark(true) }
                    Button("标为未读") { mark(false) }
                    Button("拆分为新书") { split() }.disabled(selection.count == book.volumes.count)
                }.buttonStyle(.glassCapsule).disabled(selection.isEmpty)
            } else {
                Text(LocalizedStringKey(grid ? "切换到列表可拖动调整阅读顺序" : "拖动条目调整阅读顺序"))
                    .miFont(11).foregroundStyle(.secondary)
                Spacer()
                if store.canQueueForSync(book) {
                    Button("加入云同步") { store.syncBook(book) }.buttonStyle(.glassCapsule)
                }
                Button("从书库移除", role: .destructive) { confirmRemove = true }
                    .confirmationDialog("移除作品及其阅读记录？原文件会保留。", isPresented: $confirmRemove, titleVisibility: .visible) {
                        Button("移除", role: .destructive, action: removeBook)
                    }
            }
        }
    }

    private func removeBook() {
        let ids = Set(book.volumes.map(\.id))
        store.save {
            $0.books.removeAll { $0.id == book.id }
            $0.readings.removeAll { ids.contains($0.volume) }
        }
        if !store.shelf.books.contains(where: { $0.id == book.id }) {
            BookAIPreload.shared.stop(for: [book.id])
            try? FileManager.default.removeItem(at: store.aiPreloadDirectory(for: book.id))
            for volume in book.volumes where volume.cloud != nil { store.removeCloudCache(volume) }
            for id in ids.union([book.id]) { try? FileManager.default.removeItem(at: store.cover(id)) }
            store.panel = nil
        }
    }

    private func endSelection() {
        selection.removeAll()
        selecting = false
    }

    private func mark(_ value: Bool) {
        var updated = book
        for index in updated.volumes.indices where selection.contains(updated.volumes[index].id) {
            updated.volumes[index].completed = value
            if !value { updated.volumes[index].page = 0 }
        }
        store.edit(updated)
        endSelection()
    }

    private func split() {
        let moved = book.volumes.filter { selection.contains($0.id) }
        guard moved.count < book.volumes.count, let first = moved.first, let index = store.shelf.books.firstIndex(where: { $0.id == book.id }) else { return }
        var newBook = Book(info: first.info, volumes: moved, groups: book.groups, mode: book.mode,
                           rightToLeft: book.rightToLeft, pageDirection: book.pageDirection, unit: book.unit)
        if newBook.info.title.isEmpty { newBook.info.title = first.name }
        store.save {
            $0.books[index].volumes.removeAll { selection.contains($0.id) }
            $0.books.append(newBook)
        }
        endSelection()
    }
}

private extension Volume {
    var sourceFormat: String {
        if url.hasDirectoryPath { return "文件夹" }
        return url.pathExtension.isEmpty ? "图片" : url.pathExtension.uppercased()
    }

    var readingState: String {
        if completed { return "已读 · \(count) 页" }
        if lastRead == nil { return "\(count) 页" }
        return "\(page + 1) / \(count) 页"
    }
}

private struct VolumeEntry: Identifiable {
    let volume: Volume
    let label: String
    var id: UUID { volume.id }
}

private struct VolumeCell: View {
    @Environment(Library.self) private var store
    let entry: VolumeEntry
    let grid: Bool
    let compactGrid: Bool
    let current: Bool
    let selecting: Bool
    let selected: Bool
    let toggle: () -> Void

    private var volume: Volume { entry.volume }
    private var marked: Bool { current && !volume.completed && volume.lastRead != nil }

    var body: some View {
        Group {
            if grid {
                let layout = compactGrid ? AnyLayout(HStackLayout(spacing: 10)) :
                    AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                Button(action: activate) {
                    layout {
                        cover.aspectRatio(2 / 3, contentMode: .fit)
                            .frame(width: compactGrid ? 56 : nil)
                            .overlay(alignment: .topLeading) {
                                if selecting { selectionMark.padding(6) }
                            }
                        VStack(alignment: .leading, spacing: 4) {
                            title
                            Text(volume.readingState).miFont(11).lineLimit(1).minimumScaleFactor(0.85).foregroundStyle(.secondary)
                        }
                        .padding(.trailing, selecting ? 0 : 24)
                        .layoutPriority(1)
                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .overlay(alignment: compactGrid ? .trailing : .bottomTrailing) { if !selecting { menu } }
            } else {
                HStack(spacing: 10) {
                    Button(action: activate) {
                        HStack(spacing: 12) {
                            if selecting { selectionMark }
                            cover.frame(width: 40, height: 60)
                            VStack(alignment: .leading, spacing: 4) {
                                title
                                Text(volume.url.lastPathComponent).miFont(11).foregroundStyle(.secondary)
                                    .lineLimit(1).truncationMode(.middle)
                            }
                            .layoutPriority(1)
                            Spacer(minLength: 4)
                            Text(volume.readingState).miFont(12).foregroundStyle(.secondary).fixedSize()
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    if !selecting { menu }
                }.padding(.vertical, 3)
            }
        }
        .help(volume.url.lastPathComponent)
        .contextMenu { if !selecting { actions } }
    }

    private var title: some View {
        Text(entry.label).miFont(13, .medium).lineLimit(1).minimumScaleFactor(0.85)
            .foregroundStyle(marked ? Color.boom : Color.primary)
    }

    private var cover: some View {
        // Each import stores a thumbnail keyed by volume ID, independent of the book artwork.
        Cover(volume: volume)
            .accessibilityLabel(entry.label + "封面")
            .overlay {
                if selecting && selected {
                    RoundedRectangle(cornerRadius: 4).strokeBorder(Color.boom, lineWidth: 3)
                }
            }
    }

    private var selectionMark: some View {
        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
            .font(.system(size: 19, weight: .medium))
            .foregroundStyle(selected ? Color.boom : .secondary)
            .background(.white, in: Circle())
            .accessibilityLabel(selected ? "已选择" : "未选择")
    }

    private var menu: some View {
        Menu { actions } label: { Image(systemName: "ellipsis.circle") }
            .menuIndicator(.hidden).menuStyle(.borderlessButton)
            .frame(width: 24, height: 26).accessibilityLabel(entry.label + "更多操作")
    }

    @ViewBuilder private var actions: some View {
        Button("从头阅读") { store.open(volume, at: 0) }
        if volume.cloud != nil {
            Button("下载供离线阅读") { store.cacheCloudFile(volume) }
            Button("释放本机空间") { store.releaseCloudFile(volume) }
        } else {
            Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([volume.url]) }
        }
        Button("重新定位") { store.relink(volume) }
    }

    private func activate() {
        if selecting { toggle() } else { store.open(volume) }
    }
}
