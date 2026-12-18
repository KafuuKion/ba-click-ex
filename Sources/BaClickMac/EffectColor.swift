import AppKit
import Foundation
import simd

/// Hex colors stored in settings.json (`#RRGGBB`). Used by trail/particle tints.
enum ColorHex {
    static let white = "#FFFFFF"
    static let defaultTrail = "#00A0FF"
    static let defaultTrailEnd = "#003282"
    static let defaultGlow = "#99E6FF"
    static let defaultGlowEnd = "#4DA6FF"
    static let defaultDisk = "#FFFFFF"
    static let defaultDiskEnd = "#3D64FF"
    static let defaultRing = "#FFFFFF"
    static let defaultRingEnd = "#4CA7FF"
    static let defaultParticle = "#5FC5FF"
    static let defaultParticleEnd = "#3D64FF"
    static let defaultTyping = defaultParticle
    static let defaultTypingEnd = defaultParticleEnd

    /// `#RGB` / `#RRGGBB` / `RGB` / `RRGGBB`, case-insensitive. Returns `#RRGGBB`.
    static func normalize(_ hex: String) -> String? {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        s = s.uppercased()
        if s.count == 3 {
            let chars = Array(s)
            guard chars.allSatisfy(\.isHexDigit) else { return nil }
            s = String([chars[0], chars[0], chars[1], chars[1], chars[2], chars[2]])
        }
        guard s.count == 6, s.allSatisfy(\.isHexDigit) else { return nil }
        return "#\(s)"
    }

    static func parse(_ hex: String) -> SIMD3<Float> {
        guard let normalized = normalize(hex) else { return SIMD3(1, 1, 1) }
        var s = normalized
        s.removeFirst()
        guard let n = UInt32(s, radix: 16) else { return SIMD3(1, 1, 1) }
        return SIMD3(
            Float((n >> 16) & 0xFF) / 255,
            Float((n >> 8) & 0xFF) / 255,
            Float(n & 0xFF) / 255
        )
    }

    /// 0...255 components, matching `BAEval.color`.
    static func bytes255(_ hex: String) -> SIMD3<Float> {
        parse(hex) * 255
    }

    static func string(_ rgb: SIMD3<Float>) -> String {
        let r = Int((min(max(rgb.x, 0), 1) * 255).rounded())
        let g = Int((min(max(rgb.y, 0), 1) * 255).rounded())
        let b = Int((min(max(rgb.z, 0), 1) * 255).rounded())
        return String(format: "#%02X%02X%02X", r, g, b)
    }

    static func string(fromNS color: NSColor) -> String {
        guard let rgb = color.usingColorSpace(.sRGB) else { return white }
        return string(SIMD3(Float(rgb.redComponent), Float(rgb.greenComponent), Float(rgb.blueComponent)))
    }

    static func nsColor(_ hex: String) -> NSColor {
        let c = parse(hex)
        return NSColor(srgbRed: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1)
    }
}

/// One preset color with a weight. Probability is 0...100; sampling
/// normalizes across entries with weight > 0, same as SVG theme picks.
struct WeightedColor: Codable, Equatable, Identifiable {
    var id: String
    var hex: String
    var probability: Float

    static let probabilityMin: Float = 0
    static let probabilityMax: Float = 100
    static let defaultProbability: Float = 100

    init(
        id: String = UUID().uuidString,
        hex: String,
        probability: Float = WeightedColor.defaultProbability
    ) {
        self.id = id
        self.hex = hex
        self.probability = min(max(probability, Self.probabilityMin), Self.probabilityMax)
    }

    init(from decoder: Decoder) throws {
        if let hex = try? decoder.singleValueContainer().decode(String.self) {
            self.init(hex: ColorHex.normalize(hex) ?? hex)
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let hex = try c.decodeIfPresent(String.self, forKey: .hex) ?? ColorHex.white
        self.init(
            id: try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString,
            hex: ColorHex.normalize(hex) ?? hex,
            probability: try c.decodeIfPresent(Float.self, forKey: .probability) ?? Self.defaultProbability
        )
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(hex, forKey: .hex)
        try c.encode(probability, forKey: .probability)
    }

    private enum CodingKeys: String, CodingKey {
        case id, hex, probability
    }
}

enum WeightedColorSampler {
    /// Weighted pick. `roll` is in 0..<1. Returns nil when nothing is usable
    /// so callers fall back to the original BA color.
    static func pickHex(_ entries: [WeightedColor], roll: Float) -> String? {
        let active = entries.compactMap { entry -> (hex: String, weight: Float)? in
            guard entry.probability > 0, let hex = ColorHex.normalize(entry.hex) else { return nil }
            return (hex, entry.probability)
        }
        guard !active.isEmpty else { return nil }
        let total = active.reduce(Float(0)) { $0 + $1.weight }
        guard total > 0 else { return nil }
        var remaining = min(max(roll, 0), 0.999_999) * total
        for item in active {
            remaining -= item.weight
            if remaining < 0 {
                return item.hex
            }
        }
        return active.last?.hex
    }
}

enum TrailColorMode: String, CaseIterable {
    case original
    case solid
    case gradient
    case random
    case randomHue
}

enum ParticleColorMode: String, CaseIterable {
    case original
    case single
    case gradient
    case random
    case randomHue

