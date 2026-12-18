import AppKit
import CoreText
import Foundation
import Metal
import simd

enum TypingPopMode: String, CaseIterable, Codable {
    case burst
    case single
}

enum TypingFontStyle: String, CaseIterable, Codable {
    case regular
    case bold
    case italic
    case boldItalic
}

enum TypingFontPreset: String, CaseIterable {
    case system = ""
    case monospaced = "__monospaced__"
    case rounded = "__rounded__"
    case serif = "__serif__"

    private static let fontManagerLock = NSLock()

    static let availableFontFamilies: [String] = {
        fontManagerLock.lock()
        defer { fontManagerLock.unlock() }
        return NSFontManager.shared.availableFontFamilies.sorted()
    }()

    static func resolveFont(name: String, style: TypingFontStyle, size: CGFloat) -> NSFont {
        let clampedSize = max(size, 6)
        let weight: NSFont.Weight = (style == .bold || style == .boldItalic) ? .bold : .regular
        let wantsItalic = (style == .italic || style == .boldItalic)

        fontManagerLock.lock()
        defer { fontManagerLock.unlock() }

        var base: NSFont?
        switch name {
        case TypingFontPreset.system.rawValue:
            base = NSFont.systemFont(ofSize: clampedSize, weight: weight)
        case TypingFontPreset.monospaced.rawValue:
            base = NSFont.monospacedSystemFont(ofSize: clampedSize, weight: weight)
        case TypingFontPreset.rounded.rawValue:
            base = systemDesignFont(.rounded, size: clampedSize, weight: weight)
        case TypingFontPreset.serif.rawValue:
            base = systemDesignFont(.serif, size: clampedSize, weight: weight)
        default:
            var traits: NSFontTraitMask = []
            if weight == .bold { traits.insert(.boldFontMask) }
            if wantsItalic { traits.insert(.italicFontMask) }
            let fontWeight = weight == .bold ? 9 : 5
            base = NSFontManager.shared.font(
                withFamily: name,
                traits: traits,
                weight: fontWeight,
                size: clampedSize
            ) ?? NSFont(name: name, size: clampedSize)
                ?? NSFont.systemFont(ofSize: clampedSize, weight: weight)
        }

        var font = base ?? NSFont.systemFont(ofSize: clampedSize, weight: weight)
        if wantsItalic {
            let converted = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
            if converted.fontDescriptor.symbolicTraits.contains(.italic) {
                font = converted
            } else {
                // Synthetic oblique fallback when a family/preset lacks a true italic face.
                let angleRad: CGFloat = 14.0 * .pi / 180.0
                let affine = AffineTransform(
                    m11: 1,
                    m12: 0,
                    m21: tan(angleRad),
                    m22: 1,
                    tX: 0,
                    tY: 0
                )
                let descriptor = font.fontDescriptor.withMatrix(affine)
                if let oblique = NSFont(descriptor: descriptor, size: clampedSize) {
                    font = oblique
                }
            }
        }
        return font
    }

    private static func systemDesignFont(
        _ design: NSFontDescriptor.SystemDesign,
        size: CGFloat,
        weight: NSFont.Weight
    ) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        if let desc = base.fontDescriptor.withDesign(design),
           let styled = NSFont(descriptor: desc, size: size) {
            return styled
        }
        return base
    }
}

struct CachedGlyph {
    let texture: MTLTexture
    let sizePt: SIMD2<Float>
}

struct RasterizedGlyphMask {
    let pixels: [UInt8]
    let width: Int
    let height: Int
    let sizePt: SIMD2<Float>
}

/// CoreText -> Metal R8 alpha mask cache for keystroke character pop-ups.
final class GlyphTextureCache {
    struct Key: Hashable {
        let text: String
        let fontName: String
        let style: TypingFontStyle
        let fontSizeTenths: Int
        let backingScaleInt: Int
    }

    private static let deviceGraySpace = CGColorSpaceCreateDeviceGray()

    private let device: MTLDevice
    private let maxEntries: Int
    private var entries: [Key: (glyph: CachedGlyph, lastUsed: UInt64)] = [:]
    private var lruTick: UInt64 = 0

