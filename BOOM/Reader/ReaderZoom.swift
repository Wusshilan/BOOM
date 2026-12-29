import Foundation

struct ReaderZoom {
    let viewport: CGSize
    let image: CGSize
    let rightToLeft: Bool

    var origin: CGSize {
        let limit = limits(at: 1)
        return CGSize(width: rightToLeft ? -limit.width : limit.width, height: limit.height)
    }

    private func limits(at scale: CGFloat) -> CGSize {
        CGSize(width: max(0, (image.width * scale - viewport.width) / 2),
               height: max(0, (image.height * scale - viewport.height) / 2))
    }

    func clamped(_ pan: CGSize, at scale: CGFloat) -> CGSize {
        let limit = limits(at: scale)
        let start = origin
        return CGSize(width: min(limit.width, max(-limit.width, start.width + pan.width)) - start.width,
                      height: min(limit.height, max(-limit.height, start.height + pan.height)) - start.height)
    }

    // Keep the same point of the scan under the pointer until an edge is reached.
    func pan(_ pan: CGSize, from old: CGFloat, to new: CGFloat, around point: CGPoint) -> CGSize {
        let ratio = new / old
        let start = origin
        let dx = viewport.width / 2 + start.width + pan.width - point.x
        let dy = viewport.height / 2 + start.height + pan.height - point.y
        return clamped(CGSize(width: pan.width + dx * (ratio - 1),
                              height: pan.height + dy * (ratio - 1)), at: new)
    }

    static func scrollOffset(_ offset: CGPoint, from old: CGFloat, to new: CGFloat, around point: CGPoint,
                             fromInset: CGFloat = 0, toInset: CGFloat = 0) -> CGPoint {
        CGPoint(x: max(0, (offset.x + point.x - fromInset) * new / old - point.x + toInset),
                y: max(0, (offset.y + point.y) * new / old - point.y))
    }
}

enum ReaderScrollAlignment: String, CaseIterable {
    case left = "靠左", center = "居中", right = "靠右"

    var fraction: CGFloat {
        switch self {
        case .left: 0
        case .center: 0.5
        case .right: 1
        }
    }
}

struct ReaderScrollColumn {
    static let widthRange = 0.35...1.0
    static let defaultWidth = 0.8

    let viewportWidth: CGFloat
    let widthFraction: Double
    let zoom: CGFloat
    let alignment: ReaderScrollAlignment

    var pageWidth: CGFloat { max(1, viewportWidth * Self.clampedWidth(widthFraction) * zoom) }
    var contentWidth: CGFloat { max(viewportWidth, pageWidth) }
    private var leadingInset: CGFloat { (contentWidth - pageWidth) * alignment.fraction }

    static func clampedWidth(_ fraction: Double) -> Double {
        guard fraction.isFinite else { return defaultWidth }
        return min(widthRange.upperBound, max(widthRange.lowerBound, fraction))
    }

    func offset(_ offset: CGPoint, from previous: Self, around point: CGPoint) -> CGPoint {
        var next = ReaderZoom.scrollOffset(offset, from: previous.pageWidth, to: pageWidth, around: point,
                                           fromInset: previous.leadingInset, toInset: leadingInset)
        next.x = min(contentWidth - viewportWidth, next.x)
        return next
    }
}
