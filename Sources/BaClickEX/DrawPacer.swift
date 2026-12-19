/// Adaptive draw pacing for the render loop. Sampling (recording the cursor
/// position) is cheap and must never be starved — under GPU contention it is
/// the expensive draw() calls that slow the tick loop down, and a slowed loop
/// records the cursor less often, so the trail head visibly lags behind it.
///
/// When measured ticks run sustainedly over budget this pacer repaints every
/// second tick while sampling stays full-rate; when degraded pacing fits
/// comfortably for a few draws it restores full rate. Different enter/exit
/// thresholds plus an EMA reset on recovery keep it from oscillating at the
/// boundary.
struct DrawPacer {
    private(set) var degraded = false
    private(set) var ema: Double = 0
    private var lastTickTime: Double = 0
    private var lastDrawTime: Double = 0
    private var recentDrawDeltas: [Double] = []
    private var drawOnNextTick = true

    /// Tick EMA over this multiple of the budget means sustained contention.
    static let degradeFactor = 1.5
    /// Degraded pacing is healthy at ~2×budget (one skipped tick per draw);
    /// draw-to-draw deltas must fit under this multiple to restore full rate.
    static let recoverFactor = 2.2
    /// A tick gap this large is a loop restart (idle stop / sleep), not
    /// contention.
    static let resetGap: Double = 0.5
    static let emaAlpha = 0.25
    static let recoverSamples = 3

    /// Feed one tick observed at `now`; returns whether the expensive draws
    /// should run this tick. Sampling happens regardless of the answer.
    mutating func shouldDraw(at now: Double, budget: Double) -> Bool {
        var drawNow = true
        if lastTickTime > 0 {
            let delta = now - lastTickTime
            if delta >= Self.resetGap {
                ema = budget
            } else {
                ema = ema == 0 ? delta : ema * (1 - Self.emaAlpha) + delta * Self.emaAlpha
            }
            if !degraded, ema > budget * Self.degradeFactor {
                degraded = true
                recentDrawDeltas.removeAll()
                drawOnNextTick = true
            }
        }
        lastTickTime = now

        if degraded {
            drawNow = drawOnNextTick
            drawOnNextTick.toggle()
            if drawNow {
                if lastDrawTime > 0 {
                    let drawDelta = now - lastDrawTime
                    if drawDelta < Self.resetGap {
                        recentDrawDeltas.append(drawDelta)
                        if recentDrawDeltas.count > Self.recoverSamples {
                            recentDrawDeltas.removeFirst()
                        }
                        if recentDrawDeltas.count == Self.recoverSamples,
                           recentDrawDeltas.allSatisfy({ $0 <= budget * Self.recoverFactor }) {
                            degraded = false
                            ema = budget
                            recentDrawDeltas.removeAll()
                        }
                    }
                }
                lastDrawTime = now
            }
        }
        return drawNow
    }

    /// The refresh rate (budget) changed: the EMA describes the old pace.
    mutating func reset(budget: Double) {
        ema = budget
    }
}

struct LoadProtectionPolicy: Equatable {
    var enabled: Bool = FXSettings.defaultHighLoadProtectionEnabled
    var thresholdMs: Float = FXSettings.defaultHighLoadThresholdMs
    var disableBloom: Bool = FXSettings.defaultHighLoadDisableBloom
    var reduceParticles: Bool = FXSettings.defaultHighLoadReduceParticles
    var throttleFPS: Bool = FXSettings.defaultHighLoadThrottleFPS
    var pauseOverlay: Bool = FXSettings.defaultHighLoadPauseOverlay
    var hideOnWindowDrag: Bool = FXSettings.defaultHighLoadHideOnWindowDrag

    static func from(_ settings: FXSettings) -> LoadProtectionPolicy {
        LoadProtectionPolicy(
            enabled: settings.highLoadProtectionEnabled,
            thresholdMs: settings.highLoadThresholdMs,
            disableBloom: settings.highLoadDisableBloom,
            reduceParticles: settings.highLoadReduceParticles,
            throttleFPS: settings.highLoadThrottleFPS,
            pauseOverlay: settings.highLoadPauseOverlay,
            hideOnWindowDrag: settings.highLoadHideOnWindowDrag
        )
    }
}