    /// 1.3.0 stored equal-weight palettes as `palette`.
    static func normalize(_ raw: String) -> String {
        raw == "palette" ? ParticleColorMode.random.rawValue : raw
    }
}

enum ClickButton: String, Codable, Equatable {
    case left
    case right
    case middle
}

enum ClickButtonAction: String, CaseIterable, Codable {
    case sameAsLeft
    case customColor
}

enum ClickOverrideColorMode: String, CaseIterable, Codable {
    case original
    case solid
    case gradient
    case random
    case randomHue
    case offset
}

struct ClickButtonColorConfig: Codable, Equatable {
    static let hueOffsetMin: Float = -180
    static let hueOffsetMax: Float = 180
    static let componentOffsetMin: Float = -1
    static let componentOffsetMax: Float = 1

    var action: String
    var colorMode: String
    var color: String
    var colorEnd: String
    var palette: [WeightedColor]
    var hueSaturation: Float
    var hueValue: Float
    var hueOffset: Float
    var saturationOffset: Float
    var valueOffset: Float
    var offsetApplyToParticles: Bool
    var offsetApplyToTrail: Bool

    var isCustomColor: Bool {
        action == ClickButtonAction.customColor.rawValue
    }

    var resolvedMode: ClickOverrideColorMode {
        ClickOverrideColorMode(rawValue: colorMode) ?? .original
    }

    init(
        action: String = ClickButtonAction.sameAsLeft.rawValue,
        colorMode: String = ClickOverrideColorMode.original.rawValue,
        color: String = ColorHex.defaultRing,
        colorEnd: String = ColorHex.defaultRingEnd,
        palette: [WeightedColor] = [],
        hueSaturation: Float = EffectColoring.defaultHueSaturation,
        hueValue: Float = EffectColoring.defaultHueValue,
        hueOffset: Float = 0,
        saturationOffset: Float = 0,
        valueOffset: Float = 0,
        offsetApplyToParticles: Bool = false,
        offsetApplyToTrail: Bool = false
    ) {
        self.action = ClickButtonAction(rawValue: action)?.rawValue ?? ClickButtonAction.sameAsLeft.rawValue
        self.colorMode = ClickOverrideColorMode(rawValue: colorMode)?.rawValue ?? ClickOverrideColorMode.original.rawValue
        self.color = ColorHex.normalize(color) ?? ColorHex.defaultRing
        self.colorEnd = ColorHex.normalize(colorEnd) ?? ColorHex.defaultRingEnd
        self.palette = palette
        self.hueSaturation = EffectColoring.clampedHueComponent(hueSaturation)
        self.hueValue = EffectColoring.clampedHueComponent(hueValue)
        self.hueOffset = min(max(hueOffset, Self.hueOffsetMin), Self.hueOffsetMax)
        self.saturationOffset = min(max(saturationOffset, Self.componentOffsetMin), Self.componentOffsetMax)
        self.valueOffset = min(max(valueOffset, Self.componentOffsetMin), Self.componentOffsetMax)
        self.offsetApplyToParticles = offsetApplyToParticles
        self.offsetApplyToTrail = offsetApplyToTrail
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            action: try c.decodeIfPresent(String.self, forKey: .action) ?? ClickButtonAction.sameAsLeft.rawValue,
            colorMode: try c.decodeIfPresent(String.self, forKey: .colorMode) ?? ClickOverrideColorMode.original.rawValue,
            color: try c.decodeIfPresent(String.self, forKey: .color) ?? ColorHex.defaultRing,
            colorEnd: try c.decodeIfPresent(String.self, forKey: .colorEnd) ?? ColorHex.defaultRingEnd,
            palette: try c.decodeIfPresent([WeightedColor].self, forKey: .palette) ?? [],
            hueSaturation: try c.decodeIfPresent(Float.self, forKey: .hueSaturation) ?? EffectColoring.defaultHueSaturation,
            hueValue: try c.decodeIfPresent(Float.self, forKey: .hueValue) ?? EffectColoring.defaultHueValue,
            hueOffset: try c.decodeIfPresent(Float.self, forKey: .hueOffset) ?? 0,
            saturationOffset: try c.decodeIfPresent(Float.self, forKey: .saturationOffset) ?? 0,
            valueOffset: try c.decodeIfPresent(Float.self, forKey: .valueOffset) ?? 0,
            offsetApplyToParticles: try c.decodeIfPresent(Bool.self, forKey: .offsetApplyToParticles) ?? false,
            offsetApplyToTrail: try c.decodeIfPresent(Bool.self, forKey: .offsetApplyToTrail) ?? false
        )
    }
}

