import Foundation

/// Runtime tuning parameters. Persisted to `~/Library/Application Support/BA Click EX/settings.json`
/// (or a local `settings.json` override beside the binary / cwd if present).
@dynamicMemberLookup
struct FXSettings: Codable {
    static let defaultDiskScale: Float = 0.8
    static let defaultRingScale: Float = 0.8
    /// Previous panel minimum for the unified click-size slider. Current minimum is 20% of this.
    static let clickScaleMinPrevious: Float = 0.4
    static let clickScaleMin: Float = clickScaleMinPrevious * 0.2
    static let clickScaleMax: Float = 1.6
    static let defaultTrailColorMode: String = TrailColorMode.original.rawValue
    static let defaultTrailColor: String = ColorHex.defaultTrail
    static let defaultTrailColorEnd: String = ColorHex.defaultTrailEnd
    static let defaultGlowColorMode: String = TrailColorMode.original.rawValue
    static let defaultGlowColor: String = ColorHex.defaultGlow
    static let defaultGlowColorEnd: String = ColorHex.defaultGlowEnd
    static let defaultDiskColorMode: String = TrailColorMode.original.rawValue
    static let defaultDiskColor: String = ColorHex.defaultDisk
    static let defaultDiskColorEnd: String = ColorHex.defaultDiskEnd
    static let defaultRingColorMode: String = TrailColorMode.original.rawValue
    static let defaultRingColor: String = ColorHex.defaultRing
    static let defaultRingColorEnd: String = ColorHex.defaultRingEnd
    static let defaultDiskLifetimeMs: Float = BAEffect.disk.lifetimeMs
    static let defaultRingLifetimeMs: Float = BAEffect.rings.lifetimeMs
    static let defaultClickShardLifetimeMs: Float = 650
    static let ringIntensityMin: Float = 0.0
    static let ringIntensityMax: Float = 3.0
    static let defaultRingIntensity: Float = 1.0
    static let clickParticleCountMin: Int = 0
    static let clickParticleCountMax: Int = 20
    static let particleCountJitterMax: Int = 10
    static let diskLifetimeMin: Float = 50
    static let diskLifetimeMax: Float = 1000
    static let ringLifetimeMin: Float = 100
    static let ringLifetimeMax: Float = 2000
    static let clickShardLifetimeMin: Float = 100
    static let clickShardLifetimeMax: Float = 2000
    static let triangleScaleMin: Float = 0
    static let triangleScaleMax: Float = 4.0
    static let defaultParticleColorMode: String = ParticleColorMode.original.rawValue
    static let defaultParticleColor: String = ColorHex.defaultParticle
    static let defaultParticleColorEnd: String = ColorHex.defaultParticleEnd
    static let defaultTrailPalette: [WeightedColor] = []
    static let defaultGlowPalette: [WeightedColor] = []
    static let defaultDiskPalette: [WeightedColor] = []
    static let defaultRingPalette: [WeightedColor] = []
    static let defaultParticlePalette: [WeightedColor] = []
    static let defaultHueSaturation: Float = EffectColoring.defaultHueSaturation
    static let defaultHueValue: Float = EffectColoring.defaultHueValue
    static let defaultHueStride: Float = Float(EffectColoring.defaultHueStride)
    static let defaultHoldParticlesEnabled: Bool = false
    static let defaultHoldParticlesRate: Float = 1.0
    static let holdParticlesRateMin: Float = 0
    static let holdParticlesRateMax: Float = 5.0
    static let defaultRightClickColor = ClickButtonColorConfig()
    static let defaultMiddleClickColor = ClickButtonColorConfig()
    static let defaultClickShardSpreadScale: Float = 1.0
    static let clickShardSpreadScaleMin: Float = 0.0
    static let clickShardSpreadScaleMax: Float = 4.0
    static let clickBrightnessMin: Float = 1.0
    static let clickBrightnessMax: Float = 3.0
    static let trailBrightnessMin: Float = 1.0
    static let trailBrightnessMax: Float = 3.0
    static let clickBloomStrengthMin: Float = 0.0
    static let clickBloomStrengthMax: Float = 0.5
    static let trailBloomStrengthMin: Float = 0.0
    static let trailBloomStrengthMax: Float = 5.0
    static let bloomDiffusionMin: Float = 1.0
    static let bloomDiffusionMax: Float = 10.0
    static let bloomStrengthMin: Float = 0.0
    static let bloomStrengthMax: Float = 6.0
    static let defaultGlobalHueOffset: Float = 0
    static let globalHueOffsetMin: Float = -180
    static let globalHueOffsetMax: Float = 180
    static let defaultGlobalSaturationOffset: Float = 0
    static let defaultGlobalValueOffset: Float = 0
    static let globalColorComponentOffsetMin: Float = -1
    static let globalColorComponentOffsetMax: Float = 1
    static let defaultTypingPopMode: String = TypingPopMode.burst.rawValue
    static let defaultTypingParticlesEnabled: Bool = false
    static let defaultTypingDiskEnabled: Bool = false
    static let defaultTypingRingEnabled: Bool = false
    static let defaultTypingBurstCount: Int = BAEffect.shards.clickCount
    static let typingBurstCountMin: Int = 1
    static let typingBurstCountMax: Int = 12
    static let typingBurstCountJitterMax: Int = 6
    static let typingParticleCountMin: Int = 1
    static let typingParticleCountMax: Int = 20
    static let defaultTypingSpreadScale: Float = defaultClickShardSpreadScale
    static let defaultTypingFontSize: Float = 24
    static let typingFontSizeMin: Float = 12
    static let typingFontSizeMax: Float = 72
    static let typingAutoFontReferenceCaretHeight: Float = 17.0
    static let typingAutoFontSizeScaleMin: Float = 0.3
    static let typingAutoFontSizeScaleMax: Float = 3.0
    static let typingAutoFontSizeMin: Float = 8
    static let typingAutoFontSizeMax: Float = 96
    static let typingFastBackoffSpeedMin: Float = 1
    static let typingFastBackoffSpeedMax: Float = 20
    static let defaultTypingFastBackoffSpeed: Float = 6
    static let defaultTypingLifetimeMs: Float = defaultClickShardLifetimeMs
    static let typingLifetimeMin: Float = 150
    static let typingLifetimeMax: Float = 1500
    static let defaultTypingPopDistance: Float = 36
    static let typingPopDistanceMin: Float = 0
    static let typingPopDistanceMax: Float = 120
    static let typingCaretOffsetYMin: Float = -2.0
    static let typingCaretOffsetYMax: Float = 2.0
    static let defaultTypingCompatElectron: Bool = true
    static let defaultTypingEnhancedAXEnabled: Bool = true
    static let defaultTypingEnhancedAXApps: [DisabledApp] = [
        DisabledApp(bundleIdentifier: "com.google.Chrome", displayName: "Google Chrome", path: "/Applications/Google Chrome.app"),
        DisabledApp(bundleIdentifier: "org.mozilla.firefox", displayName: "Firefox", path: "/Applications/Firefox.app"),
        DisabledApp(bundleIdentifier: "com.electron.lark", displayName: "Lark / 飞书", path: "/Applications/Lark.app"),
        DisabledApp(bundleIdentifier: "com.openai.codex", displayName: "ChatGPT / Codex", path: "/Applications/ChatGPT.app"),
    ]
    static let defaultTypingColorMode: String = TrailColorMode.original.rawValue
    static let defaultTypingColor: String = ColorHex.defaultTyping
    static let defaultTypingColorEnd: String = ColorHex.defaultTypingEnd
    static let defaultTypingPalette: [WeightedColor] = []
    static let defaultOverlayCap4KEnabled: Bool = true
    static let defaultOverlayCompactRegionEnabled: Bool = true
    static let defaultHighLoadProtectionEnabled: Bool = true
    static let defaultHighLoadThresholdMs: Float = 20.0
    static let highLoadThresholdMinMs: Float = 10.0
    static let highLoadThresholdMaxMs: Float = 60.0
    static let defaultHighLoadDisableBloom: Bool = true
    static let defaultHighLoadReduceParticles: Bool = false
    static let defaultHighLoadThrottleFPS: Bool = true
    static let defaultHighLoadPauseOverlay: Bool = true
    static let defaultHighLoadHideOnWindowDrag: Bool = true

