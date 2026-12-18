import Foundation

/// Runtime tuning parameters. The management panel edits these live; they are
/// persisted to `~/Library/Application Support/BA Click/settings.json` (or a
/// local `settings.json` override beside the binary / cwd if present) and applied
/// to the renderer immediately.
///
/// The defaults below are the tuned "best" values (see README). An optional
/// `settings.json` overrides them; a template lives in `settings.example.json`.
struct FXSettings: Codable {
    // Tuned "best" defaults, kept as single-source constants shared by both
    // the default init and the lenient JSON decoder.
    static let defaultDiskScale: Float = 0.8
    static let defaultRingScale: Float = 0.8
    static let defaultShardScale: Float = 0.8
    /// Previous panel minimum for the unified click-size slider. The current
    /// minimum is 20% of this value (requirement 5).
    static let clickScaleMinPrevious: Float = 0.4
    static let clickScaleMin: Float = clickScaleMinPrevious * 0.2
    static let clickScaleMax: Float = 1.6
    static let defaultTrailScale: Float = 2.2
    static let defaultShowInFullscreen: Bool = true
    static let defaultClickBloomStrength: Float = 0.1
    static let defaultTrailBloomStrength: Float = 3.5
    static let defaultBloomStrength: Float = 1.7
    static let defaultBloomLevels: Int = 16
    static let defaultBloomDiffusion: Float = 7.0
    static let defaultBloomThreshold: Float = 1.0
    static let defaultBloomFalloff: Float = 0.35
    static let defaultBloomBoost: Float = 1.2
    // Panel controls.
    static let defaultEnabled: Bool = true
    static let defaultTrailAlwaysVisible: Bool = true
    static let defaultTrailSmoothingEnabled: Bool = true
    static let defaultRightClickEnabled: Bool = true
    static let defaultMiddleClickEnabled: Bool = true
    static let defaultPowerConnectedOnly: Bool = false
    static let defaultAutoUpdateCheck: Bool = true
    static let defaultLanguage: String = "auto"
    static let defaultClickCountEnabled: Bool = false
    static let defaultClickCount: Int = 0
    static let defaultDisabledApps: [DisabledApp] = []
    static let defaultClickBrightness: Float = 1.0
    static let defaultClickDiskOpacity: Float = 1.0
    static let defaultTriangleOpacity: Float = 1.0
    /// Global triangle/shard size. Independent of click-size (disk/ring/shardScale).
    /// Item 6 SVG size percents are relative to this value (1.0 = 100%).
    static let defaultTriangleScale: Float = 1.0
    static let triangleScaleMin: Float = 0
    static let triangleScaleMax: Float = 4.0
    static let defaultThemeAssets: [ThemeAsset] = []
    static let defaultRefreshRate: Int = 60
    static let defaultShardFlickerEnabled: Bool = true
    static let defaultShardFlickerDuration: Float = EffectColoring.defaultFlickerDuration
    static let defaultShardFlickerFrequency: Float = EffectColoring.defaultFlickerFrequency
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
    static let diskLifetimeMin: Float = 50
    static let diskLifetimeMax: Float = 1000
    static let ringLifetimeMin: Float = 100
    static let ringLifetimeMax: Float = 2000
    static let clickShardLifetimeMin: Float = 100
    static let clickShardLifetimeMax: Float = 2000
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
    static let defaultShardsOnlyWhenHolding: Bool = false
    static let defaultRightClickColor = ClickButtonColorConfig()
    static let defaultMiddleClickColor = ClickButtonColorConfig()
    static let defaultClickShardSpreadScale: Float = 1.0
    static let clickShardSpreadScaleMin: Float = 0.0
    static let clickShardSpreadScaleMax: Float = 4.0
    static let clickBrightnessMin: Float = 1.0
    static let clickBrightnessMax: Float = 3.0
    static let defaultTrailBrightness: Float = 1.0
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
    static let defaultColorPresets: [ColorPreset] = []
    static let defaultTypingEffectEnabled: Bool = false
    static let defaultTypingPopMode: String = TypingPopMode.burst.rawValue
    static let defaultTypingParticlesEnabled: Bool = false
    static let defaultTypingDiskEnabled: Bool = false
    static let defaultTypingRingEnabled: Bool = false
    static let defaultTypingBurstCount: Int = BAEffect.shards.clickCount
    static let typingBurstCountMin: Int = 1
    static let typingBurstCountMax: Int = 12
    static let defaultTypingSpreadScale: Float = defaultClickShardSpreadScale
    static let defaultTypingFlickerEnabled: Bool = defaultShardFlickerEnabled
    static let defaultTypingFlickerDuration: Float = defaultShardFlickerDuration
    static let defaultTypingFlickerFrequency: Float = defaultShardFlickerFrequency
    static let defaultTypingFontName: String = ""
    static let defaultTypingFontStyle: String = TypingFontStyle.bold.rawValue
    static let defaultTypingFontSize: Float = 24
    static let typingFontSizeMin: Float = 12
    static let typingFontSizeMax: Float = 72
    static let defaultTypingOpacity: Float = defaultTriangleOpacity
    static let defaultTypingLifetimeMs: Float = defaultClickShardLifetimeMs
    static let typingLifetimeMin: Float = 150
    static let typingLifetimeMax: Float = 1500
    static let defaultTypingPopDistance: Float = 36
    static let typingPopDistanceMin: Float = 0
    static let typingPopDistanceMax: Float = 120
    static let defaultTypingCaretOffsetY: Float = 0.0
    static let typingCaretOffsetYMin: Float = -2.0
    static let typingCaretOffsetYMax: Float = 2.0
    static let defaultTypingCompatElectron: Bool = true
    static let defaultTypingEnhancedAXEnabled: Bool = true
    static let defaultTypingEnhancedAXApps: [DisabledApp] = [
        DisabledApp(
            bundleIdentifier: "com.google.Chrome",
            displayName: "Google Chrome",
            path: "/Applications/Google Chrome.app"
        ),
        DisabledApp(
            bundleIdentifier: "org.mozilla.firefox",
            displayName: "Firefox",
            path: "/Applications/Firefox.app"
        ),
        DisabledApp(
            bundleIdentifier: "com.electron.lark",
            displayName: "Lark / 飞书",
            path: "/Applications/Lark.app"
        ),
        DisabledApp(
            bundleIdentifier: "com.openai.codex",
            displayName: "ChatGPT / Codex",
            path: "/Applications/ChatGPT.app"
        ),
    ]
    static let defaultTypingColorMode: String = TrailColorMode.original.rawValue
    static let defaultTypingColor: String = ColorHex.defaultTyping
    static let defaultTypingColorEnd: String = ColorHex.defaultTypingEnd
    static let defaultTypingPalette: [WeightedColor] = []

