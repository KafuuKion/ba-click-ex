import Foundation
import CoreGraphics
import QuartzCore
import simd

struct RingParticle {
    var radius: Float
    var rotation: Float
    var angularBlend: Float
    var angularVelocity: Float
}

struct ClickBurst {
    var position: SIMD2<Float>
    var ageMs: Double
    var diskRotation: Float
    var rings: [RingParticle]
    var button: ClickButton = .left
    var showDisk: Bool = true
    var showRings: Bool = true
    var isTyping: Bool = false
    /// Picked at spawn when disk color mode is random. nil uses original keyframes.
    var diskTint: SIMD3<Float>? = nil
    /// Picked independently of `diskTint` when ring color mode is random.
    var ringTint: SIMD3<Float>? = nil
    /// Picked at spawn when glow color mode is sampled. Used for the HDR click halo.
    var glowTint: SIMD3<Float>? = nil
}

struct KeyGlyphParticle {
    var text: String
    var mode: TypingPopMode = .burst
    var position: SIMD2<Float>
    var velocity: SIMD2<Float> = .zero
    var startPosition: SIMD2<Float>
    var offsetVector: SIMD2<Float>
    var ageMs: Double
    var lifetimeMs: Double
    var sizeMultiplier: Float = 1.0
    var rotation: Float
    var tint: SIMD3<Float>?

    var currentPosition: SIMD2<Float> {
        switch mode {
        case .burst:
            return position
        case .single:
            let t = min(max(Float(ageMs / max(lifetimeMs, 1)), 0), 1)
            let ease = 1 - (1 - t) * (1 - t)
            return startPosition + offsetVector * ease
        }
    }
}

struct PendingKeyEffect {
    var position: SIMD2<Float>
    var text: String
}

struct ShardParticle {
    var position: SIMD2<Float>
    var velocity: SIMD2<Float>
    var ageMs: Double
    var lifetimeMs: Double
    var size: Float
    var textureFrame: Int
    /// Imported SVG id when a theme particle was picked; nil uses the triangle.
    var themeId: String?
    /// Optional 0...255 RGB tint. nil uses the original BA color keyframes.
    var tint: SIMD3<Float>?
    var button: ClickButton = .left
}

struct TrailPoint {
    var position: SIMD2<Float>
    var time: Double
    /// Picked at append when trail color mode is sampled. nil uses original/solid/gradient.
    var tint: SIMD3<Float>? = nil
    /// Picked independently when glow color mode is sampled. Adjacent points are
    /// joined with a gradient (hue-arc for randomHue, RGB for a palette).
    var glowTint: SIMD3<Float>? = nil
    var button: ClickButton = .left
    var transitionFromButton: ClickButton? = nil
    var transitionProgress: Float = 1
    var isSample: Bool = true
}

/// Ports the web project's FX_Touch particle state more faithfully:
/// click bursts contain rotating dissolve rings + disk; shards fly outward;
/// a separate trail keeps the most recent cursor path.
final class ParticleSystem {
    var bursts: [ClickBurst] = []
    var shards: [ShardParticle] = []
    var trail: [TrailPoint] = []
    var keyGlyphs: [KeyGlyphParticle] = []

