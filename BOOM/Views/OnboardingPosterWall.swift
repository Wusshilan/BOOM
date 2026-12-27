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

    var ink: Color {
        switch self {
        case .shelf: Color(red: 0.60, green: 0.94, blue: 0.92)
        case .reader: Color(red: 1, green: 0.75, blue: 0.64)
        case .home: Color(red: 1, green: 0.84, blue: 0.40)
        }
    }
}

private struct ComicPoster: Codable, Identifiable {
    let id: String
    let title: String
    let url: URL

    static let catalog: [Self] = {
        guard let url = Bundle.main.url(forResource: "PosterCatalog", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([Self].self, from: data)) ?? []
    }()
}

struct OnboardingPosterWall: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var selection: OnboardingPoster
    @State private var featurePreview: OnboardingPoster?
    @State private var coverPreview: ComicPoster?
    @State private var leadingColumn: Int? = 0

    private let covers = ComicPoster.catalog
    private let coversPerColumn = 3
    private var columnCount: Int { (covers.count + coversPerColumn - 1) / coversPerColumn }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geometry in
                coverGallery(in: geometry.size)
                    .overlay(alignment: .bottomTrailing) {
                        HStack(spacing: 5) {
                            browseButton("chevron.left", label: "向左浏览海报", offset: -3)
                            browseButton("chevron.right", label: "向右浏览海报", offset: 3)
                        }
                        .padding(9)
                    }
            }
            .frame(minHeight: 214, maxHeight: 355)
            .background {
                ZStack {
                    LinearGradient(colors: [Color(red: 0.14, green: 0.15, blue: 0.24),
                                            Color(red: 0.25, green: 0.14, blue: 0.23)],
                                   startPoint: .topTrailing, endPoint: .bottomLeading)
                    RadialGradient(colors: [selection.ink.opacity(0.11), .clear], center: .center,
                                   startRadius: 0, endRadius: 290)
                }
            }
            .clipShape(.rect(topLeadingRadius: 20, topTrailingRadius: 20))

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 5) {
                    ForEach(OnboardingPoster.allCases) { feature in
                        Button { selection = feature } label: {
                            Text(feature.title).miFont(12, .semibold)
                                .padding(.horizontal, 9).padding(.vertical, 5)
                                .background(selection == feature ? Color.boom.opacity(0.14) : .clear, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selection == feature ? .isSelected : [])
                    }
                    Spacer(minLength: 0)
                    Button { featurePreview = selection } label: {
                        Label("看实机界面", systemImage: "arrow.up.left.and.arrow.down.right")
                            .miFont(12, .semibold).fixedSize()
                    }
                    .buttonStyle(.glassCapsule)
                }
                Text(selection.summary).miFont(12).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(13)
            .background(.regularMaterial)
            .clipShape(.rect(bottomLeadingRadius: 20, bottomTrailingRadius: 20))
        }
        .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(.primary.opacity(0.14)).allowsHitTesting(false) }
        .sheet(item: $featurePreview) { feature in
            VStack(alignment: .leading, spacing: 12) {
                previewTitle(feature.title) { featurePreview = nil }
                Image("Tour-\(feature.rawValue)").resizable().scaledToFit()
                    .clipShape(.rect(cornerRadius: 10))
                    .accessibilityLabel(feature.title)
            }
            .padding(18)
            .frame(width: 680)
        }
        .sheet(item: $coverPreview) { cover in
            VStack(alignment: .leading, spacing: 12) {
                previewTitle(LocalizedStringKey(cover.title)) { coverPreview = nil }
                Image("Poster-\(cover.id)").resizable().scaledToFit()
                    .frame(maxWidth: .infinity).frame(height: 340)
                    .accessibilityLabel(Text(verbatim: cover.title))
                Link("VIZ Media ↗", destination: cover.url).miFont(12)
            }
            .padding(18)
            .frame(width: 420)
        }
    }

    private func coverGallery(in size: CGSize) -> some View {
        let height = min(105, max(48, (size.height - 34) / CGFloat(coversPerColumn)))
        return ScrollView(.horizontal) {
            LazyHStack(alignment: .center, spacing: 10) {
                ForEach(0..<columnCount, id: \.self) { column in
                    galleryColumn(column, height: height)
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, 30)
            .frame(height: size.height)
        }
        .scrollPosition(id: $leadingColumn, anchor: .leading)
        .scrollIndicators(.hidden)
        .contentShape(Rectangle())
        .simultaneousGesture(DragGesture(minimumDistance: 16).onEnded { drag in
            let x = drag.translation.width
            guard abs(x) > max(24, abs(drag.translation.height)) else { return }
            move(x < 0 ? 3 : -3)
        })
        .onMoveCommand { direction in
            if direction == .left { move(-1) }
            if direction == .right { move(1) }
        }
    }

    private func galleryColumn(_ column: Int, height: CGFloat) -> some View {
        let first = column * coversPerColumn
        let last = min(first + coversPerColumn, covers.count)
        let size: [CGFloat] = [0.97, 1.02, 0.89, 1.03]
        let stagger: [CGFloat] = [-11, 9, -4, 14]
        let variant = column % size.count
        return VStack(spacing: 8) {
            ForEach(covers[first..<last]) { cover in
                coverButton(cover, height: height * size[variant])
            }
        }
        .rotationEffect(.degrees(-11))
        .offset(y: stagger[variant])
    }

    private func previewTitle(_ title: LocalizedStringKey, dismiss: @escaping () -> Void) -> some View {
        HStack {
            Text(title).miFont(18, .semibold).accessibilityAddTraits(.isHeader)
            Spacer()
            Button("完成", action: dismiss).keyboardShortcut(.cancelAction)
        }
    }

    private func coverButton(_ cover: ComicPoster, height: CGFloat) -> some View {
        Button { coverPreview = cover } label: {
            PosterCover(cover: cover, height: height)
        }
        .buttonStyle(.plain)
        .help(cover.title)
        .accessibilityLabel(Text(verbatim: cover.title))
    }

    private func browseButton(_ symbol: String, label: LocalizedStringKey, offset: Int) -> some View {
        Button { move(offset) } label: {
            Image(systemName: symbol).frame(width: 18, height: 18)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .accessibilityLabel(label)
        .disabled(columnCount < 2 || (offset < 0 && (leadingColumn ?? 0) == 0))
    }

    private func move(_ offset: Int) {
        guard columnCount > 0 else { return }
        let target = min(columnCount - 1, max(0, (leadingColumn ?? 0) + offset))
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.34)) { leadingColumn = target }
    }
}

private struct PosterCover: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false
    let cover: ComicPoster
    let height: CGFloat

    var body: some View {
        Image("Poster-\(cover.id)")
            .resizable().scaledToFit()
            .frame(width: height * 2 / 3, height: height)
            .background(.white.opacity(0.10))
            .clipShape(.rect(cornerRadius: 5))
            .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(.white.opacity(hovered ? 0.7 : 0.22)) }
            .scaleEffect(hovered && !reduceMotion ? 1.055 : 1)
            .rotation3DEffect(.degrees(hovered && !reduceMotion ? 8 : 0), axis: (x: 0.2, y: 1, z: 0))
            .onHover { hovering in
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.22)) { hovered = hovering }
            }
    }
}
