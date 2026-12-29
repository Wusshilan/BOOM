import Charts
import SwiftUI

struct ReadingDashboard: View {
    @Environment(Library.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(ReadingStatisticsModule.orderKey) private var statisticsOrder = ""
    @Namespace private var periodHighlight
    @State private var period: ReadingPeriod = .month
    @State private var filter: ReadingAnalytics.Filter?
    @State private var recordLimit = 6
    let columns: DashboardColumns?
    let showActivity: () -> Void

    var body: some View {
        TimelineView(.everyMinute) { context in
            let analytics = ReadingAnalytics(shelf: store.shelf, at: context.date)
            let summary = analytics.summary(for: period)
            let modules = ReadingStatisticsModule.ordered(from: statisticsOrder).filter { module in
                switch module {
                case .habits: summary.seconds > 0
                case .ranking: !summary.works.isEmpty
                default: true
                }
            }
            if let columns {
                HStack(alignment: .top, spacing: columns.gap) {
                    VStack(alignment: .leading, spacing: 23) {
                        DashboardBooks(section: .continueReading)
                        DashboardBooks(section: .recent)
                        DashboardBooks(section: .suggestion)
                    }
                    .frame(width: columns.leftWidth, alignment: .leading)
                    VStack(alignment: .leading, spacing: 23) {
                        if let first = modules.first { statistics(first, summary: summary, analytics: analytics) }
                        statisticsDetails(modules.dropFirst(), summary: summary, analytics: analytics)
                    }
                    .frame(width: columns.rightWidth, alignment: .leading)
                }
            } else {
                VStack(alignment: .leading, spacing: 23) {
                    DashboardBooks(section: .continueReading)
                    if let first = modules.first { statistics(first, summary: summary, analytics: analytics) }
                    DashboardBooks(section: .recent)
                    DashboardBooks(section: .suggestion)
                    statisticsDetails(modules.dropFirst(), summary: summary, analytics: analytics)
                }
            }
        }
        .onChange(of: period) { _, _ in select(nil) }
    }

    private func statisticsDetails(_ modules: ArraySlice<ReadingStatisticsModule>,
                                   summary: ReadingAnalytics.PeriodSummary, analytics: ReadingAnalytics) -> some View {
        VStack(alignment: .leading, spacing: 21) {
            ForEach(modules, id: \.self) { module in
                statistics(module, summary: summary, analytics: analytics)
            }
        }
    }

    @ViewBuilder private func statistics(_ module: ReadingStatisticsModule,
                                        summary: ReadingAnalytics.PeriodSummary, analytics: ReadingAnalytics) -> some View {
        switch module {
        case .overview: overview(summary)
        case .habits: habits(summary).browserEdgeBlur()
        case .ranking: ranking(summary.works).browserEdgeBlur()
        case .calendar: readingCalendar(analytics)
        case .records: readingRecords(analytics).id(BrowserAnchor.activity)
        }
    }

    private func overview(_ summary: ReadingAnalytics.PeriodSummary) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                DashboardHeading("阅读统计与分析")
                Spacer(minLength: 6)
                periodSelector
            }
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("阅读时长").miFont(11).foregroundStyle(.secondary)
                    Text(Reading.duration(summary.seconds)).miFont(32, .semibold).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.65)
                    if let previous = summary.previousSeconds {
                        Text(comparison(current: summary.seconds, previous: previous))
                            .miFont(11, .medium).foregroundStyle(.secondary)
                            .help("按本期已经过的日数对比上期，上期同期阅读 \(Reading.duration(previous))")
                    }
                }.browserEdgeBlur()
                if summary.seconds > 0 {
                    ReadingTrend(buckets: summary.trend, monthly: period == .year) { bucket in
                        select(period == .year ? .month(bucket.id) : .day(bucket.id), scroll: true)
                    }.id(period)
                }
                Divider().browserEdgeBlur()
                HStack(alignment: .top, spacing: 8) {
                    metric("阅读天数", "\(summary.activeDays) 天")
                    metric("读过的作品", "\(summary.works.count) 部")
                    metric("读完卷／话", "\(summary.finished)")
                        .help("统计实际读完的次数，包含重读")
                }.browserEdgeBlur()
                if summary.seconds == 0 && summary.finished == 0 {
                    Text("\(period.rawValue)还没有阅读记录").miFont(11).foregroundStyle(.secondary)
                        .browserEdgeBlur()
                }
            }.dashboardSurface(Color.boom.opacity(0.045))
        }
    }

    private var periodSelector: some View {
        HStack(spacing: 2) {
            ForEach(ReadingPeriod.allCases, id: \.self) { option in
                let selected = option == period
                Button { period = option } label: {
                    Text(LocalizedStringKey(option.rawValue))
                        .miFont(11, .medium)
                        .foregroundStyle(selected ? Color.white : Color.primary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .frame(minHeight: 22)
                        .background {
                            if selected {
                                Capsule().fill(Color.boom)
                                    .matchedGeometryEffect(id: "selection", in: periodHighlight)
                                    .transition(.identity)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Color.primary.opacity(0.075), in: Capsule())
        .fixedSize()
        .animation(reduceMotion ? nil : .smooth(duration: 0.24), value: period)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("统计范围")
    }

    private func comparison(current: TimeInterval, previous: TimeInterval) -> String {
        let difference = current - previous
        guard abs(difference) >= 1 else { return "与上期同期持平" }
        let direction = difference > 0 ? "多读" : "少读"
        return "比上期同期\(direction) \(Reading.duration(abs(difference)))"
    }

    private func metric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).miFont(11).foregroundStyle(.secondary)
            Text(value).miFont(15, .semibold).monospacedDigit()
        }.frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
    }

    private func habits(_ summary: ReadingAnalytics.PeriodSummary) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            DashboardHeading("阅读习惯")
            Divider()
            HStack(alignment: .top, spacing: 8) {
                metric("每个阅读日平均", Reading.duration(summary.averageOnReadingDays))
                    .help("总阅读时长除以有阅读记录的天数")
                metric("最长连续阅读", "\(summary.longestStreak) 天")
                if let weekday = summary.busiestWeekday {
                    metric("阅读最久", weekdayName(weekday))
                        .help("本期累计阅读时长最多的星期几")
                }
            }
            if period != .week, let maximum = summary.weekdaySeconds.values.max(), maximum > 0 {
                weekdayDistribution(summary, maximum: maximum)
            }
        }
    }

    private func weekdayDistribution(_ summary: ReadingAnalytics.PeriodSummary, maximum: TimeInterval) -> some View {
        let first = Calendar.current.firstWeekday
        let weekdays = (0..<7).map { (first - 1 + $0) % 7 + 1 }
        return VStack(alignment: .leading, spacing: 7) {
            Text("星期分布").miFont(11).foregroundStyle(.secondary)
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(weekdays, id: \.self) { day in
                    let seconds = summary.weekdaySeconds[day, default: 0]
                    let title = weekdayName(day)
                    VStack(spacing: 4) {
                        Capsule().fill(Color.secondary.opacity(0.10))
                            .frame(width: 12, height: 22)
                            .overlay(alignment: .bottom) {
                                Capsule().fill(Color.boom.opacity(day == summary.busiestWeekday ? 1 : 0.55))
                                    .frame(height: 22 * CGFloat(seconds / maximum))
                            }
                        Text(title).miFont(10).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity)
                        .help("\(title)累计 \(Reading.duration(seconds))")
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(title).accessibilityValue(Reading.duration(seconds))
                }
            }
        }
    }

    private func weekdayName(_ weekday: Int) -> String {
        ["周日", "周一", "周二", "周三", "周四", "周五", "周六"][weekday - 1]
    }

    private func ranking(_ works: [ReadingAnalytics.Work]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                DashboardHeading("作品排行")
                Spacer()
                Text("按阅读时长").miFont(11).foregroundStyle(.secondary)
            }
            Divider()
            ForEach(works.prefix(5).enumerated(), id: \.element.id) { index, work in
                Button { select(.work(work.id, period), scroll: true) } label: {
                    HStack(spacing: 8) {
                        Text("\(index + 1)").miFont(12, .medium).monospacedDigit().foregroundStyle(.secondary)
                        Text(work.book.info.title).miFont(12, .medium).lineLimit(1)
                        Spacer(minLength: 0)
                        Text(Reading.duration(work.seconds)).miFont(11).monospacedDigit()
                            .foregroundStyle(.secondary).fixedSize()
                        Image(systemName: "chevron.right").miFont(9, .medium).foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }.frame(minHeight: 22).contentShape(Rectangle())
                }.buttonStyle(.plain).help("查看《\(work.book.info.title)》在\(period.rawValue)的阅读记录")
            }
        }
    }

    private func readingCalendar(_ analytics: ReadingAnalytics) -> some View {
        let selectedDay: String? = if case .day(let day) = filter { day } else { nil }

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                DashboardHeading("阅读日历")
                Spacer()
                Button("查看全年") { store.panel = .history(nil) }.buttonStyle(.link).miFont(11)
            }
            Divider().browserEdgeBlur()
            HStack(alignment: .bottom, spacing: 14) {
                Heatmap(totals: analytics.dailySeconds, weeks: 12, selected: selectedDay) { day in
                    select(selectedDay == day ? nil : .day(day), scroll: selectedDay != day)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("近 12 周").miFont(11).foregroundStyle(.secondary)
                    HStack(spacing: 3) {
                        ForEach([0.0, 450, 1350, 2700], id: \.self) { seconds in
                            RoundedRectangle(cornerRadius: 2).fill(Heatmap.shade(seconds)).frame(width: 8, height: 8)
                        }
                    }.accessibilityHidden(true).help("颜色越深，阅读时长越长")
                }
                Spacer(minLength: 0)
            }.browserEdgeBlur()
        }
    }

    private func readingRecords(_ analytics: ReadingAnalytics) -> some View {
        let groups = analytics.records(matching: filter, limit: recordLimit + 1)
        let visible = limited(groups, to: recordLimit)
        let hasMore = groups.reduce(0) { $0 + $1.readings.count } > recordLimit

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                DashboardHeading("阅读记录")
                Spacer(minLength: 4)
                if filter != nil { Button("清除筛选") { select(nil) }.buttonStyle(.link).miFont(11) }
            }
            Divider().browserEdgeBlur()
            if let filter {
                Text(filterTitle(filter)).miFont(12, .medium).foregroundStyle(.secondary).lineLimit(2).browserEdgeBlur()
            }
            if visible.isEmpty {
                Text(filter == nil ? "还没有阅读记录" : "所选范围内没有阅读记录")
                    .miFont(12).foregroundStyle(.secondary).browserEdgeBlur()
            }
            ForEach(visible, id: \.day) { group in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(group.day == analytics.today ? "今天 · \(group.day)" : group.day)
                            .miFont(11, .medium).monospacedDigit()
                        Spacer(minLength: 4)
                        Text(Reading.duration(analytics.seconds(on: group.day, matching: filter)))
                            .miFont(11).foregroundStyle(.secondary).help("所选范围内当日的阅读时长")
                    }.browserEdgeBlur()
                    ForEach(group.readings) { ReadingRow(reading: $0) }
                }
            }
            if hasMore {
                Button("显示更多记录") { recordLimit += 12 }.buttonStyle(.link).miFont(11)
            }
        }
    }

    private func limited(_ groups: [ReadingAnalytics.DayRecords], to limit: Int) -> [ReadingAnalytics.DayRecords] {
        var remaining = limit
        return groups.compactMap { group in
            let rows = group.readings.prefix(remaining)
            remaining -= rows.count
            return rows.isEmpty ? nil : (group.day, Array(rows))
        }
    }

    private func filterTitle(_ filter: ReadingAnalytics.Filter) -> String {
        switch filter {
        case .day(let day), .month(let day): return day
        case .work(let id, let period):
            let title = store.shelf.books.first { $0.id == id }?.info.title ?? "作品"
            return "\(period.rawValue) · \(title)"
        }
    }

    private func select(_ next: ReadingAnalytics.Filter?, scroll: Bool = false) {
        filter = next
        recordLimit = next == nil ? 6 : 12
        if scroll { showActivity() }
    }
}