    private(set) var pendingClicks: [SIMD2<Float>] = []
    private var pendingClickButtons: [ClickButton] = []
    private(set) var pendingKeys: [PendingKeyEffect] = []
    private var scale: Float = 1
    var ringScale: Float = 1
    var shardScale: Float = 1
    var themeAssets: [ThemeAsset] = []
    var themePickRoll: () -> Float = { Float.random(in: 0..<1) }
    var shardFlickerEnabled: Bool = true
    var particleColorMode: String = ParticleColorMode.original.rawValue
    var particleColorHex: String = ColorHex.defaultParticle
    var particlePalette: [WeightedColor] = []
    var trailColorMode: String = TrailColorMode.original.rawValue
    var trailPalette: [WeightedColor] = []
    var glowColorMode: String = TrailColorMode.original.rawValue
    var glowPalette: [WeightedColor] = []
    var diskColorMode: String = TrailColorMode.original.rawValue
    var diskPalette: [WeightedColor] = []
    var ringColorMode: String = TrailColorMode.original.rawValue
    var ringPalette: [WeightedColor] = []
    var trailHueSaturation: Float = EffectColoring.defaultHueSaturation
    var trailHueValue: Float = EffectColoring.defaultHueValue
    var trailHueStride: Float = Float(EffectColoring.defaultHueStride)
    var glowHueSaturation: Float = EffectColoring.defaultHueSaturation
    var glowHueValue: Float = EffectColoring.defaultHueValue
    var glowHueStride: Float = Float(EffectColoring.defaultHueStride)
    var diskHueSaturation: Float = EffectColoring.defaultHueSaturation
    var diskHueValue: Float = EffectColoring.defaultHueValue
    var ringHueSaturation: Float = EffectColoring.defaultHueSaturation
    var ringHueValue: Float = EffectColoring.defaultHueValue
    var particleHueSaturation: Float = EffectColoring.defaultHueSaturation
    var particleHueValue: Float = EffectColoring.defaultHueValue
    /// Latest sampled glow tint (click, or the newest trail point). Bloom overlay
    /// uses it when glow is a uniform solid; sampled glow is stored per point.
    var glowTint: SIMD3<Float>?
    var colorRoll: () -> Float = { Float.random(in: 0..<1) }
    private var trailHueState = HueStrideState()
    private var glowHueState = HueStrideState()
    var diskLifetimeMs: Double = Double(BAEffect.disk.lifetimeMs)
    var ringLifetimeMs: Double = Double(BAEffect.rings.lifetimeMs)
    var clickShardLifetimeMs: Double = 650
    var clickShardSpreadScale: Float = FXSettings.defaultClickShardSpreadScale
    var holdParticlesEnabled: Bool = FXSettings.defaultHoldParticlesEnabled
    var holdParticlesRate: Float = FXSettings.defaultHoldParticlesRate
    var rightClickColor: ClickButtonColorConfig = FXSettings.defaultRightClickColor
    var middleClickColor: ClickButtonColorConfig = FXSettings.defaultMiddleClickColor
    var typingPopMode: String = FXSettings.defaultTypingPopMode
    var typingParticlesEnabled: Bool = FXSettings.defaultTypingParticlesEnabled
    var typingDiskEnabled: Bool = FXSettings.defaultTypingDiskEnabled
    var typingRingEnabled: Bool = FXSettings.defaultTypingRingEnabled
    var typingBurstCount: Int = FXSettings.defaultTypingBurstCount
    var typingSpreadScale: Float = FXSettings.defaultTypingSpreadScale
    var typingLifetimeMs: Double = Double(FXSettings.defaultTypingLifetimeMs)
    var typingPopDistance: Float = FXSettings.defaultTypingPopDistance
    var typingColorMode: String = FXSettings.defaultTypingColorMode
    var typingPalette: [WeightedColor] = FXSettings.defaultTypingPalette
    var typingHueSaturation: Float = EffectColoring.defaultHueSaturation
    var typingHueValue: Float = EffectColoring.defaultHueValue
    var typingDiskScale: Float = FXSettings.defaultDiskScale
    var typingDiskLifetimeMs: Double = Double(FXSettings.defaultDiskLifetimeMs)
    var typingDiskColorMode: String = FXSettings.defaultDiskColorMode
    var typingDiskPalette: [WeightedColor] = FXSettings.defaultDiskPalette
    var typingDiskHueSaturation: Float = EffectColoring.defaultHueSaturation
    var typingDiskHueValue: Float = EffectColoring.defaultHueValue
    var typingRingScale: Float = FXSettings.defaultRingScale
    var typingRingLifetimeMs: Double = Double(FXSettings.defaultRingLifetimeMs)
    var typingRingColorMode: String = FXSettings.defaultRingColorMode
    var typingRingPalette: [WeightedColor] = FXSettings.defaultRingPalette
    var typingRingHueSaturation: Float = EffectColoring.defaultHueSaturation
    var typingRingHueValue: Float = EffectColoring.defaultHueValue
    private var lastTime: Double = 0
    private var lastTrailPoint: SIMD2<Float> = .zero
    private var lastPointerPosition: SIMD2<Float>?
    /// When `lastPointerPosition` was fed; anchors older than
    /// `trailAnchorTimeout` are stale and must not spawn shards.
    private var lastPointerTime: Double?
    private var trailDistanceSinceShard: Float = 0
    private var trailTintDistance: Float = 0
    private var lastHoldUpdateTime: Double?
    private var holdSpawnAccumulator: Double = 0

    static let baseHoldSpawnsPerSecond: Double = 12.0
    static let maxKeyGlyphCount = BAEffect.shards.maxCount

    func setViewportHeight(_ height: CGFloat) {
        // Window bounds on macOS are already in logical points (scaled by Display
        // Settings, e.g. 1920x1080 vs 3840x2160 HiDPI), so keep a 1:1 point scale.
        _ = height
        scale = BAEffect.logicalPointScale
    }