    init(device: MTLDevice, maxEntries: Int = 128) {
        self.device = device
        self.maxEntries = max(1, maxEntries)
    }

    var count: Int { entries.count }

    func clear() {
        entries.removeAll(keepingCapacity: false)
        lruTick = 0
    }

    func glyph(
        for text: String,
        fontName: String,
        style: TypingFontStyle,
        fontSize: Float,
        backingScale: CGFloat
    ) -> CachedGlyph? {
        let scale = max(1, Int(round(backingScale)))
        let key = Key(
            text: text,
            fontName: fontName,
            style: style,
            fontSizeTenths: Int(round(fontSize * 10)),
            backingScaleInt: scale
        )
        if let existing = entries[key] {
            lruTick &+= 1
            entries[key] = (existing.glyph, lruTick)
            return existing.glyph
        }

        guard let mask = Self.rasterizeMask(
            text: text,
            fontName: fontName,
            style: style,
            fontSize: CGFloat(fontSize),
            backingScale: CGFloat(scale)
        ) else {
            return nil
        }

        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .r8Unorm,
            width: mask.width,
            height: mask.height,
            mipmapped: false
        )
        descriptor.usage = [.shaderRead]
        guard let texture = device.makeTexture(descriptor: descriptor) else {
            return nil
        }
        texture.replace(
            region: MTLRegionMake2D(0, 0, mask.width, mask.height),
            mipmapLevel: 0,
            withBytes: mask.pixels,
            bytesPerRow: mask.width
        )

        let cached = CachedGlyph(texture: texture, sizePt: mask.sizePt)
        if entries.count >= maxEntries,
           let oldestKey = entries.min(by: { $0.value.lastUsed < $1.value.lastUsed })?.key {
            entries.removeValue(forKey: oldestKey)
        }
        lruTick &+= 1
        entries[key] = (cached, lruTick)
        return cached
    }

    static func rasterizeMask(
        text: String,
        fontName: String,
        style: TypingFontStyle,
        fontSize: CGFloat,
        backingScale: CGFloat
    ) -> RasterizedGlyphMask? {
        guard !text.isEmpty else { return nil }
        let scale = max(backingScale, 1)
        let font = TypingFontPreset.resolveFont(name: fontName, style: style, size: fontSize)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.white
        ]
        let attrString = NSAttributedString(string: text, attributes: attrs)
        let line = CTLineCreateWithAttributedString(attrString)

        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let typographicWidth = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        let imageBounds = CTLineGetImageBounds(line, nil)

        let minX = imageBounds.isNull ? 0 : min(0, imageBounds.minX)
        let maxX = imageBounds.isNull ? typographicWidth : max(typographicWidth, imageBounds.maxX)
        let minY = imageBounds.isNull ? -descent : min(-descent, imageBounds.minY)
        let maxY = imageBounds.isNull ? ascent : max(ascent, imageBounds.maxY)

        let pad: CGFloat = 4
        let rawWidthPt = max(maxX - minX, 2) + pad * 2
        let rawHeightPt = max(maxY - minY, 2) + pad * 2

        let pixelW = max(8, min(512, Int(ceil(rawWidthPt * scale))))
        let pixelH = max(8, min(512, Int(ceil(rawHeightPt * scale))))
        let sizePt = SIMD2<Float>(Float(pixelW) / Float(scale), Float(pixelH) / Float(scale))

        var pixels = [UInt8](repeating: 0, count: pixelW * pixelH)
        guard let context = CGContext(
            data: &pixels,
            width: pixelW,
            height: pixelH,
            bitsPerComponent: 8,
            bytesPerRow: pixelW,
            space: deviceGraySpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return nil
        }

        context.setAllowsAntialiasing(true)
        context.setShouldAntialias(true)
        context.setAllowsFontSmoothing(false)
        context.scaleBy(x: scale, y: scale)
        context.textPosition = CGPoint(x: pad - minX, y: pad - minY)
        CTLineDraw(line, context)

        return RasterizedGlyphMask(
            pixels: pixels,
            width: pixelW,
            height: pixelH,
            sizePt: sizePt
        )
    }
}
