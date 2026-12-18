import Foundation
import CoreGraphics
import QuartzCore
import simd

enum FastTypingBackoff {
    static let windowSec: Double = 1.0

    static func pressure(keysPerSecond: Double, threshold: Float) -> Float {
        let limit = Double(threshold)
        guard keysPerSecond > limit else { return 0 }
        return Float(min(max((keysPerSecond - limit) / max(limit, 1.0), 0), 1))
    }

    static func sampleCount(base: Int, jitter: Int, downBias: Float, roll: Float) -> Int {
        let clampedJitter = max(0, jitter)
        let lo = max(0, base - clampedJitter)
        let hi = max(lo, base + clampedJitter)
        guard lo < hi else { return lo }
        let u = min(max(roll, 0), 0.999999)
        let exponent = 1.0 + min(max(downBias, 0), 1) * 4.0
        let warped = pow(u, exponent)
        return min(hi, lo + Int(floor(warped * Float(hi - lo + 1))))
    }

    static func opacityMultiplier(maxDrop: Float, pressure: Float) -> Float {
        max(0, 1 - min(max(maxDrop, 0), 1) * min(max(pressure, 0), 1))
    }

    static func resolvedTypingAdaptiveScale(
        autoEnabled: Bool,
        autoScale: Float,
        caretHeight: Float
    ) -> Float {
        guard autoEnabled, caretHeight.isFinite, caretHeight > 1 else {
            return 1.0
        }
        let minScale = FXSettings.typingAutoFontSizeMin / FXSettings.defaultTypingFontSize
        let maxScale = FXSettings.typingAutoFontSizeMax / FXSettings.defaultTypingFontSize
        let raw = (caretHeight / FXSettings.typingAutoFontReferenceCaretHeight) * autoScale
        return min(max(raw, minScale), maxScale)
    }

    static func resolvedTypingFontSize(
        autoEnabled: Bool,
        manualSize: Float,
        autoScale: Float,
        caretHeight: Float
    ) -> Float {
        guard autoEnabled, caretHeight.isFinite, caretHeight > 1 else {
            return min(max(manualSize, FXSettings.typingFontSizeMin), FXSettings.typingFontSizeMax)
        }
        let raw = resolvedTypingAdaptiveScale(autoEnabled: true, autoScale: autoScale, caretHeight: caretHeight)
            * FXSettings.defaultTypingFontSize
        return (raw * 2).rounded() * 0.5
    }
}

struct RingParticle {
    var radius: Float
    var rotation: Float
    var angularBlend: Float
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
    var diskScaleMultiplier: Float = 1.0
    var diskOpacityMultiplier: Float = 1.0
    var ringOpacityMultiplier: Float = 1.0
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
    var fontSize: Float? = nil
    var opacityMultiplier: Float = 1.0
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
    var caretHeight: Float = 0
    var timestamp: Double = 0
}

struct ShardParticle {
    var position: SIMD2<Float>
    var velocity: SIMD2<Float>
    var ageMs: Double
    var lifetimeMs: Double
    var size: Float
    var opacityMultiplier: Float = 1.0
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

    var settings = FXSettings()
    private(set) var pendingClicks: [(position: SIMD2<Float>, button: ClickButton)] = []
    private(set) var pendingKeys: [PendingKeyEffect] = []
    var themePickRoll: () -> Float = { Float.random(in: 0..<1) }
    /// Latest sampled glow tint (click, or the newest trail point). Bloom overlay
    /// uses it when glow is a uniform solid; sampled glow is stored per point.
    var glowTint: SIMD3<Float>?
    var colorRoll: () -> Float = { Float.random(in: 0..<1) }
    var countRoll: () -> Float = { Float.random(in: 0..<1) }
    private var trailHueState = HueStrideState()
    private var glowHueState = HueStrideState()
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
    private var recentKeystrokeTimes: [Double] = []

    static let baseHoldSpawnsPerSecond: Double = 12.0
    static let maxKeyGlyphCount = BAEffect.shards.maxCount

    func setViewportHeight(_ height: CGFloat) {
        _ = height
    }

    func addClick(at position: SIMD2<Float>, button: ClickButton = .left) {
        pendingClicks.append((position: position, button: button))
    }