    func addClick(at position: SIMD2<Float>, button: ClickButton = .left) {
        pendingClicks.append(position)
        pendingClickButtons.append(button)
    }

    func addKeystroke(at position: SIMD2<Float>, text: String) {
        guard !text.isEmpty else { return }
        pendingKeys.append(PendingKeyEffect(position: position, text: text))
    }

    /// Draw size for a shard/triangle. `triangleScale` is the global size
    /// control (requirement 7) and the 100% baseline for SVG themes.
    static func shardDrawSize(spawnedSize: Float, progress: Float, triangleScale: Float) -> Float {
        spawnedSize * BAEval.hermite(BAEffect.shards.sizeKeys, progress) * triangleScale
    }

    /// Trail anchors older than this are stale: with per-display routing the
    /// cursor was being fed to ANOTHER display (or the loop was idle-stopped),
    /// so the delta from such an anchor spans the whole absence and would
    /// spawn a full garbage shard line (up to maxCount) in a single tick.
    /// Matches the trail lifetime — a real segment is never this gapped.
    static let trailAnchorTimeout: Double = 0.3

    /// Minimum cursor movement (in points) before appending a trail point.
    static let minTrailMoveEpsilon: Float = 0.001

    /// One mouse sample may span many `minVertexDistance` steps. Cap the
    /// fill so a 5k-pixel flick cannot explode the ribbon; leftover length
    /// is still sliced in the renderer.
    static let maxTrailFillSteps = 48

    /// Vertices to insert for one jump, including the new sample. 0 means
    /// the position did not change; any non-zero movement below `minDistance`
    /// still returns 1 so slow cursor moves emit a point every tick.
    static func trailFillCount(distance: Float, minDistance: Float) -> Int {
        guard distance > minTrailMoveEpsilon else { return 0 }
        guard minDistance > 0, distance >= minDistance else { return 1 }
        let raw = Int(ceil(Double(distance / minDistance)))
        return min(maxTrailFillSteps, max(1, raw))
    }

    func addTrailPoint(at position: SIMD2<Float>) {
        addPointerSample(at: position, emitTrail: true, emitShards: true, button: .left)
    }

    func addPointerSample(
        at position: SIMD2<Float>,
        emitTrail: Bool,
        emitShards: Bool,
        button: ClickButton = .left,
        seedFrom: SIMD2<Float>? = nil,
        seedTime: Double? = nil
    ) {
        let now = CACurrentMediaTime()

        if emitShards,
           let previous = lastPointerPosition,
           let anchorTime = lastPointerTime,
           now - anchorTime <= Self.trailAnchorTimeout {
            let delta = position - previous
            let length = simd_length(delta)
            if length > 0 {
                spawnTrailShards(from: previous, to: position, distance: length, button: button)
            }
        }
        lastPointerPosition = position
        lastPointerTime = now

        guard emitTrail else { return }
        var trailWasEmpty = trail.isEmpty
        let minDistance = BAEffect.trail.minVertexDistance * scale

        if trailWasEmpty {
            trailHueState.reset()
            glowHueState.reset()
            trailTintDistance = 0
            let initialTrailTint = nextPathTint(
                mode: trailColorMode,
                palette: trailPalette,
                saturation: trailHueSaturation,
                value: trailHueValue,
                stride: trailHueStride,
                state: &trailHueState
            )
            let initialGlowTint = nextPathTint(
                mode: glowColorMode,
                palette: glowPalette,
                saturation: glowHueSaturation,
                value: glowHueValue,
                stride: glowHueStride,
                state: &glowHueState
            )
            if let seed = seedFrom, simd_distance(seed, position) > Self.minTrailMoveEpsilon {
                let startTime = min(seedTime ?? (now - 0.016), now)
                trail.append(
                    TrailPoint(
                        position: seed,
                        time: startTime,
                        tint: initialTrailTint,
                        glowTint: initialGlowTint,
                        button: button,
                        isSample: true
                    )
                )
                lastTrailPoint = seed
                glowTint = initialGlowTint
                trailWasEmpty = false
            } else {
                trail.append(
                    TrailPoint(
                        position: position,
                        time: now,
                        tint: initialTrailTint,
                        glowTint: initialGlowTint,
                        button: button,
                        isSample: true
                    )
                )
                lastTrailPoint = position
                glowTint = initialGlowTint
                return
            }
        }

        let gap = simd_distance(lastTrailPoint, position)
        let fillCount = Self.trailFillCount(distance: gap, minDistance: minDistance)
        guard fillCount > 0 else { return }

        let from = trail[trail.count - 1]
        trailTintDistance += gap
        let shouldResampleTint = minDistance <= 0
            || trailTintDistance >= minDistance
            || from.button != button
        let trailTint: SIMD3<Float>?
        let pointGlowTint: SIMD3<Float>?
        if shouldResampleTint {
            if minDistance > 0 {
                trailTintDistance = trailTintDistance.truncatingRemainder(dividingBy: minDistance)
            }
            trailTint = nextPathTint(
                mode: trailColorMode,
                palette: trailPalette,
                saturation: trailHueSaturation,
                value: trailHueValue,
                stride: trailHueStride,
                state: &trailHueState
            )
            pointGlowTint = nextPathTint(
                mode: glowColorMode,
                palette: glowPalette,
                saturation: glowHueSaturation,
                value: glowHueValue,
                stride: glowHueStride,
                state: &glowHueState
            )
        } else {
            trailTint = from.tint
            pointGlowTint = from.glowTint
        }

        let trailHue = EffectColoring.isRandomHueMode(trailColorMode)
        let glowHue = EffectColoring.isRandomHueMode(glowColorMode)
        for step in 1...fillCount {
            let t = Float(step) / Float(fillCount)
            let isIntermediateSwitch = from.button != button && step < fillCount
            trail.append(
                TrailPoint(
                    position: from.position + (position - from.position) * t,
                    time: from.time + (now - from.time) * Double(t),
                    tint: Self.lerpPathTint(from.tint, trailTint, t: t, alongHue: trailHue),
                    glowTint: Self.lerpPathTint(from.glowTint, pointGlowTint, t: t, alongHue: glowHue),
                    button: button,
                    transitionFromButton: isIntermediateSwitch ? from.button : nil,
                    transitionProgress: isIntermediateSwitch ? t : 1,
                    isSample: step == fillCount
                )
            )
        }
        lastTrailPoint = position
    }