    var diskScale: Float
    var ringScale: Float
    var shardScale: Float
    var trailScale: Float
    var showInFullscreen: Bool
    var clickBloomStrength: Float
    var trailBloomStrength: Float
    var bloomStrength: Float
    var bloomLevels: Int
    var bloomDiffusion: Float
    var bloomThreshold: Float
    var bloomFalloff: Float
    var bloomBoost: Float
    // Panel controls.
    var enabled: Bool
    var trailAlwaysVisible: Bool
    var trailSmoothingEnabled: Bool
    var rightClickEnabled: Bool
    var middleClickEnabled: Bool
    /// Battery saver: when true, effects only run on AC power.
    var powerConnectedOnly: Bool
    /// Check GitHub for updates at app launch and when the panel opens.
    var autoUpdateCheck: Bool
    /// UI language override: "auto" / "zh" / "en" / "ja" (L10n.Language).
    var language: String
    /// Count how many click effects fire (persisted total).
    var clickCountEnabled: Bool
    var clickCount: Int
    /// Pause all effects while any of these apps is running.
    var disabledApps: [DisabledApp]
    var clickBrightness: Float
    var trailBrightness: Float
    var clickDiskOpacity: Float
    var triangleOpacity: Float
    var triangleScale: Float
    var themeAssets: [ThemeAsset]
    var refreshRate: Int
    /// When false, shards fade smoothly instead of the original alpha flicker.
    var shardFlickerEnabled: Bool
    /// Fraction of particle lifetime occupied by sparkle. Original is ~0.565.
    var shardFlickerDuration: Float
    /// Sparkle dips per lifetime window. Original is 3.
    var shardFlickerFrequency: Float
    var trailColorMode: String
    var trailColor: String
    var trailColorEnd: String
    var trailPalette: [WeightedColor]
    var glowColorMode: String
    var glowColor: String
    var glowColorEnd: String
    var glowPalette: [WeightedColor]
    var diskColorMode: String
    var diskColor: String
    var diskColorEnd: String
    var diskPalette: [WeightedColor]
    var ringColorMode: String
    var ringColor: String
    var ringColorEnd: String
    var ringPalette: [WeightedColor]
    var diskLifetimeMs: Float
    var ringLifetimeMs: Float
    var clickShardLifetimeMs: Float
    var particleColorMode: String
    var particleColor: String
    var particleColorEnd: String
    var particlePalette: [WeightedColor]
    var trailHueSaturation: Float
    var trailHueValue: Float
    var trailHueStride: Float
    var glowHueSaturation: Float
    var glowHueValue: Float
    var glowHueStride: Float
    var diskHueSaturation: Float
    var diskHueValue: Float
    var ringHueSaturation: Float
    var ringHueValue: Float
    var particleHueSaturation: Float
    var particleHueValue: Float
    var holdParticlesEnabled: Bool
    var holdParticlesRate: Float
    var shardsOnlyWhenHolding: Bool
    var rightClickColor: ClickButtonColorConfig
    var middleClickColor: ClickButtonColorConfig
    var clickShardSpreadScale: Float
    var globalHueOffset: Float
    var globalSaturationOffset: Float
    var globalValueOffset: Float
    var colorPresets: [ColorPreset]
    var typingEffectEnabled: Bool
    var typingPopMode: String
    var typingParticlesEnabled: Bool
    var typingDiskEnabled: Bool
    var typingRingEnabled: Bool
    var typingBurstCount: Int
    var typingSpreadScale: Float
    var typingFlickerEnabled: Bool
    var typingFlickerDuration: Float
    var typingFlickerFrequency: Float
    var typingFontName: String
    var typingFontStyle: String
    var typingFontSize: Float
    var typingOpacity: Float
    var typingLifetimeMs: Float
    var typingPopDistance: Float
    var typingCaretOffsetY: Float
    var typingCompatElectron: Bool
    var typingEnhancedAXEnabled: Bool
    var typingEnhancedAXApps: [DisabledApp]
    var typingColorMode: String
    var typingColor: String
    var typingColorEnd: String
    var typingPalette: [WeightedColor]
    var typingHueSaturation: Float
    var typingHueValue: Float
    var typingDiskScale: Float
    var typingDiskOpacity: Float
    var typingDiskLifetimeMs: Float
    var typingDiskColorMode: String
    var typingDiskColor: String
    var typingDiskColorEnd: String
    var typingDiskPalette: [WeightedColor]
    var typingDiskHueSaturation: Float
    var typingDiskHueValue: Float
    var typingRingScale: Float
    var typingRingLifetimeMs: Float
    var typingRingColorMode: String
    var typingRingColor: String
    var typingRingColorEnd: String
    var typingRingPalette: [WeightedColor]
    var typingRingHueSaturation: Float
    var typingRingHueValue: Float

