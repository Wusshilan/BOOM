import SwiftUI

@Observable final class PageTurnProgress {
    var value: CGFloat = 0
    var curlCrossTravel: CGFloat?
}

/// Each layer includes its background and fills the reading area, regardless
/// of the scan's aspect ratio or position inside the sheet.
struct PageTurn<Current: View, Target: View>: View {
    let style: PageAnimation
    let size: CGSize
    let progress: PageTurnProgress
    let side: CGFloat
    let corner: CGFloat
    let spread: Bool
    let vertical: Bool
    let page: Int
    private let current: Current
    private let target: Target

    init(style: PageAnimation, size: CGSize, progress: PageTurnProgress, side: CGFloat,
         corner: CGFloat, spread: Bool, vertical: Bool = false, page: Int = 0,
         @ViewBuilder current: () -> Current, @ViewBuilder target: () -> Target) {
        self.style = style
        self.size = size
        self.progress = progress
        self.side = side
        self.corner = corner
        self.spread = spread
        self.vertical = vertical
        self.page = page
        self.current = current()
        self.target = target()
    }

    var body: some View {
        let t = min(1, max(0, progress.value))
        let span = vertical ? size.height : size.width
        let incoming = side * span * (1 - t)
        ZStack {
            switch style {
            case .none:
                if t < 1 { current } else { target }
            case .slide:
                current.offset(translation(-side * span * t))
                target.offset(translation(incoming))
            case .cover:
                current.overlay(Color.black.opacity(0.12 * t))
                target
                    .overlay(alignment: vertical ? (side > 0 ? .top : .bottom) : (side > 0 ? .leading : .trailing)) {
                        let width = min(36, span * 0.05)
                        LinearGradient(colors: [.black.opacity(0.26), .clear],
                                       startPoint: vertical ? (side > 0 ? .bottom : .top) : (side > 0 ? .trailing : .leading),
                                       endPoint: vertical ? (side > 0 ? .top : .bottom) : (side > 0 ? .leading : .trailing))
                            .frame(width: vertical ? nil : width, height: vertical ? width : nil)
                            .offset(translation(-side * width))
                            .opacity(min(1, t * 10))
                    }
                    .offset(translation(incoming))
            case .fade:
                current
                target.opacity(t)
            case .curl:
                CurlLayers(fold: PaperFold(size: size, progress: t, side: side, corner: corner,
                                           spread: spread && !vertical, vertical: vertical,
                                           crossTravel: progress.curlCrossTravel),
                           page: page, current: current, target: target)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .allowsHitTesting(false)
    }

    private func translation(_ distance: CGFloat) -> CGSize {
        vertical ? CGSize(width: 0, height: distance) : CGSize(width: distance, height: 0)
    }
}

private struct CurlLayers<Current: View, Target: View>: View, Animatable {
    var fold: PaperFold
    let page: Int
    let current: Current
    let target: Target
    private var paper = PaperStyle()

    var animatableData: CGFloat {
        get { fold.progress }
        set { fold.progress = newValue }
    }

    var body: some View {
        ZStack {
            target
            current.layerEffect(fold.shader(verso: false, page: page, paper: paper), maxSampleOffset: fold.size)
            if fold.spread {
                // Keep both textured halves available when sampling across the spine.
                target.drawingGroup().layerEffect(fold.shader(verso: true, page: page, paper: paper), maxSampleOffset: fold.size)
            }
        }
    }
}

/// A cylindrical bend with a flat free end. Unrolling the cylinder consumes πr
/// points of paper. The tangent is therefore (travel + πr)/2 from the corner.
private struct PaperFold {
    let size: CGSize
    var progress: CGFloat
    let side: CGFloat
    let corner: CGFloat
    let spread: Bool
    let vertical: Bool
    let crossTravel: CGFloat?

    func shader(verso: Bool, page: Int, paper: PaperStyle) -> Shader {
        let t = progress
        let foldSize = vertical ? CGSize(width: size.height, height: size.width) : size
        let width = foldSize.width
        // Single pages eventually clear the other edge. A spread turns one
        // leaf only and its reverse lands on the opposite half of the spread.
        let movement = ReaderCurlGeometry.travel(progress: t, span: width, crossSpan: foldSize.height,
                                                 spread: spread, corner: corner, crossTravel: crossTravel)
        let dx = movement.width
        let dy = movement.height
        let travel = max(0.0001, hypot(dx, dy))
        let nx = dx / travel
        let ny = dy / travel
        let radius = min(64, width * 0.065) * sin(.pi * t)
        // The bend must leave room for both the lifted corner and the spine.
        let room = (spread ? width : 2 * width) * nx - travel
        let r = max(0.001, min(radius, travel / .pi, room / .pi))
        return ShaderLibrary.paper(.float2(foldSize), .float(t), .float(side),
                                   .float4(side * nx, ny, r, (travel + .pi * r) / 2),
                                   .float(spread ? 1 : 0), .float(verso ? 1 : 0), .float(vertical ? 1 : 0),
                                   .float(Float(page)), paper.finish(), paper.texture.fibers)
    }
}