    /// Fill vertices inherit color from the two mouse samples. They must
    /// not call `nextPathTint` or they would consume hue stride.
    static func lerpPathTint(
        _ from: SIMD3<Float>?,
        _ to: SIMD3<Float>?,
        t: Float,
        alongHue: Bool
    ) -> SIMD3<Float>? {
        switch (from, to) {
        case (nil, nil):
            return nil
        case (let a?, nil):
            return a
        case (nil, let b?):
            return b
        case (let a?, let b?):
            if alongHue {
                return EffectColoring.lerpHueBytes(a, b, t: t)
            }
            return a + (b - a) * t
        }
    }

    func update(now: Double) {
        if lastTime == 0 {
            lastTime = now
        }

        for index in pendingClicks.indices {
            let button = index < pendingClickButtons.count ? pendingClickButtons[index] : .left
            spawnClick(at: pendingClicks[index], button: button)
        }
        pendingClicks.removeAll()
        pendingClickButtons.removeAll()

        for key in pendingKeys {
            spawnKeystroke(at: key.position, text: key.text)
        }
        pendingKeys.removeAll()

        let deltaMs = (now - lastTime) * 1000
        if deltaMs > 0 {
            // Clamp the step so a big frame gap (runloop hiccup, Space
            // animation) advances the effect by at most ~2 frames instead of
            // teleporting/skipping the whole ~0.45s animation.
            let step = min(deltaMs, 33.0)
            updateBursts(deltaMs: step)
            updateShards(deltaMs: step)
            updateKeyGlyphs(deltaMs: step)
        }

        bursts.removeAll { burst in
            let maxLife = burst.isTyping
                ? max(burst.showDisk ? typingDiskLifetimeMs : 0, burst.showRings ? typingRingLifetimeMs : 0)
                : max(diskLifetimeMs, ringLifetimeMs)
            return burst.ageMs >= maxLife
        }
        shards.removeAll { $0.ageMs >= $0.lifetimeMs }
        trail.removeAll { now - $0.time >= BAEffect.trail.lifetimeSec }
        keyGlyphs.removeAll { $0.ageMs >= $0.lifetimeMs }

        lastTime = now
    }

    func hasActiveParticles() -> Bool {
        !bursts.isEmpty || !shards.isEmpty || !trail.isEmpty || !pendingClicks.isEmpty || !keyGlyphs.isEmpty || !pendingKeys.isEmpty
    }

    /// True when at least one drawable primitive will be emitted (a 1-point
    /// trail ribbon emits 0 vertices and must not force blank Metal presents).
    func hasVisibleContent() -> Bool {
        !bursts.isEmpty || !shards.isEmpty || !pendingClicks.isEmpty || !keyGlyphs.isEmpty || !pendingKeys.isEmpty || trail.count >= 2
    }