    init() {
        diskScale = Self.defaultDiskScale
        ringScale = Self.defaultRingScale
        shardScale = Self.defaultShardScale
        trailScale = Self.defaultTrailScale
        showInFullscreen = Self.defaultShowInFullscreen
        clickBloomStrength = Self.defaultClickBloomStrength
        trailBloomStrength = Self.defaultTrailBloomStrength
        bloomStrength = Self.defaultBloomStrength
        bloomLevels = Self.defaultBloomLevels
        bloomDiffusion = Self.defaultBloomDiffusion
        bloomThreshold = Self.defaultBloomThreshold
        bloomFalloff = Self.defaultBloomFalloff
        bloomBoost = Self.defaultBloomBoost
        enabled = Self.defaultEnabled
        trailAlwaysVisible = Self.defaultTrailAlwaysVisible
        trailSmoothingEnabled = Self.defaultTrailSmoothingEnabled
        rightClickEnabled = Self.defaultRightClickEnabled
        middleClickEnabled = Self.defaultMiddleClickEnabled
        powerConnectedOnly = Self.defaultPowerConnectedOnly
        autoUpdateCheck = Self.defaultAutoUpdateCheck
        language = Self.defaultLanguage
        clickCountEnabled = Self.defaultClickCountEnabled
        clickCount = Self.defaultClickCount
        disabledApps = Self.defaultDisabledApps
        clickBrightness = Self.defaultClickBrightness
        trailBrightness = Self.defaultTrailBrightness
        clickDiskOpacity = Self.defaultClickDiskOpacity
        triangleOpacity = Self.defaultTriangleOpacity
        triangleScale = Self.defaultTriangleScale
        themeAssets = Self.defaultThemeAssets
        refreshRate = Self.defaultRefreshRate
        shardFlickerEnabled = Self.defaultShardFlickerEnabled
        shardFlickerDuration = Self.defaultShardFlickerDuration
        shardFlickerFrequency = Self.defaultShardFlickerFrequency
        trailColorMode = Self.defaultTrailColorMode
        trailColor = Self.defaultTrailColor
        trailColorEnd = Self.defaultTrailColorEnd
        trailPalette = Self.defaultTrailPalette
        glowColorMode = Self.defaultGlowColorMode
        glowColor = Self.defaultGlowColor
        glowColorEnd = Self.defaultGlowColorEnd
        glowPalette = Self.defaultGlowPalette
        diskColorMode = Self.defaultDiskColorMode
        diskColor = Self.defaultDiskColor
        diskColorEnd = Self.defaultDiskColorEnd
        diskPalette = Self.defaultDiskPalette
        ringColorMode = Self.defaultRingColorMode
        ringColor = Self.defaultRingColor
        ringColorEnd = Self.defaultRingColorEnd
        ringPalette = Self.defaultRingPalette
        diskLifetimeMs = Self.defaultDiskLifetimeMs
        ringLifetimeMs = Self.defaultRingLifetimeMs
        clickShardLifetimeMs = Self.defaultClickShardLifetimeMs
        particleColorMode = Self.defaultParticleColorMode
        particleColor = Self.defaultParticleColor
        particleColorEnd = Self.defaultParticleColorEnd
        particlePalette = Self.defaultParticlePalette
        trailHueSaturation = Self.defaultHueSaturation
        trailHueValue = Self.defaultHueValue
        trailHueStride = Self.defaultHueStride
        glowHueSaturation = Self.defaultHueSaturation
        glowHueValue = Self.defaultHueValue
        glowHueStride = Self.defaultHueStride
        diskHueSaturation = Self.defaultHueSaturation
        diskHueValue = Self.defaultHueValue
        ringHueSaturation = Self.defaultHueSaturation
        ringHueValue = Self.defaultHueValue
        particleHueSaturation = Self.defaultHueSaturation
        particleHueValue = Self.defaultHueValue
        holdParticlesEnabled = Self.defaultHoldParticlesEnabled
        holdParticlesRate = Self.defaultHoldParticlesRate
        shardsOnlyWhenHolding = Self.defaultShardsOnlyWhenHolding
        rightClickColor = Self.defaultRightClickColor
        middleClickColor = Self.defaultMiddleClickColor
        clickShardSpreadScale = Self.defaultClickShardSpreadScale
        globalHueOffset = Self.defaultGlobalHueOffset
        globalSaturationOffset = Self.defaultGlobalSaturationOffset
        globalValueOffset = Self.defaultGlobalValueOffset
        colorPresets = Self.defaultColorPresets
        typingEffectEnabled = Self.defaultTypingEffectEnabled
        typingPopMode = Self.defaultTypingPopMode
        typingParticlesEnabled = Self.defaultTypingParticlesEnabled
        typingDiskEnabled = Self.defaultTypingDiskEnabled
        typingRingEnabled = Self.defaultTypingRingEnabled
        typingBurstCount = Self.defaultTypingBurstCount
        typingSpreadScale = Self.defaultTypingSpreadScale
        typingFlickerEnabled = Self.defaultTypingFlickerEnabled
        typingFlickerDuration = Self.defaultTypingFlickerDuration
        typingFlickerFrequency = Self.defaultTypingFlickerFrequency
        typingFontName = Self.defaultTypingFontName
        typingFontStyle = Self.defaultTypingFontStyle
        typingFontSize = Self.defaultTypingFontSize
        typingOpacity = Self.defaultTypingOpacity
        typingLifetimeMs = Self.defaultTypingLifetimeMs
        typingPopDistance = Self.defaultTypingPopDistance
        typingCaretOffsetY = Self.defaultTypingCaretOffsetY
        typingCompatElectron = Self.defaultTypingCompatElectron
        typingEnhancedAXEnabled = Self.defaultTypingEnhancedAXEnabled
        typingEnhancedAXApps = Self.defaultTypingEnhancedAXApps
        typingColorMode = Self.defaultTypingColorMode
        typingColor = Self.defaultTypingColor
        typingColorEnd = Self.defaultTypingColorEnd
        typingPalette = Self.defaultTypingPalette
        typingHueSaturation = Self.defaultHueSaturation
        typingHueValue = Self.defaultHueValue
        typingDiskScale = Self.defaultDiskScale
        typingDiskOpacity = Self.defaultClickDiskOpacity
        typingDiskLifetimeMs = Self.defaultDiskLifetimeMs
        typingDiskColorMode = Self.defaultDiskColorMode
        typingDiskColor = Self.defaultDiskColor
        typingDiskColorEnd = Self.defaultDiskColorEnd
        typingDiskPalette = Self.defaultDiskPalette
        typingDiskHueSaturation = Self.defaultHueSaturation
        typingDiskHueValue = Self.defaultHueValue
        typingRingScale = Self.defaultRingScale
        typingRingLifetimeMs = Self.defaultRingLifetimeMs
        typingRingColorMode = Self.defaultRingColorMode
        typingRingColor = Self.defaultRingColor
        typingRingColorEnd = Self.defaultRingColorEnd
        typingRingPalette = Self.defaultRingPalette
        typingRingHueSaturation = Self.defaultHueSaturation
        typingRingHueValue = Self.defaultHueValue
    }

