import AppKit

/// Observes global mouse events so the overlay can react to clicks and movement
/// anywhere on the screen while remaining click-through. Callbacks receive the
/// raw global point (bottom-left origin); the AppDelegate routes it to the
/// overlay window that owns the clicked display.
final class MouseMonitor {
    enum MotionWakeMode: Equatable {
        case off
        case dragOnly
        case moveAndDrag
    }

    var onMouseDown: ((NSPoint) -> Void)?
    /// Left button released (used to end window-drag yield cleanly).
    var onLeftMouseUp: (() -> Void)?
    /// Right button click (button 2). Only fires when the panel toggle is on
    /// (the AppDelegate applies the toggle; the monitor just reports events).
    var onRightMouseDown: ((NSPoint) -> Void)?
    /// Middle button click (button 3).
    var onMiddleMouseDown: ((NSPoint) -> Void)?
    /// Held button dragging (wake signal for the render loop while idle).
    var onMouseDrag: (() -> Void)?
    /// Plain mouse move, no button (wake signal while idle when "always visible").
    var onMouseMove: (() -> Void)?
    /// Left press/drag inside BA Click EX's OWN windows (settings panel). Global
    /// monitors never see these, so window-drag yield uses a local monitor.
    var onLocalLeftMouseDown: ((NSPoint) -> Void)?
    var onLocalLeftMouseDragged: ((NSPoint) -> Void)?

    private var clickMonitor: Any?
    private var localMonitor: Any?
    private var motionMonitor: Any?
    private(set) var currentMotionWakeMode: MotionWakeMode = .off

    func start(motionWakeMode: MotionWakeMode = .moveAndDrag) {
        if clickMonitor == nil {
            clickMonitor = NSEvent.addGlobalMonitorForEvents(
                matching: [.leftMouseDown, .leftMouseUp, .rightMouseDown, .otherMouseDown]
            ) { [weak self] event in
                guard let self else { return }
                let point = NSEvent.mouseLocation
                switch event.type {
                case .leftMouseDown:
                    self.onMouseDown?(point)
                case .leftMouseUp:
                    self.onLeftMouseUp?()
                case .rightMouseDown:
                    self.onRightMouseDown?(point)
                case .otherMouseDown:
                    // .otherMouseDown covers buttons 3+; we only care about the
                    // middle button (buttonNumber == 2).
                    if event.buttonNumber == 2 {
                        self.onMiddleMouseDown?(point)
                    }
                default:
                    break
                }
            }
        }
        if localMonitor == nil {
            localMonitor = NSEvent.addLocalMonitorForEvents(
                matching: [.leftMouseDown, .leftMouseUp, .leftMouseDragged]
            ) { [weak self] event in
                guard let self else { return event }
                let point = NSEvent.mouseLocation
                switch event.type {
                case .leftMouseDown:
                    self.onLocalLeftMouseDown?(point)
                case .leftMouseUp:
                    self.onLeftMouseUp?()
                case .leftMouseDragged:
                    self.onLocalLeftMouseDragged?(point)
                default:
                    break
                }
                return event
            }
        }
        setMotionWakeMode(motionWakeMode)
    }

    func setMotionWakeMode(_ mode: MotionWakeMode) {
        guard mode != currentMotionWakeMode else { return }
        if let motionMonitor {
            NSEvent.removeMonitor(motionMonitor)
            self.motionMonitor = nil
        }
        currentMotionWakeMode = mode

        let mask: NSEvent.EventTypeMask
        switch mode {
        case .off:
            return
        case .dragOnly:
            mask = [.leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
        case .moveAndDrag:
            mask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
        }

        motionMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            guard let self else { return }
            switch event.type {
            case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
                self.onMouseDrag?()
            case .mouseMoved:
                self.onMouseMove?()
            default:
                break
            }
        }
    }

    func stop() {
        if let clickMonitor {
            NSEvent.removeMonitor(clickMonitor)
            self.clickMonitor = nil
        }
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
        setMotionWakeMode(.off)
    }

    deinit {
        stop()
    }
}