    /// Immediately drop every particle/trail/queued click (used when the
    /// effect master switch is turned off).
    func clear() {
        bursts.removeAll()
        shards.removeAll()
        trail.removeAll()
        keyGlyphs.removeAll()
        pendingClicks.removeAll()
        pendingClickButtons.removeAll()
        pendingKeys.removeAll()
        glowTint = nil
        lastTrailPoint = .zero
        lastPointerPosition = nil
        lastPointerTime = nil
        trailDistanceSinceShard = 0
        trailTintDistance = 0
        trailHueState.reset()
        glowHueState.reset()
        resetHoldState()
    }

    func resetHoldState() {
        lastHoldUpdateTime = nil
        holdSpawnAccumulator = 0
    }

    func updateHoldShards(at position: SIMD2<Float>, button: ClickButton, now: Double) {
        guard holdParticlesEnabled, holdParticlesRate > 0 else {
            resetHoldState()
            return
        }
        guard let prev = lastHoldUpdateTime else {
            lastHoldUpdateTime = now
            return
        }
        lastHoldUpdateTime = now
        let dt = min(max(now - prev, 0), 0.1)
        holdSpawnAccumulator += dt * Self.baseHoldSpawnsPerSecond * Double(holdParticlesRate)
        let count = Int(holdSpawnAccumulator)
        guard count > 0 else { return }
        holdSpawnAccumulator -= Double(count)
        for _ in 0..<count {
            guard shards.count < BAEffect.shards.maxCount else { break }
            spawnTrailShard(at: position, button: button)
        }
    }

    // MARK: - Spawning

    private func customColorConfig(for button: ClickButton) -> ClickButtonColorConfig? {
        switch button {
        case .left:
            return nil
        case .right:
            return rightClickColor.isCustomColor ? rightClickColor : nil
        case .middle:
            return middleClickColor.isCustomColor ? middleClickColor : nil
        }
    }

    private func makeClickRings(ringScaleOverride: Float? = nil) -> [RingParticle] {
        let activeRingScale = ringScaleOverride ?? ringScale
        var rings: [RingParticle] = []
        rings.reserveCapacity(BAEffect.rings.count)
        for _ in 0..<BAEffect.rings.count {
            let angularBlend = Float.random(in: 0...1)
            rings.append(
                RingParticle(
                    radius: Float.random(in: BAEffect.rings.radiusMin...BAEffect.rings.radiusMax) * activeRingScale * scale,
                    rotation: Float.random(in: 0..<(2 * .pi)),
                    angularBlend: angularBlend,
                    angularVelocity: ringAngularVelocity(angularBlend: angularBlend, progress: 0)
                )
            )
        }
        return rings
    }

    private func spawnBurstShards(at position: SIMD2<Float>, count: Int, button: ClickButton) {
        let speedRange = BAEffect.shards.clickSpeedMin...BAEffect.shards.clickSpeedMax
        let sizeRange = BAEffect.shards.sizeMin...BAEffect.shards.sizeMax
        let lifetimeRange = clickShardLifetimeRange()
        let spread = max(clickShardSpreadScale, 0)
        let referenceLifetimeSec = Float(FXSettings.defaultClickShardLifetimeMs / 1000)

        for _ in 0..<count {
            guard shards.count < BAEffect.shards.maxCount else { break }
            let angle = Float.random(in: 0..<(2 * .pi))
            let dir = SIMD2<Float>(cos(angle), sin(angle))
            let baseSpeed = Float.random(in: speedRange) * scale * shardScale
            let lifetimeMs = Double(Float.random(in: lifetimeRange))
            let lifetimeSec = max(Float(lifetimeMs / 1000), 0.001)
            let radius = BAEffect.shards.clickRadius * scale * shardScale
            let travelDistance = baseSpeed * referenceLifetimeSec * spread
            let velocity = dir * (travelDistance / lifetimeSec)
            shards.append(
                ShardParticle(
                    position: position + dir * radius,
                    velocity: velocity,
                    ageMs: 0,
                    lifetimeMs: lifetimeMs,
                    size: Float.random(in: sizeRange) * scale * shardScale,
                    textureFrame: Int.random(in: 0...1),
                    themeId: ThemeSampler.pickId(assets: themeAssets, roll: themePickRoll()),
                    tint: nextShardTint(for: button),
                    button: button
                )
            )
        }
    }