    /// Lenient decoding: a `settings.json` may contain only the keys the user
    /// wants to override; missing keys keep the defaults. (The synthesized
    /// decoder would require every key, silently dropping the whole file and
    /// falling back to defaults — so a partial edit would be lost.)
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        diskScale = try c.decodeIfPresent(Float.self, forKey: .diskScale) ?? Self.defaultDiskScale
        ringScale = try c.decodeIfPresent(Float.self, forKey: .ringScale) ?? Self.defaultRingScale
        shardScale = try c.decodeIfPresent(Float.self, forKey: .shardScale) ?? Self.defaultShardScale
        trailScale = try c.decodeIfPresent(Float.self, forKey: .trailScale) ?? Self.defaultTrailScale
        showInFullscreen = try c.decodeIfPresent(Bool.self, forKey: .showInFullscreen) ?? Self.defaultShowInFullscreen
        clickBloomStrength = try c.decodeIfPresent(Float.self, forKey: .clickBloomStrength) ?? Self.defaultClickBloomStrength
        trailBloomStrength = try c.decodeIfPresent(Float.self, forKey: .trailBloomStrength) ?? Self.defaultTrailBloomStrength
        bloomStrength = try c.decodeIfPresent(Float.self, forKey: .bloomStrength) ?? Self.defaultBloomStrength
        bloomLevels = try c.decodeIfPresent(Int.self, forKey: .bloomLevels) ?? Self.defaultBloomLevels
        bloomDiffusion = try c.decodeIfPresent(Float.self, forKey: .bloomDiffusion) ?? Self.defaultBloomDiffusion
        bloomThreshold = try c.decodeIfPresent(Float.self, forKey: .bloomThreshold) ?? Self.defaultBloomThreshold
        bloomFalloff = try c.decodeIfPresent(Float.self, forKey: .bloomFalloff) ?? Self.defaultBloomFalloff
        bloomBoost = try c.decodeIfPresent(Float.self, forKey: .bloomBoost) ?? Self.defaultBloomBoost
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? Self.defaultEnabled
        trailAlwaysVisible = try c.decodeIfPresent(Bool.self, forKey: .trailAlwaysVisible) ?? Self.defaultTrailAlwaysVisible
        trailSmoothingEnabled = try c.decodeIfPresent(Bool.self, forKey: .trailSmoothingEnabled) ?? Self.defaultTrailSmoothingEnabled
        rightClickEnabled = try c.decodeIfPresent(Bool.self, forKey: .rightClickEnabled) ?? Self.defaultRightClickEnabled
        middleClickEnabled = try c.decodeIfPresent(Bool.self, forKey: .middleClickEnabled) ?? Self.defaultMiddleClickEnabled
        powerConnectedOnly = try c.decodeIfPresent(Bool.self, forKey: .powerConnectedOnly) ?? Self.defaultPowerConnectedOnly
        autoUpdateCheck = try c.decodeIfPresent(Bool.self, forKey: .autoUpdateCheck) ?? Self.defaultAutoUpdateCheck
        language = try c.decodeIfPresent(String.self, forKey: .language) ?? Self.defaultLanguage
        clickCountEnabled = try c.decodeIfPresent(Bool.self, forKey: .clickCountEnabled) ?? Self.defaultClickCountEnabled
        clickCount = try c.decodeIfPresent(Int.self, forKey: .clickCount) ?? Self.defaultClickCount
        disabledApps = try c.decodeIfPresent([DisabledApp].self, forKey: .disabledApps) ?? Self.defaultDisabledApps
        clickBrightness = try c.decodeIfPresent(Float.self, forKey: .clickBrightness) ?? Self.defaultClickBrightness
        trailBrightness = try c.decodeIfPresent(Float.self, forKey: .trailBrightness) ?? Self.defaultTrailBrightness
        clickDiskOpacity = try c.decodeIfPresent(Float.self, forKey: .clickDiskOpacity) ?? Self.defaultClickDiskOpacity
        triangleOpacity = try c.decodeIfPresent(Float.self, forKey: .triangleOpacity) ?? Self.defaultTriangleOpacity
        triangleScale = try c.decodeIfPresent(Float.self, forKey: .triangleScale) ?? Self.defaultTriangleScale
        themeAssets = try c.decodeIfPresent([ThemeAsset].self, forKey: .themeAssets) ?? Self.defaultThemeAssets
        refreshRate = try c.decodeIfPresent(Int.self, forKey: .refreshRate) ?? Self.defaultRefreshRate
        shardFlickerEnabled = try c.decodeIfPresent(Bool.self, forKey: .shardFlickerEnabled) ?? Self.defaultShardFlickerEnabled
        shardFlickerDuration = try c.decodeIfPresent(Float.self, forKey: .shardFlickerDuration) ?? Self.defaultShardFlickerDuration
        shardFlickerFrequency = try c.decodeIfPresent(Float.self, forKey: .shardFlickerFrequency) ?? Self.defaultShardFlickerFrequency
        trailColorMode = try c.decodeIfPresent(String.self, forKey: .trailColorMode) ?? Self.defaultTrailColorMode
        trailColor = try c.decodeIfPresent(String.self, forKey: .trailColor) ?? Self.defaultTrailColor
        trailColorEnd = try c.decodeIfPresent(String.self, forKey: .trailColorEnd) ?? Self.defaultTrailColorEnd
        trailPalette = try c.decodeIfPresent([WeightedColor].self, forKey: .trailPalette) ?? Self.defaultTrailPalette
        glowColorMode = try c.decodeIfPresent(String.self, forKey: .glowColorMode) ?? Self.defaultGlowColorMode
        glowColor = try c.decodeIfPresent(String.self, forKey: .glowColor) ?? Self.defaultGlowColor
        glowColorEnd = try c.decodeIfPresent(String.self, forKey: .glowColorEnd) ?? Self.defaultGlowColorEnd
        glowPalette = try c.decodeIfPresent([WeightedColor].self, forKey: .glowPalette) ?? Self.defaultGlowPalette
        diskColorMode = try c.decodeIfPresent(String.self, forKey: .diskColorMode) ?? Self.defaultDiskColorMode
        diskColor = try c.decodeIfPresent(String.self, forKey: .diskColor) ?? Self.defaultDiskColor
        diskColorEnd = try c.decodeIfPresent(String.self, forKey: .diskColorEnd) ?? Self.defaultDiskColorEnd
        diskPalette = try c.decodeIfPresent([WeightedColor].self, forKey: .diskPalette) ?? Self.defaultDiskPalette
        ringColorMode = try c.decodeIfPresent(String.self, forKey: .ringColorMode) ?? Self.defaultRingColorMode
        ringColor = try c.decodeIfPresent(String.self, forKey: .ringColor) ?? Self.defaultRingColor
        ringColorEnd = try c.decodeIfPresent(String.self, forKey: .ringColorEnd) ?? Self.defaultRingColorEnd
        ringPalette = try c.decodeIfPresent([WeightedColor].self, forKey: .ringPalette) ?? Self.defaultRingPalette
        diskLifetimeMs = try c.decodeIfPresent(Float.self, forKey: .diskLifetimeMs) ?? Self.defaultDiskLifetimeMs
        ringLifetimeMs = try c.decodeIfPresent(Float.self, forKey: .ringLifetimeMs) ?? Self.defaultRingLifetimeMs
        clickShardLifetimeMs = try c.decodeIfPresent(Float.self, forKey: .clickShardLifetimeMs) ?? Self.defaultClickShardLifetimeMs
        particleColorMode = ParticleColorMode.normalize(
            try c.decodeIfPresent(String.self, forKey: .particleColorMode) ?? Self.defaultParticleColorMode
        )
        particleColor = try c.decodeIfPresent(String.self, forKey: .particleColor) ?? Self.defaultParticleColor
        particleColorEnd = try c.decodeIfPresent(String.self, forKey: .particleColorEnd) ?? Self.defaultParticleColorEnd
        particlePalette = try c.decodeIfPresent([WeightedColor].self, forKey: .particlePalette) ?? Self.defaultParticlePalette
        trailHueSaturation = try c.decodeIfPresent(Float.self, forKey: .trailHueSaturation) ?? Self.defaultHueSaturation
        trailHueValue = try c.decodeIfPresent(Float.self, forKey: .trailHueValue) ?? Self.defaultHueValue
        trailHueStride = try c.decodeIfPresent(Float.self, forKey: .trailHueStride) ?? Self.defaultHueStride
        glowHueSaturation = try c.decodeIfPresent(Float.self, forKey: .glowHueSaturation) ?? Self.defaultHueSaturation
        glowHueValue = try c.decodeIfPresent(Float.self, forKey: .glowHueValue) ?? Self.defaultHueValue
        glowHueStride = try c.decodeIfPresent(Float.self, forKey: .glowHueStride) ?? Self.defaultHueStride
        diskHueSaturation = try c.decodeIfPresent(Float.self, forKey: .diskHueSaturation) ?? Self.defaultHueSaturation
        diskHueValue = try c.decodeIfPresent(Float.self, forKey: .diskHueValue) ?? Self.defaultHueValue
        ringHueSaturation = try c.decodeIfPresent(Float.self, forKey: .ringHueSaturation) ?? Self.defaultHueSaturation
        ringHueValue = try c.decodeIfPresent(Float.self, forKey: .ringHueValue) ?? Self.defaultHueValue
        particleHueSaturation = try c.decodeIfPresent(Float.self, forKey: .particleHueSaturation) ?? Self.defaultHueSaturation
        particleHueValue = try c.decodeIfPresent(Float.self, forKey: .particleHueValue) ?? Self.defaultHueValue
        holdParticlesEnabled = try c.decodeIfPresent(Bool.self, forKey: .holdParticlesEnabled) ?? Self.defaultHoldParticlesEnabled
        let rawHoldRate = try c.decodeIfPresent(Float.self, forKey: .holdParticlesRate) ?? Self.defaultHoldParticlesRate
        holdParticlesRate = min(max(rawHoldRate, Self.holdParticlesRateMin), Self.holdParticlesRateMax)
        shardsOnlyWhenHolding = try c.decodeIfPresent(Bool.self, forKey: .shardsOnlyWhenHolding) ?? Self.defaultShardsOnlyWhenHolding
        rightClickColor = try c.decodeIfPresent(ClickButtonColorConfig.self, forKey: .rightClickColor) ?? Self.defaultRightClickColor
        middleClickColor = try c.decodeIfPresent(ClickButtonColorConfig.self, forKey: .middleClickColor) ?? Self.defaultMiddleClickColor
        let rawSpreadScale = try c.decodeIfPresent(Float.self, forKey: .clickShardSpreadScale) ?? Self.defaultClickShardSpreadScale
        clickShardSpreadScale = min(max(rawSpreadScale, Self.clickShardSpreadScaleMin), Self.clickShardSpreadScaleMax)
        let rawGlobalHue = try c.decodeIfPresent(Float.self, forKey: .globalHueOffset) ?? Self.defaultGlobalHueOffset
        globalHueOffset = min(max(rawGlobalHue, Self.globalHueOffsetMin), Self.globalHueOffsetMax)
        let rawGlobalSat = try c.decodeIfPresent(Float.self, forKey: .globalSaturationOffset) ?? Self.defaultGlobalSaturationOffset
        globalSaturationOffset = min(max(rawGlobalSat, Self.globalColorComponentOffsetMin), Self.globalColorComponentOffsetMax)
        let rawGlobalVal = try c.decodeIfPresent(Float.self, forKey: .globalValueOffset) ?? Self.defaultGlobalValueOffset
        globalValueOffset = min(max(rawGlobalVal, Self.globalColorComponentOffsetMin), Self.globalColorComponentOffsetMax)
        colorPresets = try c.decodeIfPresent([ColorPreset].self, forKey: .colorPresets) ?? Self.defaultColorPresets
        typingEffectEnabled = try c.decodeIfPresent(Bool.self, forKey: .typingEffectEnabled) ?? Self.defaultTypingEffectEnabled
        let rawPopMode = try c.decodeIfPresent(String.self, forKey: .typingPopMode) ?? Self.defaultTypingPopMode
        typingPopMode = TypingPopMode(rawValue: rawPopMode)?.rawValue ?? Self.defaultTypingPopMode
        typingParticlesEnabled = try c.decodeIfPresent(Bool.self, forKey: .typingParticlesEnabled) ?? Self.defaultTypingParticlesEnabled
        typingDiskEnabled = try c.decodeIfPresent(Bool.self, forKey: .typingDiskEnabled) ?? Self.defaultTypingDiskEnabled
        typingRingEnabled = try c.decodeIfPresent(Bool.self, forKey: .typingRingEnabled) ?? Self.defaultTypingRingEnabled
        let rawBurstCount = try c.decodeIfPresent(Int.self, forKey: .typingBurstCount) ?? Self.defaultTypingBurstCount
        typingBurstCount = min(max(rawBurstCount, Self.typingBurstCountMin), Self.typingBurstCountMax)
        let rawTypingSpread = try c.decodeIfPresent(Float.self, forKey: .typingSpreadScale) ?? Self.defaultTypingSpreadScale
        typingSpreadScale = min(max(rawTypingSpread, Self.clickShardSpreadScaleMin), Self.clickShardSpreadScaleMax)
        typingFlickerEnabled = try c.decodeIfPresent(Bool.self, forKey: .typingFlickerEnabled) ?? Self.defaultTypingFlickerEnabled
        let rawTypingFlickerDuration = try c.decodeIfPresent(Float.self, forKey: .typingFlickerDuration) ?? Self.defaultTypingFlickerDuration
        typingFlickerDuration = min(max(rawTypingFlickerDuration, EffectColoring.flickerDurationMin), EffectColoring.flickerDurationMax)
        let rawTypingFlickerFreq = try c.decodeIfPresent(Float.self, forKey: .typingFlickerFrequency) ?? Self.defaultTypingFlickerFrequency
        typingFlickerFrequency = min(max(rawTypingFlickerFreq, EffectColoring.flickerFrequencyMin), EffectColoring.flickerFrequencyMax)
        typingFontName = try c.decodeIfPresent(String.self, forKey: .typingFontName) ?? Self.defaultTypingFontName
        let rawFontStyle = try c.decodeIfPresent(String.self, forKey: .typingFontStyle) ?? Self.defaultTypingFontStyle
        typingFontStyle = TypingFontStyle(rawValue: rawFontStyle)?.rawValue ?? Self.defaultTypingFontStyle
        let rawTypingFontSize = try c.decodeIfPresent(Float.self, forKey: .typingFontSize) ?? Self.defaultTypingFontSize
        typingFontSize = min(max(rawTypingFontSize, Self.typingFontSizeMin), Self.typingFontSizeMax)
        let rawTypingOpacity = try c.decodeIfPresent(Float.self, forKey: .typingOpacity) ?? Self.defaultTypingOpacity
        typingOpacity = min(max(rawTypingOpacity, 0), 1)
        let rawTypingLifetime = try c.decodeIfPresent(Float.self, forKey: .typingLifetimeMs) ?? Self.defaultTypingLifetimeMs
        typingLifetimeMs = min(max(rawTypingLifetime, Self.typingLifetimeMin), Self.typingLifetimeMax)
        let rawTypingPop = try c.decodeIfPresent(Float.self, forKey: .typingPopDistance) ?? Self.defaultTypingPopDistance
        typingPopDistance = min(max(rawTypingPop, Self.typingPopDistanceMin), Self.typingPopDistanceMax)
        let rawCaretOffsetY = try c.decodeIfPresent(Float.self, forKey: .typingCaretOffsetY) ?? Self.defaultTypingCaretOffsetY
        typingCaretOffsetY = min(max(rawCaretOffsetY, Self.typingCaretOffsetYMin), Self.typingCaretOffsetYMax)
        typingCompatElectron = try c.decodeIfPresent(Bool.self, forKey: .typingCompatElectron) ?? Self.defaultTypingCompatElectron
        typingEnhancedAXEnabled = try c.decodeIfPresent(Bool.self, forKey: .typingEnhancedAXEnabled) ?? Self.defaultTypingEnhancedAXEnabled
        typingEnhancedAXApps = try c.decodeIfPresent([DisabledApp].self, forKey: .typingEnhancedAXApps) ?? Self.defaultTypingEnhancedAXApps
        typingColorMode = try c.decodeIfPresent(String.self, forKey: .typingColorMode) ?? Self.defaultTypingColorMode
        typingColor = try c.decodeIfPresent(String.self, forKey: .typingColor) ?? Self.defaultTypingColor
        typingColorEnd = try c.decodeIfPresent(String.self, forKey: .typingColorEnd) ?? Self.defaultTypingColorEnd
        typingPalette = try c.decodeIfPresent([WeightedColor].self, forKey: .typingPalette) ?? Self.defaultTypingPalette
        let rawTypingSat = try c.decodeIfPresent(Float.self, forKey: .typingHueSaturation) ?? Self.defaultHueSaturation
        typingHueSaturation = EffectColoring.clampedHueComponent(rawTypingSat)
        let rawTypingVal = try c.decodeIfPresent(Float.self, forKey: .typingHueValue) ?? Self.defaultHueValue
        typingHueValue = EffectColoring.clampedHueComponent(rawTypingVal)

