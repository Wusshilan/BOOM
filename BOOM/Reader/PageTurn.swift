import SwiftUI

/// Each layer includes its background and fills the reading area, regardless
/// of the scan's aspect ratio or position inside the sheet.
struct PageTurn<Current: View, Target: View>: View, Animatable {
    let style: PageAnimation
    let size: CGSize
    var progress: CGFloat
    let side: CGFloat
    let corner: CGFloat
    let spread: Bool
    let page: Int
    private let current: Current
    private let target: Target
    private var paper = PaperStyle()

    init(style: PageAnimation, size: CGSize, progress: CGFloat, side: CGFloat,
         corner: CGFloat, spread: Bool, page: Int = 0,
         @ViewBuilder current: () -> Current, @ViewBuilder target: () -> Target) {
        self.style = style
        self.size = size
        self.progress = progress
        self.side = side
        self.corner = corner
        self.spread = spread
        self.page = page
        self.current = current()
        self.target = target()
    }

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        let t = min(1, max(0, progress))
        let incomingX = side * size.width * (1 - t)
        ZStack {
            switch style {
            case .none:
                if t < 1 { current } else { target }
            case .slide:
                current.offset(x: -side * size.width * t)
                target.offset(x: incomingX)
            case .cover:
                current.overlay(Color.black.opacity(0.12 * t))
                target
                    .overlay(alignment: side > 0 ? .leading : .trailing) {
                        let width = min(36, size.width * 0.05)
                        LinearGradient(colors: [.black.opacity(0.26), .clear],
                                       startPoint: side > 0 ? .trailing : .leading,
                                       endPoint: side > 0 ? .leading : .trailing)
                            .frame(width: width)
                            .offset(x: -side * width)
                            .opacity(min(1, t * 10))
                    }
                    .offset(x: incomingX)
            case .fade:
                current
                target.opacity(t)
            case .curl:
                let fold = PaperFold(size: size, progress: t, side: side, corner: corner, spread: spread)
                target
                current.layerEffect(fold.shader(verso: false, page: page, paper: paper), maxSampleOffset: size)
                if spread {
                    // Flatten both textured halves before sampling across the spine.
                    // Otherwise SwiftUI can cull the hidden half of the reverse.
                    target.drawingGroup().layerEffect(fold.shader(verso: true, page: page, paper: paper), maxSampleOffset: size)
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .allowsHitTesting(false)
    }
}

/// A cylindrical bend with a flat free end. Unrolling the cylinder consumes πr
/// points of paper. The tangent is therefore (travel + πr)/2 from the corner.
private struct PaperFold {
    let size: CGSize
    let progress: CGFloat
    let side: CGFloat
    let corner: CGFloat
    let spread: Bool

    func shader(verso: Bool, page: Int, paper: PaperStyle) -> Shader {
        let t = progress
        let width = size.width
        // Single pages eventually clear the other edge. A spread turns one
        // leaf only and its reverse lands on the opposite half of the spread.
        let dx = width * (spread ? t : t + t * t * t)
        let reach = min(dx * 0.78 * (1 - t) * (1 - t), size.height * 0.25 * sin(.pi * sqrt(t)))
        let dy = min(1, max(-1, corner)) * reach
        let travel = max(0.0001, hypot(dx, dy))
        let nx = dx / travel
        let ny = dy / travel
        let radius = min(64, width * 0.065) * sin(.pi * t)
        // The bend must leave room for both the lifted corner and the spine.
        let room = (spread ? width : 2 * width) * nx - travel
        let r = max(0.001, min(radius, travel / .pi, room / .pi))
        return ShaderLibrary.paper(.float2(size), .float(t), .float(side),
                                   .float4(side * nx, ny, r, (travel + .pi * r) / 2),
                                   .float(spread ? 1 : 0), .float(verso ? 1 : 0),
                                   .float(Float(page)), paper.finish(), paper.texture.fibers)
    }
}
