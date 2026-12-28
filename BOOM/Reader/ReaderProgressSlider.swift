import SwiftUI

struct ReaderProgressSlider: View {
    let volume: Volume
    let page: Int
    let target: Int?
    let rightToLeft: Bool
    let select: (Int) -> Void
    let edit: (Bool) -> Void
    @State private var hovered: Int?

    var body: some View {
        GeometryReader { geo in
            let inset = min(10, geo.size.width / 2)
            let trackWidth = geo.size.width - 2 * inset
            Slider(value: Binding(get: { Double(target ?? page) }, set: { select(Int($0)) }),
                   in: 0...Double(max(1, volume.count - 1)), step: 1, onEditingChanged: edit)
                .frame(maxHeight: .infinity)
                .disabled(volume.count <= 1)
                .environment(\.layoutDirection, rightToLeft ? .rightToLeft : .leftToRight)
                .accessibilityLabel("翻到指定页")
                .accessibilityValue("第 \((target ?? page) + 1) 页，共 \(volume.count) 页")
                .onContinuousHover { phase in
                    switch phase {
                    case let .active(point):
                        hovered = ReaderProgressPosition.page(at: point.x - inset, width: trackWidth,
                                                               count: volume.count, rightToLeft: rightToLeft)
                    case .ended: hovered = nil
                    }
                }
                .overlay(alignment: .topLeading) {
                    if volume.count > 1, let preview = target ?? hovered {
                        let position = inset + ReaderProgressPosition.x(for: preview, width: trackWidth,
                                                                        count: volume.count, rightToLeft: rightToLeft)
                        let margin = min(62, geo.size.width / 2)
                        ReaderProgressPreview(volume: volume, page: preview)
                            .position(x: min(geo.size.width - margin, max(margin, position)), y: -80)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
        }.frame(height: 28)
            .onChange(of: volume.id) { hovered = nil }
    }
}

private struct ReaderProgressPreview: View {
    @Environment(Library.self) private var store
    let volume: Volume
    let page: Int
    @State private var image: CGImage?
    @State private var failed = false

    var body: some View {
        VStack(spacing: 5) {
            Group {
                if let image {
                    Image(decorative: image, scale: 1).resizable().scaledToFit()
                } else if failed {
                    Image(systemName: "photo").foregroundStyle(.secondary)
                } else {
                    ProgressView().controlSize(.small)
                }
            }.frame(width: 96, height: 108)
            Text("第 \(page + 1) 页").miFont(11, .medium).monospacedDigit()
        }
        .padding(8).boomGlassEffect(in: RoundedRectangle(cornerRadius: 13))
        .task(id: AIPageLocation(volume: volume.id, page: page)) {
            image = nil
            failed = false
            do {
                try await Task.sleep(for: .milliseconds(45))
                try await store.prepareCloudFile(volume)
                try Task.checkCancellation()
                let thumbnail = try await PageCache.shared.image(volume, page: page, pixels: 240)
                try Task.checkCancellation()
                image = thumbnail
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }
}
