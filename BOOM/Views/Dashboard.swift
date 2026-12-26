import SwiftUI

struct Dashboard: View {
    @Environment(\.typeScale) private var typeScale
    let width: CGFloat
    let showActivity: () -> Void

    var body: some View {
        let narrow = width < max(570, 420 + typeScale * 155)
        let gap: CGFloat = width < 740 ? 26 : 38
        let available = width - gap
        let leftWidth = max(224, available * 0.37)
        let columns = DashboardColumns(leftWidth: leftWidth, rightWidth: available - leftWidth, gap: gap)
        ReadingDashboard(columns: narrow ? nil : columns, showActivity: showActivity)
            .frame(width: width, alignment: .leading)
            .padding(.bottom, 32)
    }
}

struct DashboardColumns {
    let leftWidth: CGFloat
    let rightWidth: CGFloat
    let gap: CGFloat
}

struct DashboardHeading: View {
    let title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title).miFont(15, .semibold).frame(minHeight: 26)
            .accessibilityAddTraits(.isHeader)
    }
}

extension View {
    func card() -> some View { background(Color.card, in: RoundedRectangle(cornerRadius: 10)) }

    func dashboardSurface(_ color: Color) -> some View {
        padding(15).frame(maxWidth: .infinity, alignment: .leading)
            .background(color, in: RoundedRectangle(cornerRadius: 14))
    }
}

struct ReadingRow: View {
    @Environment(Library.self) private var store
    let reading: Reading
    var body: some View {
        if let at = store.shelf.locate(reading.volume) {
            let book = store.shelf.books[at.book]
            let volume = book.volumes[at.volume]
            HStack(spacing: 5) {
                Button { store.panel = .book(book.id) } label: {
                    Text(book.info.title).lineLimit(1).truncationMode(.tail)
                }.buttonStyle(.plain)
                Spacer(minLength: 0)
                Button("\(book.label(volume)) · P\(reading.page + 1)") {
                    store.open(volume, at: reading.page)
                }.buttonStyle(.link).fixedSize()
                Text(Reading.duration(reading.seconds)).foregroundStyle(.secondary).fixedSize()
            }.miFont(11).frame(minHeight: 22)
        }
    }
}

struct Heatmap: View {
    let totals: [String: TimeInterval]
    let weeks: Int
    var year: Int?
    var selected: String?
    let select: (String) -> Void

    static func shade(_ seconds: TimeInterval) -> Color {
        seconds > 0 ? Color.boom.opacity(min(1, 0.24 + seconds / 3600)) : Color.secondary.opacity(0.13)
    }

    var body: some View {
        let calendar = Calendar.current
        let firstDay = year.flatMap { calendar.date(from: DateComponents(year: $0, month: 1, day: 1)) }
        let origin = calendar.dateInterval(of: .weekOfYear, for: firstDay ?? .now)!.start
        let start = firstDay == nil ? calendar.date(byAdding: .weekOfYear, value: 1 - weeks, to: origin)! : origin
        let edge: CGFloat = 12
        HStack(spacing: 2) {
            ForEach(0..<weeks, id: \.self) { week in
                VStack(spacing: 2) {
                    ForEach(0..<7, id: \.self) { row in
                        let date = calendar.date(byAdding: .day, value: week * 7 + row, to: start)!
                        let key = Reading.key(date)
                        let seconds = totals[key] ?? 0
                        let enabled = date <= .now && (year == nil || year == calendar.component(.year, from: date))
                        Button { select(key) } label: {
                            RoundedRectangle(cornerRadius: 2).fill(Self.shade(seconds))
                                .frame(width: edge, height: edge)
                                .overlay { if selected == key { RoundedRectangle(cornerRadius: 2).stroke(Color.primary) } }
                        }
                        .buttonStyle(.plain).disabled(!enabled).opacity(enabled ? 1 : 0)
                        .accessibilityHidden(!enabled)
                        .accessibilityAddTraits(selected == key ? .isSelected : [])
                        .help(key + " · " + Reading.duration(seconds)).accessibilityLabel(key + " · " + Reading.duration(seconds))
                    }
                }
            }
        }.fixedSize()
    }
}