struct LoadProtectionDecision: Equatable {
    var level: Int
    var skipBloom: Bool
    var reduceParticles: Bool
    var drawIntervalMultiplier: Int
    var pauseRendering: Bool

    static let normal = LoadProtectionDecision(
        level: 0,
        skipBloom: false,
        reduceParticles: false,
        drawIntervalMultiplier: 1,
        pauseRendering: false
    )
}

/// Multi-layer GPU contention backoff driven by end-to-end frame latency
/// (including WindowServer `nextDrawable` backpressure) and system-wide
/// `IOAccelerator` GPU utilization.
struct LoadProtectionController {
    private(set) var gpuTurnaroundEMA: Double = 0
    private(set) var lastTurnaroundMs: Double = 0
    private(set) var frameLevel: Int = 0
    private(set) var gpuUtilizationEMA: Double = 0
    private(set) var lastGPUUtilization: Int? = nil
    private(set) var gpuLevel: Int = 0
    private var lastSampleAt: Double = 0
    private var lastGPUSampleAt: Double = 0
    private var recoverStreak: Int = 0
    private var severeStreak: Int = 0
    private var gpuSevereStreak: Int = 0
    private(set) var pausedUntil: Double = 0
    private var pauseDuration: Double = initialPauseDuration
    private var lastDrawAt: Double = 0

    var level: Int { max(frameLevel, gpuLevel) }

    static let emaAlpha: Double = 0.3
    static let emaRiseAlpha: Double = 0.5
    static let gpuEmaAlpha: Double = 0.35
    static let gpuEmaRiseAlpha: Double = 0.5
    static let idleResetGap: Double = 1.5
    static let gpuStaleGap: Double = 2.5
    static let recoverSamples: Int = 3
    static let initialPauseDuration: Double = 0.6
    static let maxPauseDuration: Double = 2.0
    static let moderateMultiplier: Double = 1.4
    static let severeMultiplier: Double = 2.2
    static let spikeMultiplier: Double = 5.0
    static let mildRecoverFactor: Double = 0.65
    static let moderateRecoverFactor: Double = 1.0

    mutating func reset() {
        gpuTurnaroundEMA = 0
        lastTurnaroundMs = 0
        frameLevel = 0
        gpuUtilizationEMA = 0
        lastGPUUtilization = nil
        gpuLevel = 0
        lastSampleAt = 0
        lastGPUSampleAt = 0
        recoverStreak = 0
        severeStreak = 0
        gpuSevereStreak = 0
        pausedUntil = 0
        pauseDuration = Self.initialPauseDuration
        lastDrawAt = 0
    }

    private static func clampedThreshold(_ policy: LoadProtectionPolicy) -> Double {
        min(
            max(Double(policy.thresholdMs), Double(FXSettings.highLoadThresholdMinMs)),
            Double(FXSettings.highLoadThresholdMaxMs)
        )
    }

    static func gpuThresholds(for thresholdMs: Double) -> (
        mild: Double,
        moderate: Double,
        severe: Double,
        severeRecover: Double,
        mildRecover: Double
    ) {
        let clamped = min(
            max(thresholdMs, Double(FXSettings.highLoadThresholdMinMs)),
            Double(FXSettings.highLoadThresholdMaxMs)
        )
        let shift = (clamped - 20.0) * 0.4
        let mild = min(max(65.0 + shift, 50.0), 82.0)
        let moderate = min(max(75.0 + shift, 60.0), 90.0)
        let severe = min(max(85.0 + shift, 70.0), 95.0)
        return (mild, moderate, severe, severe - 12.0, mild - 12.0)
    }