    var diskScale: Float = defaultDiskScale
    var ringScale: Float = defaultRingScale
    var shardScale: Float = 0.8
    var trailScale: Float = 2.2
    var showInFullscreen: Bool = true
    var clickBloomStrength: Float = 0.1
    var trailBloomStrength: Float = 3.5
    var bloomStrength: Float = 1.7
    var bloomLevels: Int = 16
    var bloomDiffusion: Float = 7.0
    var bloomThreshold: Float = 1.0
    var bloomFalloff: Float = 0.35
    var bloomBoost: Float = 1.2

    var enabled: Bool = true
    var trailAlwaysVisible: Bool = true
    var trailSmoothingEnabled: Bool = true
    var rightClickEnabled: Bool = true
    var middleClickEnabled: Bool = true
    var powerConnectedOnly: Bool = false
    var autoUpdateCheck: Bool = true
    var language: String = "auto"
    var clickCountEnabled: Bool = false
    var clickCount: Int = 0
    var disabledApps: [DisabledApp] = []

    var clickBrightness: Float = 1.0
    var trailBrightness: Float = 1.0
    var clickDiskOpacity: Float = 1.0
    var clickRingOpacity: Float = 1.0
    var clickRingIntensity: Float = defaultRingIntensity
    var clickParticleCount: Int = BAEffect.shards.clickCount
    var clickParticleCountJitter: Int = 0
    var triangleOpacity: Float = 1.0
    var triangleScale: Float = 1.0
    var themeAssets: [ThemeAsset] = []
    var refreshRate: Int = 60
    var shardFlickerEnabled: Bool = true
    var shardFlickerDuration: Float = EffectColoring.defaultFlickerDuration
    var shardFlickerFrequency: Float = EffectColoring.defaultFlickerFrequency
    var diskLifetimeMs: Float = defaultDiskLifetimeMs
    var ringLifetimeMs: Float = defaultRingLifetimeMs
    var clickShardLifetimeMs: Float = defaultClickShardLifetimeMs
    var holdParticlesEnabled: Bool = defaultHoldParticlesEnabled
    var holdParticlesRate: Float = defaultHoldParticlesRate
    var shardsOnlyWhenHolding: Bool = false
    var clickShardSpreadScale: Float = defaultClickShardSpreadScale