    func addKeystroke(
        at position: SIMD2<Float>,
        text: String,
        caretHeight: Float = 0,
        now: Double = CACurrentMediaTime()
    ) {
        guard !text.isEmpty else { return }
        pendingKeys.append(PendingKeyEffect(position: position, text: text, caretHeight: caretHeight, timestamp: now))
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
        seedTime: Double? = nil,
        now: Double = CACurrentMediaTime()
    ) {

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
        let minDistance = BAEffect.trail.minVertexDistance

        if trailWasEmpty {
            trailHueState.reset()
            glowHueState.reset()
            trailTintDistance = 0
            let initialTrailTint = nextPathTint(
                mode: settings.trailColorMode,
                palette: settings.trailPalette,
                saturation: settings.trailHueSaturation,
                value: settings.trailHueValue,
                stride: settings.trailHueStride,
                state: &trailHueState
            )
            let initialGlowTint = nextPathTint(
                mode: settings.glowColorMode,
                palette: settings.glowPalette,
                saturation: settings.glowHueSaturation,
                value: settings.glowHueValue,
                stride: settings.glowHueStride,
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
                mode: settings.trailColorMode,
                palette: settings.trailPalette,
                saturation: settings.trailHueSaturation,
                value: settings.trailHueValue,
                stride: settings.trailHueStride,
                state: &trailHueState
            )
            pointGlowTint = nextPathTint(
                mode: settings.glowColorMode,
                palette: settings.glowPalette,
                saturation: settings.glowHueSaturation,
                value: settings.glowHueValue,
                stride: settings.glowHueStride,
                state: &glowHueState
            )
        } else {
            trailTint = from.tint
            pointGlowTint = from.glowTint
        }

        let trailHue = EffectColoring.isRandomHueMode(settings.trailColorMode)
        let glowHue = EffectColoring.isRandomHueMode(settings.glowColorMode)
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

        for click in pendingClicks {
            spawnClick(at: click.position, button: click.button)
        }
        pendingClicks.removeAll()

        for key in pendingKeys {
            spawnKeystroke(at: key.position, text: key.text, caretHeight: key.caretHeight, timestamp: key.timestamp)
        }
        pendingKeys.removeAll()

        let deltaMs = (now - lastTime) * 1000
        if deltaMs > 0 {
            let step = min(deltaMs, 33.0)
            updateBursts(deltaMs: step)
            updateShards(deltaMs: step)
            updateKeyGlyphs(deltaMs: step)
        }

        bursts.removeAll { burst in
            let maxLife = burst.isTyping
                ? max(burst.showDisk ? Double(settings.typingDiskLifetimeMs) : 0,
                      burst.showRings ? Double(settings.typingRingLifetimeMs) : 0)
                : Double(max(settings.diskLifetimeMs, settings.ringLifetimeMs))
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
        pendingKeys.removeAll()
        glowTint = nil
        lastTrailPoint = .zero
        lastPointerPosition = nil
        lastPointerTime = nil
        trailDistanceSinceShard = 0
        trailTintDistance = 0
        trailHueState.reset()
        glowHueState.reset()
        recentKeystrokeTimes.removeAll()
        resetHoldState()
    }

    func resetHoldState() {
        lastHoldUpdateTime = nil
        holdSpawnAccumulator = 0
    }

    func updateHoldShards(at position: SIMD2<Float>, button: ClickButton, now: Double) {
        guard settings.holdParticlesEnabled, settings.holdParticlesRate > 0 else {
            resetHoldState()
            return
        }
        guard let prev = lastHoldUpdateTime else {
            lastHoldUpdateTime = now
            return
        }
        lastHoldUpdateTime = now
        let dt = min(max(now - prev, 0), 0.1)
        holdSpawnAccumulator += dt * Self.baseHoldSpawnsPerSecond * Double(settings.holdParticlesRate)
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
            return settings.rightClickColor.isCustomColor ? settings.rightClickColor : nil
        case .middle:
            return settings.middleClickColor.isCustomColor ? settings.middleClickColor : nil
        }
    }

    private func makeClickRings(ringScaleOverride: Float? = nil) -> [RingParticle] {
        let activeRingScale = ringScaleOverride ?? settings.ringScale
        var rings: [RingParticle] = []
        rings.reserveCapacity(BAEffect.rings.count)
        for _ in 0..<BAEffect.rings.count {
            rings.append(
                RingParticle(
                    radius: Float.random(in: BAEffect.rings.radiusMin...BAEffect.rings.radiusMax) * activeRingScale,
                    rotation: Float.random(in: 0..<(2 * .pi)),
                    angularBlend: Float.random(in: 0...1)
                )
            )
        }
        return rings
    }

