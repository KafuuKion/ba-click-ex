import AppKit
import CoreGraphics
import Foundation
import IOKit
import QuartzCore

/// Polls system-wide GPU utilization (`IOAccelerator` -> `PerformanceStatistics`)
/// on a low-priority utility timer only while effects + high-load protection are active.
final class SystemGPUMonitor {
    static let pollIntervalSec: TimeInterval = 0.25

    var onSample: ((Int, Double) -> Void)?

    private let queue = DispatchQueue(label: "local.ba-click-ex.gpu-monitor", qos: .utility)
    private let lock = NSLock()
    private var timer: DispatchSourceTimer?
    private var acceleratorService: io_service_t = 0
    private var _latestUtilizationPercent: Int = 0
    private(set) var isRunning = false

    var latestUtilizationPercent: Int {
        lock.lock()
        defer { lock.unlock() }
        return _latestUtilizationPercent
    }

    deinit {
        stop()
    }

    static func parseUtilizationPercent(from stats: [String: Any]) -> Int? {
        let keys = ["Device Utilization %", "Renderer Utilization %"]
        var best: Int?
        for key in keys {
            if let num = stats[key] as? NSNumber {
                let clamped = min(max(num.intValue, 0), 100)
                best = best.map { max($0, clamped) } ?? clamped
            }
        }
        return best
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        let source = DispatchSource.makeTimerSource(queue: queue)
        source.schedule(
            deadline: .now(),
            repeating: Self.pollIntervalSec,
            leeway: .milliseconds(50)
        )
        source.setEventHandler { [weak self] in
            self?.sampleOnce()
        }
        timer = source
        source.resume()
    }

    func stop() {
        let wasRunning = isRunning
        isRunning = false
        timer?.cancel()
        timer = nil
        if wasRunning {
            queue.async { [weak self] in
                self?.releaseService()
            }
        }
        lock.lock()
        _latestUtilizationPercent = 0
        lock.unlock()
    }

    private func releaseService() {
        if acceleratorService != 0 {
            IOObjectRelease(acceleratorService)
            acceleratorService = 0
        }
    }

    private func ensureService() -> io_service_t {
        if acceleratorService == 0 {
            acceleratorService = IOServiceGetMatchingService(
                kIOMainPortDefault,
                IOServiceMatching("IOAccelerator")
            )
        }
        return acceleratorService
    }

    private func sampleOnce() {
        guard isRunning else { return }
        let service = ensureService()
        guard service != 0 else { return }
        guard let cfStats = IORegistryEntryCreateCFProperty(
            service,
            "PerformanceStatistics" as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() as? [String: Any] else {
            releaseService()
            return
        }
        guard let percent = Self.parseUtilizationPercent(from: cfStats) else { return }
        lock.lock()
        _latestUtilizationPercent = percent
        lock.unlock()
        let now = CACurrentMediaTime()
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isRunning else { return }
            self.onSample?(percent, now)
        }
    }
}

/// Detects when the user is actively moving or resizing any on-screen window
/// (including BA Click EX's own settings panel) so the full-screen transparent
/// overlay can yield (`orderOut`) without hindering WindowServer compositing.
/// Uses zero polling and requires no Screen Recording or Accessibility permission.
final class WindowDragDetector {
    var onWindowDragChanged: ((Bool) -> Void)?

    private let probeQueue = DispatchQueue(label: "local.ba-click-ex.window-drag", qos: .utility)
    private let lock = NSLock()
    private var sessionID: UInt64 = 0
    private var startPointNS: NSPoint = .zero
    private var latestPointNS: NSPoint = .zero
    private var startPointCG: CGPoint = .zero
    private var baselineBounds: [UInt32: CGRect]?
    private var lastProbedDistance: CGFloat = 0
    private var probeInFlight = false
    private var _isDraggingWindow = false

