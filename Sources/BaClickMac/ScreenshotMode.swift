import AppKit
import CoreGraphics
import Darwin
import QuartzCore

/// Watches for the macOS built-in screenshot tool.
///
/// `NSWindow.sharingType = .none` makes a window's content uncapturable, but
/// the screenshot window picker still hit-tests the window itself: it selects
/// the full-screen overlay, then fails with "Unable to capture window image".
/// The reliable fix is to take the overlays out of the window server while the
/// screenshot UI is on screen, and put them back when it exits.
///
/// Window-list polling alone is too late. The CLI `screencapture` process
/// (and a short grace after `screencaptureui` starts) appears 60–100 ms
/// before the picker overlay; hiding on that signal is what lets the
/// picker see the app underneath. Interactive capture windows (layer above
/// the lingering layer-24 leftover) keep the overlays hidden. The leftover
/// layer-24 window after the UI closes must not.
final class ScreenshotUIMonitor {
    /// Agent that hosts the crosshair / window picker / toolbar.
    static let screencaptureUIBundleID = "com.apple.screencaptureui"
    /// Screenshot.app launcher (⌘⇧5); transient, but include it while present.
    static let screenshotLauncherBundleID = "com.apple.screenshot.launcher"
    /// The command-line `screencapture` process (no NSRunningApplication /
    /// bundle id) owns the full-screen input shield before the UI agent starts.
    static let screencaptureProcessName = "screencapture"
    static let screencaptureUIProcessName = "screencaptureui"
    /// After the UI closes, the agent keeps a layer-24 window for a few
    /// seconds. That leftover must not keep the overlays hidden.
    static let lingeringMaxLayer = 24
    /// `screencaptureui` can start before it has a capture window. Keep the
    /// overlays hidden for this long after first seeing the agent so the
    /// picker never snapshots them; leftover layer-24 after the session
    /// must not extend this.
    static let uiStartupGraceSec: TimeInterval = 0.6

    /// Idle poll interval (20 Hz): `proc_listallpids` + PID-diffing cache
    /// costs ~0.01% CPU and catches capture starts within ~50 ms; ⌘⇧ bumps to 50 Hz.
    static let idlePollInterval: TimeInterval = 0.05
    static let activePollInterval: TimeInterval = 0.02
    /// Matches `Screenshot.app` executable (`kinfo_proc.kp_proc.p_comm`).
    static let screenshotLauncherProcessName = "Screenshot"

    private struct WindowCandidate {
        let pid: Int
        let layer: Int
        let onscreen: Bool
        let alpha: Double
        let owner: String?
    }

    private enum CaptureRole: UInt8 {
        case other
        case cli
        case ui
        case retry1
    }

    /// Called on the main thread whenever the screenshot UI appears or exits.
    var onChange: ((Bool) -> Void)?

    private(set) var isActive = false
    private var pollTimer: Timer?
    private var currentPollInterval: TimeInterval = 0
    private var fastPollUntil: TimeInterval = 0
    private var flagsMonitor: Any?
    private var uiSeenAt: TimeInterval?
    private let ownPID = Int(getpid())
    private var pidBundleCache: [pid_t: String?] = [:]

    // Reusable PID/name buffers + generation-tagged PID cache so steady-state
    // 20 Hz polling does zero heap allocations and only resolves newly spawned PIDs.
    private var pidBuffer = [pid_t](repeating: 0, count: 2048)
    private var nameBuffer = [CChar](repeating: 0, count: 64)
    private var seenPIDs: [pid_t: (role: CaptureRole, gen: UInt32)] = [:]
    private var scanGen: UInt32 = 0

    deinit {
        stop()
    }