    var colors = ColorConfiguration()
    var colorPresets: [ColorPreset] = []

    var typingEffectEnabled: Bool = false
    var typingPopMode: String = defaultTypingPopMode
    var typingParticlesEnabled: Bool = defaultTypingParticlesEnabled
    var typingParticleCount: Int = BAEffect.shards.clickCount
    var typingParticleCountJitter: Int = 0
    var typingDiskEnabled: Bool = defaultTypingDiskEnabled
    var typingRingEnabled: Bool = defaultTypingRingEnabled
    var typingBurstCount: Int = defaultTypingBurstCount
    var typingBurstCountJitter: Int = 0
    var typingSpreadScale: Float = defaultTypingSpreadScale
    var typingFlickerEnabled: Bool = true
    var typingFlickerDuration: Float = EffectColoring.defaultFlickerDuration
    var typingFlickerFrequency: Float = EffectColoring.defaultFlickerFrequency
    var typingFontName: String = ""
    var typingFontStyle: String = TypingFontStyle.bold.rawValue
    var typingAutoFontSizeEnabled: Bool = false
    var typingAutoFontSizeScale: Float = 1.0
    var typingFontSize: Float = defaultTypingFontSize
    var typingOpacity: Float = 1.0
    var typingLifetimeMs: Float = defaultTypingLifetimeMs
    var typingPopDistance: Float = defaultTypingPopDistance
    var typingCaretOffsetY: Float = 0.0
    var typingCompatElectron: Bool = defaultTypingCompatElectron
    var typingEnhancedAXEnabled: Bool = defaultTypingEnhancedAXEnabled
    var typingEnhancedAXApps: [DisabledApp] = defaultTypingEnhancedAXApps

    var typingDiskScale: Float = defaultDiskScale
    var typingDiskOpacity: Float = 1.0
    var typingDiskLifetimeMs: Float = defaultDiskLifetimeMs
    var typingRingScale: Float = defaultRingScale
    var typingRingOpacity: Float = 1.0
    var typingRingIntensity: Float = defaultRingIntensity
    var typingRingLifetimeMs: Float = defaultRingLifetimeMs

    var typingFastBackoffEnabled: Bool = false
    var typingFastBackoffSpeed: Float = defaultTypingFastBackoffSpeed
    var typingBackoffGlyphCountBias: Float = 0.5
    var typingBackoffParticleCountBias: Float = 0.5
    var typingBackoffGlyphOpacityDrop: Float = 0.5
    var typingBackoffParticleOpacityDrop: Float = 0.5
    var typingBackoffDiskOpacityDrop: Float = 0.5
    var typingBackoffRingOpacityDrop: Float = 0.5

    var overlayCap4KEnabled: Bool = defaultOverlayCap4KEnabled
    /// Composite only a tight, quantized rectangle around live effects instead
    /// of presenting a full-screen transparent surface every frame.
    var overlayCompactRegionEnabled: Bool = defaultOverlayCompactRegionEnabled
    var highLoadProtectionEnabled: Bool = defaultHighLoadProtectionEnabled
    var highLoadThresholdMs: Float = defaultHighLoadThresholdMs
    var highLoadDisableBloom: Bool = defaultHighLoadDisableBloom
    var highLoadReduceParticles: Bool = defaultHighLoadReduceParticles
    var highLoadThrottleFPS: Bool = defaultHighLoadThrottleFPS
    var highLoadPauseOverlay: Bool = defaultHighLoadPauseOverlay
    var highLoadHideOnWindowDrag: Bool = defaultHighLoadHideOnWindowDrag