    mutating func recordFrameCompletion(
        turnaroundMs: Double,
        at now: Double,
        policy: LoadProtectionPolicy
    ) {
        guard policy.enabled else {
            reset()
            return
        }
        let threshold = Self.clampedThreshold(policy)
        let sample = turnaroundMs.isFinite ? max(0, turnaroundMs) : 0

        if lastSampleAt > 0 && now - lastSampleAt >= Self.idleResetGap {
            gpuTurnaroundEMA = sample
            recoverStreak = 0
            severeStreak = 0
            pauseDuration = Self.initialPauseDuration
            if now >= pausedUntil {
                pausedUntil = 0
            }
        } else {
            if lastSampleAt == 0 {
                gpuTurnaroundEMA = sample
            } else {
                let alpha = sample > gpuTurnaroundEMA ? Self.emaRiseAlpha : Self.emaAlpha
                gpuTurnaroundEMA = gpuTurnaroundEMA * (1 - alpha) + sample * alpha
            }
        }
        lastTurnaroundMs = sample
        lastSampleAt = now

        if gpuTurnaroundEMA >= threshold * Self.severeMultiplier && sample >= threshold * Self.severeMultiplier {
            severeStreak += 1
        } else {
            severeStreak = 0
        }

        if severeStreak >= 2 || sample >= threshold * Self.spikeMultiplier {
            frameLevel = 3
            recoverStreak = 0
            if policy.pauseOverlay {
                pausedUntil = max(pausedUntil, now + pauseDuration)
                pauseDuration = min(pauseDuration * 1.5, Self.maxPauseDuration)
            }
        } else if gpuTurnaroundEMA >= threshold * Self.moderateMultiplier {
            if frameLevel == 3 && now >= pausedUntil {
                frameLevel = 2
            } else {
                frameLevel = max(frameLevel, 2)
            }
            recoverStreak = 0
        } else if gpuTurnaroundEMA >= threshold {
            if frameLevel < 1 {
                frameLevel = 1
                recoverStreak = 0
            } else if frameLevel >= 2 && gpuTurnaroundEMA <= threshold * Self.moderateRecoverFactor {
                recoverStreak += 1
                if recoverStreak >= Self.recoverSamples {
                    frameLevel = 1
                    recoverStreak = 0
                    pauseDuration = Self.initialPauseDuration
                }
            }
        } else {
            if frameLevel >= 2 && gpuTurnaroundEMA <= threshold * Self.moderateRecoverFactor {
                recoverStreak += 1
                if recoverStreak >= Self.recoverSamples {
                    frameLevel = gpuTurnaroundEMA <= threshold * Self.mildRecoverFactor ? 0 : 1
                    recoverStreak = 0
                    pauseDuration = Self.initialPauseDuration
                }
            } else if frameLevel == 1 && gpuTurnaroundEMA <= threshold * Self.mildRecoverFactor {
                recoverStreak += 1
                if recoverStreak >= Self.recoverSamples {
                    frameLevel = 0
                    recoverStreak = 0
                    pauseDuration = Self.initialPauseDuration
                }
            } else if frameLevel == 0 {
                recoverStreak = 0
                pauseDuration = Self.initialPauseDuration
            }
        }
    }

    mutating func recordInFlightStall(
        elapsedMs: Double,
        at now: Double,
        policy: LoadProtectionPolicy
    ) {
        guard policy.enabled else {
            reset()
            return
        }
        let sample = elapsedMs.isFinite ? max(0, elapsedMs) : 0
        lastTurnaroundMs = sample
        gpuTurnaroundEMA = max(gpuTurnaroundEMA, sample)
        lastSampleAt = now
        frameLevel = 3
        recoverStreak = 0
        if policy.pauseOverlay {
            pausedUntil = max(pausedUntil, now + pauseDuration)
            pauseDuration = min(pauseDuration * 1.5, Self.maxPauseDuration)
        }
    }