/// Complete snapshot of all color-related settings (including per-part colors,
/// right/middle overrides, and global HSV offset). Applying it never touches
/// non-color parameters such as sizes, lifetimes, toggles, or refresh rate.
struct ColorConfiguration: Codable, Equatable {
    var trailColorMode: String = FXSettings.defaultTrailColorMode
    var trailColor: String = FXSettings.defaultTrailColor
    var trailColorEnd: String = FXSettings.defaultTrailColorEnd
    var trailPalette: [WeightedColor] = FXSettings.defaultTrailPalette
    var trailHueSaturation: Float = FXSettings.defaultHueSaturation
    var trailHueValue: Float = FXSettings.defaultHueValue
    var trailHueStride: Float = FXSettings.defaultHueStride

    var glowColorMode: String = FXSettings.defaultGlowColorMode
    var glowColor: String = FXSettings.defaultGlowColor
    var glowColorEnd: String = FXSettings.defaultGlowColorEnd
    var glowPalette: [WeightedColor] = FXSettings.defaultGlowPalette
    var glowHueSaturation: Float = FXSettings.defaultHueSaturation
    var glowHueValue: Float = FXSettings.defaultHueValue
    var glowHueStride: Float = FXSettings.defaultHueStride

    var diskColorMode: String = FXSettings.defaultDiskColorMode
    var diskColor: String = FXSettings.defaultDiskColor
    var diskColorEnd: String = FXSettings.defaultDiskColorEnd
    var diskPalette: [WeightedColor] = FXSettings.defaultDiskPalette
    var diskHueSaturation: Float = FXSettings.defaultHueSaturation
    var diskHueValue: Float = FXSettings.defaultHueValue

    var ringColorMode: String = FXSettings.defaultRingColorMode
    var ringColor: String = FXSettings.defaultRingColor
    var ringColorEnd: String = FXSettings.defaultRingColorEnd
    var ringPalette: [WeightedColor] = FXSettings.defaultRingPalette
    var ringHueSaturation: Float = FXSettings.defaultHueSaturation
    var ringHueValue: Float = FXSettings.defaultHueValue

    var particleColorMode: String = FXSettings.defaultParticleColorMode
    var particleColor: String = FXSettings.defaultParticleColor
    var particleColorEnd: String = FXSettings.defaultParticleColorEnd
    var particlePalette: [WeightedColor] = FXSettings.defaultParticlePalette
    var particleHueSaturation: Float = FXSettings.defaultHueSaturation
    var particleHueValue: Float = FXSettings.defaultHueValue

    var typingColorMode: String = FXSettings.defaultTypingColorMode
    var typingColor: String = FXSettings.defaultTypingColor
    var typingColorEnd: String = FXSettings.defaultTypingColorEnd
    var typingPalette: [WeightedColor] = FXSettings.defaultTypingPalette
    var typingHueSaturation: Float = FXSettings.defaultHueSaturation
    var typingHueValue: Float = FXSettings.defaultHueValue

    var typingDiskColorMode: String = FXSettings.defaultDiskColorMode
    var typingDiskColor: String = FXSettings.defaultDiskColor
    var typingDiskColorEnd: String = FXSettings.defaultDiskColorEnd
    var typingDiskPalette: [WeightedColor] = FXSettings.defaultDiskPalette
    var typingDiskHueSaturation: Float = FXSettings.defaultHueSaturation
    var typingDiskHueValue: Float = FXSettings.defaultHueValue

    var typingRingColorMode: String = FXSettings.defaultRingColorMode
    var typingRingColor: String = FXSettings.defaultRingColor
    var typingRingColorEnd: String = FXSettings.defaultRingColorEnd
    var typingRingPalette: [WeightedColor] = FXSettings.defaultRingPalette
    var typingRingHueSaturation: Float = FXSettings.defaultHueSaturation
    var typingRingHueValue: Float = FXSettings.defaultHueValue

    var rightClickColor: ClickButtonColorConfig = FXSettings.defaultRightClickColor
    var middleClickColor: ClickButtonColorConfig = FXSettings.defaultMiddleClickColor

    var globalHueOffset: Float = FXSettings.defaultGlobalHueOffset
    var globalSaturationOffset: Float = FXSettings.defaultGlobalSaturationOffset
    var globalValueOffset: Float = FXSettings.defaultGlobalValueOffset

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        trailColorMode = try c.decodeIfPresent(String.self, forKey: .trailColorMode) ?? FXSettings.defaultTrailColorMode
        trailColor = try c.decodeIfPresent(String.self, forKey: .trailColor) ?? FXSettings.defaultTrailColor
        trailColorEnd = try c.decodeIfPresent(String.self, forKey: .trailColorEnd) ?? FXSettings.defaultTrailColorEnd
        trailPalette = try c.decodeIfPresent([WeightedColor].self, forKey: .trailPalette) ?? FXSettings.defaultTrailPalette
        trailHueSaturation = try c.decodeIfPresent(Float.self, forKey: .trailHueSaturation) ?? FXSettings.defaultHueSaturation
        trailHueValue = try c.decodeIfPresent(Float.self, forKey: .trailHueValue) ?? FXSettings.defaultHueValue
        trailHueStride = try c.decodeIfPresent(Float.self, forKey: .trailHueStride) ?? FXSettings.defaultHueStride

