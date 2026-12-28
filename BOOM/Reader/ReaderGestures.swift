import SwiftUI

struct ReaderGestures: DynamicProperty {
    @AppStorage("readerDoubleTapZoom") var doubleTapZoom = true
    @AppStorage("readerHoldToSeek") var holdToSeek = true
    @AppStorage("readerHoldToAdjustBrightness") var holdToAdjustBrightness = true
    @AppStorage("readerThreeFingerPinchToClose") var pinchToClose = true

    static let holdDuration = 0.38
    static let holdTolerance: CGFloat = 8

    var holdDragEnabled: Bool { holdToSeek || holdToAdjustBrightness }
}

struct ReaderTap {
    let point: CGPoint
    let time: TimeInterval

    func pairs(with next: ReaderTap, within interval: TimeInterval) -> Bool {
        let elapsed = next.time - time
        return elapsed >= 0 && elapsed <= interval && hypot(next.point.x - point.x, next.point.y - point.y) <= 18
    }
}

struct ReaderGestureControls: View {
    private var gestures = ReaderGestures()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 16) {
                Toggle("双击放大／还原", isOn: gestures.$doubleTapZoom)
                Toggle("长按左右拖动进度", isOn: gestures.$holdToSeek)
            }
            Toggle("长按上下调整亮度", isOn: gestures.$holdToAdjustBrightness)
            Toggle("双指捏合关闭漫画", isOn: gestures.$pinchToClose)
        }
        .toggleStyle(.switch).controlSize(.small)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ReaderClosePinch {
    private var scale: CGFloat?

    mutating func begin(eligible: Bool) { scale = eligible ? 1 : nil }

    var progress: CGFloat { min(1, max(0, (1 - (scale ?? 1)) / 0.45)) }
    var shouldClose: Bool { (scale ?? 1) <= 0.78 }

    mutating func update(magnification: CGFloat) -> Bool {
        guard let scale else { return false }
        let next = scale * (1 + magnification)
        if next > 1.02 { cancel(); return false }
        self.scale = next
        return true
    }

    mutating func cancel() { scale = nil }
}

enum ReaderHoldDragAxis: Equatable {
    case progress, brightness

    static func resolve(x: CGFloat, y: CGFloat) -> Self? {
        let horizontal = abs(x)
        let vertical = abs(y)
        guard max(horizontal, vertical) >= ReaderGestures.holdTolerance else { return nil }
        if horizontal > vertical * 1.15 { return .progress }
        if vertical > horizontal * 1.15 { return .brightness }
        return nil
    }
}

enum ReaderBrightness {
    static let range = 0.25...1.0

    static func clamped(_ value: Double) -> Double {
        min(range.upperBound, max(range.lowerBound, value))
    }

    static func adjusted(from initial: Double, movement: CGFloat, height: CGFloat) -> Double {
        let span = min(440, max(180, height * 0.55))
        return clamped(initial - Double(movement / span) * (range.upperBound - range.lowerBound))
    }
}

struct ReaderTurnGesture {
    static let activationDistance: CGFloat = 6
    static let previewDistance: CGFloat = 3

    let fromTrackpad: Bool
    let travel: CGFloat
    let crossScale: CGFloat

    init(span: CGFloat, fromTrackpad: Bool, singleCurl: Bool) {
        self.fromTrackpad = fromTrackpad
        // A trackpad has a fixed physical stroke even in a full-screen reader.
        let span = max(1, span)
        let stroke = fromTrackpad ? min(span, 480) : span
        crossScale = span / stroke
        // The back of a single sheet still has to clear the opposite edge
        // after the grabbed tip has traversed the viewport.
        travel = stroke * (singleCurl ? 2 : 1)
    }

    static func starts(along: CGFloat, across: CGFloat) -> Bool {
        along >= activationDistance && along > abs(across)
    }

    func fraction(_ distance: CGFloat) -> CGFloat {
        min(1, max(0, distance / travel))
    }

    static func commits(distance: CGFloat, speed: CGFloat = 0, dragSpan: CGFloat? = nil) -> Bool {
        guard distance >= activationDistance, speed > -220 else { return false }
        // A short, deliberate two-finger swipe should still turn one page.
        guard let dragSpan else { return true }
        let threshold = min(240, dragSpan * 0.25)
        return distance >= threshold || speed >= 560 || distance + speed * 0.14 >= threshold
    }
}

