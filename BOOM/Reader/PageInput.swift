import SwiftUI

struct PageInput: NSViewRepresentable {
    var canInteract: () -> Bool
    var down: (CGPoint) -> Void
    var drag: (CGPoint) -> Void
    var up: (CGPoint, CGFloat) -> Void
    var cancel: () -> Void
    var magnify: (CGFloat, CGPoint) -> Void
    var panOrTurn: (CGSize, Bool) -> Void
    var key: (UInt16) -> Bool
    var doubleTapEnabled: Bool
    var holdToSeekEnabled: Bool
    var doubleTap: (CGPoint) -> Void
    var beginSeeking: (CGPoint) -> Bool
    var seek: (CGPoint) -> Void
    var endSeeking: (CGPoint) -> Void
    var verticalTurning = false
    var swipe: ((Swipe) -> Bool)? = nil
    var pullBookmark: ((BookmarkPull) -> Bool)? = nil

    enum BookmarkPull {
        case changed(distance: CGFloat)
        case ended(distance: CGFloat)
        case cancelled
    }

    enum Swipe {
        case changed(distance: CGFloat)
        case ended(distance: CGFloat, speed: CGFloat)
        case cancelled
    }

    func makeNSView(context: Context) -> InputView {
        let view = InputView()
        view.allowedTouchTypes = [.direct]
        view.events = self
        return view
    }

    func updateNSView(_ view: InputView, context: Context) { view.events = self }

    final class InputView: NSView {
        var events: PageInput?
        var previous = CGPoint.zero
        var timestamp = 0.0
        var speed: CGFloat = 0
        var distance: CGFloat?
        var lastDirect = -1.0
        var wheel: CGFloat = 0
        var didTurn = false
        var lastScroll = -1.0
        var inContact = false
        private var swipeDistance = CGSize.zero
        private var swipeSpeed: CGFloat = 0
        private var swipeClaimed = false
        private var bookmarkClaimed = false
        private var crossAxisScroll = false
        private var verticalTurning: Bool { events?.verticalTurning == true }
        private var pressOrigin = CGPoint.zero
        private var secondTap = false
        private var seeking = false
        private var moved = false
        private var hold: DispatchWorkItem?
        private var tap: DispatchWorkItem?
        private var pendingTap: (point: CGPoint, time: Double)?

        override var acceptsFirstResponder: Bool { true }
        override var isFlipped: Bool { true }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { window.makeFirstResponder(self) }
            else { abortContact() }
        }

        private func begin(_ p: CGPoint, _ time: Double) {
            guard events?.canInteract() == true else { return }
            cancelSwipe()
            window?.makeFirstResponder(self)
            hold?.cancel()
            secondTap = false
            if let pendingTap {
                secondTap = events?.doubleTapEnabled == true && time - pendingTap.time <= NSEvent.doubleClickInterval
                    && hypot(p.x - pendingTap.point.x, p.y - pendingTap.point.y) <= 18
                clearPendingTap()
                if secondTap { events?.cancel() }
                else { events?.up(pendingTap.point, 0) }
                guard events?.canInteract() == true else { return }
            }
            pressOrigin = p
            seeking = false
            moved = false
            previous = p
            timestamp = time
            speed = 0
            inContact = true
            events?.down(p)
            if events?.holdToSeekEnabled == true {
                let action = DispatchWorkItem { [weak self] in
                    guard let self, inContact, events?.canInteract() == true,
                          events?.holdToSeekEnabled == true else { return }
                    seeking = events?.beginSeeking(pressOrigin) == true
                }
                hold = action
                DispatchQueue.main.asyncAfter(deadline: .now() + ReaderGestures.holdDuration, execute: action)
            }
        }

        private func move(_ p: CGPoint, _ time: Double) {
            guard inContact else { return }
            if seeking { events?.seek(p); return }
            guard events?.canInteract() == true else { abortContact(); return }
            let travel = hypot(p.x - pressOrigin.x, p.y - pressOrigin.y)
            // Don't start a pan or a curl while this can still become a long press.
            if hold != nil {
                guard travel > ReaderGestures.holdTolerance else { return }
                hold?.cancel()
                hold = nil
            }
            if travel >= 5 { moved = true }
            if time > timestamp {
                let movement = verticalTurning ? p.y - previous.y : p.x - previous.x
                speed = movement / (time - timestamp)
                timestamp = time
                previous = p
            }
            events?.drag(p)
        }

