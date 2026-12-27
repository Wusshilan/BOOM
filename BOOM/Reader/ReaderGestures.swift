import SwiftUI

struct ReaderGestures: DynamicProperty {
    @AppStorage("readerDoubleTapZoom") var doubleTapZoom = true
    @AppStorage("readerHoldToSeek") var holdToSeek = true
    @AppStorage("readerHoldToAdjustBrightness") var holdToAdjustBrightness = true

    static let holdDuration = 0.38
    static let holdTolerance: CGFloat = 8

    var holdDragEnabled: Bool { holdToSeek || holdToAdjustBrightness }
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
        }
        .toggleStyle(.switch).controlSize(.small)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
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

enum ReaderTurnGesture {
    static let activationDistance: CGFloat = 6

    static func starts(along: CGFloat, across: CGFloat) -> Bool {
        along >= activationDistance && along > abs(across)
    }

    static func commits(distance: CGFloat) -> Bool {
        // Once a swipe starts, only returning close to the origin cancels it.
        distance >= activationDistance * 0.5
    }
}

enum ReaderCurlGeometry {
    static func travel(progress: CGFloat, span: CGFloat, crossSpan: CGFloat, spread: Bool,
                       corner: CGFloat, crossTravel: CGFloat?) -> CGSize {
        let t = min(1, max(0, progress))
        let finish = max(0, (t - 0.60) / 0.40)
        // Keep the tip on the gesture's trajectory until the sheet needs to clear the far edge.
        let along = span * (spread ? t : t + finish * finish * finish)
        let taper = min(1, (1 - t) / 0.30)
        let limit = min(along * 0.78, crossSpan * 0.25) * taper
        let cross = crossTravel.map { min(limit, max(-limit, -$0)) } ?? corner * limit * taper
        return CGSize(width: along, height: cross)
    }
}

enum ReaderBookmarkGesture {
    static let pullDistance: CGFloat = 48

    static func starts(_ translation: CGSize) -> Bool {
        ReaderTurnGesture.starts(along: translation.height, across: translation.width)
    }

    static func commits(_ distance: CGFloat) -> Bool {
        distance >= pullDistance
    }

    static func offset(_ distance: CGFloat) -> CGFloat {
        let distance = max(0, distance)
        let excess = max(0, distance - pullDistance)
        return min(distance, pullDistance) + 64 * excess / (excess + 96)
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