        let rawTypingDiskScale = try c.decodeIfPresent(Float.self, forKey: .typingDiskScale) ?? Self.defaultDiskScale
        typingDiskScale = min(max(rawTypingDiskScale, Self.clickScaleMin), Self.clickScaleMax)
        let rawTypingDiskOpacity = try c.decodeIfPresent(Float.self, forKey: .typingDiskOpacity) ?? Self.defaultClickDiskOpacity
        typingDiskOpacity = min(max(rawTypingDiskOpacity, 0), 1)
        let rawTypingDiskLifetime = try c.decodeIfPresent(Float.self, forKey: .typingDiskLifetimeMs) ?? Self.defaultDiskLifetimeMs
        typingDiskLifetimeMs = min(max(rawTypingDiskLifetime, Self.diskLifetimeMin), Self.diskLifetimeMax)
        typingDiskColorMode = try c.decodeIfPresent(String.self, forKey: .typingDiskColorMode) ?? Self.defaultDiskColorMode
        typingDiskColor = try c.decodeIfPresent(String.self, forKey: .typingDiskColor) ?? Self.defaultDiskColor
        typingDiskColorEnd = try c.decodeIfPresent(String.self, forKey: .typingDiskColorEnd) ?? Self.defaultDiskColorEnd
        typingDiskPalette = try c.decodeIfPresent([WeightedColor].self, forKey: .typingDiskPalette) ?? Self.defaultDiskPalette
        typingDiskHueSaturation = EffectColoring.clampedHueComponent(
            try c.decodeIfPresent(Float.self, forKey: .typingDiskHueSaturation) ?? Self.defaultHueSaturation
        )
        typingDiskHueValue = EffectColoring.clampedHueComponent(
            try c.decodeIfPresent(Float.self, forKey: .typingDiskHueValue) ?? Self.defaultHueValue
        )