    private func scheduleTimer(interval: TimeInterval, tolerance: TimeInterval) {
        guard interval != currentPollInterval else { return }
        pollTimer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            self?.refresh()
        }
        timer.tolerance = tolerance
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
        currentPollInterval = interval
    }

    func start() {
        guard pollTimer == nil else { return }
        scheduleTimer(interval: Self.idlePollInterval, tolerance: 0.015)

        flagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            guard let self else { return }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if flags.contains(.command) && flags.contains(.shift) {
                self.fastPollUntil = max(self.fastPollUntil, CACurrentMediaTime() + 2.0)
                self.scheduleTimer(interval: Self.activePollInterval, tolerance: 0.005)
                self.refresh()
            }
        }
        refresh()
    }

    func stop() {
        pollTimer?.invalidate()
        pollTimer = nil
        currentPollInterval = 0
        if let flagsMonitor {
            NSEvent.removeMonitor(flagsMonitor)
            self.flagsMonitor = nil
        }
    }

    private func refresh() {
        let now = CACurrentMediaTime()
        let (cliRunning, uiRunning) = scanCaptureProcesses()
        if uiRunning {
            if uiSeenAt == nil { uiSeenAt = now }
        } else {
            uiSeenAt = nil
        }
        let recentlyStarted = uiSeenAt.map { now - $0 < Self.uiStartupGraceSec } ?? false

        // Fast idle exit: no capture process and not currently active ->
        // skip WindowServer IPC and LaunchServices completely.
        if !cliRunning && !uiRunning && !isActive {
            if !pidBundleCache.isEmpty {
                pidBundleCache.removeAll(keepingCapacity: true)
            }
            if now >= fastPollUntil {
                scheduleTimer(interval: Self.idlePollInterval, tolerance: 0.015)
            } else {
                scheduleTimer(interval: Self.activePollInterval, tolerance: 0.005)
            }
            return
        }

        scheduleTimer(interval: Self.activePollInterval, tolerance: 0.005)

        let active: Bool
        if cliRunning || recentlyStarted {
            active = true
        } else {
            let candidates = copyHighLayerCandidateWindows()
            active = Self.isCaptureCandidateActive(
                in: candidates,
                uiProcessRunning: uiRunning,
                bundleIDForPID: { [weak self] pid in
                    self?.cachedBundleID(for: pid)
                }
            )
        }
        guard active != isActive else { return }
        isActive = active
        dlog("[screenshot] built-in capture UI \(active ? "appeared" : "exited")")
        onChange?(active)
    }

    private func cachedBundleID(for pid: pid_t) -> String? {
        if let cached = pidBundleCache[pid] {
            return cached
        }
        let resolved = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
        pidBundleCache[pid] = resolved
        return resolved
    }

    /// Reads on-screen windows via CoreFoundation without bridging every
    /// desktop/app window into Swift dictionaries, keeping only candidates
    /// above `lingeringMaxLayer`.
    private func copyHighLayerCandidateWindows() -> [WindowCandidate] {
        guard let cfList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) else {
            return []
        }
        let count = CFArrayGetCount(cfList)
        guard count > 0 else { return [] }

        let layerKey = Unmanaged.passUnretained(kCGWindowLayer).toOpaque()
        let onscreenKey = Unmanaged.passUnretained(kCGWindowIsOnscreen).toOpaque()
        let alphaKey = Unmanaged.passUnretained(kCGWindowAlpha).toOpaque()
        let pidKey = Unmanaged.passUnretained(kCGWindowOwnerPID).toOpaque()
        let ownerKey = Unmanaged.passUnretained(kCGWindowOwnerName).toOpaque()

        var candidates: [WindowCandidate] = []
        for index in 0..<count {
            guard let rawPtr = CFArrayGetValueAtIndex(cfList, index) else { continue }
            let dict = unsafeBitCast(rawPtr, to: CFDictionary.self)

            var layer = 0
            if let val = CFDictionaryGetValue(dict, layerKey) {
                layer = (unsafeBitCast(val, to: CFNumber.self) as NSNumber).intValue
            }
            guard layer > Self.lingeringMaxLayer else { continue }

            var onscreen = true
            if let val = CFDictionaryGetValue(dict, onscreenKey) {
                onscreen = CFBooleanGetValue(unsafeBitCast(val, to: CFBoolean.self))
            }
            guard onscreen else { continue }

            var alpha = 1.0
            if let val = CFDictionaryGetValue(dict, alphaKey) {
                alpha = (unsafeBitCast(val, to: CFNumber.self) as NSNumber).doubleValue
            }
            guard alpha > 0 else { continue }

            guard let pidVal = CFDictionaryGetValue(dict, pidKey) else { continue }
            let pid = (unsafeBitCast(pidVal, to: CFNumber.self) as NSNumber).intValue
            guard pid != ownPID else { continue }

            let owner = CFDictionaryGetValue(dict, ownerKey).map {
                unsafeBitCast($0, to: CFString.self) as String
            }
            candidates.append(WindowCandidate(pid: pid, layer: layer, onscreen: onscreen, alpha: alpha, owner: owner))
        }
        return candidates
    }

    private func classifyProcess(pid: pid_t) -> CaptureRole? {
        let len = nameBuffer.withUnsafeMutableBufferPointer { buf in
            proc_name(pid, buf.baseAddress, UInt32(buf.count))
        }
        guard len > 0 else { return nil }
        return nameBuffer.withUnsafeBufferPointer { buf -> CaptureRole in
            guard let cStr = buf.baseAddress else { return .other }
            let first = UInt8(bitPattern: cStr[0])
            if first == 0x73 {
                if strcmp(cStr, Self.screencaptureProcessName) == 0 {
                    return .cli
                } else if strcmp(cStr, Self.screencaptureUIProcessName) == 0 {
                    return .ui
                }
            } else if first == 0x53 {
                if strcmp(cStr, Self.screenshotLauncherProcessName) == 0 {
                    return .ui
                }
            }
            return .other
        }
    }

    func scanCaptureProcesses() -> (cliRunning: Bool, uiRunning: Bool) {
        var count = 0
        for _ in 0..<3 {
            let byteCap = Int32(pidBuffer.count * MemoryLayout<pid_t>.stride)
            let returned = pidBuffer.withUnsafeMutableBufferPointer { buf in
                Int(proc_listallpids(buf.baseAddress, byteCap))
            }
            guard returned > 0 else { return (false, false) }
            if returned >= pidBuffer.count {
                pidBuffer = [pid_t](repeating: 0, count: pidBuffer.count * 2)
                continue
            }
            count = returned
            break
        }
        guard count > 0 else { return (false, false) }

        scanGen &+= 1
        let gen = scanGen
        var cliRunning = false
        var uiRunning = false

        for i in 0..<count {
            let pid = pidBuffer[i]
            guard pid > 0 else { continue }
            let role: CaptureRole
            if let cached = seenPIDs[pid] {
                role = cached.role == .retry1 ? (classifyProcess(pid: pid) ?? .other) : cached.role
            } else {
                role = classifyProcess(pid: pid) ?? .retry1
            }
            seenPIDs[pid] = (role, gen)
            switch role {
            case .cli: cliRunning = true
            case .ui: uiRunning = true
            case .other, .retry1: break
            }
        }

        if (gen & 31) == 0 || seenPIDs.count > count + 128 {
            seenPIDs = seenPIDs.filter { $0.value.gen == gen }
        }
        return (cliRunning, uiRunning)
    }

    private static func isCaptureCandidateActive(
        in windows: [WindowCandidate],
        uiProcessRunning: Bool,
        bundleIDForPID: (pid_t) -> String?
    ) -> Bool {
        for window in windows {
            guard window.onscreen, window.alpha > 0, window.layer > lingeringMaxLayer else { continue }
            if isCaptureOwner(name: window.owner, bundleID: nil), window.owner != screencaptureProcessName {
                return true
            }
            let bundleID = bundleIDForPID(pid_t(window.pid))
            guard isCaptureOwner(name: window.owner, bundleID: bundleID) else { continue }
            if window.owner == screencaptureProcessName && !isCaptureAgent(bundleID: bundleID) {
                if uiProcessRunning { return true }
                continue
            }
            return true
        }
        return false
    }

    /// Pure predicate (unit-tested).
    static func isScreenshotUIActive(
        in windows: [[String: Any]],
        uiProcessRunning: Bool,
        cliProcessRunning: Bool = false,
        uiProcessRecentlyStarted: Bool = false,
        bundleIDForPID: (pid_t) -> String? = {
            NSRunningApplication(processIdentifier: $0)?.bundleIdentifier
        }
    ) -> Bool {
        if cliProcessRunning || uiProcessRecentlyStarted {
            return true
        }
        let candidates = windows.compactMap { window -> WindowCandidate? in
            guard let pid = window[kCGWindowOwnerPID as String] as? Int else { return nil }
            return WindowCandidate(
                pid: pid,
                layer: window[kCGWindowLayer as String] as? Int ?? 0,
                onscreen: window[kCGWindowIsOnscreen as String] as? Bool ?? true,
                alpha: window[kCGWindowAlpha as String] as? Double ?? 1,
                owner: window[kCGWindowOwnerName as String] as? String
            )
        }
        return isCaptureCandidateActive(in: candidates, uiProcessRunning: uiProcessRunning, bundleIDForPID: bundleIDForPID)
    }

    static func isCaptureOwner(name: String?, bundleID: String?) -> Bool {
        if isCaptureAgent(bundleID: bundleID) { return true }
        guard let name, !name.isEmpty else { return false }
        if isCaptureProcessName(name) { return true }
        let lower = name.lowercased()
        if lower.contains("screencapture") { return true }
        if lower.contains("screenshot") { return true }
        if name.contains("スクリーンショット") { return true }
        if name.contains("屏幕快照") || name.contains("截屏") || name.contains("截圖") {
            return true
        }
        return false
    }

    static func isCaptureProcessName(_ name: String) -> Bool {
        name == screencaptureProcessName || name == screencaptureUIProcessName
    }

    static func isCaptureAgent(bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        return bundleID == screencaptureUIBundleID || bundleID == screenshotLauncherBundleID
    }
}
