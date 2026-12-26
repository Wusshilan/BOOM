import SwiftUI

struct DashboardBooks: View {
    enum Section { case continueReading, recent, suggestion }

    @Environment(Library.self) private var store
    @State private var suggestedID: UUID?
    @AppStorage("appIcon") private var icon = AppIcon.dots
    @Environment(\.typeScale) private var typeScale
    let section: Section

    var body: some View {
        let books = store.shelf.books.filter { !$0.volumes.isEmpty }
        let started = books.compactMap { book -> (book: Book, lastRead: Date)? in
            book.last?.lastRead.map { (book, $0) }
        }.sorted { $0.lastRead > $1.lastRead }.map(\.book)
        let inProgress = started.filter { !$0.current.completed }
        let unread = books.filter { book in book.volumes.allSatisfy { $0.lastRead == nil && !$0.completed } }
            .sorted { $0.added > $1.added }
        let featuredUnread = inProgress.isEmpty ? unread.first : nil
        let otherUnread = unread.dropFirst(featuredUnread == nil ? 0 : 1)
        let recentCount = min(4, otherUnread.count > 1 ? otherUnread.count - 1 : otherUnread.count)
        let recent = otherUnread.prefix(recentCount)
        switch section {
        case .continueReading:
            if books.isEmpty {
                panel("开始阅读") { importCard.dashboardSurface(Color.card.opacity(0.65)) }
            } else if let first = inProgress.first {
                panel("继续阅读") {
                    featured(first).dashboardSurface(Color.card.opacity(0.65))
                    ForEach(inProgress.dropFirst().prefix(3)) { book in
                        Divider()
                        continuation(book)
                    }
                }
            } else if let book = featuredUnread ?? started.first ?? books.first {
                panel("开始阅读") { featured(book).dashboardSurface(Color.card.opacity(0.65)) }
            }
        case .recent:
            if !recent.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        DashboardHeading("最近入库")
                        Spacer()
                        Button("查看书库") {
                            store.group = nil
                            store.tab = .books
                        }.buttonStyle(.link).miFont(11)
                    }
                    recentCovers(Array(recent))
                }
            }
        case .suggestion:
            let suggestions = suggestions(from: otherUnread.dropFirst(recent.count), basedOn: started.prefix(5))
            if !suggestions.isEmpty {
                let index = suggestions.firstIndex { $0.book.id == suggestedID } ?? 0
                panel("阅读建议") {
                    Divider()
                    suggestionCard(suggestions[index], canRotate: suggestions.count > 1) {
                        suggestedID = suggestions[(index + 1) % suggestions.count].book.id
                    }
                }
            }
        }
    }

    private func panel<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            DashboardHeading(title)
            content()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var importCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(nsImage: icon.image).resizable().frame(width: 48, height: 48).accessibilityHidden(true)
                Text("把漫画拖到这里").miFont(15, .semibold)
            }
            Button("选择文件或文件夹…") { store.choose() }.buttonStyle(.glassCapsuleProminent)
        }
    }

    private func featured(_ book: Book) -> some View {
        let volume = book.current
        let coverWidth = min(86, 96 / typeScale)
        return HStack(alignment: .center, spacing: 13) {
            detailsCover(book, volume: volume, width: coverWidth, height: 1.5 * coverWidth)
            VStack(alignment: .leading, spacing: 8) {
                Text(book.info.title).miFont(17, .semibold).lineLimit(2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(book.label(volume))
                    Text("第 \(volume.page + 1) / \(volume.count) 页").monospacedDigit()
                }.miFont(11).foregroundStyle(.secondary)
                Button { store.open(volume, at: volume.completed ? 0 : nil) } label: {
                    Text(action(for: book, volume: volume)).miFont(13, .regular)
                }.buttonStyle(.glassCapsuleProminent)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func action(for book: Book, volume: Volume) -> String {
        if volume.completed { return "重新阅读" }
        if let last = book.last, last.completed,
           let prior = book.volumes.firstIndex(where: { $0.id == last.id }),
           let next = book.volumes.firstIndex(where: { $0.id == volume.id }), next > prior {
            return "阅读下一\(book.unit)"
        }
        return volume.lastRead == nil ? "开始阅读" : "继续阅读"
    }

    private func continuation(_ book: Book) -> some View {
        let volume = book.current
        return Button { store.open(volume) } label: {
            HStack(spacing: 10) {
                Cover(volume: volume).frame(width: 21, height: 31).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(book.info.title).miFont(12, .medium).lineLimit(1)
                    Text(volume.lastRead == nil ? "\(book.label(volume)) · 待读" : "\(book.label(volume)) · 第 \(volume.page + 1) 页")
                        .miFont(10).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").miFont(10, .semibold).foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).help(book.info.title)
    }

    private func recentCovers(_ books: [Book]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 10, alignment: .top), count: 4), spacing: 8) {
            ForEach(books) { book in
                Button { store.panel = .book(book.id) } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        Color.clear.aspectRatio(2.0 / 3.0, contentMode: .fit)
                            .overlay {
                                Cover(volume: book.volumes[0], id: book.info.coverURL == nil ? nil : book.id)
                                    .accessibilityHidden(true)
                            }
                        Text(book.info.title).miFont(11, .medium).lineLimit(2)
                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain).help(book.info.title)
            }
        }
    }

    private func detailsCover(_ book: Book, volume: Volume, width: CGFloat, height: CGFloat) -> some View {
        Button { store.panel = .book(book.id) } label: {
            Cover(volume: volume).frame(width: width, height: height)
        }.buttonStyle(.plain).accessibilityLabel("\(book.info.title)详情")
    }

    private struct Suggestion {
        let book: Book
        let reason: String
        let relevance: Int
    }

    private func suggestions(from books: ArraySlice<Book>, basedOn recent: ArraySlice<Book>) -> [Suggestion] {
        books.map { book in
            let author = book.info.author.trimmingCharacters(in: .whitespacesAndNewlines)
            if !author.isEmpty, let other = recent.first(where: {
                $0.info.author.trimmingCharacters(in: .whitespacesAndNewlines).localizedCaseInsensitiveCompare(author) == .orderedSame
            }) {
                return Suggestion(book: book, reason: "和《\(other.info.title)》是同一位作者", relevance: 2)
            }
            if let group = recent.lazy.flatMap({ book.groups.intersection($0.groups).sorted() }).first {
                return Suggestion(book: book, reason: "来自你最近在读的「\(group)」分组", relevance: 1)
            }
            return Suggestion(book: book, reason: "这本入库有一阵子了，还没开读", relevance: 0)
        }.sorted {
            if $0.relevance != $1.relevance { return $0.relevance > $1.relevance }
            return $0.book.added < $1.book.added
        }
    }

    private func suggestionCard(_ suggestion: Suggestion, canRotate: Bool, rotate: @escaping () -> Void) -> some View {
        let book = suggestion.book
        return HStack(alignment: .top, spacing: 11) {
            detailsCover(book, volume: book.current, width: 44, height: 66)
            VStack(alignment: .leading, spacing: 5) {
                Text(book.info.title).miFont(13, .semibold).lineLimit(2)
                Text(suggestion.reason).miFont(11).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 12) {
                    Button("开始阅读") { store.open(book.current) }
                    if canRotate { Button("换一本", action: rotate).foregroundStyle(.secondary) }
                }.buttonStyle(.link).miFont(11).padding(.top, 3)
            }
            Spacer(minLength: 0)
        }
    }
}
