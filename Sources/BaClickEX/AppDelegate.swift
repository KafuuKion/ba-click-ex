import AppKit
import QuartzCore
import CoreGraphics
import simd

/// Click-through transparent layer-hosting NSView. Its root layer has no
/// contents (WindowServer has nothing to blend there); the effects are drawn
/// into a triple-buffered `CAMetalLayer` SUBLAYER that the renderer resizes and
/// moves to a compact region around the live effects every frame, so each
/// present only dirties that small rectangle instead of the whole display.
/// Rendering and drawable acquisition run off the main thread.
final class OverlayMetalView: NSView {
    let hostLayer = CALayer()
    let metalLayer = CAMetalLayer()
    var onGeometryChange: ((CGSize, CGFloat) -> Void)?
    private var cap4KEnabled: Bool
    private var defaultBackingScale: CGFloat
    private var lastReportedBounds: CGSize = .zero
    private var lastReportedScale: CGFloat = 0

    override var isOpaque: Bool { false }

    init(frame: NSRect, device: MTLDevice, cap4K: Bool, defaultBackingScale: CGFloat) {
        self.cap4KEnabled = cap4K
        self.defaultBackingScale = max(1.0, defaultBackingScale)
        super.init(frame: frame)
        // Layer-hosting: assign the layer BEFORE wantsLayer so AppKit never
        // manages (or redraws) our sublayer tree.
        hostLayer.isOpaque = false
        hostLayer.backgroundColor = NSColor.clear.cgColor
        hostLayer.masksToBounds = true
        hostLayer.actions = ["sublayers": NSNull(), "bounds": NSNull(), "position": NSNull()]
        layer = hostLayer
        wantsLayer = true
        autoresizingMask = [.width, .height]

        metalLayer.device = device
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.framebufferOnly = true
        metalLayer.isOpaque = false
        metalLayer.backgroundColor = NSColor.clear.cgColor
        // 3 drawables + completion-gated present() prevents both WindowServer
        // fence stalls and drawable-pool starvation on the render queue.
        metalLayer.maximumDrawableCount = 3
        metalLayer.displaySyncEnabled = true
        // Only frames whose region/visibility changed enable
        // `presentsWithTransaction` and commit frame/isHidden/present()
        // atomically; stationary frames stay on fast CAImageQueue.
        metalLayer.presentsWithTransaction = false
        metalLayer.isHidden = true
        metalLayer.anchorPoint = .zero
        metalLayer.frame = .zero
        metalLayer.actions = [
            "bounds": NSNull(), "position": NSNull(), "frame": NSNull(),
            "contents": NSNull(), "hidden": NSNull(), "contentsScale": NSNull()
        ]
        hostLayer.addSublayer(metalLayer)
        updateDrawableSize(cap4K: cap4K)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Resolves the effective points->pixels scale (4K cap applied against the
    /// whole display) and reports it to the renderer. The drawable size itself
    /// follows the compact render region and is set by the renderer.
    @discardableResult
    func updateDrawableSize(cap4K: Bool) -> (drawableSize: CGSize, effectiveScale: CGFloat) {
        cap4KEnabled = cap4K
        let backingScale = window?.backingScaleFactor ?? defaultBackingScale
        let size = bounds.size
        let targetSize = Renderer.resolvedDrawableSize(
            boundsSize: size,
            backingScale: backingScale,
            cap4K: cap4K
        )
        let effectiveScale = size.width > 0
            ? max(1.0, targetSize.width / size.width)
            : max(1.0, backingScale)
        if metalLayer.contentsScale != effectiveScale {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            metalLayer.contentsScale = effectiveScale
            CATransaction.commit()
        }
        if !lastReportedBounds.equalTo(size) || abs(lastReportedScale - effectiveScale) > 0.001 {
            lastReportedBounds = size
            lastReportedScale = effectiveScale
            onGeometryChange?(size, effectiveScale)
        }
        return (targetSize, effectiveScale)
    }

    func reapplyTransparency() {
        hostLayer.isOpaque = false
        hostLayer.backgroundColor = NSColor.clear.cgColor
        metalLayer.isOpaque = false
        metalLayer.backgroundColor = NSColor.clear.cgColor
    }

    func hideMetalLayer() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        metalLayer.isHidden = true
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        reapplyTransparency()
        updateDrawableSize(cap4K: cap4KEnabled)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        reapplyTransparency()
        updateDrawableSize(cap4K: cap4KEnabled)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateDrawableSize(cap4K: cap4KEnabled)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    /// One transparent overlay per attached display: window + renderer + the
    /// display frame its coordinates are local to. macOS does not reliably
    /// show one giant transparent window across every screen/Space
    /// configuration, so each display carries its own.
    private final class Overlay {
        let window: NSWindow
        /// Window content view: hosts the metal view plus the optional HUD label.
        let container: NSView
        let view: OverlayMetalView
        let renderer: Renderer
        var screenFrame: NSRect

        init(window: NSWindow, container: NSView, view: OverlayMetalView, renderer: Renderer, screenFrame: NSRect) {
            self.window = window
            self.container = container
            self.view = view
            self.renderer = renderer
            self.screenFrame = screenFrame
        }
    }

    private var overlays: [Overlay] = []
    private var overlayScreenFrames: [NSRect] = []
    private var housekeepingTickCount = 0
    private var mouseMonitor: MouseMonitor?
    private var typingMonitor: TypingMonitor?
    private var statusLabel: NSTextField?
    private var statusTimer: Timer?
    private var clickLoopTimer: Timer?
    /// Menu bar (status) item so the overlay can be quit without the Dock.
    private var statusItem: NSStatusItem?
    /// Quick enable/disable item in the status menu; its label flips with
    /// the master switch.
    private var effectsMenuItem: NSMenuItem?
    /// Manual render loop driver: a vsync-synced CADisplayLink. We call
    /// MTKView.draw() ourselves so rendering never depends on the MTKView's
    /// own (fragile) display-link lifecycle.
    private var renderDisplayLink: CADisplayLink?
    /// Prevents App Nap from throttling the render timer while we are a
    /// non-activating background overlay.
    private var activityToken: NSObjectProtocol?
    /// Set when we intentionally hid+paused the overlay for a fullscreen app,
    /// so recover()/checkStall() don't fight the hidden state.
    private var fullscreenHidden = false
    private var lastFullscreenState: Bool?

    /// Single source of truth for settings (management panel + renderer).
    let store = SettingsStore()
    /// Plain value-type snapshot of `store.model` so hot paths (`renderTick`,
    /// `MouseMonitor` callbacks) never pay `Combine.@Published` dynamic-cast tax.
    private var cachedSettings = FXSettings()
    /// GitHub update check + self-update (wired into the panel).
    let updateManager = UpdateManager()
    /// Battery saver: tracks AC/battery so effects can pause on battery.
    private let powerMonitor = PowerMonitor()
    /// Last known AC-power state (updated by `powerMonitor`).
    private var onACPower = PowerMonitor.isOnACPower
    /// True while a user-listed app is running and effects must stay paused.
    private var listedAppBlocked = false
    /// Adaptive draw pacing: under GPU contention (other apps squeezing the
    /// GPU) ticks slow down and the trail head would lag the cursor — this
    /// skips every second DRAW while sampling stays full-rate.
    private var drawPacer = DrawPacer()
    private var loadProtection = LoadProtectionController()
    private var lastSeenMetricsSeq: [ObjectIdentifier: UInt64] = [:]
    private var lastLoadDecision = LoadProtectionDecision.normal
    private let gpuMonitor = SystemGPUMonitor()
    private let windowDragDetector = WindowDragDetector()
    private var loadPaused = false
    private var windowDragPaused = false
    private var idleHidden = false
    private var overlaysOrderedOut = false
    private var idleHideTimer: Timer?
    private static let idleHideDelay: TimeInterval = 0.5
    /// Last renderTick timestamp — the stall watchdog judges by this, NOT by
    /// lastDrawTime: skipped draws are intentional, a silent tick loop is not.
    private var lastRenderTickTime: TimeInterval = 0
    // Diagnostic HUD counters (BA_SHOW_HUD=1): cumulative, rates derived per
    // housekeeping update.
    private struct HUDCounters {
        var ticks = 0
        var draws = 0
        var pacerSkips = 0
        var inFlightSkips = 0
        var emptySkips = 0
    }
    private var hudCounters = HUDCounters()
    private var lastHUDUpdate: TimeInterval = 0
    private var lastHUDCounters = HUDCounters()
    private var lastOverlayDrawTime: TimeInterval = 0
    private var lastSampledMouseLocation: NSPoint?
    /// True while any drawable still shows content that the simulation has
    /// already dropped (effects disabled/cleared, particles expired during
    /// skipped ticks): one final blank repaint is required, or the last
    /// painted frame — with the particles still visible — lingers forever,
    /// because the empty-display skip would skip exactly that erase.
    private var screenDirty = false
    /// Bloom-resolution degradation: when the VISIBLE frame goes stale (EMA of
    /// time-since-last-draw sustained over 100ms, or the pacer degraded) the
    /// bloom/scene textures drop from 0.5x to 0.25x native — glow only. The
    /// core particles are always drawn at full drawable resolution, so the
    /// trail/click content itself never pixelates.
    private var drawStalenessEMA: Double = 0
    private var settingsPanel: SettingsPanelController?
    /// Watches the built-in screenshot UI. While it is on screen the overlays
    /// are ordered out so its window picker can reach the app underneath
    /// (sharingType alone does not stop the picker from hit-testing them).
    private let screenshotUIMonitor = ScreenshotUIMonitor()
    /// Current render timer interval; follows the effect refresh rate.
    private var currentRenderInterval: TimeInterval = 1.0 / 60.0

    /// Effect overlay window level. The default `.floating` (3) is visible to
    /// Snipaste's macOS window detector, so its window picker selects the
    /// full-screen overlay instead of the app window underneath. Snipaste
    /// 2.11.3 skips candidates whose `kCGWindowLayer` is 103 or higher
    /// (verified in its `WindowDetector_mac` code); level 103 keeps the
    /// overlay above normal windows and clear of that detector, while staying
    /// far below the built-in screenshot picker's layer-1499 input shield.
    static let overlayWindowLevel = NSWindow.Level(rawValue: 103)

    /// While the built-in picker is up, drop the overlay behind desktop
    /// windows *before* `orderOut` finishes. The picker hit-tests by window
    /// level; `orderOut` is asynchronous and was still leaving the overlay
    /// selectable for a few hundred milliseconds.
    static let overlayHiddenForCaptureLevel = NSWindow.Level(
        rawValue: Int(CGWindowLevelForKey(.desktopWindow))
    )

    private static let housekeepingInterval: TimeInterval = 0.5
    private static let stallThreshold: TimeInterval = 0.5

    func applicationDidFinishLaunching(_ notification: Notification) {
        cachedSettings = store.model
        L10n.language = L10n.Language(rawValue: cachedSettings.language) ?? .system
        currentRenderInterval = 1.0 / Double(max(1, cachedSettings.refreshRate))

        setupMainMenu()
        setupStatusItem()

        guard !NSScreen.screens.isEmpty || NSScreen.main != nil else {
            bail("No screen available")
        }

        guard let device = MTLCreateSystemDefaultDevice() else {
            bail("Metal is not supported on this Mac")
        }

        rebuildOverlays(device: device)
        guard !overlays.isEmpty else {
            bail("Failed to initialize overlay windows")
        }
        reapplyTransparency()

        settingsPanel = SettingsPanelController(store: store, updateManager: updateManager)

        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(handleShowSettingsRequest(_:)),
            name: InstanceActivation.showSettingsNotification,
            object: nil,
            suspensionBehavior: .deliverImmediately
        )

        store.onChange = { [weak self] in
            self?.applyCurrentSettings()
        }
        store.onTypingPermissionGranted = { [weak self] in
            guard let self else { return }
            self.typingMonitor?.restart()
            self.syncTypingMonitor()
        }

        powerMonitor.onPowerStateChanged = { [weak self] in
            guard let self else { return }
            self.onACPower = PowerMonitor.isOnACPower
            self.applyCurrentSettings()
        }
        powerMonitor.start()
        refreshListedAppBlock()

        if cachedSettings.autoUpdateCheck {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                self?.updateManager.autoCheckIfDue()
            }
        }

        activityToken = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep],
            reason: "ba-click-ex overlay: keep rendering and mouse handling live"
        )

        screenshotUIMonitor.onChange = { [weak self] _ in
            self?.syncOverlayVisibility()
        }
        screenshotUIMonitor.start()

        setupLifecycleObservers()
        setupHUDAndHousekeeping()
        setupInputMonitors()
        setupLoadAndDragMonitors()
        syncOverlayVisibility()
    }

    private func setupLoadAndDragMonitors() {
        gpuMonitor.onSample = { [weak self] percent, now in
            guard let self else { return }
            let policy = LoadProtectionPolicy.from(self.cachedSettings)
            guard self.effectsAllowed, policy.enabled else { return }
            self.loadProtection.recordSystemGPUUtilization(percent, at: now, policy: policy)
            let decision = self.loadProtection.decision(
                at: now,
                pacerDegraded: self.drawPacer.degraded,
                policy: policy
            )
            self.lastLoadDecision = decision
            if decision.pauseRendering != self.loadPaused {
                self.loadPaused = decision.pauseRendering
                self.syncOverlayVisibility()
            }
        }
        windowDragDetector.onWindowDragChanged = { [weak self] isDragging in
            guard let self else { return }
            let shouldPause = isDragging
                && self.effectsAllowed
                && self.cachedSettings.highLoadProtectionEnabled
                && self.cachedSettings.highLoadHideOnWindowDrag
            guard shouldPause != self.windowDragPaused else { return }
            self.windowDragPaused = shouldPause
            self.syncOverlayVisibility()
        }
        syncGPUMonitor()
    }

    private func syncGPUMonitor() {
        if effectsAllowed && cachedSettings.highLoadProtectionEnabled {
            gpuMonitor.start()
        } else {
            gpuMonitor.stop()
            if loadPaused {
                loadPaused = false
            }
        }
    }

    private func setupLifecycleObservers() {
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.refreshListedAppBlock()
            }
        }

        lastSampledMouseLocation = NSEvent.mouseLocation
        startRenderTimer()

        let recover: (Notification) -> Void = { [weak self] _ in
            guard let self else { return }
            DispatchQueue.main.async {
                guard !self.screenshotUIMonitor.isActive else { return }
                self.updateOverlayGeometry()
                self.updateFullscreenState()
                self.syncOverlayVisibility()
                self.refreshTypingMonitorOnActivation()
            }
        }
        workspace.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main, using: recover)
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main,
            using: recover
        )

        workspace.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            DispatchQueue.main.async {
                guard !self.screenshotUIMonitor.isActive else { return }
                self.updateFullscreenState()
                self.refreshTypingMonitorOnActivation()
            }
        }
    }

    private func refreshTypingMonitorOnActivation() {
        guard cachedSettings.typingEffectEnabled else { return }
        typingMonitor?.refreshPermissionIfNeeded()
        if acceptsEffectInput {
            typingMonitor?.prepareFrontmostApp()
        }
    }

    private func setupHUDAndHousekeeping() {
        if getenv("BA_SHOW_HUD") != nil, let primaryOverlay = overlays.first {
            let label = NSTextField(labelWithString: "ba-click-ex status")
            label.frame = NSRect(x: 20, y: primaryOverlay.screenFrame.height - 50, width: 800, height: 26)
            label.isBezeled = false
            label.drawsBackground = false
            label.textColor = .white
            label.font = NSFont.monospacedSystemFont(ofSize: 13, weight: .medium)
            primaryOverlay.container.addSubview(label)
            statusLabel = label
        }

        let timer = Timer(timeInterval: Self.housekeepingInterval, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.updateStatus()
            self.updateFullscreenState()
            self.housekeepingTickCount += 1
            if self.housekeepingTickCount % 10 == 0 {
                self.refreshListedAppBlock()
            }
            if (NSEvent.pressedMouseButtons & 1) == 0 {
                self.windowDragDetector.endDrag()
            }
            if self.loadPaused {
                let policy = LoadProtectionPolicy.from(self.cachedSettings)
                let decision = self.loadProtection.decision(
                    at: CACurrentMediaTime(),
                    pacerDegraded: self.drawPacer.degraded,
                    policy: policy
                )
                self.lastLoadDecision = decision
                if !decision.pauseRendering {
                    self.loadPaused = false
                    self.syncOverlayVisibility()
                }
            }
            self.checkStall()
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        statusTimer = timer
        updateStatus()
    }

    private func setupInputMonitors() {
        let monitor = MouseMonitor()
        monitor.onMouseDown = { [weak self] point in
            guard let self else { return }
            if self.effectsAllowed,
               !self.screenshotUIMonitor.isActive,
               !self.fullscreenHidden,
               self.cachedSettings.highLoadProtectionEnabled,
               self.cachedSettings.highLoadHideOnWindowDrag,
               let primaryHeight = self.primaryScreenHeight {
                self.windowDragDetector.beginPotentialDrag(
                    at: point,
                    primaryScreenHeight: primaryHeight,
                    overlayWindowNumbers: self.overlayWindowNumbers
                )
            }
            guard self.acceptsEffectInput else { return }
            self.wakeOverlaysForEffect()
            self.startRenderTimer()
            self.addClick(at: point, button: .left)
        }
        monitor.onLeftMouseUp = { [weak self] in
            self?.windowDragDetector.endDrag()
        }
        monitor.onLocalLeftMouseDown = { [weak self] point in
            guard let self,
                  self.effectsAllowed,
                  !self.screenshotUIMonitor.isActive,
                  !self.fullscreenHidden,
                  self.cachedSettings.highLoadProtectionEnabled,
                  self.cachedSettings.highLoadHideOnWindowDrag,
                  let primaryHeight = self.primaryScreenHeight else { return }
            self.windowDragDetector.beginPotentialDrag(
                at: point,
                primaryScreenHeight: primaryHeight,
                overlayWindowNumbers: self.overlayWindowNumbers
            )
        }
        monitor.onLocalLeftMouseDragged = { [weak self] point in
            guard let self,
                  self.effectsAllowed,
                  self.cachedSettings.highLoadProtectionEnabled,
                  self.cachedSettings.highLoadHideOnWindowDrag else { return }
            self.windowDragDetector.pointerMoved(
                to: point,
                primaryScreenHeight: self.primaryScreenHeight,
                overlayWindowNumbers: self.overlayWindowNumbers
            )
        }
        monitor.onRightMouseDown = { [weak self] point in
            guard let self, self.acceptsEffectInput, self.cachedSettings.rightClickEnabled else { return }
            self.wakeOverlaysForEffect()
            self.startRenderTimer()
            self.addClick(at: point, button: .right)
        }
        monitor.onMiddleMouseDown = { [weak self] point in
            guard let self, self.acceptsEffectInput, self.cachedSettings.middleClickEnabled else { return }
            self.wakeOverlaysForEffect()
            self.startRenderTimer()
            self.addClick(at: point, button: .middle)
        }
        monitor.onMouseDrag = { [weak self] in
            guard let self else { return }
            if self.effectsAllowed,
               !self.screenshotUIMonitor.isActive,
               !self.fullscreenHidden,
               self.cachedSettings.highLoadProtectionEnabled,
               self.cachedSettings.highLoadHideOnWindowDrag {
                self.windowDragDetector.pointerMoved(
                    to: NSEvent.mouseLocation,
                    primaryScreenHeight: self.primaryScreenHeight,
                    overlayWindowNumbers: self.overlayWindowNumbers
                )
            }
            guard self.acceptsEffectInput else { return }
            self.wakeOverlaysForEffect()
            self.startRenderTimer()
        }
        monitor.onMouseMove = { [weak self] in
            guard let self,
                  self.acceptsEffectInput,
                  self.cachedSettings.trailAlwaysVisible || !self.cachedSettings.shardsOnlyWhenHolding else {
                return
            }
            self.wakeOverlaysForEffect()
            self.startRenderTimer()
        }
        monitor.start(motionWakeMode: desiredIdleMotionWakeMode())
        mouseMonitor = monitor
        syncTypingMonitor()

        if getenv("BA_CLICK_EX_LOOP") != nil {
            let loop = Timer(timeInterval: 0.9, repeats: true) { [weak self] _ in
                guard let self, self.acceptsEffectInput else { return }
                guard let screenFrame = NSScreen.main?.frame ?? NSScreen.screens.first?.frame else { return }
                self.wakeOverlaysForEffect()
                self.startRenderTimer()
                self.addClick(at: NSPoint(x: screenFrame.midX, y: screenFrame.midY))
            }
            RunLoop.main.add(loop, forMode: .common)
            clickLoopTimer = loop
        }
    }

    private func makeOverlay(device: MTLDevice, screen: NSScreen) -> Overlay? {
        let frame = screen.frame
        let panel = NSPanel(
            // When a specific NSScreen is supplied, AppKit treats contentRect
            // as screen-local. Passing the global screen frame would apply the
            // screen origin twice for displays left/below the main screen.
            contentRect: NSRect(origin: .zero, size: frame.size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false,
            screen: screen
        )
        panel.setFrame(frame, display: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isFloatingPanel = true
        // isFloatingPanel resets the level to .floating, so assign ours after
        // it (see overlayWindowLevel for why 103).
        panel.level = Self.overlayWindowLevel
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = false
        // fullScreenAuxiliary: macOS carries the panel INTO the fullscreen
        // app's Space automatically — no detection/switch needed.
        // .stationary and .ignoresCycle keep the normal-desktop behavior
        // as close to the original overlay as possible.
        panel.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .stationary,
            .ignoresCycle
        ]
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        // Keep the effect out of screenshots and recordings that read window
        // content (region captures, ScreenCaptureKit streams). This does NOT
        // remove the window from the screenshot window picker's hit-testing;
        // ScreenshotUIMonitor handles that separately by ordering the window
        // out while the built-in capture UI is running.
        panel.sharingType = .none
        // A display change can rebuild the overlays while the screenshot UI is
        // up; keep the fresh windows transparent until the UI exits.
        panel.alphaValue = screenshotUIMonitor.isActive ? 0 : 1

        let view = OverlayMetalView(
            frame: NSRect(origin: .zero, size: frame.size),
            device: device,
            cap4K: cachedSettings.overlayCap4KEnabled,
            defaultBackingScale: screen.backingScaleFactor
        )
        let geometry = view.updateDrawableSize(cap4K: cachedSettings.overlayCap4KEnabled)
        guard let renderer = Renderer(
            device: device,
            colorPixelFormat: .bgra8Unorm,
            boundsSize: frame.size,
            backingScale: geometry.effectiveScale
        ) else { return nil }
        view.onGeometryChange = { [weak renderer] size, effectiveScale in
            renderer?.updateGeometry(boundsSize: size, backingScale: effectiveScale)
        }
        renderer.applySettings(cachedSettings)
        let container = NSView(frame: NSRect(origin: .zero, size: frame.size))
        container.wantsLayer = true
        container.layer?.isOpaque = false
        container.layer?.backgroundColor = NSColor.clear.cgColor
        container.addSubview(view)
        panel.contentView = container
        return Overlay(window: panel, container: container, view: view, renderer: renderer, screenFrame: frame)
    }

    private func applySettingsToRenderers() {
        overlays.forEach { $0.renderer.applySettings(cachedSettings) }
    }

    func applicationWillTerminate(_ notification: Notification) {
        idleHideTimer?.invalidate()
        idleHideTimer = nil
        gpuMonitor.stop()
        typingMonitor?.stop()
        mouseMonitor?.stop()
    }

    private var primaryScreenHeight: CGFloat? {
        overlayScreenFrames.first(where: { $0.origin == .zero })?.height
            ?? NSScreen.screens.first(where: { $0.frame.origin == .zero })?.frame.height
            ?? NSScreen.main?.frame.height
    }

    private var overlayWindowNumbers: Set<UInt32> {
        var result: Set<UInt32> = []
        result.reserveCapacity(overlays.count)
        for overlay in overlays {
            let num = overlay.window.windowNumber
            if num > 0 {
                result.insert(UInt32(num))
            }
        }
        return result
    }

    /// Feed a click (global point) to the overlay that owns that display.
    private func addClick(at globalPoint: NSPoint, button: ClickButton = .left) {
        // While the overlays are intentionally off screen, clicks belong to
        // the screenshot UI (or the app behind a hidden fullscreen overlay).
        // Do not queue them: ParticleSystem would replay every burst when the
        // overlay comes back.
        guard acceptsEffectInput else { return }
        store.registerClick()
        guard let routed = overlay(containing: globalPoint) else { return }
        routed.overlay.renderer.particleSystem.addClick(at: routed.localPoint, button: button)
    }

    private func addKeystroke(at anchor: CaretAnchor, text: String) {
        guard acceptsEffectInput, cachedSettings.typingEffectEnabled else { return }
        let adjustedPoint = CaretLocator.applyVerticalOffset(
            to: anchor,
            offsetMultiplier: cachedSettings.typingCaretOffsetY
        )
        guard let routed = overlay(containing: adjustedPoint) else { return }
        routed.overlay.renderer.particleSystem.addKeystroke(
            at: routed.localPoint,
            text: text,
            caretHeight: Float(anchor.height)
        )
    }

    private func heldClickButton() -> ClickButton? {
        let pressed = NSEvent.pressedMouseButtons
        if (pressed & 0b001) != 0 { return .left }
        if (pressed & 0b010) != 0, cachedSettings.rightClickEnabled { return .right }
        if (pressed & 0b100) != 0, cachedSettings.middleClickEnabled { return .middle }
        return nil
    }

    /// Route a global point to the overlay whose display contains it (the
    /// nearest display when the point falls into a gap between frames).
    private func overlay(containing point: NSPoint) -> (overlay: Overlay, localPoint: SIMD2<Float>)? {
        guard let index = ScreenGeometry.frameIndex(for: point, in: overlayScreenFrames) else { return nil }
        let overlay = overlays[index]
        return (overlay, ScreenGeometry.convert(point, in: overlay.screenFrame))
    }

    /// Re-assert the CAMetalLayer transparency. The layer can reset its
    /// opaque/background state when the view is re-attached (after a Spaces
    /// switch or when moved between primary window and fullscreen panel),
    /// which otherwise makes the overlay disappear.
    private func reapplyTransparency() {
        for overlay in overlays {
            overlay.view.reapplyTransparency()
        }
    }

    private var shouldHideOverlays: Bool {
        screenshotUIMonitor.isActive
            || fullscreenHidden
            || !effectsAllowed
            || loadPaused
            || windowDragPaused
            || idleHidden
    }

    private func cancelIdleHideTimer() {
        idleHideTimer?.invalidate()
        idleHideTimer = nil
    }

    private func scheduleIdleHideIfNeeded() {
        guard statusLabel == nil, !shouldHideOverlays, renderDisplayLink == nil, idleHideTimer == nil else {
            return
        }
        let timer = Timer(timeInterval: Self.idleHideDelay, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.idleHideTimer = nil
            guard !self.shouldHideOverlays,
                  self.renderDisplayLink == nil,
                  !self.overlays.contains(where: { $0.renderer.particleSystem.hasVisibleContent() }) else {
                return
            }
            self.idleHidden = true
            self.syncOverlayVisibility()
        }
        RunLoop.main.add(timer, forMode: .common)
        idleHideTimer = timer
    }

    private func wakeOverlaysForEffect() {
        cancelIdleHideTimer()
        if idleHidden {
            idleHidden = false
            syncOverlayVisibility()
        }
    }

    private func syncOverlayVisibility() {
        guard !overlays.isEmpty else { return }
        if shouldHideOverlays {
            cancelIdleHideTimer()
            stopRenderTimer(scheduleIdleHide: false)
            syncMotionWakeMonitor()
            syncTypingMonitor()
            lastSampledMouseLocation = nil
            screenDirty = false
            let captureActive = screenshotUIMonitor.isActive
            for overlay in overlays {
                if captureActive {
                    // Drop below app windows first: the picker snapshots by
                    // level, and orderOut is not visible to it for ~300 ms.
                    overlay.window.level = Self.overlayHiddenForCaptureLevel
                }
                overlay.window.alphaValue = 0
                overlay.window.orderOut(nil)
                overlay.window.setIsVisible(false)
                overlay.view.hideMetalLayer()
                overlay.renderer.resetRegionState()
                overlay.renderer.particleSystem.resetHoldState()
                overlay.renderer.particleSystem.clear()
            }
            overlaysOrderedOut = true
            return
        }

        cancelIdleHideTimer()
        let needsShow = overlaysOrderedOut || overlays.contains {
            !$0.window.isVisible || $0.window.alphaValue < 0.99 || $0.window.level != Self.overlayWindowLevel
        }
        if needsShow {
            for overlay in overlays {
                overlay.window.setIsVisible(true)
                overlay.window.level = Self.overlayWindowLevel
                overlay.window.alphaValue = 1
            }
            updateOverlayGeometry()
            for overlay in overlays {
                overlay.window.orderFrontRegardless()
            }
            reapplyTransparency()
            overlaysOrderedOut = false
        }
        syncMotionWakeMonitor()
        syncTypingMonitor()
        scheduleIdleHideIfNeeded()
    }

    private func rebuildOverlays(device: MTLDevice) {
        let screens = NSScreen.screens.isEmpty ? [NSScreen.main].compactMap { $0 } : NSScreen.screens
        guard !screens.isEmpty else { return }
        let label = statusLabel
        overlays.forEach { $0.window.orderOut(nil) }
        overlays = screens.compactMap { makeOverlay(device: device, screen: $0) }
        overlayScreenFrames = overlays.map(\.screenFrame)
        guard let primaryOverlay = overlays.first else { return }
        if let label {
            label.removeFromSuperview()
            label.frame.origin.y = primaryOverlay.screenFrame.height - 50
            primaryOverlay.container.addSubview(label)
        }
        if !shouldHideOverlays {
            overlays.forEach { $0.window.orderFrontRegardless() }
            overlaysOrderedOut = false
        } else {
            overlays.forEach {
                $0.window.alphaValue = 0
                $0.window.orderOut(nil)
                $0.window.setIsVisible(false)
            }
            overlaysOrderedOut = true
        }
    }

    private func updateOverlayGeometry() {
        if screenshotUIMonitor.isActive { return }
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return }
        let frames = screens.map(\.frame)

        if frames.count != overlays.count,
           let device = overlays.first?.view.metalLayer.device ?? MTLCreateSystemDefaultDevice() {
            rebuildOverlays(device: device)
            return
        }

        for (overlay, screen) in zip(overlays, screens) {
            let frame = screen.frame
            overlay.screenFrame = frame
            if !overlay.window.frame.equalTo(frame) {
                overlay.window.setFrame(frame, display: false)
            }
            if !overlay.view.frame.size.equalTo(frame.size) || overlay.view.bounds.size != frame.size {
                overlay.view.frame = NSRect(origin: .zero, size: frame.size)
                overlay.view.bounds = NSRect(origin: .zero, size: frame.size)
            }
        }
        overlayScreenFrames = overlays.map(\.screenFrame)
        if let first = overlays.first {
            statusLabel?.frame.origin.y = first.screenFrame.height - 50
        }
    }

    /// Watchdog: draws are non-blocking and skipped intentionally (pacer,
    /// in-flight, empty display), so a stale lastDrawTime is NOT a stall —
    /// treating it as one used to force a full-pipeline redraw of EVERY
    /// display every 0.5s (including empty ones), which was itself a major
    /// freeze source under GPU contention. The only real stall is the tick
    /// loop going silent (dead display link), detected via renderTick's
    /// timestamp.
    private func checkStall() {
        guard !overlays.isEmpty else { return }
        if shouldHideOverlays { return }
        guard renderDisplayLink != nil else { return }
        let now = CACurrentMediaTime()
        guard now - lastRenderTickTime > Self.stallThreshold else { return }
        // The display link stopped delivering: rebuild it and force a frame.
        stopRenderTimer()
        lastSampledMouseLocation = NSEvent.mouseLocation
        startRenderTimer()
        overlays.forEach {
            if $0.renderer.particleSystem.hasVisibleContent(),
               !$0.renderer.isFrameInFlight {
                $0.renderer.particleSystem.update(now: now)
                let snapshot = Renderer.RenderSnapshot.capture(
                    from: $0.renderer.particleSystem,
                    now: now,
                    skipBloom: lastLoadDecision.skipBloom
                )
                $0.renderer.submitFrame(snapshot: snapshot, to: $0.view.metalLayer)
            }
        }
        overlays.forEach { $0.window.orderFrontRegardless() }
        reapplyTransparency()
    }

    /// Effects availability: the master switch AND, when the battery-saver
    /// toggle is on, AC power (desktops without a battery always count as AC).
    /// Also paused while any app in the disable-list is running.
    private var effectsAllowed: Bool {
        cachedSettings.enabled
            && (!cachedSettings.powerConnectedOnly || onACPower)
            && !listedAppBlocked
    }

    /// Whether input may spawn effects right now. The overlays are intentionally
    /// off screen during the built-in screenshot UI and (with
    /// showInFullscreen=false) behind a fullscreen app; clicks then belong to
    /// the app under the cursor. Ignoring them here also keeps
    /// ParticleSystem.pendingClicks from replaying every queued burst when the
    /// overlay returns.
    private var acceptsEffectInput: Bool {
        effectsAllowed
            && !screenshotUIMonitor.isActive
            && !fullscreenHidden
            && !loadPaused
            && !windowDragPaused
    }

    /// Apply the current settings and refresh the render loop. Called on any
    /// settings change and on power-state changes (battery saver).
    private func applyCurrentSettings() {
        cachedSettings = store.model
        listedAppBlocked = DisabledAppMatcher.isAnyRunning(listed: cachedSettings.disabledApps)
        overlays.forEach { _ = $0.view.updateDrawableSize(cap4K: cachedSettings.overlayCap4KEnabled) }
        if !cachedSettings.highLoadProtectionEnabled {
            loadProtection.reset()
            lastLoadDecision = .normal
            loadPaused = false
        }
        if !effectsAllowed || !cachedSettings.highLoadProtectionEnabled || !cachedSettings.highLoadHideOnWindowDrag {
            windowDragDetector.endDrag()
            windowDragPaused = false
        }
        applySettingsToRenderers()
        updateFullscreenState()
        syncGPUMonitor()
        syncRenderTimer()
        if !effectsAllowed {
            lastSampledMouseLocation = nil
            overlays.forEach { $0.renderer.particleSystem.clear() }
        }
        syncOverlayVisibility()
    }

    private func refreshListedAppBlock() {
        let blocked = DisabledAppMatcher.isAnyRunning(listed: cachedSettings.disabledApps)
        guard blocked != listedAppBlocked else { return }
        applyCurrentSettings()
    }

    /// Start the manual render loop at the configured refresh rate
    /// (idempotent). Uses a vsync-synced CADisplayLink (smooth, no
    /// frame-phase jitter). The MTKView keeps its own display link paused;
    /// we call draw() ourselves so rendering never depends on the MTKView's
    /// fragile display-link lifecycle.
    ///
    /// Power saving: the loop stops itself as soon as nothing is on screen
    /// (idle -> zero GPU work). Clicks / mouse moves / the click-loop wake it
    /// up again.
    private func desiredIdleMotionWakeMode() -> MouseMonitor.MotionWakeMode {
        guard acceptsEffectInput, renderDisplayLink == nil else {
            return .off
        }
        if cachedSettings.trailAlwaysVisible || !cachedSettings.shardsOnlyWhenHolding {
            return .moveAndDrag
        }
        return .dragOnly
    }

    private func syncMotionWakeMonitor() {
        mouseMonitor?.setMotionWakeMode(desiredIdleMotionWakeMode())
    }

    private func syncTypingMonitor() {
        if acceptsEffectInput && cachedSettings.typingEffectEnabled {
            let monitor = typingMonitor ?? TypingMonitor()
            if monitor.onKeystroke == nil {
                monitor.onKeystroke = { [weak self] anchor, text in
                    guard let self, self.acceptsEffectInput, self.cachedSettings.typingEffectEnabled else { return }
                    self.wakeOverlaysForEffect()
                    self.startRenderTimer()
                    self.addKeystroke(at: anchor, text: text)
                }
            }
            typingMonitor = monitor
            monitor.compatOptions = TypingCompatOptions(
                electronManualAX: cachedSettings.typingCompatElectron,
                enhancedAXEnabled: cachedSettings.typingEnhancedAXEnabled,
                enhancedAXApps: cachedSettings.typingEnhancedAXApps
            )
            monitor.start()
            monitor.prepareFrontmostApp()
        } else {
            typingMonitor?.stop()
        }
    }

    private func startRenderTimer() {
        // Never start rendering while overlays are intentionally hidden/paused.
        guard !screenshotUIMonitor.isActive,
              !fullscreenHidden,
              effectsAllowed,
              !loadPaused,
              !windowDragPaused,
              !idleHidden else { return }
        cancelIdleHideTimer()
        guard renderDisplayLink == nil, let overlayView = overlays.first?.view else { return }
        drawStalenessEMA = 0
        lastOverlayDrawTime = 0
        let link = overlayView.displayLink(target: self, selector: #selector(renderTick))
        link.preferredFrameRateRange = frameRateRange(for: cachedSettings.refreshRate)
        link.add(to: .main, forMode: .common)
        renderDisplayLink = link
        mouseMonitor?.setMotionWakeMode(.off)
    }

    private func stopRenderTimer(scheduleIdleHide: Bool = true) {
        let locBefore = NSEvent.mouseLocation
        renderDisplayLink?.invalidate()
        renderDisplayLink = nil
        syncMotionWakeMonitor()
        // If the cursor moved in the tiny gap while detaching the display link
        // and installing the global wake monitor, immediately resume.
        if scheduleIdleHide,
           acceptsEffectInput,
           !idleHidden,
           desiredIdleMotionWakeMode() != .off,
           NSEvent.mouseLocation != locBefore {
            startRenderTimer()
            return
        }
        if scheduleIdleHide {
            scheduleIdleHideIfNeeded()
        }
    }

    private func frameRateRange(for rate: Int) -> CAFrameRateRange {
        CAFrameRateRange(minimum: 24, maximum: 240, preferred: Float(max(1, rate)))
    }

    /// One render tick (called by the display link / fallback timer).
    ///
    /// Samples the live mouse position every frame so the trail stays dense
    /// (smooth curves, no polylines) even when the OS coalesces mouse-moved
    /// events while the main thread is busy rendering.
    @objc private func renderTick() {
        guard !overlays.isEmpty else { return }
        guard !shouldHideOverlays else { return }
        let now = CACurrentMediaTime()
        lastRenderTickTime = now
        hudCounters.ticks += 1

        if (NSEvent.pressedMouseButtons & 1) == 0 {
            windowDragDetector.endDrag()
        }

        let policy = LoadProtectionPolicy.from(cachedSettings)
        var maxInFlightMs: Double = 0
        for overlay in overlays {
            let metrics = overlay.renderer.latestFrameMetrics()
            let oid = ObjectIdentifier(overlay.renderer)
            if metrics.sequence != lastSeenMetricsSeq[oid] {
                lastSeenMetricsSeq[oid] = metrics.sequence
                lastOverlayDrawTime = metrics.lastCompletedAt
                if policy.enabled {
                    loadProtection.recordFrameCompletion(
                        turnaroundMs: metrics.lastTurnaroundMs,
                        at: metrics.lastCompletedAt > 0 ? metrics.lastCompletedAt : now,
                        policy: policy
                    )
                }
            }
            let elapsed = overlay.renderer.inFlightElapsedMs(now: now)
            if elapsed > maxInFlightMs {
                maxInFlightMs = elapsed
            }
        }
        if policy.enabled && maxInFlightMs >= Double(policy.thresholdMs) * LoadProtectionController.severeMultiplier {
            loadProtection.recordInFlightStall(elapsedMs: maxInFlightMs, at: now, policy: policy)
        }

        if effectsAllowed, lastOverlayDrawTime > 0 {
            let staleness = now - lastOverlayDrawTime
            if staleness < DrawPacer.resetGap {
                drawStalenessEMA = drawStalenessEMA * 0.9 + max(0, staleness) * 0.1
            } else {
                drawStalenessEMA = 0
            }
        } else {
            drawStalenessEMA = 0
        }

        _ = drawPacer.shouldDraw(at: now, budget: currentRenderInterval)
        let (lpAllows, decision) = loadProtection.shouldSubmitDraw(
            at: now,
            budget: currentRenderInterval,
            pacerDegraded: drawPacer.degraded,
            policy: policy
        )
        lastLoadDecision = decision

        if decision.pauseRendering {
            hudCounters.pacerSkips += 1
            if !loadPaused {
                loadPaused = true
                syncOverlayVisibility()
            }
            return
        } else if loadPaused {
            loadPaused = false
            syncOverlayVisibility()
        }

        let (wantTrail, wantMoveShards, holdEmitting) = samplePointerInput(
            now: now,
            reduceParticles: decision.reduceParticles
        )

        let drawNow = (policy.enabled && policy.throttleFPS) ? lpAllows : true
        var drewContent = false
        if drawNow {
            for overlay in overlays {
                let ps = overlay.renderer.particleSystem
                guard ps.hasActiveParticles() else {
                    hudCounters.emptySkips += 1
                    continue
                }
                guard ps.hasVisibleContent() else {
                    ps.update(now: now)
                    hudCounters.emptySkips += 1
                    continue
                }
                guard !overlay.renderer.isFrameInFlight else {
                    hudCounters.inFlightSkips += 1
                    continue
                }
                ps.update(now: now)
                let snapshot = Renderer.RenderSnapshot.capture(
                    from: ps,
                    now: now,
                    skipBloom: decision.skipBloom
                )
                if overlay.renderer.submitFrame(snapshot: snapshot, to: overlay.view.metalLayer) {
                    hudCounters.draws += 1
                    drewContent = true
                }
            }
        } else {
            hudCounters.pacerSkips += 1
        }

        if drewContent {
            screenDirty = true
        } else if screenDirty && !overlays.contains(where: { $0.renderer.particleSystem.hasVisibleContent() }) {
            var clearedAll = true
            for overlay in overlays {
                if overlay.renderer.isFrameInFlight {
                    clearedAll = false
                    continue
                }
                overlay.view.hideMetalLayer()
                overlay.renderer.resetRegionState()
            }
            if clearedAll { screenDirty = false }
        }

        let cursorMovedSinceSample = (wantTrail || wantMoveShards)
            && NSEvent.mouseLocation != lastSampledMouseLocation
        if !holdEmitting,
           !screenDirty,
           !cursorMovedSinceSample,
           !overlays.contains(where: { $0.renderer.particleSystem.hasActiveParticles() }) {
            stopRenderTimer()
        }
    }

    private func samplePointerInput(now: Double, reduceParticles: Bool) -> (wantTrail: Bool, wantMoveShards: Bool, holdEmitting: Bool) {
        guard acceptsEffectInput else {
            lastSampledMouseLocation = nil
            overlays.forEach { $0.renderer.particleSystem.resetHoldState() }
            return (false, false, false)
        }
        let heldButton = heldClickButton()
        let holdActive = cachedSettings.holdParticlesEnabled && cachedSettings.holdParticlesRate > 0 && !reduceParticles
        let dragging = (NSEvent.pressedMouseButtons & 0b111) != 0
        if (NSEvent.pressedMouseButtons & 1) != 0,
           cachedSettings.highLoadProtectionEnabled,
           cachedSettings.highLoadHideOnWindowDrag {
            windowDragDetector.pointerMoved(
                to: NSEvent.mouseLocation,
                primaryScreenHeight: primaryScreenHeight,
                overlayWindowNumbers: overlayWindowNumbers
            )
        }
        let wantTrail = cachedSettings.trailAlwaysVisible || dragging
        let wantMoveShards = (!cachedSettings.shardsOnlyWhenHolding || dragging) && !reduceParticles

        if wantTrail || wantMoveShards {
            let point = NSEvent.mouseLocation
            if point != lastSampledMouseLocation {
                let previousPoint = lastSampledMouseLocation
                lastSampledMouseLocation = point
                if let routed = overlay(containing: point) {
                    var seedFrom: SIMD2<Float>?
                    var seedTime: Double?
                    if wantTrail,
                       routed.overlay.renderer.particleSystem.trail.isEmpty,
                       let prev = previousPoint,
                       let prevRouted = overlay(containing: prev),
                       prevRouted.overlay === routed.overlay {
                        let dist = simd_distance(prevRouted.localPoint, routed.localPoint)
                        if dist > ParticleSystem.minTrailMoveEpsilon && dist <= 200 {
                            seedFrom = prevRouted.localPoint
                            seedTime = now - min(currentRenderInterval, 0.05)
                        }
                    }
                    routed.overlay.renderer.particleSystem.addPointerSample(
                        at: routed.localPoint,
                        emitTrail: wantTrail,
                        emitShards: wantMoveShards,
                        button: heldButton ?? .left,
                        seedFrom: seedFrom,
                        seedTime: seedTime
                    )
                }
            }
        } else {
            lastSampledMouseLocation = nil
        }

        if holdActive, let button = heldButton {
            let point = NSEvent.mouseLocation
            let routed = overlay(containing: point)
            for ov in overlays {
                if let routed, ov === routed.overlay {
                    ov.renderer.particleSystem.updateHoldShards(
                        at: routed.localPoint,
                        button: button,
                        now: now
                    )
                } else {
                    ov.renderer.particleSystem.resetHoldState()
                }
            }
        } else {
            overlays.forEach { $0.renderer.particleSystem.resetHoldState() }
        }
        return (wantTrail, wantMoveShards, holdActive && heldButton != nil)
    }

    /// Update the driver if the effect refresh rate changed while it is
    /// running (idle-stopped drivers pick up the new rate on their next wake).
    private func syncRenderTimer() {
        let interval = 1.0 / Double(max(1, cachedSettings.refreshRate))
        if abs(interval - currentRenderInterval) > 0.0001 {
            currentRenderInterval = interval
            drawPacer.reset(budget: interval)
            renderDisplayLink?.preferredFrameRateRange = frameRateRange(for: cachedSettings.refreshRate)
        }
    }

    /// Fullscreen handling for the persistent per-screen NSPanels:
    ///  - showInFullscreen=true (default): each panel is already a
    ///    fullScreenAuxiliary member of every Space, so macOS carries it into
    ///    the fullscreen app's Space automatically — nothing to do here.
    ///  - showInFullscreen=false: when a fullscreen app is active, hide + stop
    ///    rendering so no GPU work happens behind it; resume on desktop.
    private func updateFullscreenState() {
        guard !overlays.isEmpty else { return }
        if cachedSettings.showInFullscreen {
            lastFullscreenState = nil
            if fullscreenHidden {
                fullscreenHidden = false
                syncOverlayVisibility()
            }
            return
        }
        let fullscreen = isFullscreenAppActive()
        guard fullscreen != lastFullscreenState else { return }
        lastFullscreenState = fullscreen
        fullscreenHidden = fullscreen
        syncOverlayVisibility()
    }

    /// Best-effort detection of whether the frontmost app has a fullscreen
    /// window covering any attached display (layer 0, on-screen, screen-sized
    /// bounds). Bounds/layer need no screen-recording permission (only names
    /// do).
    private func isFullscreenAppActive() -> Bool {
        let screenFrames = NSScreen.screens.map(\.frame)
        guard !screenFrames.isEmpty else { return false }
        guard let list = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly], kCGNullWindowID
        ) as? [[String: Any]] else { return false }
        let frontPID = Int(
            NSWorkspace.shared.frontmostApplication?.processIdentifier ?? -1
        )
        for info in list {
            guard let pid = info[kCGWindowOwnerPID as String] as? Int,
                  pid == frontPID else { continue }
            guard let layer = info[kCGWindowLayer as String] as? Int,
                  layer == 0 else { continue }
            guard let bounds = info[kCGWindowBounds as String] as? [String: Any],
                  let w = bounds["Width"] as? Double,
                  let h = bounds["Height"] as? Double else { continue }
            let coversAnyScreen = screenFrames.contains { frame in
                w >= frame.width * 0.97 && h >= frame.height * 0.97
            }
            if coversAnyScreen {
                return true
            }
        }
        return false
    }

    private func updateStatus() {
        guard let label = statusLabel else { return }
        let now = CACurrentMediaTime()
        let elapsed = max(0.001, now - lastHUDUpdate)
        let prev = lastHUDCounters
        let current = hudCounters
        func rate(_ nowVal: Int, _ previousVal: Int) -> Int {
            max(0, Int(Double(nowVal - previousVal) / elapsed))
        }
        defer {
            lastHUDUpdate = now
            lastHUDCounters = current
        }

        var drawAgeText = "n/a"
        if lastOverlayDrawTime > 0 {
            drawAgeText = String(format: "%.0f", (now - lastOverlayDrawTime) * 1000)
        }
        let primaryOverlay = overlays.first
        let primaryRenderer = primaryOverlay?.renderer
        let metrics = primaryRenderer?.latestFrameMetrics() ?? Renderer.FrameMetrics()
        let bloomState = primaryRenderer.map { $0.bloomEnabled ? "ON" : "OFF" } ?? "?"
        label.stringValue = String(
            format: "tick=%d/s draw=%d/s skip(pacer=%d inflight=%d empty=%d) lp=%d gpu=%.1fms(dw=%.1f) gutil=%d%% drag=%d vis=%d res=%dx%d drawAge=%@ms | bloom=%@ trail=%d",
            rate(current.ticks, prev.ticks),
            rate(current.draws, prev.draws),
            rate(current.pacerSkips, prev.pacerSkips),
            rate(current.inFlightSkips, prev.inFlightSkips),
            rate(current.emptySkips, prev.emptySkips),
            lastLoadDecision.level,
            metrics.lastTurnaroundMs,
            metrics.lastDrawableWaitMs,
            gpuMonitor.latestUtilizationPercent,
            windowDragPaused ? 1 : 0,
            overlaysOrderedOut ? 0 : 1,
            metrics.drawableWidth,
            metrics.drawableHeight,
            drawAgeText,
            bloomState,
            primaryRenderer?.particleSystem.trail.count ?? 0
        )
    }

    /// Minimal Edit menu so standard shortcuts (⌘A/C/X/V/Z/⇧⌘Z) route to
    /// focused text fields when the panel or color picker is active.
    private func setupMainMenu() {
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appSubmenu = NSMenu()
        appSubmenu.addItem(NSMenuItem(title: L10n.t("quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appItem.submenu = appSubmenu

        let editItem = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"))
        editMenu.addItem(NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "Z"))
        editMenu.addItem(.separator())
        editMenu.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editMenu.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editMenu.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editMenu.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        NSApp.mainMenu = mainMenu
    }

    /// Menu bar (status) icon using the Blue Archive bar icon.
    /// Rendered at 22pt (chosen for clarity). The bar icon artwork was shrunk
    /// inside the SVG canvas so the glyph reads well at this size;
    /// 22px = 1x, 44px = 2x at 22pt.
    /// Clicking the icon shows a menu: open/close the management panel, quit.
    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            let image = NSImage(size: NSSize(width: 22, height: 22))
            if let rep = loadIcon(name: "bar_icon_22")?.representations.first {
                rep.size = NSSize(width: 22, height: 22)
                image.addRepresentation(rep)
            }
            if let rep = loadIcon(name: "bar_icon_44")?.representations.first {
                rep.size = NSSize(width: 22, height: 22)
                image.addRepresentation(rep)
            }
            image.isTemplate = true
            button.image = image
        }
        let menu = NSMenu()
        // Quick toggle: flip the master switch without opening the panel.
        let effectsItem = NSMenuItem(
            title: cachedSettings.enabled ? L10n.t("disableEffects") : L10n.t("enableEffects"),
            action: #selector(toggleEffectsEnabled(_:)),
            keyEquivalent: ""
        )
        effectsItem.target = self
        menu.addItem(effectsItem)
        effectsMenuItem = effectsItem
        menu.addItem(.separator())
        // Static "open" item: the panel is closed via its own traffic-light
        // button, so the menu item never toggles its label.
        let openItem = NSMenuItem(
            title: L10n.t("openPanel"),
            action: #selector(openPanel(_:)),
            keyEquivalent: "o"
        )
        openItem.target = self
        menu.addItem(openItem)
        menu.addItem(.separator())
        let quitItem = NSMenuItem(
            title: L10n.t("quit"),
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        quitItem.target = NSApp
        menu.addItem(quitItem)
        // Refresh the toggle label every time the menu opens.
        menu.delegate = self
        item.menu = menu
        statusItem = item
    }

    @objc private func toggleEffectsEnabled(_ sender: Any?) {
        store.binding(\.enabled).wrappedValue.toggle()
    }

    /// Keep the quick-toggle label in sync with the current state.
    func menuNeedsUpdate(_ menu: NSMenu) {
        effectsMenuItem?.title = cachedSettings.enabled
            ? L10n.t("disableEffects")
            : L10n.t("enableEffects")
    }

    @objc private func openPanel(_ sender: Any?) {
        // Idempotent: opens the panel, or brings it forward if already open.
        showSettingsPanel()
    }

    /// A second launch of the .app while this instance owns the lock posts the
    /// distributed notification handled here. Runs on the main thread.
    @objc private func handleShowSettingsRequest(_ notification: Notification) {
        dlog("[instance] settings panel requested by a second launch")
        showSettingsPanel()
    }

    /// Finder `open` on an already-running app normally goes through the
    /// reopen path instead of launching a second process. Treat it exactly
    /// like a repeated launch so the panel always appears.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        dlog("[instance] reopen requested — showing settings panel")
        showSettingsPanel()
        return true
    }

    private func showSettingsPanel() {
        settingsPanel?.show()
    }

    private func loadIcon(name: String) -> NSImage? {
        guard let url = findResourceURL(name: name, ext: "png") else { return nil }
        return NSImage(contentsOf: url)
    }
}