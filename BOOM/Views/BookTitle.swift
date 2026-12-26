import SwiftUI

struct BookTitle: View {
    @Environment(\.typeScale) private var typeScale

    let info: BookInfo
    let size: CGFloat
    let maxLogoWidth: CGFloat
    var weight: Font.Weight = .regular

    var body: some View {
        let source = info.firstPublication?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let brand = ComicBrand.find(for: info)
        Group {
            if brand != nil || !source.isEmpty {
                let field = brand?.isPublisher == true ? "出版社" : "首发来源"
                let name = brand?.name ?? source
                HStack(spacing: 6) {
                    title
                    if let brand, let image = NSImage(named: "Brand-\(brand.id)"), image.size.height > 0, image.size.width > 0 {
                        logoView(image, aspectRatio: image.size.width / image.size.height)
                    } else if let brand {
                        Text(brand.badgeText).miFont(max(8, size * 0.56), .semibold)
                            .lineLimit(1).padding(.horizontal, 4).padding(.vertical, 2)
                            .frame(maxWidth: maxLogoWidth).fixedSize()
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
        let height = min(size * 1.15 * typeScale, maxLogoWidth / aspectRatio)
        return Image(nsImage: image)
            .resizable()
            .interpolation(.high)
            .frame(width: height * aspectRatio, height: height)
            .accessibilityHidden(true)
    }
}