    private func spawnClick(at position: SIMD2<Float>, button: ClickButton = .left) {
        let rings = makeClickRings()

        let clickGlowTint: SIMD3<Float>?
        let diskTint: SIMD3<Float>?
        let ringTint: SIMD3<Float>?
        if let custom = customColorConfig(for: button) {
            switch custom.resolvedMode {
            case .random, .randomHue:
                clickGlowTint = EffectColoring.pickedTint(
                    mode: custom.colorMode,
                    palette: custom.palette,
                    roll: colorRoll(),
                    saturation: custom.hueSaturation,
                    value: custom.hueValue
                )
                diskTint = EffectColoring.pickedTint(
                    mode: custom.colorMode,
                    palette: custom.palette,
                    roll: colorRoll(),
                    saturation: custom.hueSaturation,
                    value: custom.hueValue
                )
                ringTint = EffectColoring.pickedTint(
                    mode: custom.colorMode,
                    palette: custom.palette,
                    roll: colorRoll(),
                    saturation: custom.hueSaturation,
                    value: custom.hueValue
                )
            case .offset:
                clickGlowTint = EffectColoring.pickedTint(
                    mode: glowColorMode,
                    palette: glowPalette,
                    roll: colorRoll(),
                    saturation: glowHueSaturation,
                    value: glowHueValue
                )
                diskTint = EffectColoring.pickedTint(
                    mode: diskColorMode,
                    palette: diskPalette,
                    roll: colorRoll(),
                    saturation: diskHueSaturation,
                    value: diskHueValue
                )
                ringTint = EffectColoring.pickedTint(
                    mode: ringColorMode,
                    palette: ringPalette,
                    roll: colorRoll(),
                    saturation: ringHueSaturation,
                    value: ringHueValue
                )
            case .original, .solid, .gradient:
                clickGlowTint = nil
                diskTint = nil
                ringTint = nil
            }
        } else {
            clickGlowTint = EffectColoring.pickedTint(
                mode: glowColorMode,
                palette: glowPalette,
                roll: colorRoll(),
                saturation: glowHueSaturation,
                value: glowHueValue
            )
            diskTint = EffectColoring.pickedTint(
                mode: diskColorMode,
                palette: diskPalette,
                roll: colorRoll(),
                saturation: diskHueSaturation,
                value: diskHueValue
            )
            ringTint = EffectColoring.pickedTint(
                mode: ringColorMode,
                palette: ringPalette,
                roll: colorRoll(),
                saturation: ringHueSaturation,
                value: ringHueValue
            )
        }
        glowTint = clickGlowTint
        bursts.append(
            ClickBurst(
                position: position,
                ageMs: 0,
                diskRotation: Float.random(in: 0..<(2 * .pi)),
                rings: rings,
                button: button,
                showDisk: true,
                showRings: true,
                diskTint: diskTint,
                ringTint: ringTint,
                glowTint: clickGlowTint
            )
        )

        spawnBurstShards(at: position, count: BAEffect.shards.clickCount, button: button)
    }

