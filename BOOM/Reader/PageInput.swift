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
                speed = (p.x - previous.x) / (time - timestamp)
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
            if events?.doubleTapEnabled == true && !moved && hypot(p.x - pressOrigin.x, p.y - pressOrigin.y) < 7 {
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
            if wasActive { events?.cancel() }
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
            guard !inContact, events?.canInteract() == true else { return }
            if pendingTap != nil { abortContact() }
            let x = event.scrollingDeltaX
            let y = event.scrollingDeltaY
            if event.phase == .began || event.timestamp - lastScroll > 0.22 {
                wheel = 0
                didTurn = false
            }
            lastScroll = event.timestamp
            if event.momentumPhase.isEmpty && abs(x) > abs(y) {
                wheel += x
                if !didTurn && abs(wheel) > 46 {
                    events?.panOrTurn(CGSize(width: x, height: y), true)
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