struct ReaderTurnVelocity {
    private var time: TimeInterval?
    private var speed: CGFloat = 0

    mutating func reset(at timestamp: TimeInterval? = nil) {
        time = timestamp
        speed = 0
    }

    mutating func record(_ delta: CGFloat, at timestamp: TimeInterval) {
        defer { time = timestamp }
        guard let time, timestamp > time, timestamp - time <= 0.1 else {
            speed = 0
            return
        }
        let elapsed = timestamp - time
        let sample = delta / max(1.0 / 240, elapsed)
        // Change direction immediately. Smooth only the speed used on release.
        let weight = sample * speed < 0 ? 1 : 1 - exp(-elapsed / 0.018)
        speed += (sample - speed) * weight
    }

    func value(at timestamp: TimeInterval) -> CGFloat {
        guard let time, timestamp - time <= 0.1 else { return 0 }
        return speed
    }
}

enum ReaderCurlGeometry {
    static func travel(progress: CGFloat, span: CGFloat, crossSpan: CGFloat, spread: Bool,
                       corner: CGFloat, crossTravel: CGFloat?) -> CGSize {
        let t = min(1, max(0, progress))
        let length = span * (spread ? 1 : 2)
        let along = length * t
        let run = min(along, length - along)
        let limit = min(run * 0.55, crossSpan * 0.25)
        guard let crossTravel else {
            return CGSize(width: along, height: corner * limit * sin(.pi * t))
        }
        // Pivot at the grab height. Near either end of the turn, a single
        // point of perpendicular motion must not swing the far corner wide.
        let overhang = crossSpan * (1 + (crossTravel > 0 ? corner : -corner)) / 2
        let tilt = min(limit, along * run / max(1, 3 * overhang))
        let cross = min(tilt, max(-tilt, -crossTravel))
        return CGSize(width: along, height: cross)
    }
}

enum ReaderBookmarkGesture {
    static let pullDistance: CGFloat = 48

    enum Action {
        case bookmark, thought

        init(distance: CGFloat) { self = distance < 0 ? .thought : .bookmark }

        var direction: CGFloat { self == .thought ? -1 : 1 }
    }

    static func starts(_ translation: CGSize) -> Bool {
        ReaderTurnGesture.starts(along: abs(translation.height), across: translation.width)
    }

    static func commits(_ distance: CGFloat) -> Bool {
        distance >= pullDistance
    }

    static func offset(_ distance: CGFloat) -> CGFloat {
        let distance = max(0, distance)
        let excess = max(0, distance - pullDistance)
        return min(distance, pullDistance) + 64 * excess / (excess + 96)
    }

    static func page(at x: CGFloat, in pages: [(index: Int, width: CGFloat)]) -> Int? {
        var edge: CGFloat = 0
        for page in pages {
            edge += page.width
            if x < edge { return page.index }
        }
        return pages.last?.index
    }
}

enum ReaderProgressPosition {
    static func page(at x: CGFloat, width: CGFloat, count: Int, rightToLeft: Bool) -> Int {
        let position = min(1, max(0, x / max(1, width)))
        return Int(((rightToLeft ? 1 - position : position) * CGFloat(max(0, count - 1))).rounded())
    }

    static func x(for page: Int, width: CGFloat, count: Int, rightToLeft: Bool) -> CGFloat {
        let fraction = min(1, max(0, CGFloat(page) / CGFloat(max(1, count - 1))))
        return (rightToLeft ? 1 - fraction : fraction) * max(0, width)
    }

    static func draggedPage(at x: CGFloat, from origin: CGFloat, start: Int, width: CGFloat,
                            count: Int, rightToLeft: Bool) -> Int {
        let width = max(1, width)
        let last = max(0, count - 1)
        let start = min(last, max(0, start))
        let point = min(width, max(0, rightToLeft ? width - x : x))
        let anchor = min(width, max(0, rightToLeft ? width - origin : origin))
        let travel = point - anchor
        let pages = travel >= 0 ? last - start : start
        let distance = travel >= 0 ? width - anchor : anchor
        let destination = start + Int((travel / max(1, distance) * CGFloat(pages)).rounded())
        return min(last, max(0, destination))
    }
}