        private func end(_ p: CGPoint, _ time: Double) {
            guard inContact else { return }
            inContact = false
            hold?.cancel()
            hold = nil
            if seeking {
                seeking = false
                events?.endSeeking(p)
                return
            }
            guard events?.canInteract() == true else { return }
            if events?.doubleTapEnabled == true && !moved &&
                hypot(p.x - pressOrigin.x, p.y - pressOrigin.y) < ReaderTurnGesture.activationDistance {
                if secondTap {
                    events?.cancel()
                    events?.doubleTap(p)
                } else {
                    pendingTap = (p, time)
                    let action = DispatchWorkItem { [weak self] in
                        guard let self, let pendingTap else { return }
                        clearPendingTap()
                        guard events?.canInteract() == true else { return }
                        events?.up(pendingTap.point, 0)
                    }
                    tap = action
                    DispatchQueue.main.asyncAfter(deadline: .now() + NSEvent.doubleClickInterval, execute: action)
                }
            } else {
                events?.up(p, time - timestamp > 0.10 ? 0 : speed)
            }
        }

        private func clearPendingTap() {
            tap?.cancel()
            tap = nil
            pendingTap = nil
        }

        private func abortContact() {
            let wasActive = inContact || pendingTap != nil
            hold?.cancel()
            hold = nil
            clearPendingTap()
            inContact = false
            seeking = false
            cancelSwipe()
            if wasActive { events?.cancel() }
        }

        private func cancelSwipe() {
            if swipeClaimed { _ = events?.swipe?(.cancelled) }
            swipeClaimed = false
            if bookmarkClaimed { _ = events?.pullBookmark?(.cancelled) }
            bookmarkClaimed = false
        }

