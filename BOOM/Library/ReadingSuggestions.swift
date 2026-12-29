import Foundation

struct ReadingSuggestion: Identifiable {
    let book: Book
    let reason: Reason
    var id: UUID { book.id }

    enum Reason {
        case author(String), group(String), publication(String)
        case short, new, backlog, series(Int, String), unread, resume(Int, String), reread

        var text: String {
            switch self {
            case .author(let title): "和《\(title)》是同一位作者"
            case .group(let group): "来自你最近在读的「\(group)」分组"
            case .publication(let source): "你最近读过同样刊载于「\(source)」的作品"
            case .short: "篇幅较短，适合抽空读一读"
            case .new: "最近刚入库，可以先读几页"
            case .backlog: "这本在书架上等了一阵子，还没开读"
            case .series(let count, let unit): "书库已有 \(count) \(unit)，可以从第一\(unit)开始读"
            case .unread: "还没读过，可以从开头试读"
            case .resume(let index, let unit): "还有内容待读，可以从第 \(index) \(unit)接着看"
            case .reread: "已经读完，想重温时可以从头开始"
            }
        }
    }

    static func ranked(books: [Book], recent: [Book], now: Date = .now) -> [Self] {
        let recent = recent.prefix(5)
        let candidates = books.filter { !$0.volumes.isEmpty }.map { book -> (Self, Int) in
            func suggestion(_ reason: Reason, _ priority: Int) -> (Self, Int) {
                (Self(book: book, reason: reason), priority)
            }

            if book.volumes.allSatisfy(\.completed) { return suggestion(.reread, 9) }
            if book.last != nil || book.volumes.contains(where: \.completed) {
                let current = book.current
                if let chapter = current.chapterNumber {
                    return suggestion(.resume(chapter.number, chapter.unit), 8)
                }
                let index = book.volumes.firstIndex { $0.id == current.id } ?? 0
                return suggestion(.resume(index + book.firstVolumeNumber, book.unit), 8)
            }
            let author = book.info.author.trimmingCharacters(in: .whitespacesAndNewlines)
            if !author.isEmpty, let other = recent.first(where: {
                $0.info.author.trimmingCharacters(in: .whitespacesAndNewlines).localizedStandardCompare(author) == .orderedSame
            }) {
                return suggestion(.author(other.info.title), 0)
            }
            if let group = recent.lazy.flatMap({ book.groups.intersection($0.groups).sorted() }).first {
                return suggestion(.group(group), 1)
            }
            if let source = book.info.firstPublication, !source.isEmpty,
               recent.contains(where: { $0.info.firstPublication == source }) {
                return suggestion(.publication(source), 2)
            }
            let age = now.timeIntervalSince(book.added)
            if age >= 30 * 86400 { return suggestion(.backlog, 3) }
            if book.volumes.count == 1, book.volumes[0].count <= 100 { return suggestion(.short, 4) }
            if age < 7 * 86400 { return suggestion(.new, 5) }
            if book.volumes.count > 1 { return suggestion(.series(book.volumes.count, book.unit), 6) }
            return suggestion(.unread, 7)
        }
        let ordered = candidates.sorted { a, b in
            if a.1 != b.1 { return a.1 < b.1 }
            if a.0.book.added != b.0.book.added { return a.0.book.added < b.0.book.added }
            return a.0.id.uuidString < b.0.id.uuidString
        }
        // Lead with different reasons among unread works, then fill any remaining slots.
        var seen = Set<Int>()
        var first = [Self]()
        var rest = [Self]()
        for (suggestion, priority) in ordered {
            if priority < 8, seen.insert(priority).inserted { first.append(suggestion) }
            else { rest.append(suggestion) }
        }
        return first + rest
    }
}
