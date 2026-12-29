import SwiftUI

struct BookTitle: View {
    @Environment(\.typeScale) private var typeScale
    @AppStorage(Preferences.showComicImprintsKey) private var showComicImprints = true
    private static let brandScale: CGFloat = 2.0 / 3.0

    let info: BookInfo
    let size: CGFloat
    let maxLogoWidth: CGFloat
    var weight: Font.Weight = .regular

    var body: some View {
        let source = showComicImprints ? info.publicationDisplayName ?? "" : ""
        let brand = showComicImprints ? ComicBrand.find(for: info) : nil
        Group {
            if brand != nil || !source.isEmpty {
                let field = brand?.isPublisher == true ? "品牌" : "首发刊物／平台"
                let name = brand?.name ?? source
                HStack(spacing: 6) {
                    title
                    if let brand, let image = NSImage(named: "Brand-\(brand.id)"), image.size.height > 0, image.size.width > 0 {
                        logoView(image, aspectRatio: image.size.width / image.size.height)
                    } else if let brand {
                        Text(brand.badgeText).miFont(max(8, size * 0.56) * Self.brandScale, .semibold)
                            .lineLimit(1)
                            .padding(.horizontal, 4 * Self.brandScale).padding(.vertical, 2 * Self.brandScale)
                            .frame(maxWidth: maxLogoWidth * Self.brandScale).fixedSize()
                            .foregroundStyle(.secondary).background(.secondary.opacity(0.12), in: Capsule())
                            .accessibilityHidden(true)
                    } else {
                        Image(systemName: "globe").font(.system(size: size * typeScale))
                            .foregroundStyle(.secondary).accessibilityHidden(true)
                    }
                }
                .help("\(info.title) · \(field)：\(name)")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(info.title)，\(field)：\(name)")
            } else {
                title.help(info.title)
            }
        }
    }

    private var title: some View {
        Text(info.title).miFont(size, weight).lineLimit(1)
    }

    private func logoView(_ image: NSImage, aspectRatio: CGFloat) -> some View {
        let height = min(size * 1.15 * typeScale, maxLogoWidth / aspectRatio) * Self.brandScale
        return Image(nsImage: image)
            .resizable()
            .interpolation(.high)
            .frame(width: height * aspectRatio, height: height)
            .accessibilityHidden(true)
    }
}