        glowColorMode = try c.decodeIfPresent(String.self, forKey: .glowColorMode) ?? FXSettings.defaultGlowColorMode
        glowColor = try c.decodeIfPresent(String.self, forKey: .glowColor) ?? FXSettings.defaultGlowColor
        glowColorEnd = try c.decodeIfPresent(String.self, forKey: .glowColorEnd) ?? FXSettings.defaultGlowColorEnd
        glowPalette = try c.decodeIfPresent([WeightedColor].self, forKey: .glowPalette) ?? FXSettings.defaultGlowPalette
        glowHueSaturation = try c.decodeIfPresent(Float.self, forKey: .glowHueSaturation) ?? FXSettings.defaultHueSaturation
        glowHueValue = try c.decodeIfPresent(Float.self, forKey: .glowHueValue) ?? FXSettings.defaultHueValue
        glowHueStride = try c.decodeIfPresent(Float.self, forKey: .glowHueStride) ?? FXSettings.defaultHueStride

        diskColorMode = try c.decodeIfPresent(String.self, forKey: .diskColorMode) ?? FXSettings.defaultDiskColorMode
        diskColor = try c.decodeIfPresent(String.self, forKey: .diskColor) ?? FXSettings.defaultDiskColor
        diskColorEnd = try c.decodeIfPresent(String.self, forKey: .diskColorEnd) ?? FXSettings.defaultDiskColorEnd
        diskPalette = try c.decodeIfPresent([WeightedColor].self, forKey: .diskPalette) ?? FXSettings.defaultDiskPalette
        diskHueSaturation = try c.decodeIfPresent(Float.self, forKey: .diskHueSaturation) ?? FXSettings.defaultHueSaturation
        diskHueValue = try c.decodeIfPresent(Float.self, forKey: .diskHueValue) ?? FXSettings.defaultHueValue

        ringColorMode = try c.decodeIfPresent(String.self, forKey: .ringColorMode) ?? FXSettings.defaultRingColorMode
        ringColor = try c.decodeIfPresent(String.self, forKey: .ringColor) ?? FXSettings.defaultRingColor
        ringColorEnd = try c.decodeIfPresent(String.self, forKey: .ringColorEnd) ?? FXSettings.defaultRingColorEnd
        ringPalette = try c.decodeIfPresent([WeightedColor].self, forKey: .ringPalette) ?? FXSettings.defaultRingPalette
        ringHueSaturation = try c.decodeIfPresent(Float.self, forKey: .ringHueSaturation) ?? FXSettings.defaultHueSaturation
        ringHueValue = try c.decodeIfPresent(Float.self, forKey: .ringHueValue) ?? FXSettings.defaultHueValue

        particleColorMode = ParticleColorMode.normalize(
            try c.decodeIfPresent(String.self, forKey: .particleColorMode) ?? FXSettings.defaultParticleColorMode
        )
        particleColor = try c.decodeIfPresent(String.self, forKey: .particleColor) ?? FXSettings.defaultParticleColor
        particleColorEnd = try c.decodeIfPresent(String.self, forKey: .particleColorEnd) ?? FXSettings.defaultParticleColorEnd
        particlePalette = try c.decodeIfPresent([WeightedColor].self, forKey: .particlePalette) ?? FXSettings.defaultParticlePalette
        particleHueSaturation = try c.decodeIfPresent(Float.self, forKey: .particleHueSaturation) ?? FXSettings.defaultHueSaturation
        particleHueValue = try c.decodeIfPresent(Float.self, forKey: .particleHueValue) ?? FXSettings.defaultHueValue

        typingColorMode = try c.decodeIfPresent(String.self, forKey: .typingColorMode) ?? FXSettings.defaultTypingColorMode
        typingColor = try c.decodeIfPresent(String.self, forKey: .typingColor) ?? FXSettings.defaultTypingColor
        typingColorEnd = try c.decodeIfPresent(String.self, forKey: .typingColorEnd) ?? FXSettings.defaultTypingColorEnd
        typingPalette = try c.decodeIfPresent([WeightedColor].self, forKey: .typingPalette) ?? FXSettings.defaultTypingPalette
        typingHueSaturation = try c.decodeIfPresent(Float.self, forKey: .typingHueSaturation) ?? FXSettings.defaultHueSaturation
        typingHueValue = try c.decodeIfPresent(Float.self, forKey: .typingHueValue) ?? FXSettings.defaultHueValue

