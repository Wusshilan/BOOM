import SwiftUI

private struct MatchCover {
    let url: URL
    let data: Data
    let image: NSImage
}

private struct MatchSkeleton: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var coverOnly = false
    var titleWidth: CGFloat = 144

    var body: some View {
        let shapes = HStack(alignment: .top, spacing: 8) {
            RoundedRectangle(cornerRadius: 4).frame(width: 52, height: 76)
            if !coverOnly {
                VStack(alignment: .leading, spacing: 8) {
                    Capsule().frame(width: titleWidth, height: 13)
                    Capsule().frame(width: 110, height: 9).opacity(0.7)
                    Capsule().frame(width: 182, height: 9).opacity(0.7)
                    HStack(spacing: 8) {
                        Capsule().frame(width: 88, height: 19)
                        Capsule().frame(width: 48, height: 9).opacity(0.7)
                    }
                }
                .padding(.top, 1)
            }
        }
        .foregroundStyle(.primary)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        if reduceMotion {
            shapes.opacity(0.13)
        } else {
            shapes.phaseAnimator([false, true]) { content, dim in
                content.opacity(dim ? 0.08 : 0.15)
            } animation: { _ in .easeInOut(duration: 0.9) }
        }
    }
}

struct BookEditor: View {
    @Environment(Library.self) private var store
    @State var book: Book
    @State private var query = ""
    @State private var results: [BookMatch] = []
    @State private var error = ""
    @State private var loading = false
    @State private var covers: [URL: MatchCover] = [:]
    @State private var failedCovers = Set<URL>()
    @State private var useCover: MatchCover?
    @State private var useLocal = false
    @State private var request: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 14) {
            PanelTitle("编辑与匹配书籍信息")
            HStack(alignment: .top, spacing: 22) {
                VStack(alignment: .leading, spacing: 10) {
                    TextField("书名", text: $book.info.title)
                    TextField("原名或别名", text: $book.info.original)
                    TextField("作者", text: $book.info.author)
                    TextField("首发刊物／平台", text: Binding(
                        get: { book.info.firstPublication ?? "" },
                        set: { book.info.firstPublication = $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
                    ))
                    TextField("简介", text: $book.info.summary, axis: .vertical).lineLimit(2...4)
                    HStack {
                        Text("目录单位")
                        ReaderSegments(label: "目录单位", selection: $book.unit, options: [("卷", "卷"), ("话", "话")])
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Toggle("使用本地封面", isOn: $useLocal)
                }.textFieldStyle(.roundedBorder)
                VStack(alignment: .leading) {
                    HStack {
                        TextField("搜索书名或原名", text: $query)
                            .textFieldStyle(.roundedBorder).onSubmit(search)
                            .onChange(of: query) { resetSearch() }
                        if loading {
                            Button("停止", action: stopSearch)
                                .accessibilityLabel("停止匹配")
                        } else {
                            Button("匹配", action: search).disabled(keyword.isEmpty)
                        }
                    }
                    Text(BookMatch.catalogNames.joined(separator: " · ")).miFont(11).foregroundStyle(.secondary)
                    if !error.isEmpty { Text(error).foregroundStyle(.secondary).miFont(12) }
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 14) {
                            ForEach(results) { result in
                                matchRow(result)
                            }
                            if loading {
                                MatchSkeleton()
                                if results.isEmpty {
                                    MatchSkeleton(titleWidth: 116)
                                    MatchSkeleton(titleWidth: 164)
                                }
                            }
                        }
                    }
                }.frame(width: 285)
            }
            Spacer(minLength: 0)
            HStack {
                if useCover != nil && !useLocal { Text("已选择在线封面").foregroundStyle(.secondary) }
                Spacer()
                Button("取消") { store.panel = .book(book.id) }
                Button("保存", action: submit).buttonStyle(.glassCapsuleProminent).disabled(book.info.title.isEmpty)
            }
        }.onAppear {
            query = BookMatch.suggestedTitle(for: book)
            useLocal = book.info.coverURL == nil
        }.onDisappear { stopSearch() }
    }

    private func matchRow(_ match: BookMatch) -> some View {
        let info = match.info
        let cover = info.coverURL.flatMap { covers[$0] }
        return HStack(alignment: .top, spacing: 8) {
            Group {
                if let cover {
                    Image(nsImage: cover.image).resizable().scaledToFit()
                } else if let url = info.coverURL, !failedCovers.contains(url) {
                    MatchSkeleton(coverOnly: true)
                } else {
                    Image(systemName: "book.closed").foregroundStyle(.secondary)
                }
            }
            .frame(width: 52, height: 76)
            .task(id: info.coverURL) {
                guard let url = info.coverURL, covers[url] == nil, !failedCovers.contains(url) else { return }
                let data = try? await BookMatch.fetch(url)
                guard !Task.isCancelled else { return }
                guard let data, let image = NSImage(data: data), image.size.width > 5 else {
                    failedCovers.insert(url)
                    return
                }
                covers[url] = MatchCover(url: url, data: data, image: image)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(info.title).lineLimit(2).miFont(13, .medium)
                if !info.original.isEmpty, info.original != info.title {
                    Text(info.original).lineLimit(1).miFont(11)
                }
                Text([info.author, info.publicationDisplayName ?? "", info.year]
                    .filter { !$0.isEmpty }.joined(separator: " · "))
                    .miFont(11).foregroundStyle(.secondary).lineLimit(2)
                HStack {
                    Menu("应用字段") {
                        Button("补全空白字段") { match.apply(to: &book.info, overwrite: false) }
                        Button("替换全部可用字段") {
                            match.apply(to: &book.info, overwrite: true)
                            if let cover { useCover = cover; useLocal = false }
                        }
                        Button("仅书名") { book.info.title = info.title }
                        if !info.original.isEmpty { Button("仅原名") { book.info.original = info.original } }
                        if !info.author.isEmpty { Button("仅作者") { book.info.author = info.author } }
                        if let publication = info.publicationDisplayName {
                            Button("仅首发刊物／平台") { book.info.firstPublication = publication }
                        }
                        if let publisher = info.originalPublisher, let brand = ComicBrand.findPublisher(publisher) {
                            Button("仅品牌（\(brand.name)）") { book.info.originalPublisher = publisher }
                        }
                        if let cover { Button("仅封面") { useCover = cover; useLocal = false } }
                    }.fixedSize()
                    if let url = match.catalogURL {
                        Link(match.source, destination: url).miFont(10)
                    } else {
                        Text(match.source).miFont(10).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var keyword: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func stopSearch() {
        request?.cancel()
        request = nil
        loading = false
    }

    private func resetSearch() {
        stopSearch()
        error = ""
        results = []
        covers = [:]
        failedCovers = []
    }

    private func search() {
        let term = keyword
        guard !term.isEmpty else { return }
        resetSearch()
        let local = BookMatch.local(book, query: term)
        results = local
        loading = true
        request = Task {
            defer { if !Task.isCancelled { loading = false } }
            do {
                try await BookMatch.search(term) { matches in
                    results = local + matches
                }
                if results.isEmpty { error = "没有匹配结果，试试原名或英文名。" }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }

    private func submit() {
        stopSearch()
        if useLocal { book.info.coverURL = nil }
        else if let cover = useCover {
            do {
                try cover.data.write(to: store.cover(book.id), options: .atomic)
                book.info.coverURL = cover.url
            } catch { self.error = "封面保存失败，请选择本地封面后重试。"; return }
        }
        store.edit(book)
        store.panel = .book(book.id)
    }
}
