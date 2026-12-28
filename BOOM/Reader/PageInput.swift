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
    var generation = 0
    var swipe: ((Swipe) -> Bool)? = nil
    var pullBookmark: ((BookmarkPull, CGPoint) -> Bool)? = nil
    var releasesTapImmediately: (CGPoint) -> Bool = { _ in false }

    enum BookmarkPull {
        case changed(distance: CGFloat)
        case ended(distance: CGFloat)
        case cancelled
    }

    enum Swipe {
        case changed(distance: CGFloat, across: CGFloat)
        case ended(distance: CGFloat, across: CGFloat, speed: CGFloat)
        case cancelled
    }

    func makeNSView(context: Context) -> InputView {
        let view = InputView()
        view.allowedTouchTypes = [.direct, .indirect]
        view.events = self
        return view
    }

    func updateNSView(_ view: InputView, context: Context) { view.events = self }

    final class InputView: NSView {
        var events: PageInput?
        var previous = CGPoint.zero
        private var velocity = ReaderTurnVelocity()
        var distance: CGFloat?
        var lastDirect = -1.0
        var wheel: CGFloat = 0
        var didTurn = false
        var lastScroll = -1.0
        var inContact = false
        private var swipeDistance = CGSize.zero
        private var swipeGeneration: Int?
        private var swipeClaimed = false
        private var bookmarkClaimed = false
        private var scrollOrigin = CGPoint.zero
        private var crossAxisScroll = false
        private var verticalTurning: Bool { events?.verticalTurning == true }
        private var pressOrigin = CGPoint.zero
        private var secondTap = false
        private var seeking = false
        private var moved = false
        private var hold: DispatchWorkItem?
        private var tap: DispatchWorkItem?
        private var pendingTap: ReaderTap?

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
                secondTap = events?.doubleTapEnabled == true &&
                    pendingTap.pairs(with: ReaderTap(point: p, time: time), within: NSEvent.doubleClickInterval)
                clearPendingTap()
                if secondTap { events?.cancel() }
                else { events?.up(pendingTap.point, 0) }
                guard events?.canInteract() == true else { return }
            }
            pressOrigin = p
            seeking = false
            moved = false
            previous = p
            velocity.reset(at: time)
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
            velocity.record(verticalTurning ? p.y - previous.y : p.x - previous.x, at: time)
            previous = p
            let travel = hypot(p.x - pressOrigin.x, p.y - pressOrigin.y)
            // Preserve small long-press jitter, but claim a clear turn without
            // also waiting for the larger cross-axis hold tolerance.
            if hold != nil {
                let along = verticalTurning ? p.y - pressOrigin.y : p.x - pressOrigin.x
                guard abs(along) > ReaderTurnGesture.activationDistance || travel > ReaderGestures.holdTolerance else { return }
                hold?.cancel()
                hold = nil
            }
            if travel >= ReaderTurnGesture.activationDistance { moved = true }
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
                } else if events?.releasesTapImmediately(pressOrigin) == true {
                    events?.up(p, 0)
                } else {
                    pendingTap = ReaderTap(point: p, time: time)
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
                let finalDelta = verticalTurning ? p.y - previous.y : p.x - previous.x
                if finalDelta != 0 { velocity.record(finalDelta, at: time) }
                events?.up(p, velocity.value(at: time))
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
            if bookmarkClaimed { _ = events?.pullBookmark?(.cancelled, scrollOrigin) }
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
                swipeGeneration = events?.generation
                wheel = 0
                didTurn = false
                swipeDistance = .zero
                velocity.reset()
                crossAxisScroll = false
                scrollOrigin = point(event)
            }
            // A resize, focus change or new reading mode invalidates the
            // complete sequence, including an unclaimed swipe's final event.
            if let swipeGeneration, swipeGeneration != events?.generation,
               !phase.isEmpty || !event.momentumPhase.isEmpty {
                swipeClaimed = false
                bookmarkClaimed = false
                swipeDistance = .zero
                return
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
                    if along != 0 { velocity.record(along, at: event.timestamp) }
                }
                let distance = swipeDistance.width
                if bookmarkClaimed {
                    _ = events?.pullBookmark?(.ended(distance: swipeDistance.height), scrollOrigin)
                    bookmarkClaimed = false
                } else if swipeClaimed {
                    _ = events?.swipe?(.ended(distance: distance, across: swipeDistance.height,
                                              speed: velocity.value(at: event.timestamp)))
                    swipeClaimed = false
                } else if !didTurn && !crossAxisScroll &&
                            ReaderTurnGesture.starts(along: abs(distance), across: swipeDistance.height) {
                    didTurn = events?.swipe?(.ended(distance: distance, across: swipeDistance.height,
                                                   speed: velocity.value(at: event.timestamp))) == true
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
                velocity.record(along, at: event.timestamp)
                let distance = abs(swipeDistance.width)
                let crossDistance = abs(swipeDistance.height)
                if !swipeClaimed && crossDistance > 6 && crossDistance > distance { crossAxisScroll = true }
                let tracking = ReaderTurnGesture.starts(along: distance, across: crossDistance) ||
                    (distance >= ReaderTurnGesture.previewDistance && distance >= 2 * crossDistance)
                if swipeClaimed || (!didTurn && !crossAxisScroll && tracking) {
                    if events?.swipe?(.changed(distance: swipeDistance.width, across: swipeDistance.height)) == true {
                        swipeClaimed = true
                        didTurn = true
                        return
                    }
                    if swipeClaimed { cancelSwipe(); return }
                }
                if crossAxisScroll {
                    if !verticalTurning, bookmarkClaimed || (!didTurn && ReaderBookmarkGesture.starts(swipeDistance)),
                       events?.pullBookmark?(.changed(distance: swipeDistance.height), scrollOrigin) == true {
                        bookmarkClaimed = true
                        didTurn = true
                        return
                    }
                    if bookmarkClaimed { cancelSwipe(); return }
                    events?.panOrTurn(CGSize(width: x, height: y), false)
                    return
                }
            }
            // Phased trackpad input can still reverse or cancel, even when
            // animations are off or the destination has not finished loading.
            let wheelInput = phase.isEmpty || !event.hasPreciseScrollingDeltas || events?.swipe == nil
            if wheelInput && event.momentumPhase.isEmpty && abs(along) > abs(across) {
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
            guard event.touches(matching: .any, in: self).contains(where: { $0.type == .direct }) else { return }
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
            guard event.touches(matching: .any, in: self).contains(where: { $0.type == .direct }) else { return }
            distance = nil
            abortContact()
        }
    }
}