        typingDiskColorMode = try c.decodeIfPresent(String.self, forKey: .typingDiskColorMode) ?? FXSettings.defaultDiskColorMode
        typingDiskColor = try c.decodeIfPresent(String.self, forKey: .typingDiskColor) ?? FXSettings.defaultDiskColor
        typingDiskColorEnd = try c.decodeIfPresent(String.self, forKey: .typingDiskColorEnd) ?? FXSettings.defaultDiskColorEnd
        typingDiskPalette = try c.decodeIfPresent([WeightedColor].self, forKey: .typingDiskPalette) ?? FXSettings.defaultDiskPalette
        typingDiskHueSaturation = try c.decodeIfPresent(Float.self, forKey: .typingDiskHueSaturation) ?? FXSettings.defaultHueSaturation
        typingDiskHueValue = try c.decodeIfPresent(Float.self, forKey: .typingDiskHueValue) ?? FXSettings.defaultHueValue

        typingRingColorMode = try c.decodeIfPresent(String.self, forKey: .typingRingColorMode) ?? FXSettings.defaultRingColorMode
        typingRingColor = try c.decodeIfPresent(String.self, forKey: .typingRingColor) ?? FXSettings.defaultRingColor
        typingRingColorEnd = try c.decodeIfPresent(String.self, forKey: .typingRingColorEnd) ?? FXSettings.defaultRingColorEnd
        typingRingPalette = try c.decodeIfPresent([WeightedColor].self, forKey: .typingRingPalette) ?? FXSettings.defaultRingPalette
        typingRingHueSaturation = try c.decodeIfPresent(Float.self, forKey: .typingRingHueSaturation) ?? FXSettings.defaultHueSaturation
        typingRingHueValue = try c.decodeIfPresent(Float.self, forKey: .typingRingHueValue) ?? FXSettings.defaultHueValue

        rightClickColor = try c.decodeIfPresent(ClickButtonColorConfig.self, forKey: .rightClickColor) ?? FXSettings.defaultRightClickColor
        middleClickColor = try c.decodeIfPresent(ClickButtonColorConfig.self, forKey: .middleClickColor) ?? FXSettings.defaultMiddleClickColor

