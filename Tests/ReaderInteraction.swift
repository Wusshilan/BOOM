// swiftc -parse-as-library BOOM/Library/Models.swift BOOM/Reader/{ReaderZoom,ReaderGestures,PageInput}.swift Tests/ReaderInteraction.swift -o /tmp/boom-reader-test && /tmp/boom-reader-test
import AppKit

@main
struct ReaderInteractionTests {
    @MainActor static func main() async throws {
        let decoder = JSONDecoder()
        let encoder = JSONEncoder()
        var shelf = try decoder.decode(Shelf.self, from: Data(#"{"books":[],"readings":[],"groups":[],"searches":[]}"#.utf8))
        let volumeID = UUID()
        shelf.setThought("第一行\n第二行", volume: volumeID, page: 2)
        shelf.setThought("另一页", volume: volumeID, page: 3)
        shelf = try decoder.decode(Shelf.self, from: encoder.encode(shelf))
        precondition(shelf.pageThoughts?[volumeID]?[2] == "第一行\n第二行")
        shelf.setThought(" \n", volume: volumeID, page: 2)
        precondition(shelf.pageThoughts?[volumeID] == [3: "另一页"])
        var book = Book(info: BookInfo(title: "Test"), volumes: [], rightToLeft: true)
        let legacy = try decoder.decode(Book.self, from: encoder.encode(book))
        precondition(legacy.pageDirection == nil && legacy.readingDirection == .rightToLeft)
        for (direction, vertical, forward): (PageDirection, Bool, Int) in [
            (.leftToRight, false, 1), (.rightToLeft, false, -1),
            (.topToBottom, true, 1), (.bottomToTop, true, -1)
        ] {
            book.readingDirection = direction
            let restored = try decoder.decode(Book.self, from: encoder.encode(book))
            precondition(restored.readingDirection == direction)
            precondition(direction.isVertical == vertical && direction.forward == forward)
            precondition(restored.rightToLeft == (direction != .leftToRight))
        }

        var closePinch = ReaderClosePinch()
        closePinch.begin(eligible: true)
        precondition(closePinch.update(magnification: -0.1) && !closePinch.shouldClose)
        precondition(closePinch.update(magnification: -0.15) && closePinch.shouldClose)
        closePinch.cancel()
        precondition(!closePinch.update(magnification: -0.3))
        closePinch.begin(eligible: false)
        precondition(!closePinch.update(magnification: -0.3))
        closePinch.begin(eligible: true)
        precondition(!closePinch.update(magnification: 0.1))
        precondition(!closePinch.update(magnification: -0.4))
        closePinch.begin(eligible: true)
        closePinch.cancel()
        precondition(!closePinch.update(magnification: -0.3))

        let windowSize = CGSize(width: 800, height: 600)
        let direct = ReaderTurnGesture(span: 1000, fromTrackpad: false, singleCurl: true)
        let drag = ReaderCurlGeometry.travel(progress: direct.fraction(400), span: 1000, crossSpan: 600,
                                             spread: false, corner: 1, crossTravel: 70)
        precondition(drag == CGSize(width: 400, height: -70))
        let reverse = ReaderCurlGeometry.travel(progress: 0.3, span: 1000, crossSpan: 600,
                                                spread: true, corner: 1, crossTravel: -45)
        precondition(reverse == CGSize(width: 300, height: 45))
        for spread in [false, true] {
            let gesture = ReaderTurnGesture(span: 1000, fromTrackpad: false, singleCurl: !spread)
            for distance: CGFloat in [0, 6, 100, 600, 790, 920, 1000, 850, 30, 0] {
                let travel = ReaderCurlGeometry.travel(progress: gesture.fraction(distance), span: 1000,
                                                       crossSpan: 600, spread: spread, corner: 0, crossTravel: 10)
                precondition(abs(travel.width - distance) < 0.001, "The tip must track the full stroke and reversal")
            }
            let end = ReaderCurlGeometry.travel(progress: 1, span: 1000, crossSpan: 600,
                                                spread: spread, corner: 1, crossTravel: 70)
            precondition(end.height == 0 && end.width == (spread ? 1000 : 2000))
        }
        let widePad = ReaderTurnGesture(span: 1600, fromTrackpad: true, singleCurl: false)
        let narrowPad = ReaderTurnGesture(span: 800, fromTrackpad: true, singleCurl: false)
        precondition(widePad.fraction(160) == narrowPad.fraction(160))
        precondition(widePad.fraction(-40) == 0 && widePad.fraction(2000) == 1)
        precondition(!ReaderTurnGesture.commits(distance: 55, speed: 30, dragSpan: 800))
        precondition(ReaderTurnGesture.commits(distance: 45, speed: 650, dragSpan: 800))
        precondition(ReaderTurnGesture.commits(distance: 220, speed: 0, dragSpan: 800))
        precondition(!ReaderTurnGesture.commits(distance: 300, speed: -400, dragSpan: 800))
        precondition(!ReaderTurnGesture.commits(distance: 80, speed: -400))
        var velocity = ReaderTurnVelocity()
        velocity.reset(at: 1)
        velocity.record(24, at: 1.016)
        precondition(velocity.value(at: 1.020) > 560)
        velocity.record(-8, at: 1.032)
        precondition(velocity.value(at: 1.032) < -220 && velocity.value(at: 1.20) == 0)
        precondition(ReaderHoldDragAxis.resolve(x: 5, y: 3) == nil)
        precondition(ReaderHoldDragAxis.resolve(x: 30, y: 28) == nil)
        precondition(ReaderHoldDragAxis.resolve(x: -30, y: 10) == .progress)
        precondition(ReaderHoldDragAxis.resolve(x: 8, y: -30) == .brightness)
        precondition(ReaderHoldDragAxis.resolve(x: -8, y: 30) == .brightness)
        precondition(ReaderBrightness.adjusted(from: 0.6, movement: -70, height: 600) > 0.6)
        precondition(ReaderBrightness.adjusted(from: 0.6, movement: 70, height: 600) < 0.6)
        precondition(ReaderBrightness.adjusted(from: 0.6, movement: -900, height: 600) == 1)
        precondition(ReaderBrightness.adjusted(from: 0.6, movement: 900, height: 600) == ReaderBrightness.range.lowerBound)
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

        let rightColumn = ReaderScrollColumn(viewportWidth: 800, widthFraction: 0.5, zoom: 1, alignment: .right)
        let widerColumn = ReaderScrollColumn(viewportWidth: 800, widthFraction: 0.75, zoom: 1, alignment: .right)
        precondition(rightColumn.pageWidth == 400 && rightColumn.contentWidth == 800)
        precondition(widerColumn.offset(CGPoint(x: 0, y: 600), from: rightColumn, around: .zero) == CGPoint(x: 0, y: 900))
        let expandedColumn = ReaderScrollColumn(viewportWidth: 800, widthFraction: 0.5, zoom: 3, alignment: .right)
        precondition(expandedColumn.contentWidth == 1200)
        precondition(expandedColumn.offset(.zero, from: rightColumn, around: CGPoint(x: 650, y: 0)).x == 100)
        precondition(expandedColumn.offset(.zero, from: rightColumn, around: CGPoint(x: 800, y: 0)).x == 400)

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

        view.events?.releasesTapImmediately = { abs($0.x - 400) < 100 }
        events.removeAll()
        view.mouseDown(with: mouse(.leftMouseDown, 400))
        view.mouseUp(with: mouse(.leftMouseUp, 400))
        precondition(events == ["down", "up"], "The toolbar click must release before the double-click timeout")

        events.removeAll()
        view.mouseDown(with: mouse(.leftMouseDown, 770))
        view.mouseUp(with: mouse(.leftMouseUp, 770))
        precondition(events == ["down"])
        view.mouseDown(with: mouse(.leftMouseDown, 770))
        view.mouseUp(with: mouse(.leftMouseUp, 770))
        precondition(events.last == "double" && !events.contains("up"))

        let firstTap = ReaderTap(point: focus, time: 10)
        precondition(firstTap.pairs(with: ReaderTap(point: focus, time: 10.25), within: 0.5))
        precondition(!firstTap.pairs(with: ReaderTap(point: focus, time: 10.75), within: 0.5))
        precondition(!firstTap.pairs(with: ReaderTap(point: .zero, time: 10.25), within: 0.5))

        var distances = [CGFloat]()
        var crossDistances = [CGFloat]()
        var crossReleases = [CGFloat]()
        var releases = [CGFloat]()
        var cancellations = 0
        view.events?.swipe = { gesture in
            switch gesture {
            case let .changed(distance, cross):
                distances.append(distance)
                crossDistances.append(cross)
            case let .ended(distance, cross, _):
                releases.append(distance)
                crossReleases.append(cross)
            case .cancelled: cancellations += 1
            }
            return true
        }
        var timestamp = UInt64(ProcessInfo.processInfo.systemUptime * 1_000_000_000)
        func trackpad(_ phase: CGScrollPhase? = nil, x: Int32 = 0, y: Int32 = 0,
                      momentum: CGMomentumScrollPhase = .none) -> NSEvent {
            let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                                wheel1: y, wheel2: x, wheel3: 0)!
            timestamp += 16_000_000
            event.timestamp = timestamp
            event.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase?.rawValue ?? 0))
            event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: Int64(momentum.rawValue))
            return NSEvent(cgEvent: event)!
        }
        events.removeAll()
        view.scrollWheel(with: trackpad(.began, x: -8, y: 2))
        precondition(distances == [-8] && events.isEmpty)
        view.scrollWheel(with: trackpad(.changed, x: -24, y: 4))
        view.scrollWheel(with: trackpad(.changed, x: 5, y: -3))
        view.scrollWheel(with: trackpad(.ended, y: 2))
        view.scrollWheel(with: trackpad(x: -70, momentum: .begin))
        precondition(distances == [-8, -32, -27] && releases.count == 1 && events.isEmpty)
        precondition(crossDistances == [2, 6, 3] && crossReleases == [5])
        view.scrollWheel(with: trackpad(.began, x: 12))
        view.scrollWheel(with: trackpad(.cancelled))
        precondition(distances.last == 12 && cancellations == 1 && releases.count == 1)
        view.scrollWheel(with: trackpad(.began, y: 10))
        view.scrollWheel(with: trackpad(.changed, x: 70))
        view.scrollWheel(with: trackpad(.ended))
        precondition(distances.count == 4 && releases.count == 1 && events == ["wheel", "wheel"])
        precondition(releases == [-27])

        view.scrollWheel(with: trackpad(.began, x: -6))
        view.scrollWheel(with: trackpad(.ended))
        precondition(distances.last == -6 && releases.last == -6)
        precondition(ReaderTurnGesture.commits(distance: -releases.last!))

        view.scrollWheel(with: trackpad(.began, x: -8))
        view.scrollWheel(with: trackpad(.ended, x: 7))
        precondition(releases.last == -1 && !ReaderTurnGesture.commits(distance: 1))
        precondition(!ReaderTurnGesture.commits(distance: -6))

        view.scrollWheel(with: trackpad(.began, x: 7))
        view.scrollWheel(with: trackpad(x: 24, momentum: .begin))
        view.scrollWheel(with: trackpad(.ended))
        precondition(releases == [-27, -6, -1, 7])

        // A following swipe can complete before its target page is ready to animate.
        view.events?.swipe = { gesture in
            if case let .ended(distance, _, _) = gesture { releases.append(distance); return true }
            return false
        }
        view.scrollWheel(with: trackpad(.began, x: 6))
        view.scrollWheel(with: trackpad(.ended))
        precondition(releases.last == 6 && releases.count == 5)

        var wheelTurns = 0
        view.events?.panOrTurn = { _, crossed in if crossed { wheelTurns += 1 } }
        view.scrollWheel(with: trackpad(.began, x: -80))
        view.scrollWheel(with: trackpad(.cancelled))
        precondition(wheelTurns == 0 && releases.count == 5, "A cancelled swipe must not trigger the wheel fallback")
        view.scrollWheel(with: trackpad(x: 70))
        precondition(wheelTurns == 1, "A physical wheel should still flip at its threshold")

        view.scrollWheel(with: trackpad(.began, x: 70))
        view.events?.generation += 1
        view.scrollWheel(with: trackpad(.changed, x: 10))
        view.scrollWheel(with: trackpad(.ended))
        precondition(releases.count == 5, "A resize or focus change must discard the rest of the swipe")

        var bookmarkPulls = 0
        var thoughtPulls = 0
        var bookmarkDistances = [CGFloat]()
        var bookmarkCancellations = 0
        view.events?.pullBookmark = { pull, _ in
            switch pull {
            case let .changed(distance): bookmarkDistances.append(distance)
            case let .ended(distance):
                let action = ReaderBookmarkGesture.Action(distance: distance)
                if ReaderBookmarkGesture.commits(distance * action.direction) {
                    if action == .bookmark { bookmarkPulls += 1 }
                    else { thoughtPulls += 1 }
                }
            case .cancelled: bookmarkCancellations += 1
            }
            return true
        }
        view.scrollWheel(with: trackpad(.began, y: 22))
        view.scrollWheel(with: trackpad(.changed, y: 30))
        precondition(bookmarkDistances == [22, 52] && bookmarkPulls == 0)
        view.scrollWheel(with: trackpad(.ended))
        view.scrollWheel(with: trackpad(y: 80, momentum: .begin))
        precondition(bookmarkPulls == 1 && releases.count == 5)

        for (distance, phase): (Int32, CGScrollPhase) in [(47, .ended), (-70, .ended), (70, .cancelled)] {
            view.scrollWheel(with: trackpad(.began, y: distance))
            view.scrollWheel(with: trackpad(phase))
        }
        precondition(bookmarkPulls == 1 && thoughtPulls == 1 && bookmarkCancellations == 1)
        view.scrollWheel(with: trackpad(.began, y: 70))
        view.scrollWheel(with: trackpad(.changed, y: -65))
        view.scrollWheel(with: trackpad(.ended))
        precondition(Array(bookmarkDistances.suffix(2)) == [70, 5] && bookmarkPulls == 1)
        precondition(!ReaderBookmarkGesture.starts(CGSize(width: 60, height: 50)))
        precondition(ReaderBookmarkGesture.starts(CGSize(width: 5, height: -50)))
        precondition(ReaderBookmarkGesture.Action(distance: 50) == .bookmark)
        precondition(ReaderBookmarkGesture.Action(distance: -50) == .thought)
        precondition(ReaderBookmarkGesture.page(at: 299, in: [(3, 300), (2, 500)]) == 3)
        precondition(ReaderBookmarkGesture.page(at: 300, in: [(3, 300), (2, 500)]) == 2)
        precondition(ReaderBookmarkGesture.offset(30) == 30 && ReaderBookmarkGesture.offset(-5) == 0)

        view.events?.verticalTurning = true
        view.events?.swipe = { gesture in
            if case let .ended(distance, _, _) = gesture { releases.append(distance) }
            return true
        }
        for distance: Int32 in [-30, 30] {
            view.scrollWheel(with: trackpad(.began, y: distance))
            view.scrollWheel(with: trackpad(.changed, y: distance))
            view.scrollWheel(with: trackpad(.ended))
            view.scrollWheel(with: trackpad(y: distance, momentum: .begin))
        }
        view.scrollWheel(with: trackpad(.began, x: 10))
        view.scrollWheel(with: trackpad(.changed, y: 60))
        view.scrollWheel(with: trackpad(.ended))
        precondition(Array(releases.suffix(2)) == [-60, 60] && releases.count == 7 && bookmarkPulls == 1)
        print("Reader interaction and four reading directions passed.")
    }
}