    private func spawnKeystroke(at position: SIMD2<Float>, text: String) {
        let mode = TypingPopMode(rawValue: typingPopMode) ?? .burst
        switch mode {
        case .burst:
            let count = min(max(typingBurstCount, FXSettings.typingBurstCountMin), FXSettings.typingBurstCountMax)
            let speedRange = BAEffect.shards.clickSpeedMin...BAEffect.shards.clickSpeedMax
            let lifetimeRange = Self.lifetimeRange(aroundMs: typingLifetimeMs)
            let spread = max(typingSpreadScale, 0)
            let referenceLifetimeSec = Float(FXSettings.defaultClickShardLifetimeMs / 1000)
            let sizeMultiplierRange: ClosedRange<Float> = (2.0 / 3.0)...(4.0 / 3.0)

            for _ in 0..<count {
                if keyGlyphs.count >= Self.maxKeyGlyphCount {
                    keyGlyphs.removeFirst()
                }
                let angle = Float.random(in: 0..<(2 * .pi))
                let dir = SIMD2<Float>(cos(angle), sin(angle))
                let baseSpeed = Float.random(in: speedRange) * scale * shardScale
                let lifetimeMs = Double(Float.random(in: lifetimeRange))
                let lifetimeSec = max(Float(lifetimeMs / 1000), 0.001)
                let spawnPos = position + dir * (BAEffect.shards.clickRadius * scale * shardScale)
                let travelDistance = baseSpeed * referenceLifetimeSec * spread
                let velocity = dir * (travelDistance / lifetimeSec)
                let tint = EffectColoring.pickedTint(
                    mode: typingColorMode,
                    palette: typingPalette,
                    roll: colorRoll(),
                    saturation: typingHueSaturation,
                    value: typingHueValue
                )
                keyGlyphs.append(
                    KeyGlyphParticle(
                        text: text,
                        mode: .burst,
                        position: spawnPos,
                        velocity: velocity,
                        startPosition: spawnPos,
                        offsetVector: .zero,
                        ageMs: 0,
                        lifetimeMs: lifetimeMs,
                        sizeMultiplier: Float.random(in: sizeMultiplierRange),
                        rotation: Float.random(in: -0.22...0.22),
                        tint: tint
                    )
                )
            }

        case .single:
            if keyGlyphs.count >= Self.maxKeyGlyphCount {
                keyGlyphs.removeFirst(keyGlyphs.count - Self.maxKeyGlyphCount + 1)
            }
            let distance = max(typingPopDistance, 0) * scale
            let horizontalJitter = Float.random(in: -0.28...0.28) * distance
            let tint = EffectColoring.pickedTint(
                mode: typingColorMode,
                palette: typingPalette,
                roll: colorRoll(),
                saturation: typingHueSaturation,
                value: typingHueValue
            )
            keyGlyphs.append(
                KeyGlyphParticle(
                    text: text,
                    mode: .single,
                    position: position,
                    velocity: .zero,
                    startPosition: position,
                    offsetVector: SIMD2(horizontalJitter, distance),
                    ageMs: 0,
                    lifetimeMs: max(typingLifetimeMs, 50),
                    sizeMultiplier: 1.0,
                    rotation: Float.random(in: -0.14...0.14),
                    tint: tint
                )
            )
        }

        if typingDiskEnabled || typingRingEnabled {
            let rings = typingRingEnabled ? makeClickRings(ringScaleOverride: typingRingScale) : []
            let clickGlowTint = EffectColoring.pickedTint(
                mode: glowColorMode,
                palette: glowPalette,
                roll: colorRoll(),
                saturation: glowHueSaturation,
                value: glowHueValue
            )
            let diskTint = typingDiskEnabled ? EffectColoring.pickedTint(
                mode: typingDiskColorMode,
                palette: typingDiskPalette,
                roll: colorRoll(),
                saturation: typingDiskHueSaturation,
                value: typingDiskHueValue
            ) : nil
            let ringTint = typingRingEnabled ? EffectColoring.pickedTint(
                mode: typingRingColorMode,
                palette: typingRingPalette,
                roll: colorRoll(),
                saturation: typingRingHueSaturation,
                value: typingRingHueValue
            ) : nil
            bursts.append(
                ClickBurst(
                    position: position,
                    ageMs: 0,
                    diskRotation: Float.random(in: 0..<(2 * .pi)),
                    rings: rings,
                    button: .left,
                    showDisk: typingDiskEnabled,
                    showRings: typingRingEnabled,
                    isTyping: true,
                    diskTint: diskTint,
                    ringTint: ringTint,
                    glowTint: clickGlowTint
                )
            )
        }

        if typingParticlesEnabled {
            spawnBurstShards(at: position, count: BAEffect.shards.clickCount, button: .left)
        }
    }

    private func spawnTrailShards(from: SIMD2<Float>, to: SIMD2<Float>, distance: Float, button: ClickButton = .left) {
        let spacing = max(1, BAEffect.shards.trailSpacing * scale)
        let combined = trailDistanceSinceShard + distance
        let strides = Int(combined / spacing)
        guard strides > 0, shards.count < BAEffect.shards.maxCount else {
            trailDistanceSinceShard = combined.truncatingRemainder(dividingBy: spacing)
            return
        }

        for stride in 0..<strides {
            let travelled = spacing - trailDistanceSinceShard + Float(stride) * spacing
            let progress = min(1, travelled / distance)
            let position = from + (to - from) * progress
            spawnTrailShard(at: position, button: button)
            if shards.count >= BAEffect.shards.maxCount {
                break
            }
        }
        trailDistanceSinceShard = combined.truncatingRemainder(dividingBy: spacing)
    }