    subscript<T>(dynamicMember keyPath: WritableKeyPath<ColorConfiguration, T>) -> T {
        get { colors[keyPath: keyPath] }
        set { colors[keyPath: keyPath] = newValue }
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case diskScale, ringScale, shardScale, trailScale, showInFullscreen
        case clickBloomStrength, trailBloomStrength
        case bloomStrength, bloomLevels, bloomDiffusion, bloomThreshold
        case bloomFalloff, bloomBoost
        case enabled, trailAlwaysVisible, trailSmoothingEnabled, powerConnectedOnly, autoUpdateCheck
        case language, clickCountEnabled, clickCount, disabledApps
        case rightClickEnabled, middleClickEnabled
        case clickBrightness, trailBrightness, clickDiskOpacity, clickRingOpacity, clickRingIntensity
        case clickParticleCount, clickParticleCountJitter, triangleOpacity, triangleScale, themeAssets, refreshRate
        case shardFlickerEnabled, shardFlickerDuration, shardFlickerFrequency
        case diskLifetimeMs, ringLifetimeMs, clickShardLifetimeMs
        case holdParticlesEnabled, holdParticlesRate, shardsOnlyWhenHolding
        case clickShardSpreadScale, colorPresets
        case typingEffectEnabled, typingPopMode, typingParticlesEnabled, typingParticleCount, typingParticleCountJitter
        case typingDiskEnabled, typingRingEnabled
        case typingBurstCount, typingBurstCountJitter, typingSpreadScale
        case typingFlickerEnabled, typingFlickerDuration, typingFlickerFrequency
        case typingFontName, typingFontStyle, typingAutoFontSizeEnabled, typingAutoFontSizeScale, typingFontSize, typingOpacity
        case typingLifetimeMs, typingPopDistance, typingCaretOffsetY
        case typingCompatElectron, typingEnhancedAXEnabled, typingEnhancedAXApps
        case typingDiskScale, typingDiskOpacity, typingDiskLifetimeMs
        case typingRingScale, typingRingOpacity, typingRingIntensity, typingRingLifetimeMs
        case typingFastBackoffEnabled, typingFastBackoffSpeed
        case typingBackoffGlyphCountBias, typingBackoffParticleCountBias
        case typingBackoffGlyphOpacityDrop, typingBackoffParticleOpacityDrop
        case typingBackoffDiskOpacityDrop, typingBackoffRingOpacityDrop
        case overlayCap4KEnabled, highLoadProtectionEnabled, highLoadThresholdMs
        case highLoadDisableBloom, highLoadReduceParticles, highLoadThrottleFPS, highLoadPauseOverlay
        case highLoadHideOnWindowDrag
        case overlayCompactRegionEnabled
    }

    init() {}