    mutating func recordSystemGPUUtilization(
        _ percent: Int,
        at now: Double,
        policy: LoadProtectionPolicy
    ) {
        guard policy.enabled else {
            reset()
            return
        }
        let sample = Double(min(max(percent, 0), 100))
        if lastGPUSampleAt > 0 && now - lastGPUSampleAt >= 2.0 {
            gpuUtilizationEMA = sample
            gpuSevereStreak = 0
        } else if lastGPUSampleAt == 0 {
            gpuUtilizationEMA = sample
        } else {
            let alpha = sample > gpuUtilizationEMA ? Self.gpuEmaRiseAlpha : Self.gpuEmaAlpha
            gpuUtilizationEMA = gpuUtilizationEMA * (1 - alpha) + sample * alpha
        }
        lastGPUUtilization = Int(sample)
        lastGPUSampleAt = now

        let t = Self.gpuThresholds(for: Double(policy.thresholdMs))
        if gpuUtilizationEMA >= t.severe && sample >= t.severe {
            gpuSevereStreak += 1
            if gpuSevereStreak >= 2 || sample >= 95 {
                gpuLevel = 3
                if policy.pauseOverlay {
                    pausedUntil = max(pausedUntil, now + pauseDuration)
                }
            } else {
                gpuLevel = max(gpuLevel, 2)
            }
        } else {
            gpuSevereStreak = 0
            if gpuLevel == 3 && gpuUtilizationEMA > t.severeRecover {
                if policy.pauseOverlay {
                    pausedUntil = max(pausedUntil, now + 0.35)
                }
            } else if gpuUtilizationEMA >= t.moderate {
                gpuLevel = 2
            } else if gpuUtilizationEMA >= t.mild {
                gpuLevel = (gpuLevel >= 2 && gpuUtilizationEMA > t.moderate - 8.0) ? 2 : 1
            } else if gpuUtilizationEMA <= t.mildRecover {
                gpuLevel = 0
                if frameLevel == 0 {
                    pauseDuration = Self.initialPauseDuration
                }
            } else if gpuLevel >= 2 {
                gpuLevel = 1
            }
        }
    }

    func decision(
        at now: Double,
        pacerDegraded: Bool,
        policy: LoadProtectionPolicy
    ) -> LoadProtectionDecision {
        guard policy.enabled else {
            return .normal
        }
        let staleFrameIdle = lastSampleAt > 0
            && (now - lastSampleAt) >= Self.idleResetGap
            && now >= pausedUntil
            && !pacerDegraded
        let effectiveFrameLevel = staleFrameIdle ? 0 : frameLevel
        let staleGPU = lastGPUSampleAt > 0 && (now - lastGPUSampleAt) >= Self.gpuStaleGap
        let effectiveGPULevel = staleGPU ? 0 : gpuLevel
        let effectiveLevel = max(effectiveFrameLevel, effectiveGPULevel, pacerDegraded ? 1 : 0)
        let isPaused = policy.pauseOverlay && now < pausedUntil
        let skipBloom = policy.disableBloom && effectiveLevel >= 1
        let reduceParticles = policy.reduceParticles && effectiveLevel >= 2

        let threshold = Self.clampedThreshold(policy)
        let t = Self.gpuThresholds(for: threshold)
        let drawIntervalMultiplier: Int
        if !policy.throttleFPS {
            drawIntervalMultiplier = 1
        } else if effectiveLevel >= 2
            && (gpuTurnaroundEMA >= threshold * 2.0 || (!staleGPU && gpuUtilizationEMA >= t.severe - 3.0)) {
            drawIntervalMultiplier = 4
        } else if effectiveLevel >= 1 {
            drawIntervalMultiplier = 2
        } else {
            drawIntervalMultiplier = 1
        }

        return LoadProtectionDecision(
            level: isPaused ? 3 : effectiveLevel,
            skipBloom: skipBloom,
            reduceParticles: reduceParticles,
            drawIntervalMultiplier: drawIntervalMultiplier,
            pauseRendering: isPaused
        )
    }

    mutating func shouldSubmitDraw(
        at now: Double,
        budget: Double,
        pacerDegraded: Bool,
        policy: LoadProtectionPolicy
    ) -> (shouldDraw: Bool, decision: LoadProtectionDecision) {
        let d = decision(at: now, pacerDegraded: pacerDegraded, policy: policy)
        if d.pauseRendering {
            return (false, d)
        }
        if d.drawIntervalMultiplier > 1 && lastDrawAt > 0 {
            let elapsed = now - lastDrawAt
            let minGap = budget * Double(d.drawIntervalMultiplier) * 0.9
            if elapsed >= 0 && elapsed < minGap {
                return (false, d)
            }
        }
        lastDrawAt = now
        return (true, d)
    }
}