    private func spawnTrailShard(at position: SIMD2<Float>, button: ClickButton = .left) {
        let angle = Float.random(in: 0..<(2 * .pi))
        let speed = Float.random(in: BAEffect.shards.trailSpeedMin...BAEffect.shards.trailSpeedMax) * scale * shardScale
        let radius = BAEffect.shards.trailRadius * scale * shardScale
        let direction = SIMD2<Float>(cos(angle), sin(angle))
        let lifetime = Float.random(in: BAEffect.shards.trailLifetimeMinMs...BAEffect.shards.trailLifetimeMaxMs)

        shards.append(
            ShardParticle(
                position: position + direction * radius,
                velocity: direction * speed,
                ageMs: 0,
                lifetimeMs: Double(lifetime),
                size: Float.random(in: BAEffect.shards.sizeMin...BAEffect.shards.sizeMax) * scale * shardScale,
                textureFrame: Int.random(in: 0...1),
                themeId: ThemeSampler.pickId(assets: themeAssets, roll: themePickRoll()),
                tint: nextShardTint(for: button),
                button: button
            )
        )
    }

    /// Original click shards last 600...700 ms. Keep an 8% spread around the
    /// user duration so they do not all vanish on the same frame.
    private static func lifetimeRange(aroundMs centerMs: Double) -> ClosedRange<Float> {
        let center = Float(max(centerMs, 1))
        let spread = max(center * 0.077, 8)
        return (center - spread)...(center + spread)
    }

    private func clickShardLifetimeRange() -> ClosedRange<Float> {
        Self.lifetimeRange(aroundMs: clickShardLifetimeMs)
    }

    private func nextShardTint(for button: ClickButton = .left) -> SIMD3<Float>? {
        if let custom = customColorConfig(for: button) {
            switch custom.resolvedMode {
            case .random, .randomHue:
                return EffectColoring.pickedTint(
                    mode: custom.colorMode,
                    palette: custom.palette,
                    roll: colorRoll(),
                    saturation: custom.hueSaturation,
                    value: custom.hueValue
                )
            case .offset:
                break
            case .original, .solid, .gradient:
                return nil
            }
        }
        return EffectColoring.shardTint(
            mode: particleColorMode,
            colorHex: particleColorHex,
            palette: particlePalette,
            roll: colorRoll(),
            saturation: particleHueSaturation,
            value: particleHueValue
        )
    }

    /// Trail/glow path colors. randomHue holds a hue for `stride` sample
    /// points and lerps toward the next one; other modes sample immediately.
    private func nextPathTint(
        mode: String,
        palette: [WeightedColor],
        saturation: Float,
        value: Float,
        stride: Float,
        state: inout HueStrideState
    ) -> SIMD3<Float>? {
        if EffectColoring.isRandomHueMode(mode) {
            state.stride = HueStrideState.clampedStride(stride)
            let h = state.nextHue(roll: colorRoll)
            return EffectColoring.hsvBytes(
                h: h,
                s: EffectColoring.clampedHueComponent(saturation),
                v: EffectColoring.clampedHueComponent(value)
            )
        }
        return EffectColoring.pickedTint(
            mode: mode,
            palette: palette,
            roll: colorRoll(),
            saturation: saturation,
            value: value
        )
    }

    private func ringAngularVelocity(angularBlend: Float, progress: Float) -> Float {
        let minV = BAEval.smoothNumber(BAEffect.rings.angularVelocityMinKeys, progress)
        let maxV = BAEval.smoothNumber(BAEffect.rings.angularVelocityMaxKeys, progress)
        let velocity = minV + (maxV - minV) * angularBlend
        return velocity * BAEffect.rings.angularVelocityMultiplier * BAEffect.rings.rotationDirection
    }

    private func updateBursts(deltaMs: Double) {
        for index in bursts.indices {
            let previousAge = bursts[index].ageMs
            bursts[index].ageMs += deltaMs

            for ringIndex in bursts[index].rings.indices {
                let sampleAgeMs = (previousAge + bursts[index].ageMs) * 0.5
                let progress = Float(sampleAgeMs / Double(BAEffect.rings.lifetimeMs))
                bursts[index].rings[ringIndex].angularVelocity = ringAngularVelocity(
                    angularBlend: bursts[index].rings[ringIndex].angularBlend,
                    progress: progress
                )
                bursts[index].rings[ringIndex].rotation +=
                    bursts[index].rings[ringIndex].angularVelocity * Float(deltaMs / 1000)
            }
        }
    }

    private func updateShards(deltaMs: Double) {
        let seconds = Float(deltaMs / 1000)
        for index in shards.indices {
            shards[index].ageMs += deltaMs
            shards[index].position += shards[index].velocity * seconds
        }
    }

    private func updateKeyGlyphs(deltaMs: Double) {
        let seconds = Float(deltaMs / 1000)
        for index in keyGlyphs.indices {
            keyGlyphs[index].ageMs += deltaMs
            if keyGlyphs[index].mode == .burst {
                keyGlyphs[index].position += keyGlyphs[index].velocity * seconds
            }
        }
    }
}