        let rawHue = try c.decodeIfPresent(Float.self, forKey: .globalHueOffset) ?? FXSettings.defaultGlobalHueOffset
        globalHueOffset = min(max(rawHue, FXSettings.globalHueOffsetMin), FXSettings.globalHueOffsetMax)
        let rawSat = try c.decodeIfPresent(Float.self, forKey: .globalSaturationOffset) ?? FXSettings.defaultGlobalSaturationOffset
        globalSaturationOffset = min(max(rawSat, FXSettings.globalColorComponentOffsetMin), FXSettings.globalColorComponentOffsetMax)
        let rawVal = try c.decodeIfPresent(Float.self, forKey: .globalValueOffset) ?? FXSettings.defaultGlobalValueOffset
        globalValueOffset = min(max(rawVal, FXSettings.globalColorComponentOffsetMin), FXSettings.globalColorComponentOffsetMax)
    }

    static func capture(from settings: FXSettings) -> ColorConfiguration {
        var config = ColorConfiguration()
        config.trailColorMode = settings.trailColorMode
        config.trailColor = settings.trailColor
        config.trailColorEnd = settings.trailColorEnd
        config.trailPalette = settings.trailPalette
        config.trailHueSaturation = settings.trailHueSaturation
        config.trailHueValue = settings.trailHueValue
        config.trailHueStride = settings.trailHueStride

        config.glowColorMode = settings.glowColorMode
        config.glowColor = settings.glowColor
        config.glowColorEnd = settings.glowColorEnd
        config.glowPalette = settings.glowPalette
        config.glowHueSaturation = settings.glowHueSaturation
        config.glowHueValue = settings.glowHueValue
        config.glowHueStride = settings.glowHueStride

        config.diskColorMode = settings.diskColorMode
        config.diskColor = settings.diskColor
        config.diskColorEnd = settings.diskColorEnd
        config.diskPalette = settings.diskPalette
        config.diskHueSaturation = settings.diskHueSaturation
        config.diskHueValue = settings.diskHueValue

        config.ringColorMode = settings.ringColorMode
        config.ringColor = settings.ringColor
        config.ringColorEnd = settings.ringColorEnd
        config.ringPalette = settings.ringPalette
        config.ringHueSaturation = settings.ringHueSaturation
        config.ringHueValue = settings.ringHueValue

        config.particleColorMode = settings.particleColorMode
        config.particleColor = settings.particleColor
        config.particleColorEnd = settings.particleColorEnd
        config.particlePalette = settings.particlePalette
        config.particleHueSaturation = settings.particleHueSaturation
        config.particleHueValue = settings.particleHueValue

        config.typingColorMode = settings.typingColorMode
        config.typingColor = settings.typingColor
        config.typingColorEnd = settings.typingColorEnd
        config.typingPalette = settings.typingPalette
        config.typingHueSaturation = settings.typingHueSaturation
        config.typingHueValue = settings.typingHueValue

        config.typingDiskColorMode = settings.typingDiskColorMode
        config.typingDiskColor = settings.typingDiskColor
        config.typingDiskColorEnd = settings.typingDiskColorEnd
        config.typingDiskPalette = settings.typingDiskPalette
        config.typingDiskHueSaturation = settings.typingDiskHueSaturation
        config.typingDiskHueValue = settings.typingDiskHueValue

        config.typingRingColorMode = settings.typingRingColorMode
        config.typingRingColor = settings.typingRingColor
        config.typingRingColorEnd = settings.typingRingColorEnd
        config.typingRingPalette = settings.typingRingPalette
        config.typingRingHueSaturation = settings.typingRingHueSaturation
        config.typingRingHueValue = settings.typingRingHueValue

        config.rightClickColor = settings.rightClickColor
        config.middleClickColor = settings.middleClickColor

        config.globalHueOffset = settings.globalHueOffset
        config.globalSaturationOffset = settings.globalSaturationOffset
        config.globalValueOffset = settings.globalValueOffset
        return config
    }

    func apply(to settings: inout FXSettings) {
        settings.trailColorMode = trailColorMode
        settings.trailColor = trailColor
        settings.trailColorEnd = trailColorEnd
        settings.trailPalette = trailPalette
        settings.trailHueSaturation = trailHueSaturation
        settings.trailHueValue = trailHueValue
        settings.trailHueStride = trailHueStride

        settings.glowColorMode = glowColorMode
        settings.glowColor = glowColor
        settings.glowColorEnd = glowColorEnd
        settings.glowPalette = glowPalette
        settings.glowHueSaturation = glowHueSaturation
        settings.glowHueValue = glowHueValue
        settings.glowHueStride = glowHueStride

        settings.diskColorMode = diskColorMode
        settings.diskColor = diskColor
        settings.diskColorEnd = diskColorEnd
        settings.diskPalette = diskPalette
        settings.diskHueSaturation = diskHueSaturation
        settings.diskHueValue = diskHueValue

        settings.ringColorMode = ringColorMode
        settings.ringColor = ringColor
        settings.ringColorEnd = ringColorEnd
        settings.ringPalette = ringPalette
        settings.ringHueSaturation = ringHueSaturation
        settings.ringHueValue = ringHueValue

        settings.particleColorMode = particleColorMode
        settings.particleColor = particleColor
        settings.particleColorEnd = particleColorEnd
        settings.particlePalette = particlePalette
        settings.particleHueSaturation = particleHueSaturation
        settings.particleHueValue = particleHueValue

        settings.typingColorMode = typingColorMode
        settings.typingColor = typingColor
        settings.typingColorEnd = typingColorEnd
        settings.typingPalette = typingPalette
        settings.typingHueSaturation = typingHueSaturation
        settings.typingHueValue = typingHueValue

        settings.typingDiskColorMode = typingDiskColorMode
        settings.typingDiskColor = typingDiskColor
        settings.typingDiskColorEnd = typingDiskColorEnd
        settings.typingDiskPalette = typingDiskPalette
        settings.typingDiskHueSaturation = typingDiskHueSaturation
        settings.typingDiskHueValue = typingDiskHueValue

        settings.typingRingColorMode = typingRingColorMode
        settings.typingRingColor = typingRingColor
        settings.typingRingColorEnd = typingRingColorEnd
        settings.typingRingPalette = typingRingPalette
        settings.typingRingHueSaturation = typingRingHueSaturation
        settings.typingRingHueValue = typingRingHueValue

        settings.rightClickColor = rightClickColor
        settings.middleClickColor = middleClickColor

        settings.globalHueOffset = globalHueOffset
        settings.globalSaturationOffset = globalSaturationOffset
        settings.globalValueOffset = globalValueOffset
    }
}

struct ColorPreset: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var colors: ColorConfiguration

    init(
        id: String = UUID().uuidString,
        name: String = "1",
        colors: ColorConfiguration = ColorConfiguration()
    ) {
        self.id = id
        self.name = name
        self.colors = colors
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "1"
        colors = try c.decodeIfPresent(ColorConfiguration.self, forKey: .colors) ?? ColorConfiguration()
    }
}

enum EffectColoring {
    static func isRandomMode(_ mode: String) -> Bool {
        mode == TrailColorMode.random.rawValue
            || ParticleColorMode.normalize(mode) == ParticleColorMode.random.rawValue
    }

    static func isRandomHueMode(_ mode: String) -> Bool {
        mode == TrailColorMode.randomHue.rawValue
            || mode == ParticleColorMode.randomHue.rawValue
    }

    /// Weighted palette or random hue: a color is sampled per spawn / trail point.
    static func isSampledMode(_ mode: String) -> Bool {
        isRandomMode(mode) || isRandomHueMode(mode)
    }

    /// Soft tint; full value so it stays bright without looking like a carnival.
    static let defaultHueSaturation: Float = 0.15
    static let defaultHueValue: Float = 1.00
    /// Trail/glow randomHue: change the target hue every N sample points.
    static let defaultHueStride: Int = 8
    static let hueStrideMin: Int = 1
    static let hueStrideMax: Int = 1000

    static func clampedHueComponent(_ value: Float) -> Float {
        min(max(value, 0), 1)
    }