        private func point(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

        override func mouseDown(with event: NSEvent) {
            guard event.timestamp - lastDirect > 0.25 else { return }
            begin(point(event), event.timestamp)
        }
        override func mouseDragged(with event: NSEvent) {
            if event.timestamp - lastDirect > 0.25 { move(point(event), event.timestamp) }
        }
        override func mouseUp(with event: NSEvent) {
            if event.timestamp - lastDirect > 0.25 { end(point(event), event.timestamp) }
        }
        override func keyDown(with event: NSEvent) {
            if events?.key(event.keyCode) != true { super.keyDown(with: event) }
        }

        override func magnify(with event: NSEvent) {
            guard !seeking, events?.canInteract() == true else { return }
            if event.phase == .began { abortContact(); events?.cancel() }
            events?.magnify(1 + event.magnification, point(event))
        }

        override func smartMagnify(with event: NSEvent) {
            guard !seeking, events?.canInteract() == true, events?.doubleTapEnabled == true else { return }
            abortContact()
            events?.doubleTap(point(event))
        }

        override func scrollWheel(with event: NSEvent) {
            guard !inContact, events?.canInteract() == true else { cancelSwipe(); return }
            if pendingTap != nil { abortContact() }
            let x = event.scrollingDeltaX
            let y = event.scrollingDeltaY
            let along = verticalTurning ? y : x
            let across = verticalTurning ? x : y
            let phase = event.phase
            let elapsed = event.timestamp - lastScroll
            if phase == .began || (phase.isEmpty && event.momentumPhase.isEmpty && elapsed > 0.22) {
                cancelSwipe()
                wheel = 0
                didTurn = false
                swipeDistance = .zero
                swipeSpeed = 0
                crossAxisScroll = false
            }
            if phase.contains(.cancelled) {
                cancelSwipe()
                swipeDistance = .zero
                return
            }
            if phase.contains(.ended) || event.momentumPhase == .began {
                if phase.contains(.ended) {
                    swipeDistance.width += along
                    swipeDistance.height += across
                }
                let distance = swipeDistance.width
                if bookmarkClaimed {
                    _ = events?.pullBookmark?(.ended(distance: swipeDistance.height))
                    bookmarkClaimed = false
                } else if swipeClaimed {
                    _ = events?.swipe?(.ended(distance: distance, speed: elapsed > 0.10 ? 0 : swipeSpeed))
                    swipeClaimed = false
                } else if !didTurn && !crossAxisScroll &&
                            ReaderTurnGesture.starts(along: abs(distance), across: swipeDistance.height) {
                    didTurn = events?.swipe?(.ended(distance: distance, speed: 0)) == true
                }
                swipeDistance = .zero
                if phase.contains(.ended) { return }
            }
            if !event.momentumPhase.isEmpty && didTurn { return }
            lastScroll = event.timestamp
            if event.hasPreciseScrollingDeltas, event.momentumPhase.isEmpty,
               phase == .began || phase == .changed {
                swipeDistance.width += along
                swipeDistance.height += across
                if elapsed > 0 && elapsed < 0.10 {
                    swipeSpeed = swipeSpeed * 0.45 + (along / elapsed) * 0.55
                }
                let distance = abs(swipeDistance.width)
                let crossDistance = abs(swipeDistance.height)
                if !swipeClaimed && crossDistance > 6 && crossDistance > distance { crossAxisScroll = true }
                if swipeClaimed || (!didTurn && !crossAxisScroll &&
                                    ReaderTurnGesture.starts(along: distance, across: crossDistance)) {
                    if events?.swipe?(.changed(distance: swipeDistance.width)) == true {
                        swipeClaimed = true
                        didTurn = true
                        return
                    }
                    if swipeClaimed { cancelSwipe(); return }
                }
                if crossAxisScroll {
                    if !verticalTurning, bookmarkClaimed || (!didTurn && ReaderBookmarkGesture.starts(swipeDistance)),
                       events?.pullBookmark?(.changed(distance: swipeDistance.height)) == true {
                        bookmarkClaimed = true
                        didTurn = true
                        return
                    }
                    if bookmarkClaimed { cancelSwipe(); return }
                    events?.panOrTurn(CGSize(width: x, height: y), false)
                    return
                }
            }
            if event.momentumPhase.isEmpty && abs(along) > abs(across) {
                wheel += along
                if !didTurn && abs(wheel) > 46 {
                    let delta = verticalTurning ? CGSize(width: x, height: wheel) : CGSize(width: wheel, height: y)
                    events?.panOrTurn(delta, true)
                    didTurn = true
                    return
                }
            }
            events?.panOrTurn(CGSize(width: x, height: y), false)
        }

        private func fingers(_ event: NSEvent) {
            lastDirect = event.timestamp
            let touches = event.touches(matching: .touching, in: self).filter { $0.type == .direct }
            if touches.count >= 2 {
                guard !seeking, events?.canInteract() == true else { return }
                abortContact()
                let points = touches.prefix(2).map { $0.location(in: self) }
                let next = max(1, hypot(points[0].x - points[1].x, points[0].y - points[1].y))
                let center = CGPoint(x: (points[0].x + points[1].x) / 2, y: (points[0].y + points[1].y) / 2)
                if let distance { events?.magnify(next / distance, center) } else { events?.cancel() }
                distance = next
            } else if let touch = touches.first, distance == nil {
                if touch.phase == .began { begin(touch.location(in: self), event.timestamp) }
                else { move(touch.location(in: self), event.timestamp) }
            } else if touches.isEmpty {
                if distance == nil {
                    let last = event.touches(matching: .ended, in: self).first?.location(in: self) ?? previous
                    end(last, event.timestamp)
                }
                distance = nil
            }
        }
        override func touchesBegan(with event: NSEvent) { fingers(event) }
        override func touchesMoved(with event: NSEvent) { fingers(event) }
        override func touchesEnded(with event: NSEvent) { fingers(event) }
        override func touchesCancelled(with event: NSEvent) {
            distance = nil
            abortContact()
        }
    }
}
