import Foundation

enum ReadingPeriod: String, CaseIterable {
    case week = "本周", month = "本月", year = "今年"

    var component: Calendar.Component {
        switch self {
        case .week: .weekOfYear
        case .month: .month
        case .year: .year
        }
    }

    var bucket: Calendar.Component { self == .year ? .month : .day }
}

struct ReadingAnalytics {
    struct WorkActivity {
        struct VolumeTime: Identifiable {
            let volume: UUID
            let seconds: TimeInterval
            var id: UUID { volume }
        }

        let dailySeconds: [String: TimeInterval]
        let recentDays: [String]
        let seconds: TimeInterval
        let last30DaysSeconds: TimeInterval
        private let byDay: [String: [Reading]]

        init(book: Book, readings: [Reading], at date: Date = .now, calendar: Calendar = .current) {
            let volumes = Set(book.volumes.map(\.id))
            let today = Reading.key(date, calendar: calendar)
            let first = calendar.date(byAdding: .day, value: -29, to: date) ?? date
            let firstDay = Reading.key(first, calendar: calendar)
            let byDay = Dictionary(grouping: readings.filter {
                $0.seconds > 0 && $0.day <= today && volumes.contains($0.volume)
            }, by: \.day)
            let totals = byDay.mapValues(ReadingAnalytics.activeSeconds)
            self.byDay = byDay
            dailySeconds = totals
            recentDays = totals.keys.sorted(by: >)
            seconds = totals.values.reduce(0, +)
            last30DaysSeconds = totals.reduce(0) { $0 + ($1.key >= firstDay ? $1.value : 0) }
        }

        var averageOnReadingDays: TimeInterval { dailySeconds.isEmpty ? 0 : seconds / Double(dailySeconds.count) }

        func volumes(on day: String) -> [VolumeTime] {
            let grouped = Dictionary(grouping: byDay[day] ?? [], by: \.volume)
            return grouped.map {
                VolumeTime(volume: $0.key, seconds: ReadingAnalytics.activeSeconds($0.value))
            }.sorted { first, second in
                first.seconds == second.seconds ? first.id.uuidString < second.id.uuidString : first.seconds > second.seconds
            }
        }
    }

    struct Bucket: Identifiable {
        let id: String
        let date: Date
        let seconds: TimeInterval
    }

    struct Work: Identifiable {
        let book: Book
        let seconds: TimeInterval
        var id: UUID { book.id }
    }

    struct Record: Identifiable {
        let book: Book
        let volume: Volume
        let seconds: TimeInterval
        var id: UUID { book.id }
    }

    typealias DayRecords = (day: String, readings: [Record])

    enum Filter: Equatable {
        case day(String), month(String), work(UUID, ReadingPeriod)
    }

    struct PeriodSummary {
        let seconds: TimeInterval
        let previousSeconds: TimeInterval?
        let activeDays: Int
        let finished: Int
        let longestStreak: Int
        let weekdaySeconds: [Int: TimeInterval]
        let busiestWeekday: Int?
        let works: [Work]
        let trend: [Bucket]
        var averageOnReadingDays: TimeInterval { activeDays == 0 ? 0 : seconds / Double(activeDays) }
    }

    let dailySeconds: [String: TimeInterval]
    let today: String
    private let byDay: [String: [Reading]]
    private let date: Date
    private let calendar: Calendar
    private let booksByVolume: [UUID: Book]

    init(shelf: Shelf, at date: Date = .now, calendar: Calendar = .current) {
        self.date = date
        self.calendar = calendar
        today = Reading.key(date, calendar: calendar)
        byDay = Dictionary(grouping: shelf.readings, by: \.day)
        dailySeconds = byDay.mapValues(Self.activeSeconds)
        booksByVolume = Dictionary(shelf.books.flatMap { book in book.volumes.map { ($0.id, book) } },
                                   uniquingKeysWith: { first, _ in first })
    }

    func summary(for period: ReadingPeriod) -> PeriodSummary {
        let first = start(of: period)
        let firstKey = Reading.key(first, calendar: calendar)
        let days = dailySeconds.filter { firstKey <= $0.key && $0.key <= today }
        let readings = days.keys.flatMap { byDay[$0] ?? [] }
        var trend = [Bucket]()
        var weekdaySeconds = [Int: TimeInterval]()
        var streak = 0
        var longestStreak = 0
        var current = first
        while current <= date {
            let day = Reading.key(current, calendar: calendar)
            let key = period.bucket == .month ? String(day.prefix(7)) : day
            let seconds = days[day, default: 0]
            if let last = trend.last, last.id == key {
                trend[trend.count - 1] = Bucket(id: key, date: last.date, seconds: last.seconds + seconds)
            } else {
                trend.append(Bucket(id: key, date: current, seconds: seconds))
            }
            if seconds > 0 {
                weekdaySeconds[calendar.component(.weekday, from: current), default: 0] += seconds
                streak += 1
                longestStreak = max(longestStreak, streak)
            } else {
                streak = 0
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: current), next > current else { break }
            current = next
        }

        let byWork = Dictionary(grouping: readings.filter { $0.seconds > 0 || $0.finished }) {
            booksByVolume[$0.volume]?.id
        }
        let works = byWork.values.compactMap { entries -> Work? in
            guard let volume = entries.first?.volume, let book = booksByVolume[volume] else { return nil }
            let seconds = Dictionary(grouping: entries, by: \.day).values.reduce(0) { $0 + Self.activeSeconds($1) }
            return Work(book: book, seconds: seconds)
        }.sorted {
            if $0.seconds != $1.seconds { return $0.seconds > $1.seconds }
            let order = $0.book.info.title.localizedStandardCompare($1.book.info.title)
            return order == .orderedSame ? $0.id.uuidString < $1.id.uuidString : order == .orderedAscending
        }

        let busiest = weekdaySeconds.max { first, second in
            first.value == second.value ? first.key > second.key : first.value < second.value
        }?.key
        return PeriodSummary(seconds: trend.reduce(0) { $0 + $1.seconds },
                             previousSeconds: previousSeconds(for: period, before: first),
                             activeDays: days.values.filter { $0 > 0 }.count,
                             finished: readings.filter(\.finished).count, longestStreak: longestStreak,
                             weekdaySeconds: weekdaySeconds, busiestWeekday: busiest,
                             works: works, trend: trend)
    }

