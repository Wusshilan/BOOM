import Foundation

struct WebDAVLocation: Codable, Hashable, Sendable {
    let server: URL
    let username: String
}

struct BaiduFile: Codable, Hashable, Sendable {
    let account: Int64
    let fileID: Int64
}

struct CloudFile: Codable, Hashable, Sendable {
    let location: WebDAVLocation?
    let path: [String]
    var baidu: BaiduFile? = nil
    var name: String { path.last ?? "漫画" }
}

enum DisplayMode: String, Codable, CaseIterable {
    case automatic = "自动"
    case single = "单页"
    case spread = "双页"
    case scrolling = "连续竖滚"

    var title: String { self == .scrolling ? "竖排" : rawValue }

    func resolved(isLandscape: Bool) -> DisplayMode {
        guard self == .automatic else { return self }
        return isLandscape ? .spread : .single
    }
}

enum PageDirection: String, Codable, CaseIterable {
    case leftToRight = "从左向右"
    case rightToLeft = "从右向左"
    case topToBottom = "从上向下"
    case bottomToTop = "从下向上"

    var isVertical: Bool { self == .topToBottom || self == .bottomToTop }
    var forward: Int { self == .rightToLeft || self == .bottomToTop ? -1 : 1 }
}

struct BookInfo: Codable, Equatable {
    var title = ""
    var original = ""
    var author = ""
    // Preserve the embedded publisher separately from the first publication.
    var publisher = ""
    var originalPublisher: String?
    var serialization: String?
    var firstPublication: String?
    var year = ""
    var summary = ""
    var coverURL: URL?

}

struct ChapterNumber {
    let number: Int
    let unit: String

    private static let pattern = try! NSRegularExpression(
        pattern: #"第\s*([0-9]+|[零〇一二两兩三四五六七八九十百千]+)\s*([卷章话話回])"#
    )
    private static let digits = Dictionary(uniqueKeysWithValues:
        "零一二三四五六七八九".enumerated().map { ($0.element, $0.offset) }
        + [("〇", 0), ("两", 2), ("兩", 2)]
    )
    private static let places: [Character: Int] = ["十": 10, "百": 100, "千": 1000]

    init?(_ name: String) {
        let normalized = name.precomposedStringWithCompatibilityMapping
        let matches = Self.pattern.matches(in: normalized, range: NSRange(normalized.startIndex..., in: normalized))
        guard let match = matches.last,
              let digits = Range(match.range(at: 1), in: normalized),
              let unit = Range(match.range(at: 2), in: normalized),
              let number = Self.parse(normalized[digits]) else { return nil }
        self.number = number
        self.unit = normalized[unit] == "話" ? "话" : String(normalized[unit])
    }

    private static func parse(_ text: Substring) -> Int? {
        if text.first?.isASCII == true { return Int(text) }
        if text.allSatisfy({ digits[$0] != nil }) {
            return Int(text.compactMap { digits[$0].map(String.init) }.joined())
        }
        var total = 0
        var digit: Int?
        var previousPlace = Int.max
        for character in text {
            if let value = digits[character] {
                guard digit == nil || digit == 0 else { return nil }
                digit = value
            } else if let place = places[character] {
                guard place < previousPlace, digit != 0, digit != nil || total == 0 else { return nil }
                total += (digit ?? 1) * place
                previousPlace = place
                digit = nil
            }
        }
        return total + (digit ?? 0)
    }

