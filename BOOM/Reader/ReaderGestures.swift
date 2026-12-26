import SwiftUI

struct ReaderGestures: DynamicProperty {
    @AppStorage("readerDoubleTapZoom") var doubleTapZoom = true
    @AppStorage("readerHoldToSeek") var holdToSeek = true

    static let holdDuration = 0.38
    static let holdTolerance: CGFloat = 8
}

struct ReaderGestureControls: View {
    private var gestures = ReaderGestures()

    var body: some View {
        HStack(spacing: 16) {
            Toggle("双击放大／还原", isOn: gestures.$doubleTapZoom)
            Toggle("长按拖动进度", isOn: gestures.$holdToSeek)
        }
        .toggleStyle(.switch).controlSize(.small)
        .frame(maxWidth: .infinity, alignment: .leading)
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
