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
        let keys = ["Device Utilization %", "Renderer Utilization %", "Tiler Utilization %"]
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

    private let probeQueue = DispatchQueue(label: "local.ba-click-ex.window-drag", qos: .userInitiated)
    private let lock = NSLock()
    private var sessionID: UInt64 = 0
    private var startPointNS: NSPoint = .zero
    private var latestPointNS: NSPoint = .zero
    private var startPointCG: CGPoint = .zero
    private var primaryScreenHeight: CGFloat = 0
    private var baselineBounds: [UInt32: CGRect]?
    private var lastProbedDistance: CGFloat = 0
    private var lastProbedPoint: NSPoint = .zero
    private var lastProbeAt: Double = 0
    private var probeCount = 0
    private var probeInFlight = false
    private var _isDraggingWindow = false

    var isDraggingWindow: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _isDraggingWindow
    }

    /// Early checkpoints catch ordinary title-bar drags within a few points;
    /// after them the detector keeps re-probing (rate-limited) for the whole
    /// press so drags that start late (hold-then-drag, slow first frames under
    /// WindowServer load, custom chrome) are still caught.
    static let earlyCheckpoints: [CGFloat] = [4, 12, 28, 48]
    static let continuousMinStep: CGFloat = 6
    static let continuousMinInterval: Double = 0.08
    static let maxProbesPerPress = 48

    /// Pure scheduling rule (unit-tested): should a new probe start now?
    static func shouldProbe(
        distanceFromStart: CGFloat,
        lastProbedDistance: CGFloat,
        distanceFromLastProbe: CGFloat,
        sinceLastProbe: Double,
        probeCount: Int
    ) -> Bool {
        guard probeCount < maxProbesPerPress else { return false }
        if let next = earlyCheckpoints.first(where: { $0 > lastProbedDistance }) {
            return distanceFromStart >= next
        }
        return distanceFromLastProbe >= continuousMinStep && sinceLastProbe >= continuousMinInterval
    }

    static func toCGPoint(_ nsPoint: NSPoint, primaryScreenHeight: CGFloat) -> CGPoint {
        CGPoint(x: nsPoint.x, y: primaryScreenHeight - nsPoint.y)
    }

    static func hasWindowMovedOrResized(
        startPointCG: CGPoint,
        currentPointCG: CGPoint? = nil,
        before: [UInt32: CGRect],
        after: [UInt32: CGRect],
        edgeMargin: CGFloat = 20,
        minDelta: CGFloat = 2
    ) -> Bool {
        for (windowNumber, beforeRect) in before {
            guard let afterRect = after[windowNumber] else { continue }
            let hitBefore = beforeRect.insetBy(dx: -edgeMargin, dy: -edgeMargin).contains(startPointCG)
            let hitAfter = currentPointCG.map { afterRect.insetBy(dx: -edgeMargin, dy: -edgeMargin).contains($0) } ?? false
            guard hitBefore || hitAfter else { continue }
            if abs(afterRect.origin.x - beforeRect.origin.x) >= minDelta
                || abs(afterRect.origin.y - beforeRect.origin.y) >= minDelta
                || abs(afterRect.size.width - beforeRect.size.width) >= minDelta
                || abs(afterRect.size.height - beforeRect.size.height) >= minDelta {
                return true
            }
        }
        return false
    }

    private static func captureWindowBounds(excluding excludedWindowNumbers: Set<UInt32>) -> [UInt32: CGRect] {
        guard let list = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return [:]
        }
        var result: [UInt32: CGRect] = [:]
        result.reserveCapacity(list.count)
        for info in list {
            guard let layer = info[kCGWindowLayer as String] as? Int, layer >= 0 && layer < 100 else { continue }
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
        self.primaryScreenHeight = primaryScreenHeight
        baselineBounds = nil
        lastProbedDistance = 0
        lastProbedPoint = nsPoint
        lastProbeAt = 0
        probeCount = 0
        probeInFlight = false
        wasDragging = _isDraggingWindow
        _isDraggingWindow = false
        lock.unlock()

        if wasDragging {
            notifyDragChanged(false)
        }

        probeQueue.async { [weak self] in
            guard let self else { return }
            let bounds = Self.captureWindowBounds(excluding: overlayWindowNumbers)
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
                self.pointerMoved(
                    to: deferredMovePoint,
                    primaryScreenHeight: primaryScreenHeight,
                    overlayWindowNumbers: overlayWindowNumbers
                )
            }
        }
    }

    func pointerMoved(
        to nsPoint: NSPoint,
        primaryScreenHeight: CGFloat? = nil,
        overlayWindowNumbers: Set<UInt32>
    ) {
        let sid: UInt64
        let before: [UInt32: CGRect]
        let startCG: CGPoint
        let currentCG: CGPoint?

        lock.lock()
        if sessionID == 0 {
            lock.unlock()
            if let primaryScreenHeight {
                beginPotentialDrag(
                    at: nsPoint,
                    primaryScreenHeight: primaryScreenHeight,
                    overlayWindowNumbers: overlayWindowNumbers
                )
            }
            return
        }
        guard !_isDraggingWindow else {
            lock.unlock()
            return
        }
        if let primaryScreenHeight, primaryScreenHeight > 0 {
            self.primaryScreenHeight = primaryScreenHeight
        }
        latestPointNS = nsPoint
        let dist = hypot(nsPoint.x - startPointNS.x, nsPoint.y - startPointNS.y)
        let now = CACurrentMediaTime()
        guard !probeInFlight,
              let capturedBefore = baselineBounds,
              Self.shouldProbe(
                  distanceFromStart: dist,
                  lastProbedDistance: lastProbedDistance,
                  distanceFromLastProbe: hypot(nsPoint.x - lastProbedPoint.x, nsPoint.y - lastProbedPoint.y),
                  sinceLastProbe: lastProbeAt > 0 ? now - lastProbeAt : .infinity,
                  probeCount: probeCount
              ) else {
            lock.unlock()
            return
        }
        probeInFlight = true
        lastProbedDistance = dist
        lastProbedPoint = nsPoint
        lastProbeAt = now
        probeCount += 1
        sid = sessionID
        before = capturedBefore
        startCG = startPointCG
        let screenHeight = self.primaryScreenHeight
        currentCG = screenHeight > 0 ? Self.toCGPoint(nsPoint, primaryScreenHeight: screenHeight) : nil
        lock.unlock()

        probeQueue.async { [weak self] in
            guard let self else { return }
            let after = Self.captureWindowBounds(excluding: overlayWindowNumbers)
            let moved = Self.hasWindowMovedOrResized(
                startPointCG: startCG,
                currentPointCG: currentCG,
                before: before,
                after: after
            )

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
        lastProbeAt = 0
        probeCount = 0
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