    static func wrapHue(_ h: Float) -> Float {
        var x = h.truncatingRemainder(dividingBy: 1)
        if x < 0 { x += 1 }
        if x >= 1 { x = 0 }
        return x
    }

    /// nil means use the original BA keyframes.
    static func pickedTint(
        mode: String,
        palette: [WeightedColor],
        roll: Float,
        saturation: Float = defaultHueSaturation,
        value: Float = defaultHueValue
    ) -> SIMD3<Float>? {
        if isRandomHueMode(mode) {
            return hsvBytes(
                h: min(max(roll, 0), 0.999_999),
                s: clampedHueComponent(saturation),
                v: clampedHueComponent(value)
            )
        }
        guard isRandomMode(mode) else { return nil }
        guard let hex = WeightedColorSampler.pickHex(palette, roll: roll) else { return nil }
        return ColorHex.bytes255(hex)
    }

    /// nil means use the original BA keyframes.
    static func shardTint(
        mode: String,
        colorHex: String,
        palette: [WeightedColor],
        roll: Float,
        saturation: Float = defaultHueSaturation,
        value: Float = defaultHueValue
    ) -> SIMD3<Float>? {
        switch ParticleColorMode(rawValue: ParticleColorMode.normalize(mode)) {
        case .single:
            return ColorHex.bytes255(colorHex)
        case .gradient:
            return nil
        case .random:
            return pickedTint(mode: ParticleColorMode.random.rawValue, palette: palette, roll: roll)
        case .randomHue:
            return hsvBytes(
                h: min(max(roll, 0), 0.999_999),
                s: clampedHueComponent(saturation),
                v: clampedHueComponent(value)
            )
        case .original, .none:
            return nil
        }
    }

    /// `t` is 0 at the trail head / part birth and 1 at the tail / part end.
    static func trailColor(
        mode: String,
        headHex: String,
        tailHex: String,
        original: SIMD3<Float>,
        t: Float
    ) -> SIMD3<Float> {
        partColor(mode: mode, startHex: headHex, endHex: tailHex, original: original, t: t)
    }

    static func partColor(
        mode: String,
        startHex: String,
        endHex: String,
        original: SIMD3<Float>,
        t: Float
    ) -> SIMD3<Float> {
        switch TrailColorMode(rawValue: mode) {
        case .solid:
            return ColorHex.bytes255(startHex)
        case .gradient:
            let a = ColorHex.bytes255(startHex)
            let b = ColorHex.bytes255(endHex)
            let u = min(max(t, 0), 1)
            return a + (b - a) * u
        case .random, .randomHue, .original, .none:
            return original
        }
    }

    /// Original MXFinalBloom cyan, in 0...1.
    static let originalBloomInner = SIMD3<Float>(0.6, 0.9, 1.0)
    static let bloomMix: Float = 0.45

    static func bloomTints(mode: String, startHex: String, endHex: String) -> (inner: SIMD3<Float>, outer: SIMD3<Float>) {
        switch TrailColorMode(rawValue: mode) {
        case .solid:
            let c = ColorHex.parse(startHex)
            return (c, c)
        case .gradient:
            return (ColorHex.parse(startHex), ColorHex.parse(endHex))
        case .random, .randomHue, .original, .none:
            return (originalBloomInner, originalBloomInner)
        }
    }

    /// Overlay mix toward the uniform glow tint. Sampled glow keeps the HDR
    /// scene colors (a hue gradient along the trail) instead of flattening.
    static func bloomTintMix(mode: String) -> Float {
        isSampledMode(mode) ? 0 : bloomMix
    }

    static func hsv(of bytes255: SIMD3<Float>) -> (h: Float, s: Float, v: Float) {
        let r = min(max(bytes255.x / 255, 0), 1)
        let g = min(max(bytes255.y / 255, 0), 1)
        let b = min(max(bytes255.z / 255, 0), 1)
        let maxv = max(r, max(g, b))
        let minv = min(r, min(g, b))
        let delta = maxv - minv
        var h: Float = 0
        if delta > 0.0001 {
            if maxv == r {
                h = (g - b) / delta + (g < b ? 6 : 0)
            } else if maxv == g {
                h = (b - r) / delta + 2
            } else {
                h = (r - g) / delta + 4
            }
            h /= 6
        }
        let s = maxv <= 0.0001 ? 0 : delta / maxv
        return (h, s, maxv)
    }

    static func shortestHueDelta(_ from: Float, _ to: Float) -> Float {
        var delta = to - from
        if delta > 0.5 { delta -= 1 }
        if delta < -0.5 { delta += 1 }
        return delta
    }

    /// Hue-arc lerp in 0...255. Keeps saturation so red→cyan does not go gray.
    static func lerpHueBytes(_ a: SIMD3<Float>, _ b: SIMD3<Float>, t: Float) -> SIMD3<Float> {
        let u = min(max(t, 0), 1)
        let ha = hsv(of: a)
        let hb = hsv(of: b)
        var h = ha.h + shortestHueDelta(ha.h, hb.h) * u
        if h < 0 { h += 1 }
        if h >= 1 { h -= 1 }
        let s = ha.s + (hb.s - ha.s) * u
        let v = ha.v + (hb.v - ha.v) * u
        return hsvBytes(h: h, s: s, v: v)
    }