        let rawTypingRingScale = try c.decodeIfPresent(Float.self, forKey: .typingRingScale) ?? Self.defaultRingScale
        typingRingScale = min(max(rawTypingRingScale, Self.clickScaleMin), Self.clickScaleMax)
        let rawTypingRingLifetime = try c.decodeIfPresent(Float.self, forKey: .typingRingLifetimeMs) ?? Self.defaultRingLifetimeMs
        typingRingLifetimeMs = min(max(rawTypingRingLifetime, Self.ringLifetimeMin), Self.ringLifetimeMax)
        typingRingColorMode = try c.decodeIfPresent(String.self, forKey: .typingRingColorMode) ?? Self.defaultRingColorMode
        typingRingColor = try c.decodeIfPresent(String.self, forKey: .typingRingColor) ?? Self.defaultRingColor
        typingRingColorEnd = try c.decodeIfPresent(String.self, forKey: .typingRingColorEnd) ?? Self.defaultRingColorEnd
        typingRingPalette = try c.decodeIfPresent([WeightedColor].self, forKey: .typingRingPalette) ?? Self.defaultRingPalette
        typingRingHueSaturation = EffectColoring.clampedHueComponent(
            try c.decodeIfPresent(Float.self, forKey: .typingRingHueSaturation) ?? Self.defaultHueSaturation
        )
        typingRingHueValue = EffectColoring.clampedHueComponent(
            try c.decodeIfPresent(Float.self, forKey: .typingRingHueValue) ?? Self.defaultHueValue
        )
    }

    /// Coding keys double as the single source for the "known keys" set used by
    /// unknown-key warnings, so adding a field can't leave the list stale.
    private enum CodingKeys: String, CodingKey, CaseIterable {
        case diskScale, ringScale, shardScale, trailScale, showInFullscreen
        case clickBloomStrength, trailBloomStrength
        case bloomStrength, bloomLevels, bloomDiffusion, bloomThreshold
        case bloomFalloff, bloomBoost
        case enabled, trailAlwaysVisible, trailSmoothingEnabled, powerConnectedOnly, autoUpdateCheck
        case language, clickCountEnabled, clickCount, disabledApps
        case rightClickEnabled, middleClickEnabled
        case clickBrightness, trailBrightness, clickDiskOpacity, triangleOpacity, triangleScale, themeAssets, refreshRate
        case shardFlickerEnabled, shardFlickerDuration, shardFlickerFrequency
        case trailColorMode, trailColor, trailColorEnd, trailPalette
        case glowColorMode, glowColor, glowColorEnd, glowPalette
        case diskColorMode, diskColor, diskColorEnd, diskPalette
        case ringColorMode, ringColor, ringColorEnd, ringPalette
        case diskLifetimeMs, ringLifetimeMs, clickShardLifetimeMs
        case particleColorMode, particleColor, particleColorEnd, particlePalette
        case trailHueSaturation, trailHueValue, trailHueStride
        case glowHueSaturation, glowHueValue, glowHueStride
        case diskHueSaturation, diskHueValue
        case ringHueSaturation, ringHueValue
        case particleHueSaturation, particleHueValue
        case holdParticlesEnabled, holdParticlesRate, shardsOnlyWhenHolding
        case rightClickColor, middleClickColor
        case clickShardSpreadScale
        case globalHueOffset, globalSaturationOffset, globalValueOffset
        case colorPresets
        case typingEffectEnabled, typingPopMode, typingParticlesEnabled, typingDiskEnabled, typingRingEnabled
        case typingBurstCount, typingSpreadScale
        case typingFlickerEnabled, typingFlickerDuration, typingFlickerFrequency
        case typingFontName, typingFontStyle, typingFontSize, typingOpacity
        case typingLifetimeMs, typingPopDistance, typingCaretOffsetY
        case typingCompatElectron, typingEnhancedAXEnabled, typingEnhancedAXApps
        case typingColorMode, typingColor, typingColorEnd, typingPalette
        case typingHueSaturation, typingHueValue
        case typingDiskScale, typingDiskOpacity, typingDiskLifetimeMs
        case typingDiskColorMode, typingDiskColor, typingDiskColorEnd, typingDiskPalette
        case typingDiskHueSaturation, typingDiskHueValue
        case typingRingScale, typingRingLifetimeMs
        case typingRingColorMode, typingRingColor, typingRingColorEnd, typingRingPalette
        case typingRingHueSaturation, typingRingHueValue
    }

    static let knownKeys: Set<String> = Set(CodingKeys.allCases.map(\.rawValue))

    /// Dropped settings that older files may still contain.
    private static let ignoredLegacyKeys: Set<String> = ["forceTopmost", "typingCompatChromium", "typingCompatFirefox"]

    /// Tests can override this to redirect Application Support reads/writes.
    static var appSupportDirectoryOverride: URL?

    /// Standard macOS Application Support directory for BA Click:
    /// `~/Library/Application Support/BA Click`.
    /// Respects an overridden `$HOME` environment variable (used by hermetic tests)
    /// because Foundation's `urls(for: .applicationSupportDirectory, ...)` ignores `$HOME`.
    static func appSupportDirectory() -> URL {
        if let appSupportDirectoryOverride {
            return appSupportDirectoryOverride
        }
        let currentHome = FileManager.default.homeDirectoryForCurrentUser.path
        if let envHome = ProcessInfo.processInfo.environment["HOME"],
           !envHome.isEmpty,
           envHome != currentHome {
            return URL(fileURLWithPath: envHome)
                .appendingPathComponent("Library/Application Support/BA Click", isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("BA Click", isDirectory: true)
    }

    static func defaultSettingsURL() -> URL {
        appSupportDirectory().appendingPathComponent("settings.json")
    }

    static func legacyHomeSettingsURL() -> URL {
        let envHome = ProcessInfo.processInfo.environment["HOME"]
        let homeURL: URL
        if let envHome, !envHome.isEmpty {
            homeURL = URL(fileURLWithPath: envHome)
        } else {
            homeURL = FileManager.default.homeDirectoryForCurrentUser
        }
        return homeURL.appendingPathComponent(".ba-click-mac-settings.json")
    }

    private static func localCandidateURLs() -> [URL] {
        let exeURL = URL(fileURLWithPath: CommandLine.arguments[0])
        return [
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("settings.json"),
            exeURL.deletingLastPathComponent().appendingPathComponent("settings.json")
        ]
    }

    static func load() -> FXSettings {
        let fm = FileManager.default
        var sawExistingFile = false

        for url in localCandidateURLs() where fm.fileExists(atPath: url.path) {
            sawExistingFile = true
            guard let data = try? Data(contentsOf: url),
                  let decoded = try? JSONDecoder().decode(FXSettings.self, from: data) else {
                dlog("[settings] WARNING: could not parse \(url.path) — using defaults")
                continue
            }
            FXSettings.warnUnknownKeys(in: data, url: url)
            return decoded
        }

        let standardURL = defaultSettingsURL()
        let legacyURL = legacyHomeSettingsURL()

        if !fm.fileExists(atPath: standardURL.path),
           fm.fileExists(atPath: legacyURL.path) {
            do {
                try fm.createDirectory(
                    at: standardURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                do {
                    try fm.moveItem(at: legacyURL, to: standardURL)
                } catch {
                    // Cross-volume fallback: copy then remove legacy dotfile.
                    try fm.copyItem(at: legacyURL, to: standardURL)
                    try fm.removeItem(at: legacyURL)
                }
                dlog("[settings] migrated \(legacyURL.path) -> \(standardURL.path)")
            } catch {
                dlog("[settings] WARNING: failed to migrate \(legacyURL.path): \(error)")
            }
        }

        for url in [standardURL, legacyURL] where fm.fileExists(atPath: url.path) {
            sawExistingFile = true
            guard let data = try? Data(contentsOf: url),
                  let decoded = try? JSONDecoder().decode(FXSettings.self, from: data) else {
                dlog("[settings] WARNING: could not parse \(url.path) — using defaults")
                continue
            }
            FXSettings.warnUnknownKeys(in: data, url: url)
            return decoded
        }

        let defaults = FXSettings()
        if !sawExistingFile {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? encoder.encode(defaults) {
                do {
                    try fm.createDirectory(
                        at: standardURL.deletingLastPathComponent(),
                        withIntermediateDirectories: true
                    )
                    try data.write(to: standardURL, options: .atomic)
                } catch {
                    dlog("[settings] could not write default template to \(standardURL.path): \(error)")
                }
            }
        }
        return defaults
    }

    /// Where settings should be persisted: an existing local override
    /// (`cwd/settings.json` or beside the binary) if present, otherwise
    /// `~/Library/Application Support/BA Click/settings.json`.
    static func persistURL() -> URL {
        for url in localCandidateURLs() where FileManager.default.fileExists(atPath: url.path) {
            return url
        }
        return defaultSettingsURL()
    }

    /// Typo'd/unknown keys are silently ignored by Codable; warn so the user
    /// doesn't tune a key that does nothing.
    private static func warnUnknownKeys(in data: Data, url: URL) {
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let dict = object as? [String: Any] else { return }
        for key in dict.keys where !knownKeys.contains(key) && !ignoredLegacyKeys.contains(key) {
            dlog("[settings] WARNING: unknown key '\(key)' in \(url.path) (ignored)")
        }
    }
}
