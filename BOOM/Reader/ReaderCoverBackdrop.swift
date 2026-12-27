import SwiftUI

enum CoverBlurTone: String, CaseIterable {
    case off, light, dark

    var title: String {
        switch self {
        case .off: "关闭"
        case .light: "明色调"
        case .dark: "暗色调"
        }
    }

    var scheme: ColorScheme? {
        switch self {
        case .off: nil
        case .light: .light
        case .dark: .dark
        }
    }

    var tint: Color {
        switch self {
        case .off: .clear
        case .light: .white.opacity(0.65)
        case .dark: Color(white: 0.06).opacity(0.72)
        }
    }
}

struct ReaderCoverBackdrop: View {
    let artwork: CGImage
    let tone: CoverBlurTone
    let paper: PaperStyle

    var body: some View {
        GeometryReader { geometry in
            let backdrop = Image(decorative: artwork, scale: 1).resizable().scaledToFill()
                .frame(width: geometry.size.width, height: geometry.size.height)
                .clipped()
                .blur(radius: 38, opaque: true)
                .overlay(tone.tint)
                .clipped()
            if paper.enabled {
                paper.backdrop(backdrop.drawingGroup(colorMode: .nonLinear))
            } else {
                backdrop
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