    static func applyHSVOffset(
        _ bytes255: SIMD3<Float>,
        hueDegrees: Float,
        saturationDelta: Float,
        valueDelta: Float
    ) -> SIMD3<Float> {
        if hueDegrees == 0 && saturationDelta == 0 && valueDelta == 0 {
            return bytes255
        }
        let base = hsv(of: bytes255)
        let h = wrapHue(base.h + hueDegrees / 360.0)
        let s = clampedHueComponent(base.s + saturationDelta)
        let v = clampedHueComponent(base.v + valueDelta)
        return hsvBytes(h: h, s: s, v: v)
    }

    /// Quads along a trail segment. Opposite hues need more steps so GPU RGB
    /// interpolation does not collapse through gray.
    static func hueGradientSteps(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Int {
        let delta = abs(shortestHueDelta(hsv(of: a).h, hsv(of: b).h))
        return max(1, min(16, Int(ceil(delta * 16))))
    }

    static func hsvBytes(h: Float, s: Float, v: Float) -> SIMD3<Float> {
        let hue = min(max(h, 0), 1) * 6
        let c = v * s
        let x = c * (1 - abs(hue.truncatingRemainder(dividingBy: 2) - 1))
        let m = v - c
        let rgb: SIMD3<Float>
        switch Int(hue) {
        case 0: rgb = SIMD3(c, x, 0)
        case 1: rgb = SIMD3(x, c, 0)
        case 2: rgb = SIMD3(0, c, x)
        case 3: rgb = SIMD3(0, x, c)
        case 4: rgb = SIMD3(x, 0, c)
        default: rgb = SIMD3(c, 0, x)
        }
        return (rgb + SIMD3(repeating: m)) * 255
    }

    /// Steady fade used when particle sparkle is turned off.
    static let shardAlphaSteady: [[Float]] = [
        [0, 1],
        [0.2, 1],
        [1, 0]
    ]

    /// Original sparkle occupies about 0.288...0.853 of a particle's life.
    static let defaultFlickerDuration: Float = 0.565
    /// Original sparkle dips to 0 three times in that window.
    static let defaultFlickerFrequency: Float = 3
    static let flickerIntro: Float = 0.288
    static let flickerDurationMin: Float = 0.1
    static let flickerDurationMax: Float = 1.0
    static let flickerFrequencyMin: Float = 1
    static let flickerFrequencyMax: Float = 12

    static func shardAlpha(progress: Float, flicker: Bool) -> Float {
        shardAlpha(
            progress: progress,
            flicker: flicker,
            duration: defaultFlickerDuration,
            frequency: defaultFlickerFrequency
        )
    }

    static func shardAlpha(
        progress: Float,
        flicker: Bool,
        duration: Float,
        frequency: Float
    ) -> Float {
        if !flicker {
            return BAEval.number(shardAlphaSteady, progress)
        }
        let dur = min(max(duration, flickerDurationMin), flickerDurationMax)
        let start = min(flickerIntro, max(0, 1 - dur))
        let end = min(1, start + dur)
        if progress < start || progress >= end {
            return 1
        }
        let span = max(end - start, 0.0001)
        let local = (progress - start) / span
        let cycles = min(max(frequency, flickerFrequencyMin), flickerFrequencyMax)
        return 0.5 + 0.5 * cos(local * cycles * 2 * Float.pi)
    }
}

/// Spreads a hue change across `stride` trail sample points so nearby
/// vertices do not jump. `stride` 1 is the old per-point carnival.
struct HueStrideState: Equatable {
    var stride: Int = EffectColoring.defaultHueStride
    var fromHue: Float?
    var toHue: Float?
    var index: Int = 0

    static func clampedStride(_ value: Float) -> Int {
        let lo = Float(EffectColoring.hueStrideMin)
        let hi = Float(EffectColoring.hueStrideMax)
        return Int(min(max(value, lo), hi).rounded())
    }

    mutating func reset() {
        fromHue = nil
        toHue = nil
        index = 0
    }

    mutating func nextHue(roll: () -> Float) -> Float {
        let k = max(stride, 1)
        func pick() -> Float {
            EffectColoring.wrapHue(min(max(roll(), 0), 0.999_999))
        }
        if fromHue == nil {
            fromHue = pick()
            toHue = k == 1 ? fromHue : pick()
            index = 0
            return fromHue!
        }
        if k == 1 {
            fromHue = pick()
            toHue = fromHue
            index += 1
            return fromHue!
        }
        index += 1
        let phase = index % k
        if phase == 0 {
            fromHue = toHue
            toHue = pick()
        }
        let t = Float(phase) / Float(k)
        let from = fromHue!
        let to = toHue ?? from
        return EffectColoring.wrapHue(from + EffectColoring.shortestHueDelta(from, to) * t)
    }
}