    private func burstKinematics(
        spread: Float,
        aroundLifetimeMs centerMs: Float,
        spatialScale: Float = 1.0
    ) -> (offset: SIMD2<Float>, velocity: SIMD2<Float>, lifetimeMs: Double) {
        let angle = Float.random(in: 0..<(2 * .pi))
        let dir = SIMD2<Float>(cos(angle), sin(angle))
        let baseSpeed = Float.random(in: BAEffect.shards.clickSpeedMin...BAEffect.shards.clickSpeedMax) * settings.shardScale
        let lifetimeMs = Double(Float.random(in: Self.lifetimeRange(aroundMs: Double(centerMs))))
        let lifetimeSec = max(Float(lifetimeMs / 1000), 0.001)
        let scale = max(spatialScale, 0)
        let offset = dir * (BAEffect.shards.clickRadius * settings.shardScale * scale)
        let travelDistance = baseSpeed * (FXSettings.defaultClickShardLifetimeMs / 1000) * max(spread, 0) * scale
        return (offset, dir * (travelDistance / lifetimeSec), lifetimeMs)
    }

    private func spawnBurstShards(
        at position: SIMD2<Float>,
        count: Int,
        button: ClickButton,
        opacityMultiplier: Float = 1.0,
        sizeScale: Float = 1.0
    ) {
        guard count > 0 else { return }
        let scale = max(sizeScale, 0)
        let sizeRange = BAEffect.shards.sizeMin...BAEffect.shards.sizeMax
        for _ in 0..<count {
            guard shards.count < BAEffect.shards.maxCount else { break }
            let k = burstKinematics(
                spread: settings.clickShardSpreadScale,
                aroundLifetimeMs: settings.clickShardLifetimeMs,
                spatialScale: scale
            )
            shards.append(
                ShardParticle(
                    position: position + k.offset,
                    velocity: k.velocity,
                    ageMs: 0,
                    lifetimeMs: k.lifetimeMs,
                    size: Float.random(in: sizeRange) * settings.shardScale * scale,
                    opacityMultiplier: opacityMultiplier,
                    textureFrame: Int.random(in: 0...1),
                    themeId: ThemeSampler.pickId(assets: settings.themeAssets, roll: themePickRoll()),
                    tint: nextShardTint(for: button),
                    button: button
                )
            )
        }
    }

    private func defaultClickTints() -> (glow: SIMD3<Float>?, disk: SIMD3<Float>?, ring: SIMD3<Float>?) {
        let g = EffectColoring.pickedTint(
            mode: settings.glowColorMode,
            palette: settings.glowPalette,
            roll: colorRoll(),
            saturation: settings.glowHueSaturation,
            value: settings.glowHueValue
        )
        let d = EffectColoring.pickedTint(
            mode: settings.diskColorMode,
            palette: settings.diskPalette,
            roll: colorRoll(),
            saturation: settings.diskHueSaturation,
            value: settings.diskHueValue
        )
        let r = EffectColoring.pickedTint(
            mode: settings.ringColorMode,
            palette: settings.ringPalette,
            roll: colorRoll(),
            saturation: settings.ringHueSaturation,
            value: settings.ringHueValue
        )
        return (g, d, r)
    }

    private func spawnClick(at position: SIMD2<Float>, button: ClickButton = .left) {
        let rings = makeClickRings()
        let tints: (glow: SIMD3<Float>?, disk: SIMD3<Float>?, ring: SIMD3<Float>?)
        if let custom = customColorConfig(for: button) {
            switch custom.resolvedMode {
            case .random, .randomHue:
                let pick = {
                    EffectColoring.pickedTint(
                        mode: custom.colorMode,
                        palette: custom.palette,
                        roll: self.colorRoll(),
                        saturation: custom.hueSaturation,
                        value: custom.hueValue
                    )
                }
                tints = (pick(), pick(), pick())
            case .offset:
                tints = defaultClickTints()
            case .original, .solid, .gradient:
                tints = (nil, nil, nil)
            }
        } else {
            tints = defaultClickTints()
        }
        glowTint = tints.glow
        bursts.append(
            ClickBurst(
                position: position,
                ageMs: 0,
                diskRotation: Float.random(in: 0..<(2 * .pi)),
                rings: rings,
                button: button,
                showDisk: true,
                showRings: true,
                diskTint: tints.disk,
                ringTint: tints.ring,
                glowTint: tints.glow
            )
        )

        let shardCount = FastTypingBackoff.sampleCount(
            base: settings.clickParticleCount,
            jitter: settings.clickParticleCountJitter,
            downBias: 0,
            roll: countRoll()
        )
        spawnBurstShards(at: position, count: shardCount, button: button)
    }

