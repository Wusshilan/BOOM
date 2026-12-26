import Foundation

struct WebDAVLocation: Codable, Hashable, Sendable {
    let server: URL
    let username: String
}

struct CloudFile: Codable, Hashable, Sendable {
    let location: WebDAVLocation
    let path: [String]
    var name: String { path.last ?? "漫画" }
}

enum DisplayMode: String, Codable, CaseIterable {
    case single = "单页"
    case spread = "双页"
    case scrolling = "连续竖滚"

    var title: String { self == .scrolling ? "竖排" : rawValue }
}

struct BookInfo: Codable, Equatable {
    var title = ""
    var original = ""
    var author = ""
    // Preserve existing shelf and embedded metadata. Only firstPublication drives the source badge.
    var publisher = ""
    var serialization: String?
    var firstPublication: String?
    var year = ""
    var summary = ""
    var coverURL: URL?
}

struct Volume: Codable, Identifiable, Equatable {
    var id = UUID()
    var url: URL
    var count: Int
    var cloud: CloudFile?
    var info = BookInfo()
    var page = 0
    var lastRead: Date?
    var completed = false
    var marks: Set<Int> = []
    var separateCover = true
    var name: String { url.deletingPathExtension().lastPathComponent }

    func start(of index: Int, mode: DisplayMode, landscape: IndexSet = []) -> Int {
        let bounded = min(max(index, 0), count - 1)
        guard mode == .spread, bounded > 0, !landscape.contains(bounded) else { return bounded }
        // Each landscape page ends the preceding run of pairs. Use the same
        // origin for forward turns, backward turns and direct jumps.
        let origin = landscape.integerLessThan(bounded).map { $0 + 1 } ?? (separateCover ? 1 : 0)
        return bounded - (bounded - origin) % 2
    }

    func pages(at index: Int, mode: DisplayMode, landscape: IndexSet = []) -> [Int] {
        let first = start(of: index, mode: mode, landscape: landscape)
        if mode == .spread, !(first == 0 && separateCover), first + 1 < count,
           !landscape.contains(first), !landscape.contains(first + 1) {
            return [first, first + 1]
        }
        return [first]
    }
}

struct Book: Identifiable, Codable, Equatable {
    var id = UUID()
    var info: BookInfo
    var volumes: [Volume]
    var groups = Set<String>()
    var added = Date()
    var mode = DisplayMode.single
    var rightToLeft = false
    var unit = "卷"

    var last: Volume? {
        volumes.filter { $0.lastRead != nil }.max { ($0.lastRead ?? .distantPast) < ($1.lastRead ?? .distantPast) }
    }

    var current: Volume {
        if let last, let i = volumes.firstIndex(where: { $0.id == last.id }) {
            if !last.completed { return last }
            if let next = volumes.dropFirst(i + 1).first(where: { !$0.completed }) { return next }
        }
        return volumes.first(where: { !$0.completed }) ?? last ?? volumes[0]
    }

    func label(_ volume: Volume) -> String {
        let index = volumes.firstIndex { $0.id == volume.id } ?? 0
        return "第 \(index + 1) \(unit)"
    }

    func matches(_ query: String) -> Bool {
        let fields = [info.title, info.original, info.author, info.firstPublication ?? ""] + volumes.map(\.name)
        return fields.contains { $0.localizedStandardContains(query) }
    }
}

struct Reading: Codable, Identifiable, Equatable {
    var id = UUID()
    var volume: UUID
    var day: String
    var start: Date
    var seconds: TimeInterval = 0
    var page: Int
    var finished = false

    static func key(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds / 60)
        if minutes == 0 { return seconds > 0 ? "不足 1 分钟" : "0 分钟" }
        if minutes < 60 { return "\(minutes) 分钟" }
        return "\(minutes / 60) 小时 \(minutes % 60) 分钟"
    }
}

struct Shelf: Codable {
    var books = [Book]()
    var readings = [Reading]()
    var groups = [String]()
    var searches = [String]()

    func locate(_ volume: UUID) -> (book: Int, volume: Int)? {
        for (i, book) in books.enumerated() {
            if let j = book.volumes.firstIndex(where: { $0.id == volume }) { return (i, j) }
        }
        return nil
    }

    mutating func log(_ id: UUID, page: Int, from start: Date, to end: Date, newSession: Bool, finished: Bool = false) {
        let calendar = Calendar.current
        var cursor = start
        repeat {
            let day = Reading.key(cursor)
            let midnight = calendar.dateInterval(of: .day, for: cursor)?.end ?? end
            let to = min(midnight, end)
            if newSession && cursor == start || readings.last?.volume != id || readings.last?.day != day {
                readings.append(Reading(volume: id, day: day, start: cursor, page: page))
            }
            let last = readings.count - 1
            readings[last].seconds += max(0, to.timeIntervalSince(cursor))
            readings[last].page = page
            if to == end && finished { readings[last].finished = true }
            cursor = to
        } while cursor < end
    }
}

struct ReadingIssue: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
