import SwiftUI

@Observable final class PageTurnProgress {
    struct Position: Equatable {
        var fraction: CGFloat = 0
        var crossTravel: CGFloat?
    }

    var position = Position()

    func track(fraction: CGFloat, crossTravel: CGFloat?) {
        let next = Position(fraction: fraction, crossTravel: crossTravel)
        guard next != position else { return }
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        transaction.isContinuous = true
        withTransaction(transaction) { position = next }
    }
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
    let reverseImage: CGImage?
    private let current: Current
    private let target: Target

    init(style: PageAnimation, size: CGSize, progress: PageTurnProgress, side: CGFloat,
         corner: CGFloat, spread: Bool, vertical: Bool = false, page: Int = 0, reverseImage: CGImage? = nil,
         @ViewBuilder current: () -> Current, @ViewBuilder target: () -> Target) {
        self.style = style
        self.size = size
        self.progress = progress
        self.side = side
        self.corner = corner
        self.spread = spread
        self.vertical = vertical
        self.page = page
        self.reverseImage = reverseImage
        self.current = current()
        self.target = target()
    }

    var body: some View {
        let t = progress.position.fraction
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
                                           crossTravel: progress.position.crossTravel),
                           page: page, reverseImage: reverseImage, current: current, target: target)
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
    let reverseImage: CGImage?
    let current: Current
    let target: Target
    private var paper = PaperStyle()

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(fold.progress, fold.crossTravel ?? 0) }
        set {
            fold.progress = newValue.first
            if fold.crossTravel != nil { fold.crossTravel = newValue.second }
        }
    }

    var body: some View {
        let geometry = fold.geometry
        let sampling = fold.vertical ? CGSize(width: fold.size.width * 0.25, height: fold.size.height)
                                     : CGSize(width: fold.size.width, height: fold.size.height * 0.25)
        ZStack {
            if fold.spread && reverseImage == nil {
                // On a cache miss the live target supplies both faces.
                target.drawingGroup(opaque: true)
                    .layerEffect(fold.shader(geometry, pass: .back, page: page, paper: paper), maxSampleOffset: sampling)
            } else {
                target
            }
            // With the reverse supplied separately, the current layer only
            // samples the cylinder's front arc, at most (π/2 - 1) * 64 points.
            current.layerEffect(fold.shader(geometry, pass: reverseImage == nil ? .front : .both,
                                            page: page, paper: paper, reverse: reverseImage),
                                maxSampleOffset: fold.spread ? CGSize(width: 48, height: 48) : sampling)
        }
    }
}

/// A cylindrical bend with a flat free end. Unrolling the cylinder consumes πr
/// points of paper. The tangent is therefore (travel + πr)/2 from the corner.
struct PaperFold {
    // Matches FoldPass in Paper.metal.
    enum Pass: Int { case front, back, both }

    let size: CGSize
    var progress: CGFloat
    let side: CGFloat
    let corner: CGFloat
    let spread: Bool
    let vertical: Bool
    var crossTravel: CGFloat?

    var foldSize: CGSize { vertical ? CGSize(width: size.height, height: size.width) : size }

    var geometry: Shader.Argument {
        let t = min(1, max(0, progress))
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
        // The shader measures from the outer corner. Move its fold line so
        // the point grabbed along the edge follows the pointer at any height.
        let pivot = crossTravel == nil ? 0 : foldSize.height * (abs(ny) - corner * ny) / 2
        // The bend must leave room for both the lifted corner and the spine.
        let room = (spread ? width : 2 * width) * nx - travel - 2 * pivot
        let r = max(0.001, min(radius, travel / .pi, room / .pi))
        return .float4(side * nx, ny, r, (travel + .pi * r) / 2 + pivot)
    }

    func shader(_ geometry: Shader.Argument, pass: Pass, page: Int, paper: PaperStyle,
                reverse: CGImage? = nil) -> Shader {
        let texture = reverse.map { Shader.Argument.image(Image(decorative: $0, scale: 1)) } ?? paper.texture.fibers
        return ShaderLibrary.paper(.float2(foldSize), .float(progress), .float(side), geometry,
                                   .float(spread ? 1 : 0), .float(Float(pass.rawValue)), .float(vertical ? 1 : 0),
                                   .float(Float(page)), paper.finish(), texture)
    }

    static func prepare(size: CGSize, paper: PaperStyle) async {
        let fold = Self(size: size, progress: 0, side: 1, corner: 0, spread: false, vertical: false, crossTravel: nil)
        try? await fold.shader(fold.geometry, pass: .front, page: 0, paper: paper).compile(as: .layerEffect)
    }
}