    private func spawnKeystroke(at position: SIMD2<Float>, text: String, caretHeight: Float, timestamp: Double) {
        let effectiveTime = timestamp > 0 ? timestamp : CACurrentMediaTime()
        recentKeystrokeTimes.append(effectiveTime)
        recentKeystrokeTimes.removeAll { effectiveTime - $0 > FastTypingBackoff.windowSec }

        let pressure = settings.typingFastBackoffEnabled
            ? FastTypingBackoff.pressure(keysPerSecond: Double(recentKeystrokeTimes.count), threshold: settings.typingFastBackoffSpeed)
            : 0
        let adaptiveScale = FastTypingBackoff.resolvedTypingAdaptiveScale(
            autoEnabled: settings.typingAutoFontSizeEnabled,
            autoScale: settings.typingAutoFontSizeScale,
            caretHeight: caretHeight
        )
        let resolvedFontSize: Float? = settings.typingAutoFontSizeEnabled
            ? FastTypingBackoff.resolvedTypingFontSize(
                autoEnabled: true,
                manualSize: settings.typingFontSize,
                autoScale: settings.typingAutoFontSizeScale,
                caretHeight: caretHeight
            )
            : nil
        let glyphOpacityMul = FastTypingBackoff.opacityMultiplier(maxDrop: settings.typingBackoffGlyphOpacityDrop, pressure: pressure)
        let particleOpacityMul = FastTypingBackoff.opacityMultiplier(maxDrop: settings.typingBackoffParticleOpacityDrop, pressure: pressure)
        let diskOpacityMul = FastTypingBackoff.opacityMultiplier(maxDrop: settings.typingBackoffDiskOpacityDrop, pressure: pressure)
        let ringOpacityMul = FastTypingBackoff.opacityMultiplier(maxDrop: settings.typingBackoffRingOpacityDrop, pressure: pressure)

        let mode = TypingPopMode(rawValue: settings.typingPopMode) ?? .burst
        let glyphTint = {
            EffectColoring.pickedTint(
                mode: self.settings.typingColorMode,
                palette: self.settings.typingPalette,
                roll: self.colorRoll(),
                saturation: self.settings.typingHueSaturation,
                value: self.settings.typingHueValue
            )
        }
        switch mode {
        case .burst:
            let count = FastTypingBackoff.sampleCount(
                base: settings.typingBurstCount,
                jitter: settings.typingBurstCountJitter,
                downBias: settings.typingBackoffGlyphCountBias * pressure,
                roll: countRoll()
            )
            let sizeMultiplierRange: ClosedRange<Float> = (2.0 / 3.0)...(4.0 / 3.0)
            for _ in 0..<count {
                if keyGlyphs.count >= Self.maxKeyGlyphCount {
                    keyGlyphs.removeFirst()
                }
                let k = burstKinematics(
                    spread: settings.typingSpreadScale,
                    aroundLifetimeMs: settings.typingLifetimeMs,
                    spatialScale: adaptiveScale
                )
                let spawnPos = position + k.offset
                keyGlyphs.append(
                    KeyGlyphParticle(
                        text: text,
                        mode: .burst,
                        position: spawnPos,
                        velocity: k.velocity,
                        startPosition: spawnPos,
                        offsetVector: .zero,
                        ageMs: 0,
                        lifetimeMs: k.lifetimeMs,
                        fontSize: resolvedFontSize,
                        opacityMultiplier: glyphOpacityMul,
                        sizeMultiplier: Float.random(in: sizeMultiplierRange),
                        rotation: Float.random(in: -0.22...0.22),
                        tint: glyphTint()
                    )
                )
            }

        case .single:
            if keyGlyphs.count >= Self.maxKeyGlyphCount {
                keyGlyphs.removeFirst(keyGlyphs.count - Self.maxKeyGlyphCount + 1)
            }
            let distance = max(settings.typingPopDistance, 0) * adaptiveScale
            let horizontalJitter = Float.random(in: -0.28...0.28) * distance
            keyGlyphs.append(
                KeyGlyphParticle(
                    text: text,
                    mode: .single,
                    position: position,
                    velocity: .zero,
                    startPosition: position,
                    offsetVector: SIMD2(horizontalJitter, distance),
                    ageMs: 0,
                    lifetimeMs: Double(max(settings.typingLifetimeMs, 50)),
                    fontSize: resolvedFontSize,
                    opacityMultiplier: glyphOpacityMul,
                    sizeMultiplier: 1.0,
                    rotation: Float.random(in: -0.14...0.14),
                    tint: glyphTint()
                )
            )
        }

        if settings.typingDiskEnabled || settings.typingRingEnabled {
            let rings = settings.typingRingEnabled ? makeClickRings(ringScaleOverride: settings.typingRingScale * adaptiveScale) : []
            let clickGlowTint = EffectColoring.pickedTint(
                mode: settings.glowColorMode,
                palette: settings.glowPalette,
                roll: colorRoll(),
                saturation: settings.glowHueSaturation,
                value: settings.glowHueValue
            )
            let diskTint = settings.typingDiskEnabled ? EffectColoring.pickedTint(
                mode: settings.typingDiskColorMode,
                palette: settings.typingDiskPalette,
                roll: colorRoll(),
                saturation: settings.typingDiskHueSaturation,
                value: settings.typingDiskHueValue
            ) : nil
            let ringTint = settings.typingRingEnabled ? EffectColoring.pickedTint(
                mode: settings.typingRingColorMode,
                palette: settings.typingRingPalette,
                roll: colorRoll(),
                saturation: settings.typingRingHueSaturation,
                value: settings.typingRingHueValue
            ) : nil
            bursts.append(
                ClickBurst(
                    position: position,
                    ageMs: 0,
                    diskRotation: Float.random(in: 0..<(2 * .pi)),
                    rings: rings,
                    button: .left,
                    showDisk: settings.typingDiskEnabled,
                    showRings: settings.typingRingEnabled,
                    isTyping: true,
                    diskScaleMultiplier: adaptiveScale,
                    diskOpacityMultiplier: diskOpacityMul,
                    ringOpacityMultiplier: ringOpacityMul,
                    diskTint: diskTint,
                    ringTint: ringTint,
                    glowTint: clickGlowTint
                )
            )
        }

        if settings.typingParticlesEnabled {
            let particleCount = FastTypingBackoff.sampleCount(
                base: settings.typingParticleCount,
                jitter: settings.typingParticleCountJitter,
                downBias: settings.typingBackoffParticleCountBias * pressure,
                roll: countRoll()
            )
            spawnBurstShards(
                at: position,
                count: particleCount,
                button: .left,
                opacityMultiplier: particleOpacityMul,
                sizeScale: adaptiveScale
            )
        }
    }