    func records(matching filter: Filter?, limit: Int) -> [DayRecords] {
        let workStart: String? = if case .work(_, let period) = filter {
            Reading.key(start(of: period), calendar: calendar)
        } else { nil }
        let eligibleDays = byDay.keys.filter { day in
            guard day <= today else { return false }
            if case .day(let selected) = filter { return day == selected }
            if case .month(let month) = filter { return day.hasPrefix(month + "-") }
            return workStart.map { day >= $0 } ?? true
        }
        let workID: UUID? = if case .work(let id, _) = filter { id } else { nil }
        var remaining = limit
        var groups = [DayRecords]()
        for day in eligibleDays.sorted(by: >) {
            guard remaining > 0 else { break }
            let rows = records(on: day, workID: workID).prefix(remaining)
            guard !rows.isEmpty else { continue }
            groups.append((day, Array(rows)))
            remaining -= rows.count
        }
        return groups
    }

    func records(on day: String, workID: UUID? = nil) -> [Record] {
        var sessions = [UUID: [Reading]]()
        for reading in byDay[day] ?? [] where reading.seconds > 0 || reading.finished {
            guard let book = booksByVolume[reading.volume], workID == nil || workID == book.id else { continue }
            sessions[book.id, default: []].append(reading)
        }

        // Use the last chapter actually read that day, even if the reader went back.
        func earlier(_ a: Reading, _ b: Reading) -> Bool {
            let endA = a.start.addingTimeInterval(a.seconds)
            let endB = b.start.addingTimeInterval(b.seconds)
            if endA != endB { return endA < endB }
            if a.start != b.start { return a.start < b.start }
            return a.id.uuidString < b.id.uuidString
        }
        let latest = sessions.values.compactMap { $0.max(by: earlier) }.sorted { earlier($1, $0) }
        return latest.compactMap { reading in
            guard let book = booksByVolume[reading.volume],
                  let volume = book.volumes.first(where: { $0.id == reading.volume }),
                  let entries = sessions[book.id] else { return nil }
            return Record(book: book, volume: volume, seconds: Self.activeSeconds(entries))
        }
    }

    func seconds(on day: String, matching filter: Filter?) -> TimeInterval {
        if case .work(let id, _) = filter {
            return Self.activeSeconds((byDay[day] ?? []).filter { booksByVolume[$0.volume]?.id == id })
        }
        return dailySeconds[day, default: 0]
    }

    private func start(of period: ReadingPeriod) -> Date {
        calendar.dateInterval(of: period.component, for: date)?.start ?? calendar.startOfDay(for: date)
    }

    private func previousSeconds(for period: ReadingPeriod, before first: Date) -> TimeInterval? {
        guard let previous = calendar.date(byAdding: period.component, value: -1, to: first),
              let previousLast = calendar.date(byAdding: .day, value: -1, to: first),
              let elapsed = calendar.dateComponents([.day], from: first, to: date).day,
              let corresponding = calendar.date(byAdding: .day, value: elapsed, to: previous) else { return nil }
        let from = Reading.key(previous, calendar: calendar)
        let to = Reading.key(min(previousLast, corresponding), calendar: calendar)
        // No baseline exists if the reading history starts after the comparison window.
        guard dailySeconds.contains(where: { $0.key <= to && $0.value > 0 }) else { return nil }
        return dailySeconds.filter { from <= $0.key && $0.key <= to }.values.reduce(0, +)
    }

    static func activeSeconds(_ readings: [Reading]) -> TimeInterval {
        // Callers group by the recorded local day first. Synced devices may overlap.
        var end = Date.distantPast
        var seconds: TimeInterval = 0
        for reading in readings.sorted(by: { $0.start < $1.start }) where reading.seconds > 0 {
            let nextEnd = reading.start.addingTimeInterval(reading.seconds)
            seconds += max(0, nextEnd.timeIntervalSince(max(end, reading.start)))
            end = max(end, nextEnd)
        }
        return seconds
    }
}