    init(from decoder: Decoder) throws {
        self = FXSettings()
        colors = try ColorConfiguration(from: decoder)
        let c = try decoder.container(keyedBy: CodingKeys.self)

        try c.apply(.diskScale, to: &diskScale)
        try c.apply(.ringScale, to: &ringScale)
        try c.apply(.shardScale, to: &shardScale)
        try c.apply(.trailScale, to: &trailScale)
        try c.apply(.showInFullscreen, to: &showInFullscreen)
        try c.apply(.clickBloomStrength, to: &clickBloomStrength)
        try c.apply(.trailBloomStrength, to: &trailBloomStrength)
        try c.apply(.bloomStrength, to: &bloomStrength)
        try c.apply(.bloomLevels, to: &bloomLevels)
        try c.apply(.bloomDiffusion, to: &bloomDiffusion)
        try c.apply(.bloomThreshold, to: &bloomThreshold)
        try c.apply(.bloomFalloff, to: &bloomFalloff)
        try c.apply(.bloomBoost, to: &bloomBoost)
        try c.apply(.enabled, to: &enabled)
        try c.apply(.trailAlwaysVisible, to: &trailAlwaysVisible)
        try c.apply(.trailSmoothingEnabled, to: &trailSmoothingEnabled)
        try c.apply(.rightClickEnabled, to: &rightClickEnabled)
        try c.apply(.middleClickEnabled, to: &middleClickEnabled)
        try c.apply(.powerConnectedOnly, to: &powerConnectedOnly)
        try c.apply(.autoUpdateCheck, to: &autoUpdateCheck)
        try c.apply(.language, to: &language)
        try c.apply(.clickCountEnabled, to: &clickCountEnabled)
        try c.apply(.clickCount, to: &clickCount)
        try c.apply(.disabledApps, to: &disabledApps)
        try c.apply(.clickBrightness, to: &clickBrightness)
        try c.apply(.trailBrightness, to: &trailBrightness)
        try c.applyClamped(.clickDiskOpacity, to: &clickDiskOpacity, 0...1)
        try c.applyClamped(.clickRingOpacity, to: &clickRingOpacity, 0...1)
        try c.applyClamped(.clickRingIntensity, to: &clickRingIntensity, Self.ringIntensityMin...Self.ringIntensityMax)
        try c.applyClamped(.clickParticleCount, to: &clickParticleCount, Self.clickParticleCountMin...Self.clickParticleCountMax)
        try c.applyClamped(.clickParticleCountJitter, to: &clickParticleCountJitter, 0...Self.particleCountJitterMax)
        try c.apply(.triangleOpacity, to: &triangleOpacity)
        try c.apply(.triangleScale, to: &triangleScale)
        try c.apply(.themeAssets, to: &themeAssets)
        try c.apply(.refreshRate, to: &refreshRate)
        try c.apply(.shardFlickerEnabled, to: &shardFlickerEnabled)
        try c.apply(.shardFlickerDuration, to: &shardFlickerDuration)
        try c.apply(.shardFlickerFrequency, to: &shardFlickerFrequency)
        try c.apply(.diskLifetimeMs, to: &diskLifetimeMs)
        try c.apply(.ringLifetimeMs, to: &ringLifetimeMs)
        try c.apply(.clickShardLifetimeMs, to: &clickShardLifetimeMs)
        try c.apply(.holdParticlesEnabled, to: &holdParticlesEnabled)
        try c.applyClamped(.holdParticlesRate, to: &holdParticlesRate, Self.holdParticlesRateMin...Self.holdParticlesRateMax)
        try c.apply(.shardsOnlyWhenHolding, to: &shardsOnlyWhenHolding)
        try c.applyClamped(.clickShardSpreadScale, to: &clickShardSpreadScale, Self.clickShardSpreadScaleMin...Self.clickShardSpreadScaleMax)
        try c.apply(.colorPresets, to: &colorPresets)

        try c.apply(.typingEffectEnabled, to: &typingEffectEnabled)
        if let rawPopMode = try c.decodeIfPresent(String.self, forKey: .typingPopMode) {
            typingPopMode = TypingPopMode(rawValue: rawPopMode)?.rawValue ?? Self.defaultTypingPopMode
        }
        try c.apply(.typingParticlesEnabled, to: &typingParticlesEnabled)
        try c.applyClamped(.typingParticleCount, to: &typingParticleCount, Self.typingParticleCountMin...Self.typingParticleCountMax)
        try c.applyClamped(.typingParticleCountJitter, to: &typingParticleCountJitter, 0...Self.particleCountJitterMax)
        try c.apply(.typingDiskEnabled, to: &typingDiskEnabled)
        try c.apply(.typingRingEnabled, to: &typingRingEnabled)
        try c.applyClamped(.typingBurstCount, to: &typingBurstCount, Self.typingBurstCountMin...Self.typingBurstCountMax)
        try c.applyClamped(.typingBurstCountJitter, to: &typingBurstCountJitter, 0...Self.typingBurstCountJitterMax)
        try c.applyClamped(.typingSpreadScale, to: &typingSpreadScale, Self.clickShardSpreadScaleMin...Self.clickShardSpreadScaleMax)
        try c.apply(.typingFlickerEnabled, to: &typingFlickerEnabled)
        try c.applyClamped(.typingFlickerDuration, to: &typingFlickerDuration, EffectColoring.flickerDurationMin...EffectColoring.flickerDurationMax)
        try c.applyClamped(.typingFlickerFrequency, to: &typingFlickerFrequency, EffectColoring.flickerFrequencyMin...EffectColoring.flickerFrequencyMax)
        try c.apply(.typingFontName, to: &typingFontName)
        if let rawFontStyle = try c.decodeIfPresent(String.self, forKey: .typingFontStyle) {
            typingFontStyle = TypingFontStyle(rawValue: rawFontStyle)?.rawValue ?? TypingFontStyle.bold.rawValue
        }
        try c.apply(.typingAutoFontSizeEnabled, to: &typingAutoFontSizeEnabled)
        try c.applyClamped(.typingAutoFontSizeScale, to: &typingAutoFontSizeScale, Self.typingAutoFontSizeScaleMin...Self.typingAutoFontSizeScaleMax)
        try c.applyClamped(.typingFontSize, to: &typingFontSize, Self.typingFontSizeMin...Self.typingFontSizeMax)
        try c.applyClamped(.typingOpacity, to: &typingOpacity, 0...1)
        try c.applyClamped(.typingLifetimeMs, to: &typingLifetimeMs, Self.typingLifetimeMin...Self.typingLifetimeMax)
        try c.applyClamped(.typingPopDistance, to: &typingPopDistance, Self.typingPopDistanceMin...Self.typingPopDistanceMax)
        try c.applyClamped(.typingCaretOffsetY, to: &typingCaretOffsetY, Self.typingCaretOffsetYMin...Self.typingCaretOffsetYMax)
        try c.apply(.typingCompatElectron, to: &typingCompatElectron)
        try c.apply(.typingEnhancedAXEnabled, to: &typingEnhancedAXEnabled)
        try c.apply(.typingEnhancedAXApps, to: &typingEnhancedAXApps)

        try c.applyClamped(.typingDiskScale, to: &typingDiskScale, Self.clickScaleMin...Self.clickScaleMax)
        try c.applyClamped(.typingDiskOpacity, to: &typingDiskOpacity, 0...1)
        try c.applyClamped(.typingDiskLifetimeMs, to: &typingDiskLifetimeMs, Self.diskLifetimeMin...Self.diskLifetimeMax)
        try c.applyClamped(.typingRingScale, to: &typingRingScale, Self.clickScaleMin...Self.clickScaleMax)
        try c.applyClamped(.typingRingOpacity, to: &typingRingOpacity, 0...1)
        try c.applyClamped(.typingRingIntensity, to: &typingRingIntensity, Self.ringIntensityMin...Self.ringIntensityMax)
        try c.applyClamped(.typingRingLifetimeMs, to: &typingRingLifetimeMs, Self.ringLifetimeMin...Self.ringLifetimeMax)

        try c.apply(.typingFastBackoffEnabled, to: &typingFastBackoffEnabled)
        try c.applyClamped(.typingFastBackoffSpeed, to: &typingFastBackoffSpeed, Self.typingFastBackoffSpeedMin...Self.typingFastBackoffSpeedMax)
        try c.applyClamped(.typingBackoffGlyphCountBias, to: &typingBackoffGlyphCountBias, 0...1)
        try c.applyClamped(.typingBackoffParticleCountBias, to: &typingBackoffParticleCountBias, 0...1)
        try c.applyClamped(.typingBackoffGlyphOpacityDrop, to: &typingBackoffGlyphOpacityDrop, 0...1)
        try c.applyClamped(.typingBackoffParticleOpacityDrop, to: &typingBackoffParticleOpacityDrop, 0...1)
        try c.applyClamped(.typingBackoffDiskOpacityDrop, to: &typingBackoffDiskOpacityDrop, 0...1)
        try c.applyClamped(.typingBackoffRingOpacityDrop, to: &typingBackoffRingOpacityDrop, 0...1)

        try c.apply(.overlayCap4KEnabled, to: &overlayCap4KEnabled)
        try c.apply(.highLoadProtectionEnabled, to: &highLoadProtectionEnabled)
        try c.applyClamped(.highLoadThresholdMs, to: &highLoadThresholdMs, Self.highLoadThresholdMinMs...Self.highLoadThresholdMaxMs)
        try c.apply(.highLoadDisableBloom, to: &highLoadDisableBloom)
        try c.apply(.highLoadReduceParticles, to: &highLoadReduceParticles)
        try c.apply(.highLoadThrottleFPS, to: &highLoadThrottleFPS)
        try c.apply(.highLoadPauseOverlay, to: &highLoadPauseOverlay)
        try c.apply(.highLoadHideOnWindowDrag, to: &highLoadHideOnWindowDrag)
        try c.apply(.overlayCompactRegionEnabled, to: &overlayCompactRegionEnabled)
    }

