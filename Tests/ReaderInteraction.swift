// swiftc -parse-as-library BOOM/Reader/{ReaderZoom,ReaderGestures,PageInput}.swift Tests/ReaderInteraction.swift -o /tmp/boom-reader-test && /tmp/boom-reader-test
import AppKit

@main
struct ReaderInteractionTests {
    @MainActor static func main() async throws {
        let windowSize = CGSize(width: 800, height: 600)
        let focus = CGPoint(x: 600, y: 180)
        for rtl in [true, false] {
            let layout = ReaderZoom(viewport: windowSize, image: CGSize(width: 1200, height: 900), rightToLeft: rtl)
            let start = CGSize(width: rtl ? 90 : -90, height: -60)
            let enlarged = layout.pan(start, from: 1, to: 2, around: focus)
            precondition(layout.pan(enlarged, from: 2, to: 1, around: focus) == start)
            precondition(layout.clamped(CGSize(width: 900, height: -900), at: 1) == CGSize(width: rtl ? 400 : 0, height: -300))
            let centered = layout.pan(start, from: 1, to: 2, around: CGPoint(x: 400, y: 300))
            precondition(centered.width == start.width * 2 + layout.origin.width)
            precondition(centered.height == start.height * 2 + layout.origin.height)
        }
        let narrow = ReaderZoom(viewport: windowSize, image: CGSize(width: 300, height: 600), rightToLeft: false)
        let pan = narrow.pan(.zero, from: 1, to: 2, around: focus)
        precondition(pan == CGSize(width: 0, height: 120))
        precondition(narrow.clamped(pan, at: 1) == .zero)
        let offset = CGPoint(x: 0, y: 3400)
        let zoomed = ReaderZoom.scrollOffset(offset, from: 1, to: 2, around: focus)
        precondition(zoomed == CGPoint(x: 600, y: 6980))
        precondition(ReaderZoom.scrollOffset(zoomed, from: 2, to: 1, around: focus) == offset)

        _ = NSApplication.shared
        let view = PageInput.InputView(frame: CGRect(origin: .zero, size: windowSize))
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = view
        var menu = true
        var seeking = false
        var events = [String]()
        view.events = PageInput(canInteract: { !menu && !seeking },
            down: { _ in events.append("down") }, drag: { _ in events.append("drag") },
            up: { _, _ in events.append("up") }, cancel: { events.append("cancel") },
            magnify: { _, _ in events.append("zoom") }, panOrTurn: { _, _ in events.append("wheel") },
            key: { _ in false }, doubleTapEnabled: true, holdToSeekEnabled: true,
            doubleTap: { _ in events.append("double") },
            beginSeeking: { _ in seeking = true; events.append("hold"); return true },
            seek: { _ in events.append("preview") },
            endSeeking: { _ in seeking = false; events.append("commit") })
        func mouse(_ type: NSEvent.EventType, _ x: CGFloat) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: 300), modifierFlags: [],
                               timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                               context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        }
        let wheel = NSEvent(cgEvent: CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                                            wheel1: 0, wheel2: 70, wheel3: 0)!)!
        view.mouseDown(with: mouse(.leftMouseDown, 770))
        view.mouseDragged(with: mouse(.leftMouseDragged, 500))
        view.mouseUp(with: mouse(.leftMouseUp, 500))
        view.scrollWheel(with: wheel)
        view.smartMagnify(with: mouse(.leftMouseDown, 500))
        precondition(events.isEmpty)

        menu = false
        view.mouseDown(with: mouse(.leftMouseDown, 770))
        view.mouseDragged(with: mouse(.leftMouseDragged, 764))
        try await Task.sleep(for: .seconds(ReaderGestures.holdDuration + 0.15))
        view.scrollWheel(with: wheel)
        view.smartMagnify(with: mouse(.leftMouseDown, 420))
        view.mouseDragged(with: mouse(.leftMouseDragged, 420))
        precondition(events == ["down", "hold", "preview"])
        view.mouseUp(with: mouse(.leftMouseUp, 420))
        precondition(events == ["down", "hold", "preview", "commit"] && !seeking)
        events.removeAll()
        view.mouseDown(with: mouse(.leftMouseDown, 770))
        view.mouseDragged(with: mouse(.leftMouseDragged, 640))
        view.mouseUp(with: mouse(.leftMouseUp, 640))
        view.scrollWheel(with: wheel)
        view.smartMagnify(with: mouse(.leftMouseDown, 640))
        precondition(events == ["down", "drag", "up", "wheel", "double"])
        print("Reader zoom, menu lock, long press and normal drag passed.")
    }
}
