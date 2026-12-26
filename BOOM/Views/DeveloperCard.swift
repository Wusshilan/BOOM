import SwiftUI

struct DeveloperCard: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pointer: CGPoint?

    private let artwork = CGSize(width: 400, height: 238)
    private let scale: CGFloat = 2.0 / 3.0
    private var size: CGSize {
        CGSize(width: artwork.width * scale, height: artwork.height * scale)
    }

    var body: some View {
        // Track a stationary rectangle so the tilted edges don't trigger hover exits.
        Color.clear
            .frame(width: size.width, height: size.height)
            .overlay {
                CardFace(light: pointer ?? .zero, intensity: pointer == nil ? 0 : 1)
                    .frame(width: artwork.width, height: artwork.height)
                    .scaleEffect(scale)
                    .allowsHitTesting(false)
                    .animation(motion, value: pointer)
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let point): track(point)
                case .ended: pointer = nil
                }
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { track($0.location) }
                    .onEnded { _ in pointer = nil }
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Identity Card, Ryan Gee, Designer / AIGC Developer")
    }

    private var motion: Animation? {
        guard !reduceMotion else { return nil }
        return pointer == nil ? .spring(duration: 0.43, bounce: 0.2)
                              : .interactiveSpring(response: 0.16, dampingFraction: 0.9)
    }

    private func track(_ point: CGPoint) {
        pointer = CGPoint(x: min(1, max(-1, 2 * point.x / size.width - 1)),
                          y: min(1, max(-1, 2 * point.y / size.height - 1)))
    }
}

private struct CardFace: View, Animatable {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var light: CGPoint
    var intensity: CGFloat

    private static let typeface: Font = {
        guard let url = Bundle.main.url(forResource: "SpaceMono-Regular", withExtension: "ttf"),
              let provider = CGDataProvider(url: url as CFURL),
              let font = CGFont(provider) else { return .custom("Menlo-Regular", fixedSize: 14) }
        return Font(CTFontCreateWithGraphicsFont(font, 14, nil, nil))
    }()

    var animatableData: AnimatablePair<CGPoint.AnimatableData, CGFloat> {
        get { AnimatablePair(light.animatableData, intensity) }
        set {
            light.animatableData = newValue.first
            intensity = newValue.second
        }
    }

    var body: some View {
        let outline = RoundedRectangle(cornerRadius: 19, style: .continuous)
        let tilt = reduceMotion ? CGPoint.zero : light
        ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(.white)
                .colorEffect(ShaderLibrary.identityFoil(.boundingRect, .float2(light),
                                                       .float(intensity), .float(scheme == .dark ? 1 : 0)))
            CardPortrait()
                .stroke(portraitInk, style: StrokeStyle(lineWidth: 4.1, lineCap: .round, lineJoin: .round))
                .frame(width: 120, height: 120)
                .shadow(color: .white.opacity(0.85), radius: 0.5, y: 0.8)
                .shadow(color: .indigo.opacity(0.28), radius: 1.1, y: -0.5)
                .offset(x: 42, y: 58)
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: "IDENTITY CARD")
                    .tracking(-0.6)
                    .foregroundStyle(Color(red: 0.06, green: 0.29, blue: 0.39))
                Text(verbatim: "RYAN GEE")
                    .padding(.top, 38)
                Text(verbatim: "DESIGNER /\nAIGC DEVELOPER")
                    .lineSpacing(1)
                    .padding(.top, 17)
            }
            .font(Self.typeface)
            .foregroundStyle(Color(red: 0.045, green: 0.14, blue: 0.18))
            .offset(x: 178, y: 19)
        }
        .clipShape(outline)
        .overlay(outline.strokeBorder(.linearGradient(colors: [.white.opacity(0.8), .clear, .white.opacity(0.7)],
                                                       startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1))
        .compositingGroup()
        .shadow(color: .black.opacity(0.12), radius: 2, y: 2)
        .shadow(color: .black.opacity(0.16), radius: 9, x: -tilt.x * 5, y: 7 - tilt.y * 4)
        .rotation3DEffect(.degrees(-tilt.y * 8), axis: (x: 1, y: 0, z: 0), perspective: 0.48)
        .rotation3DEffect(.degrees(tilt.x * 9), axis: (x: 0, y: 1, z: 0), perspective: 0.48)
    }

    private var portraitInk: LinearGradient {
        let shift = (light.x + light.y * 0.55) * 0.48
        let teal = Color(red: 0.01, green: 0.45 + intensity * 0.27, blue: 0.52 + intensity * 0.26)
        let blue = Color(red: 0.075, green: 0.32, blue: 0.65 + intensity * 0.22)
        let ink = Color(red: 0.035, green: 0.115, blue: 0.29)
        return LinearGradient(colors: [ink, teal, blue, ink, teal],
                              startPoint: UnitPoint(x: shift - 0.43, y: 0.27),
                              endPoint: UnitPoint(x: 1.4 + shift, y: 0.73))
    }
}

// An open, single-weight portrait drawn on a 120-point grid.
private struct CardPortrait: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        func move(_ x: CGFloat, _ y: CGFloat) { path.move(to: CGPoint(x: x, y: y)) }
        func line(_ x: CGFloat, _ y: CGFloat) { path.addLine(to: CGPoint(x: x, y: y)) }
        func curve(_ x: CGFloat, _ y: CGFloat, via a: CGFloat, _ b: CGFloat) {
            path.addQuadCurve(to: CGPoint(x: x, y: y), control: CGPoint(x: a, y: b))
        }

        move(13, 58)
        curve(8, 32, via: 4, 46)
        line(17, 34)
        curve(25, 13, via: 14, 21)
        line(26, 23)
        curve(58, 5, via: 35, 8)
        line(52, 15)
        curve(92, 9, via: 73, 3)
        line(83, 17)
        curve(111, 42, via: 109, 17)
        line(99, 36)
        line(103, 51)
        move(18, 51)
        line(24, 37)
        curve(65, 25, via: 50, 39)
        line(61, 35)
        curve(86, 26, via: 75, 35)
        line(91, 37)

        move(21, 63)
        curve(13, 78, via: 2, 53)
        line(21, 81)
        move(26, 82)
        curve(46, 106, via: 31, 98)
        move(57, 111)
        curve(82, 105, via: 69, 115)
        curve(100, 76, via: 99, 91)

        move(31, 46)
        curve(49, 44, via: 37, 41)
        move(78, 43)
        curve(93, 43, via: 86, 39)
        path.addEllipse(in: CGRect(x: 26, y: 52, width: 31, height: 26))
        path.addEllipse(in: CGRect(x: 72, y: 50, width: 30, height: 26))
        move(57, 61)
        curve(72, 60, via: 64, 57)
        move(26, 61)
        line(15, 57)
        move(102, 58)
        line(108, 55)
        move(44, 62)
        line(44, 66)
        move(86, 60)
        line(86, 64)
        move(63, 67)
        line(67, 79)
        line(60, 81)
        move(53, 90)
        curve(76, 88, via: 65, 98)
        return path
    }
}
