import SwiftUI

extension Panel {
    var minimumLayoutSize: CGSize {
        if isOnboarding { return CGSize(width: 820, height: 520) }
        if case .settings = self { return CGSize(width: 710, height: 455) }
        return CGSize(width: 690, height: 500)
    }
}

struct PanelBody: View {
    @Environment(Library.self) private var store
    let panel: Panel

    var body: some View {
        if panel.isOnboarding {
            content
        } else {
            GeometryReader { geo in
                let isBook = if case .book = panel { true } else { false }
                let settings = if case .settings = panel { true } else { false }
                content
                    .padding([.top, .horizontal], settings ? 0 : 24)
                    .padding(.bottom, settings ? 0 : isBook ? 16 : 24)
                    .frame(width: min(geo.size.width - 30, settings ? 714 : isBook ? 820 : 660),
                           height: min(geo.size.height - 38, settings ? 514 : isBook ? 650 : 550))
                    .boomGlassEffect(in: RoundedRectangle(cornerRadius: 26))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch panel {
        case .onboarding: OnboardingView()
        case .cloudImport(let destination): CloudBrowser(destination: destination)
        case .localTransfer: LocalTransferView()
        case .privateSelection: PrivateBookSelection()
        case .settings: PreferencesView().clipShape(RoundedRectangle(cornerRadius: 26))
        case .groups: GroupsView()
        case .history(let key): HistoryView(key: key)
        case .book(let id):
            if let book = store.shelf.books.first(where: { $0.id == id }) { BookDetails(book: book) }
        case .edit(let id):
            if let book = store.shelf.books.first(where: { $0.id == id }) { BookEditor(book: book) }
        case .importing(let batch): ImportView(batch: batch)
        }
    }
}

struct PanelTitle: View {
    @Environment(Library.self) private var store
    let title: String
    var bookInfo: BookInfo?
    var showsCloseButton: Bool

    init(_ title: String, bookInfo: BookInfo? = nil, showsCloseButton: Bool = true) {
        self.title = title
        self.bookInfo = bookInfo
        self.showsCloseButton = showsCloseButton
    }

    var body: some View {
        HStack {
            if let bookInfo {
                BookTitle(info: bookInfo, size: 19, maxLogoWidth: 90, weight: .semibold)
            } else {
                Text(LocalizedStringKey(title)).miFont(19, .semibold).lineLimit(1)
            }
            Spacer()
            if showsCloseButton {
                Button { store.panel = nil } label: { Image(systemName: "xmark").font(.system(size: 13, weight: .medium)).frame(width: 22, height: 22) }
                    .buttonStyle(.glass).buttonBorderShape(.circle).accessibilityLabel("关闭")
            }
        }
    }
}

struct ImportView: View {
    @Environment(Library.self) private var store
    @State var batch: ImportBatch
    @State private var plan: Library.Plan = .individual
    @State private var title = ""
    @State private var destination: UUID?

    private var selectedCount: Int { batch.items.filter(\.selected).count }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PanelTitle("导入漫画")
            if !batch.items.isEmpty {
                ReaderSegments(label: "导入方式", selection: $plan, options: Library.Plan.allCases
                    .filter { $0 != .append || !store.shelf.books.isEmpty }.map { ($0, $0.rawValue) })
                    .fixedSize(horizontal: false, vertical: true)
                if plan == .combined { TextField("作品名称", text: $title).textFieldStyle(.roundedBorder) }
                if plan == .append {
                    Picker("追加到", selection: $destination) {
                        ForEach(store.shelf.books) { Text($0.info.title).tag(Optional($0.id)) }
                    }
                }
                List {
                    ForEach($batch.items) { $item in
                        HStack(spacing: 10) {
                            Toggle("", isOn: $item.selected).labelsHidden().accessibilityLabel(item.title)
                            if let cover = NSImage(data: item.cover) {
                                Image(nsImage: cover).resizable().scaledToFit().frame(width: 34, height: 48)
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                if plan == .individual { TextField("书名", text: $item.title) }
                                else if plan == .folders { TextField("所属作品", text: $item.group) }
                                Text(item.volume.url.lastPathComponent).lineLimit(1).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("\(item.volume.count) 页").foregroundStyle(.secondary)
                            Image(systemName: "line.3.horizontal").foregroundStyle(.secondary)
                        }.frame(minHeight: 52)
                    }.onMove { batch.items.move(fromOffsets: $0, toOffset: $1) }
                }.listStyle(.plain).scrollContentBackground(.hidden)
            }
            if !batch.warnings.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(batch.warnings.indices, id: \.self) { Text(batch.warnings[$0]).textSelection(.enabled) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxHeight: batch.items.isEmpty ? .infinity : 70)
            }
            HStack {
                if !batch.failed.isEmpty {
                    Button("重新扫描") {
                        store.scan(batch.items.map(\.volume.url) + batch.failed, addingTo: batch.appendTo)
                    }
                }
                Spacer()
                Button("取消") { store.panel = nil }.keyboardShortcut(.cancelAction)
                Button("导入 \(selectedCount) 项") {
                    store.commit(batch, plan: plan, title: title, destination: destination)
                }.buttonStyle(.glassCapsuleProminent).keyboardShortcut(.defaultAction)
                    .disabled(selectedCount == 0 || (plan == .append && destination == nil))
            }
        }.onDisappear { store.discardCloudImport(batch) }
        .onAppear {
            title = batch.rootName
            destination = batch.appendTo ?? store.shelf.books.first?.id
            if batch.appendTo != nil { plan = .append }
            else if Set(batch.items.map(\.group)).count > 1 { plan = .folders }
            else if batch.items.count > 1 { plan = .combined }
        }
    }
}