private struct ReadingTrend: View {
    @State private var selected: Double?
    let buckets: [ReadingAnalytics.Bucket]
    let monthly: Bool
    let review: (ReadingAnalytics.Bucket) -> Void

    var body: some View {
        let selectedIndex = selected.map { Int($0.rounded()) }.flatMap { buckets.indices.contains($0) ? $0 : nil }
        let selectedBucket = selectedIndex.map { buckets[$0] }
        let ceiling = buckets.map(\.seconds).max() ?? 0
        let step = [60.0, 120, 300, 600, 900, 1800, 3600, 7200, 14400, 28800, 86400, 172800, 604800]
            .first { ceiling <= $0 * 3 } ?? ceil(ceiling / 259200) * 86400
        let stride = buckets.count > 15 ? 5 : buckets.count > 8 ? 2 : 1
        let labels = buckets.indices.filter { $0 % stride == 0 }

        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("阅读趋势").miFont(12, .semibold).accessibilityAddTraits(.isHeader)
                Spacer()
                Text(monthly ? "按月" : "按天").miFont(11).foregroundStyle(.secondary)
            }.browserEdgeBlur()
            GeometryReader { geometry in
                let barWidth = min(26, max(3, (geometry.size.width - 44) * 0.70 / CGFloat(buckets.count)))
                Chart {
                    ForEach(buckets.indices, id: \.self) { index in
                        let bucket = buckets[index]
                        BarMark(x: .value("日期", Double(index)), y: .value("时长（秒）", bucket.seconds), width: .fixed(barWidth))
                            .cornerRadius(2)
                            .foregroundStyle(selectedIndex == nil || selectedIndex == index ? Color.boom : Color.boom.opacity(0.30))
                            .accessibilityLabel(bucket.id).accessibilityValue(Reading.duration(bucket.seconds))
                    }
                    if let selectedIndex {
                        RuleMark(x: .value("选中日期", Double(selectedIndex)))
                            .foregroundStyle(Color.boom.opacity(0.22))
                            .zIndex(-1).accessibilityHidden(true)
                    }
                }
                .chartXScale(domain: -0.5...(Double(buckets.count) - 0.5))
                .chartXSelection(value: $selected)
                .chartYScale(domain: 0...(step * 3))
                .chartXAxis {
                    AxisMarks(values: labels.map(Double.init)) { value in
                        AxisValueLabel {
                            if let position = value.as(Double.self), labels.contains(Int(position)) {
                                Text(axisDate(buckets[Int(position)].date)).miFont(10).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: [0, step, step * 2, step * 3]) { value in
                        AxisGridLine().foregroundStyle(Color.secondary.opacity(0.16))
                        AxisValueLabel {
                            if let seconds = value.as(Double.self) {
                                Text(axisDuration(seconds)).miFont(10).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }.frame(height: 124).browserEdgeBlur()
            HStack(spacing: 8) {
                if let selectedBucket {
                    Text("\(selectedBucket.id) · \(Reading.duration(selectedBucket.seconds))")
                        .miFont(11, .medium).foregroundStyle(.secondary).browserEdgeBlur()
                    Spacer(minLength: 0)
                    Button("查看记录") { review(selectedBucket) }.buttonStyle(.link).miFont(11).fixedSize()
                } else {
                    Text("点选一\(monthly ? "月" : "天")可查看阅读记录").miFont(11)
                        .foregroundStyle(.secondary).browserEdgeBlur()
                }
            }.frame(minHeight: 18, alignment: .leading)
        }
    }

    private func axisDate(_ date: Date) -> String {
        if monthly { return "\(Calendar.current.component(.month, from: date))月" }
        return "\(Calendar.current.component(.day, from: date))日"
    }

    private func axisDuration(_ seconds: Double) -> String {
        if seconds < 3600 { return "\(Int(seconds / 60))分" }
        return (seconds / 3600).formatted(.number.precision(.fractionLength(0...1))) + "时"
    }
}
