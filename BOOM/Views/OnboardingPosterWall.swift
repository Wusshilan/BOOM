import SwiftUI

enum OnboardingPoster: String, CaseIterable, Identifiable {
    case shelf, reader, home

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .shelf: "书库"
        case .reader: "阅读器"
        case .home: "首页"
        }
    }

    var summary: LocalizedStringKey {
        switch self {
        case .shelf: "把同一部漫画的卷册整理在一起。手机和 Mac 连上同一网络，就能扫码传书。"
        case .reader: "拖动页角翻页，点击页码标记快速跳转，还能给当前页写下想法。"
        case .home: "从上次的位置接着读，在首页查看新入库的作品和阅读统计。"
        }
    }

    var publisherPage: URL {
        let address = switch self {
        case .shelf: "https://www.viz.com/manga-books/manga/one-piece-volume-1-0/product/139"
        case .reader: "https://www.viz.com/manga-books/manga/dragon-ball-volume-1-0/product/104"
        case .home: "https://www.viz.com/manga-books/manga/chainsaw-man-volume-1-0/product/6419/paperback"
        }
        return URL(string: address)!
    }

    var coverCredit: String {
        switch self {
        case .shelf: "ONE PIECE, Vol. 1 · VIZ Media"
        case .reader: "Dragon Ball, Vol. 1 · VIZ Media"
        case .home: "Chainsaw Man, Vol. 1 · VIZ Media"
        }
    }

    var ink: Color {
        switch self {
        case .shelf: Color(red: 0.60, green: 0.94, blue: 0.92)
        case .reader: Color(red: 1, green: 0.75, blue: 0.64)
        case .home: Color(red: 1, green: 0.84, blue: 0.40)
        }
    }
}

struct OnboardingPosterWall: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var selection: OnboardingPoster
    @State private var preview: OnboardingPoster?
    @FocusState private var focus: OnboardingPoster?

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geometry in
                let height = min(geometry.size.height - 37, geometry.size.width * 0.50)
                let width = min(height * 0.62, geometry.size.width * 0.28)
                HStack(spacing: max(12, width * 0.10)) {
                    ForEach(OnboardingPoster.allCases) { poster in
                        posterButton(poster, width: width, height: height)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { drag in
                    let x = drag.translation.width
                    guard abs(x) > max(32, abs(drag.translation.height)) else { return }
                    move(x < 0 ? 1 : -1)
                })
                .onMoveCommand { direction in
                    switch direction {
                    case .left: move(-1)
                    case .right: move(1)
                    default: break
                    }
                }
            }
            .frame(minHeight: 216, maxHeight: 385)
            .background {
                ZStack {
                    Color(red: 0.065, green: 0.085, blue: 0.135)
                    RadialGradient(colors: [selection.ink.opacity(0.23), .clear], center: .center,
                                   startRadius: 0, endRadius: 330)
                    Canvas { context, size in
                        var dots = Path()
                        for y in stride(from: 6, to: size.height, by: 8) {
                            for x in stride(from: 6, to: size.width, by: 8) {
                                dots.addEllipse(in: CGRect(x: x, y: y, width: 1.5, height: 1.5))
                            }
                        }
                        context.fill(dots, with: .color(.white.opacity(0.17)))
                    }
                    .allowsHitTesting(false)
                }
            }
            .clipShape(.rect(topLeadingRadius: 20, topTrailingRadius: 20))

            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(selection.title).miFont(16, .semibold)
                    Text(selection.summary).miFont(12).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button { preview = selection } label: {
                    Label("看实机界面", systemImage: "arrow.up.left.and.arrow.down.right")
                        .miFont(12, .semibold).fixedSize()
                }
                .buttonStyle(.glassCapsule)
            }
            .padding(15)
            .background(.regularMaterial)
            .clipShape(.rect(bottomLeadingRadius: 20, bottomTrailingRadius: 20))
        }
        .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(.primary.opacity(0.14)).allowsHitTesting(false) }
        .sheet(item: $preview) { poster in
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(poster.title).miFont(18, .semibold).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("完成") { preview = nil }.keyboardShortcut(.cancelAction)
                }
                Image("Tour-\(poster.rawValue)").resizable().scaledToFit()
                    .clipShape(.rect(cornerRadius: 10))
                    .accessibilityLabel(poster.title)
                Link(poster.coverCredit, destination: poster.publisherPage).miFont(11)
            }
            .padding(18)
            .frame(width: 680)
        }
    }

    private func posterButton(_ poster: OnboardingPoster, width: CGFloat, height: CGFloat) -> some View {
        let active = selection == poster
        return Button { select(poster) } label: {
            PosterCover(poster: poster, selected: active, width: width, height: height)
        }
        .buttonStyle(.plain)
        .focusable()
        .focused($focus, equals: poster)
        .accessibilityAddTraits(active ? .isSelected : [])
        .zIndex(active ? 1 : 0)
    }

    private func move(_ offset: Int) {
        let posters = OnboardingPoster.allCases
        guard let current = posters.firstIndex(of: selection) else { return }
        let next = posters[(current + offset + posters.count) % posters.count]
        select(next)
        if focus != nil { focus = next }
    }

    private func select(_ poster: OnboardingPoster) {
        withAnimation(reduceMotion ? nil : .spring(duration: 0.48, bounce: 0.22)) {
            selection = poster
        }
    }
}

private struct PosterCover: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pointer = CGPoint.zero
    @State private var hovered = false
    let poster: OnboardingPoster
    let selected: Bool
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        let outline = RoundedRectangle(cornerRadius: 9)
        let angle: Double = switch poster { case .shelf: -8; case .reader: 3; case .home: 8 }
        VStack(spacing: 0) {
            Image("Poster-\(poster.rawValue)")
                .resizable().scaledToFit()
                .frame(width: width - 8, height: height - 43)
                .clipped()
                .accessibilityHidden(true)
            HStack(spacing: 3) {
                Text(poster.title).miFont(14, .semibold).lineLimit(1).minimumScaleFactor(0.75)
                Spacer(minLength: 0)
                Image(systemName: selected ? "checkmark" : "arrow.up.right")
                    .font(.system(size: 10, weight: .bold)).accessibilityHidden(true)
            }
            .foregroundStyle(.black)
            .padding(.horizontal, 6)
            .frame(height: 35)
        }
        .padding(4)
        .background(poster.ink, in: outline)
        .clipShape(outline)
        .overlay { outline.strokeBorder(.black.opacity(0.48)) }
        .shadow(color: .black.opacity(0.54), radius: selected ? 11 : 6, x: 3, y: selected ? 10 : 6)
        .contentShape(outline)
        .rotationEffect(.degrees(reduceMotion || selected ? 0 : angle))
        .scaleEffect(reduceMotion ? 1 : selected ? 1.06 : 0.91)
        .offset(y: reduceMotion ? 0 : selected ? -3 : 5)
        .rotation3DEffect(.degrees(reduceMotion ? 0 : pointer.x * 13), axis: (x: 0, y: 1, z: 0))
        .rotation3DEffect(.degrees(reduceMotion ? 0 : pointer.y * -11), axis: (x: 1, y: 0, z: 0))
        .onContinuousHover { phase in
            guard !reduceMotion else { return }
            switch phase {
            case .active(let location):
                hovered = true
                pointer = CGPoint(x: location.x / width - 0.5, y: location.y / height - 0.5)
            case .ended:
                hovered = false
                withAnimation(.smooth(duration: 0.2)) { pointer = .zero }
            }
        }
        .brightness(hovered ? 0.035 : 0)
    }
}