    func encode(to encoder: Encoder) throws {
        try colors.encode(to: encoder)
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(diskScale, forKey: .diskScale)
        try c.encode(ringScale, forKey: .ringScale)
        try c.encode(shardScale, forKey: .shardScale)
        try c.encode(trailScale, forKey: .trailScale)
        try c.encode(showInFullscreen, forKey: .showInFullscreen)
        try c.encode(clickBloomStrength, forKey: .clickBloomStrength)
        try c.encode(trailBloomStrength, forKey: .trailBloomStrength)
        try c.encode(bloomStrength, forKey: .bloomStrength)
        try c.encode(bloomLevels, forKey: .bloomLevels)
        try c.encode(bloomDiffusion, forKey: .bloomDiffusion)
        try c.encode(bloomThreshold, forKey: .bloomThreshold)
        try c.encode(bloomFalloff, forKey: .bloomFalloff)
        try c.encode(bloomBoost, forKey: .bloomBoost)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(trailAlwaysVisible, forKey: .trailAlwaysVisible)
        try c.encode(trailSmoothingEnabled, forKey: .trailSmoothingEnabled)
        try c.encode(powerConnectedOnly, forKey: .powerConnectedOnly)
        try c.encode(autoUpdateCheck, forKey: .autoUpdateCheck)
        try c.encode(language, forKey: .language)
        try c.encode(clickCountEnabled, forKey: .clickCountEnabled)
        try c.encode(clickCount, forKey: .clickCount)
        try c.encode(disabledApps, forKey: .disabledApps)
        try c.encode(rightClickEnabled, forKey: .rightClickEnabled)
        try c.encode(middleClickEnabled, forKey: .middleClickEnabled)
        try c.encode(clickBrightness, forKey: .clickBrightness)
        try c.encode(trailBrightness, forKey: .trailBrightness)
        try c.encode(clickDiskOpacity, forKey: .clickDiskOpacity)
        try c.encode(clickRingOpacity, forKey: .clickRingOpacity)
        try c.encode(clickRingIntensity, forKey: .clickRingIntensity)
        try c.encode(clickParticleCount, forKey: .clickParticleCount)
        try c.encode(clickParticleCountJitter, forKey: .clickParticleCountJitter)
        try c.encode(triangleOpacity, forKey: .triangleOpacity)
        try c.encode(triangleScale, forKey: .triangleScale)
        try c.encode(themeAssets, forKey: .themeAssets)
        try c.encode(refreshRate, forKey: .refreshRate)
        try c.encode(shardFlickerEnabled, forKey: .shardFlickerEnabled)
        try c.encode(shardFlickerDuration, forKey: .shardFlickerDuration)
        try c.encode(shardFlickerFrequency, forKey: .shardFlickerFrequency)
        try c.encode(diskLifetimeMs, forKey: .diskLifetimeMs)
        try c.encode(ringLifetimeMs, forKey: .ringLifetimeMs)
        try c.encode(clickShardLifetimeMs, forKey: .clickShardLifetimeMs)
        try c.encode(holdParticlesEnabled, forKey: .holdParticlesEnabled)
        try c.encode(holdParticlesRate, forKey: .holdParticlesRate)
        try c.encode(shardsOnlyWhenHolding, forKey: .shardsOnlyWhenHolding)
        try c.encode(clickShardSpreadScale, forKey: .clickShardSpreadScale)
        try c.encode(colorPresets, forKey: .colorPresets)
        try c.encode(typingEffectEnabled, forKey: .typingEffectEnabled)
        try c.encode(typingPopMode, forKey: .typingPopMode)
        try c.encode(typingParticlesEnabled, forKey: .typingParticlesEnabled)
        try c.encode(typingParticleCount, forKey: .typingParticleCount)
        try c.encode(typingParticleCountJitter, forKey: .typingParticleCountJitter)
        try c.encode(typingDiskEnabled, forKey: .typingDiskEnabled)
        try c.encode(typingRingEnabled, forKey: .typingRingEnabled)
        try c.encode(typingBurstCount, forKey: .typingBurstCount)
        try c.encode(typingBurstCountJitter, forKey: .typingBurstCountJitter)
        try c.encode(typingSpreadScale, forKey: .typingSpreadScale)
        try c.encode(typingFlickerEnabled, forKey: .typingFlickerEnabled)
        try c.encode(typingFlickerDuration, forKey: .typingFlickerDuration)
        try c.encode(typingFlickerFrequency, forKey: .typingFlickerFrequency)
        try c.encode(typingFontName, forKey: .typingFontName)
        try c.encode(typingFontStyle, forKey: .typingFontStyle)
        try c.encode(typingAutoFontSizeEnabled, forKey: .typingAutoFontSizeEnabled)
        try c.encode(typingAutoFontSizeScale, forKey: .typingAutoFontSizeScale)
        try c.encode(typingFontSize, forKey: .typingFontSize)
        try c.encode(typingOpacity, forKey: .typingOpacity)
        try c.encode(typingLifetimeMs, forKey: .typingLifetimeMs)
        try c.encode(typingPopDistance, forKey: .typingPopDistance)
        try c.encode(typingCaretOffsetY, forKey: .typingCaretOffsetY)
        try c.encode(typingCompatElectron, forKey: .typingCompatElectron)
        try c.encode(typingEnhancedAXEnabled, forKey: .typingEnhancedAXEnabled)
        try c.encode(typingEnhancedAXApps, forKey: .typingEnhancedAXApps)
        try c.encode(typingDiskScale, forKey: .typingDiskScale)
        try c.encode(typingDiskOpacity, forKey: .typingDiskOpacity)
        try c.encode(typingDiskLifetimeMs, forKey: .typingDiskLifetimeMs)
        try c.encode(typingRingScale, forKey: .typingRingScale)
        try c.encode(typingRingOpacity, forKey: .typingRingOpacity)
        try c.encode(typingRingIntensity, forKey: .typingRingIntensity)
        try c.encode(typingRingLifetimeMs, forKey: .typingRingLifetimeMs)
        try c.encode(typingFastBackoffEnabled, forKey: .typingFastBackoffEnabled)
        try c.encode(typingFastBackoffSpeed, forKey: .typingFastBackoffSpeed)
        try c.encode(typingBackoffGlyphCountBias, forKey: .typingBackoffGlyphCountBias)
        try c.encode(typingBackoffParticleCountBias, forKey: .typingBackoffParticleCountBias)
        try c.encode(typingBackoffGlyphOpacityDrop, forKey: .typingBackoffGlyphOpacityDrop)
        try c.encode(typingBackoffParticleOpacityDrop, forKey: .typingBackoffParticleOpacityDrop)
        try c.encode(typingBackoffDiskOpacityDrop, forKey: .typingBackoffDiskOpacityDrop)
        try c.encode(typingBackoffRingOpacityDrop, forKey: .typingBackoffRingOpacityDrop)
        try c.encode(overlayCap4KEnabled, forKey: .overlayCap4KEnabled)
        try c.encode(highLoadProtectionEnabled, forKey: .highLoadProtectionEnabled)
        try c.encode(highLoadThresholdMs, forKey: .highLoadThresholdMs)
        try c.encode(highLoadDisableBloom, forKey: .highLoadDisableBloom)
        try c.encode(highLoadReduceParticles, forKey: .highLoadReduceParticles)
        try c.encode(highLoadThrottleFPS, forKey: .highLoadThrottleFPS)
        try c.encode(highLoadPauseOverlay, forKey: .highLoadPauseOverlay)
        try c.encode(highLoadHideOnWindowDrag, forKey: .highLoadHideOnWindowDrag)
        try c.encode(overlayCompactRegionEnabled, forKey: .overlayCompactRegionEnabled)
    }