    var isDraggingWindow: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _isDraggingWindow
    }

    static func toCGPoint(_ nsPoint: NSPoint, primaryScreenHeight: CGFloat) -> CGPoint {
        CGPoint(x: nsPoint.x, y: primaryScreenHeight - nsPoint.y)
    }

    static func hasWindowMovedOrResized(
        startPointCG: CGPoint,
        before: [UInt32: CGRect],
        after: [UInt32: CGRect],
        edgeMargin: CGFloat = 14,
        minDelta: CGFloat = 2
    ) -> Bool {
        for (windowNumber, beforeRect) in before {
            let hitRect = beforeRect.insetBy(dx: -edgeMargin, dy: -edgeMargin)
            guard hitRect.contains(startPointCG),
                  let afterRect = after[windowNumber] else {
                continue
            }
            if abs(afterRect.origin.x - beforeRect.origin.x) >= minDelta
                || abs(afterRect.origin.y - beforeRect.origin.y) >= minDelta
                || abs(afterRect.size.width - beforeRect.size.width) >= minDelta
                || abs(afterRect.size.height - beforeRect.size.height) >= minDelta {
                return true
            }
        }
        return false
    }

    private static func captureLayer0Bounds(excluding excludedWindowNumbers: Set<UInt32>) -> [UInt32: CGRect] {
        guard let list = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return [:]
        }
        var result: [UInt32: CGRect] = [:]
        result.reserveCapacity(list.count)
        for info in list {
            guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0 else { continue }
            if let onscreen = info[kCGWindowIsOnscreen as String] as? Bool, !onscreen { continue }
            guard let winNum = (info[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  winNum != 0,
                  !excludedWindowNumbers.contains(winNum),
                  let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: boundsDict),
                  rect.width >= 20, rect.height >= 20 else {
                continue
            }
            result[winNum] = rect
        }
        return result
    }

    func beginPotentialDrag(
        at nsPoint: NSPoint,
        primaryScreenHeight: CGFloat,
        overlayWindowNumbers: Set<UInt32>
    ) {
        let startCG = Self.toCGPoint(nsPoint, primaryScreenHeight: primaryScreenHeight)
        let sid: UInt64
        let wasDragging: Bool
        lock.lock()
        sessionID &+= 1
        sid = sessionID
        startPointNS = nsPoint
        latestPointNS = nsPoint
        startPointCG = startCG
        baselineBounds = nil
        lastProbedDistance = 0
        probeInFlight = false
        wasDragging = _isDraggingWindow
        _isDraggingWindow = false
        lock.unlock()

        if wasDragging {
            notifyDragChanged(false)
        }

        probeQueue.async { [weak self] in
            guard let self else { return }
            let bounds = Self.captureLayer0Bounds(excluding: overlayWindowNumbers)
            var deferredMovePoint: NSPoint?
            self.lock.lock()
            guard self.sessionID == sid else {
                self.lock.unlock()
                return
            }
            self.baselineBounds = bounds
            let movedDist = hypot(self.latestPointNS.x - self.startPointNS.x, self.latestPointNS.y - self.startPointNS.y)
            if movedDist >= 4 && !self._isDraggingWindow && !self.probeInFlight {
                deferredMovePoint = self.latestPointNS
            }
            self.lock.unlock()

            if let deferredMovePoint {
                self.pointerMoved(to: deferredMovePoint, overlayWindowNumbers: overlayWindowNumbers)
            }
        }
    }

    func pointerMoved(to nsPoint: NSPoint, overlayWindowNumbers: Set<UInt32>) {
        let sid: UInt64
        let before: [UInt32: CGRect]
        let startCG: CGPoint

        lock.lock()
        guard sessionID != 0, !_isDraggingWindow else {
            lock.unlock()
            return
        }
        latestPointNS = nsPoint
        let dist = hypot(nsPoint.x - startPointNS.x, nsPoint.y - startPointNS.y)
        let nextThreshold: CGFloat = lastProbedDistance < 4 ? 4 : (lastProbedDistance < 18 ? 18 : 48)
        guard dist >= nextThreshold,
              !probeInFlight,
              lastProbedDistance < 48,
              let capturedBefore = baselineBounds else {
            lock.unlock()
            return
        }
        probeInFlight = true
        lastProbedDistance = dist
        sid = sessionID
        before = capturedBefore
        startCG = startPointCG
        lock.unlock()

        probeQueue.async { [weak self] in
            guard let self else { return }
            let after = Self.captureLayer0Bounds(excluding: overlayWindowNumbers)
            let moved = Self.hasWindowMovedOrResized(startPointCG: startCG, before: before, after: after)

            var shouldNotify = false
            self.lock.lock()
            if self.sessionID == sid {
                self.probeInFlight = false
                if moved && !self._isDraggingWindow {
                    self._isDraggingWindow = true
                    shouldNotify = true
                }
            }
            self.lock.unlock()

            if shouldNotify {
                self.notifyDragChanged(true)
            }
        }
    }

    func endDrag() {
        let wasDragging: Bool
        lock.lock()
        if sessionID == 0 && !_isDraggingWindow {
            lock.unlock()
            return
        }
        sessionID = 0
        baselineBounds = nil
        lastProbedDistance = 0
        probeInFlight = false
        wasDragging = _isDraggingWindow
        _isDraggingWindow = false
        lock.unlock()

        if wasDragging {
            notifyDragChanged(false)
        }
    }

    private func notifyDragChanged(_ dragging: Bool) {
        if Thread.isMainThread {
            onWindowDragChanged?(dragging)
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.onWindowDragChanged?(dragging)
            }
        }
    }
}