    private func spawnTrailShards(from: SIMD2<Float>, to: SIMD2<Float>, distance: Float, button: ClickButton = .left) {
        let spacing = max(1, BAEffect.shards.trailSpacing)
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
        let speed = Float.random(in: BAEffect.shards.trailSpeedMin...BAEffect.shards.trailSpeedMax) * settings.shardScale
        let radius = BAEffect.shards.trailRadius * settings.shardScale
        let direction = SIMD2<Float>(cos(angle), sin(angle))
        let lifetime = Float.random(in: BAEffect.shards.trailLifetimeMinMs...BAEffect.shards.trailLifetimeMaxMs)

        shards.append(
            ShardParticle(
                position: position + direction * radius,
                velocity: direction * speed,
                ageMs: 0,
                lifetimeMs: Double(lifetime),
                size: Float.random(in: BAEffect.shards.sizeMin...BAEffect.shards.sizeMax) * settings.shardScale,
                textureFrame: Int.random(in: 0...1),
                themeId: ThemeSampler.pickId(assets: settings.themeAssets, roll: themePickRoll()),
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
            mode: settings.particleColorMode,
            colorHex: settings.particleColor,
            palette: settings.particlePalette,
            roll: colorRoll(),
            saturation: settings.particleHueSaturation,
            value: settings.particleHueValue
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
                let omega = ringAngularVelocity(
                    angularBlend: bursts[index].rings[ringIndex].angularBlend,
                    progress: progress
                )
                bursts[index].rings[ringIndex].rotation += omega * Float(deltaMs / 1000)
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