    static func sortForImport(_ urls: [URL], fallbackName: (URL) -> String) -> [URL] {
        urls.map { (url: $0, chapter: ChapterNumber($0.lastPathComponent), name: fallbackName($0)) }
            .sorted { lhs, rhs in
                switch (lhs.chapter, rhs.chapter) {
                case let (left?, right?):
                    if (left.unit == "卷") != (right.unit == "卷") { return left.unit == "卷" }
                    if left.number != right.number { return left.number < right.number }
                case (_?, nil): return true
                case (nil, _?): return false
                case (nil, nil): break
                }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
            .map(\.url)
    }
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
    var chapterNumber: ChapterNumber? { cloud == nil ? ChapterNumber(url.lastPathComponent) : nil }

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
    var pageDirection: PageDirection?
    var unit = "卷"

    var readingDirection: PageDirection {
        get { pageDirection ?? (rightToLeft ? .rightToLeft : .leftToRight) }
        set {
            pageDirection = newValue
            if !newValue.isVertical { rightToLeft = newValue == .rightToLeft }
        }
    }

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

    // A series can include a prologue explicitly numbered #0, #00 or #000.
    var firstVolumeNumber: Int {
        guard let name = volumes.first?.name, let hash = name.lastIndex(of: "#") else { return 1 }
        let suffix = name[name.index(after: hash)...]
        return !suffix.isEmpty && suffix.allSatisfy { $0 == "0" } ? 0 : 1
    }

    func label(_ volume: Volume, index: Int? = nil) -> String {
        if let chapter = volume.chapterNumber { return "第 \(chapter.number) \(chapter.unit)" }
        let index = index ?? volumes.firstIndex { $0.id == volume.id } ?? 0
        return "第 \(index + firstVolumeNumber) \(unit)"
    }

    func matches(_ query: BookSearch) -> Bool {
        let fields = [info.title, info.original, info.author, info.firstPublication ?? ""] + volumes.map(\.name)
        return fields.contains(where: query.matches)
    }
}

struct BookSearch {
    let text: String
    private let pinyin: String?

    init(_ query: String) {
        text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = Self.words(text).joined()
        pinyin = !key.isEmpty && key.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) } ? key : nil
    }

    func matches(_ field: String) -> Bool {
        if text.isEmpty || field.localizedStandardContains(text) { return true }
        guard let pinyin, field.unicodeScalars.contains(where: { $0.properties.isIdeographic }) else { return false }
        let keys = Self.keys(for: field)
        return keys.full.contains(pinyin) || keys.initials.contains(pinyin)
    }

    private static let cache: NSCache<NSString, Keys> = {
        let cache = NSCache<NSString, Keys>()
        cache.countLimit = 4096
        return cache
    }()

    private final class Keys {
        let full: String
        let initials: String

        init(_ words: [Substring]) {
            full = words.joined()
            initials = String(words.compactMap(\.first))
        }
    }

    private static func keys(for field: String) -> Keys {
        let key = field as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let keys = Keys(words(field.applyingTransform(.mandarinToLatin, reverse: false) ?? field))
        cache.setObject(keys, forKey: key)
        return keys
    }

    private static func words(_ text: String) -> [Substring] {
        text.folding(options: .widthInsensitive, locale: nil).lowercased()
            .decomposedStringWithCanonicalMapping.replacingOccurrences(of: "u\u{0308}", with: "v", options: .literal)
            .folding(options: .diacriticInsensitive, locale: nil)
            .split { !$0.isLetter && !$0.isNumber }
    }
}

struct Reading: Codable, Identifiable, Equatable {
    var id = UUID()
    var volume: UUID
    var day: String
    var start: Date
    var seconds: TimeInterval = 0
    // Older libraries and WebDAV clients require this key. Only Volume tracks the resume page.
    private(set) var page = 0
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

struct PrivateCleanup: Codable {
    let covers: Set<UUID>
    let folders: Set<String>
}

struct Shelf: Codable {
    var books = [Book]()
    var readings = [Reading]()
    var groups = [String]()
    var searches = [String]()
    var pageThoughts: [UUID: [Int: String]]?
    var privateSourceIDs: Set<String>?
    var privateCleanup: PrivateCleanup?
    var pendingPrivateMove: Set<UUID>?

    mutating func setThought(_ text: String, volume: UUID, page: Int) {
        var thoughts = pageThoughts ?? [:]
        var pages = thoughts[volume] ?? [:]
        pages[page] = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : text
        thoughts[volume] = pages.isEmpty ? nil : pages
        pageThoughts = thoughts.isEmpty ? nil : thoughts
    }

    func locate(_ volume: UUID) -> (book: Int, volume: Int)? {
        for (i, book) in books.enumerated() {
            if let j = book.volumes.firstIndex(where: { $0.id == volume }) { return (i, j) }
        }
        return nil
    }

    mutating func log(_ id: UUID, from start: Date, to end: Date, newSession: Bool, finished: Bool = false) {
        let calendar = Calendar.current
        var cursor = start
        repeat {
            let day = Reading.key(cursor)
            let midnight = calendar.dateInterval(of: .day, for: cursor)?.end ?? end
            let to = min(midnight, end)
            if newSession && cursor == start || readings.last?.volume != id || readings.last?.day != day {
                readings.append(Reading(volume: id, day: day, start: cursor))
            }
            let last = readings.count - 1
            readings[last].seconds += max(0, to.timeIntervalSince(cursor))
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