    static let knownKeys: Set<String> = Set(CodingKeys.allCases.map(\.rawValue)).union(ColorConfiguration.knownKeys)
    private static let ignoredLegacyKeys: Set<String> = ["forceTopmost", "typingCompatChromium", "typingCompatFirefox"]

    /// Standard macOS Application Support directory for BA Click EX:
    /// `~/Library/Application Support/BA Click EX` (respecting overridden `$HOME` in tests).
    static func appSupportDirectory() -> URL {
        let currentHome = FileManager.default.homeDirectoryForCurrentUser.path
        if let envHome = ProcessInfo.processInfo.environment["HOME"],
           !envHome.isEmpty,
           envHome != currentHome {
            return URL(fileURLWithPath: envHome)
                .appendingPathComponent("Library/Application Support/BA Click EX", isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("BA Click EX", isDirectory: true)
    }

    static func defaultSettingsURL() -> URL {
        appSupportDirectory().appendingPathComponent("settings.json")
    }

    private static func localCandidateURLs() -> [URL] {
        let exeURL = URL(fileURLWithPath: CommandLine.arguments[0])
        return [
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("settings.json"),
            exeURL.deletingLastPathComponent().appendingPathComponent("settings.json")
        ]
    }

    static func write(_ settings: FXSettings, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(settings)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: url, options: .atomic)
    }

    private static func loadFirstValid(in urls: [URL], sawExistingFile: inout Bool) -> FXSettings? {
        let fm = FileManager.default
        for url in urls where fm.fileExists(atPath: url.path) {
            sawExistingFile = true
            guard let data = try? Data(contentsOf: url),
                  let decoded = try? JSONDecoder().decode(FXSettings.self, from: data) else {
                dlog("[settings] WARNING: could not parse \(url.path) — using defaults")
                continue
            }
            warnUnknownKeys(in: data, url: url)
            return decoded
        }
        return nil
    }

    static func load() -> FXSettings {
        var sawExistingFile = false

        if let local = loadFirstValid(in: localCandidateURLs(), sawExistingFile: &sawExistingFile) {
            return local
        }

        let standardURL = defaultSettingsURL()
        if let standard = loadFirstValid(in: [standardURL], sawExistingFile: &sawExistingFile) {
            return standard
        }

        let defaults = FXSettings()
        if !sawExistingFile {
            do {
                try write(defaults, to: standardURL)
            } catch {
                dlog("[settings] could not write default template to \(standardURL.path): \(error)")
            }
        }
        return defaults
    }

    static func persistURL() -> URL {
        for url in localCandidateURLs() where FileManager.default.fileExists(atPath: url.path) {
            return url
        }
        return defaultSettingsURL()
    }

    private static func warnUnknownKeys(in data: Data, url: URL) {
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let dict = object as? [String: Any] else { return }
        for key in dict.keys where !knownKeys.contains(key) && !ignoredLegacyKeys.contains(key) {
            dlog("[settings] WARNING: unknown key '\(key)' in \(url.path) (ignored)")
        }
    }
}
