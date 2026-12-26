// swiftc -parse-as-library BOOM/Library/{Models,ReadingAnalytics}.swift Tests/ReadingAnalyticsTests.swift -o /tmp/boom-analytics-test && /tmp/boom-analytics-test
import Foundation

@main
struct ReadingAnalyticsTests {
    static func main() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        calendar.firstWeekday = 2

        func date(_ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
            calendar.date(from: DateComponents(year: 2024, month: month, day: day, hour: hour))!
        }

        let first = Volume(url: URL(fileURLWithPath: "/first"), count: 100)
        let second = Volume(url: URL(fileURLWithPath: "/second"), count: 100)
        var manuallyFinished = Volume(url: URL(fileURLWithPath: "/manual"), count: 100)
        manuallyFinished.completed = true
        let another = Volume(url: URL(fileURLWithPath: "/another"), count: 100)
        let work = Book(info: BookInfo(title: "First series"), volumes: [first, second, manuallyFinished])
        let otherWork = Book(info: BookInfo(title: "Second series"), volumes: [another])

        func record(_ volume: Volume, _ start: Date, _ seconds: TimeInterval, finished: Bool = false) -> Reading {
            Reading(volume: volume.id, day: Reading.key(start, calendar: calendar), start: start,
                    seconds: seconds, page: 9, finished: finished)
        }

        let sameDay = date(3, 10) // The local clock advances one hour on this date.
        let a = record(first, sameDay, 120, finished: true)
        let b = record(second, sameDay.addingTimeInterval(60), 120)
        let c = record(another, sameDay.addingTimeInterval(90), 30)
        let d = record(first, date(3, 11), 60, finished: true)
        let yesterday = record(second, date(3, 12), 60)
        let idle = record(another, date(3, 13), 0)
        let future = record(another, date(3, 14), 300)
        let previousEarly = record(first, date(2, 3), 80)
        let previousLate = record(first, date(2, 29), 40)

        let shelf = Shelf(books: [work, otherWork], readings: [b, future, yesterday, c, d, previousLate, a, idle, previousEarly])
        let analytics = ReadingAnalytics(shelf: shelf, at: date(3, 13), calendar: calendar)

        let month = analytics.summary(for: .month)
        precondition(month.seconds == 300 && month.activeDays == 3 && month.finished == 2)
        precondition(month.previousSeconds == 80 && month.averageOnReadingDays == 100)
        precondition(month.longestStreak == 3 && month.busiestWeekday == 1)
        precondition(month.works.map(\.id) == [work.id, otherWork.id])
        precondition(month.works.map(\.seconds) == [300, 30])
        precondition(month.trend.count == 13 && month.trend[9].seconds == 180)
        precondition(month.trend.last?.id == "2024-03-13" && month.trend.last?.seconds == 0)

        let year = analytics.summary(for: .year)
        precondition(year.seconds == 420 && year.previousSeconds == nil)
        precondition(year.trend.map(\.id) == ["2024-01", "2024-02", "2024-03"])
        precondition(year.trend.map(\.seconds) == [0, 120, 300])
        let week = analytics.summary(for: .week)
        precondition(week.trend.map(\.id) == ["2024-03-11", "2024-03-12", "2024-03-13"])
        precondition(week.seconds == 120 && week.previousSeconds == 0)

        precondition(analytics.records(matching: nil, limit: 2).flatMap(\.readings).map(\.id) == [yesterday.id, d.id])
        precondition(analytics.records(matching: .day("2024-03-10"), limit: 2).flatMap(\.readings).map(\.id) == [c.id, b.id])
        precondition(analytics.records(matching: .month("2024-02"), limit: 12).flatMap(\.readings).map(\.id) == [previousLate.id, previousEarly.id])
        precondition(analytics.records(matching: .work(work.id, .week), limit: 12).flatMap(\.readings).map(\.id) == [yesterday.id, d.id])

        let empty = ReadingAnalytics(shelf: Shelf(), at: date(3, 13), calendar: calendar).summary(for: .month)
        precondition(empty.seconds == 0 && empty.activeDays == 0 && empty.works.isEmpty && empty.previousSeconds == nil)
        print("Reading analytics checks passed.")
    }
}
