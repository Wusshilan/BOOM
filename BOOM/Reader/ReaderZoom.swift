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

    static func scrollOffset(_ offset: CGPoint, from old: CGFloat, to new: CGFloat, around point: CGPoint) -> CGPoint {
        CGPoint(x: max(0, (offset.x + point.x) * new / old - point.x),
                y: max(0, (offset.y + point.y) * new / old - point.y))
    }
}