struct ReaderPinchInput: NSViewRepresentable {
    let canClose: () -> Bool
    let atMinimumZoom: () -> Bool
    let progress: (CGFloat) -> Void
    let close: () -> Void

    func makeNSView(context: Context) -> MonitorView { MonitorView() }

    func updateNSView(_ view: MonitorView, context: Context) {
        view.canClose = canClose
        view.atMinimumZoom = atMinimumZoom
        view.progress = progress
        view.close = close
    }

    final class MonitorView: NSView {
        var canClose: () -> Bool = { false }
        var atMinimumZoom: () -> Bool = { false }
        var progress: (CGFloat) -> Void = { _ in }
        var close: () -> Void = {}
        private var monitor: Any?
        private var pinch = ReaderClosePinch()

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            pinch.cancel()
            super.viewWillMove(toWindow: newWindow)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .magnify) { [weak self] event in
                guard let self else { return event }
                return self.handle(event)
            }
        }

        private func handle(_ event: NSEvent) -> NSEvent? {
            guard let window, event.window == nil || event.window === window else { return event }
            let point = event.window == nil ? window.mouseLocationOutsideOfEventStream : event.locationInWindow
            let eligible = window.isKeyWindow && bounds.contains(convert(point, from: nil)) && canClose()
            if !eligible || !event.phase.intersection([.ended, .cancelled]).isEmpty {
                let commit = eligible && event.phase.contains(.ended) && pinch.shouldClose
                let hadProgress = pinch.progress > 0
                pinch.cancel()
                if commit {
                    DispatchQueue.main.async { [weak self] in
                        guard let self, let window = self.window else { return }
                        if window.isKeyWindow && self.canClose() { self.close() }
                        else { self.progress(0) }
                    }
                } else if hadProgress { progress(0) }
                return event
            }
            if event.phase.contains(.began) { pinch.begin(eligible: atMinimumZoom()) }
            let previous = pinch.progress
            _ = pinch.update(magnification: event.magnification)
            if pinch.progress != previous { progress(pinch.progress) }
            return event
        }
    }
}