struct GroupsView: View {
    @Environment(Library.self) private var store
    @State private var name = ""
    var body: some View {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        VStack {
            PanelTitle("管理分组")
            HStack {
                TextField("分组名称", text: $name).textFieldStyle(.roundedBorder)
                Button("新建分组") {
                    store.save { $0.groups.append(clean) }
                    name = ""
                }.buttonStyle(.glassCapsuleProminent).keyboardShortcut(.defaultAction)
                    .disabled(clean.isEmpty || clean == "全部" || store.shelf.groups.contains(clean))
            }
            List {
                ForEach(store.shelf.groups, id: \.self) { group in
                    HStack {
                        Text(group)
                        Spacer()
                        Button("删除分组", role: .destructive) {
                            if store.group == group { store.group = nil }
                            store.save { shelf in
                                shelf.groups.removeAll { $0 == group }
                                for index in shelf.books.indices { shelf.books[index].groups.remove(group) }
                            }
                        }
                    }
                }.onMove { source, target in store.save { $0.groups.move(fromOffsets: source, toOffset: target) } }
            }.scrollContentBackground(.hidden)
        }
    }
}

struct HistoryView: View {
    @Environment(Library.self) private var store
    @State private var key: String?
    @State private var year: Int

    init(key: String?) {
        _key = State(initialValue: key)
        _year = State(initialValue: Int(key?.prefix(4) ?? "") ?? Calendar.current.component(.year, from: .now))
    }

    var body: some View {
        let analytics = ReadingAnalytics(shelf: store.shelf)
        let prefix = key ?? String(year)
        let days = analytics.dailySeconds.filter { $0.key.hasPrefix(prefix) }
        let total = days.values.reduce(0, +)
        VStack(alignment: .leading, spacing: 12) {
            PanelTitle("阅读历史")
            HStack {
                Stepper(String(year) + " 年", value: $year, in: 1900...Calendar.current.component(.year, from: .now))
                    .onChange(of: year) { key = nil }
                Spacer()
                if let key { Button(key + " ×") { self.key = nil } }
            }
            ScrollView(.horizontal) {
                Heatmap(totals: analytics.dailySeconds, weeks: 54, year: year, selected: key) { key = $0 }
                    .padding(2)
            }
            Text(Reading.duration(total)).miFont(16, .semibold)
            ScrollView {
                LazyVStack {
                    ForEach(days.keys.sorted(by: >), id: \.self) { day in
                        ForEach(analytics.records(on: day)) { entry in
                            HStack {
                                Text(day).monospacedDigit().foregroundStyle(.secondary)
                                ReadingRow(reading: entry)
                            }
                        }
                    }
                }
            }
        }
    }
}
