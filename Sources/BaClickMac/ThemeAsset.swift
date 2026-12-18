import AppKit
import Foundation
import Metal
import simd

/// One imported SVG that can replace the default triangle shard.
struct ThemeAsset: Codable, Equatable, Identifiable {
    var id: String
    /// Filename inside the themes directory (`<uuid>.svg`).
    var storedName: String
    var displayName: String
    var enabled: Bool
    /// Weight 0...100. Sampling normalizes across enabled assets with weight > 0.
    var probability: Float
    /// Size 0...1000, as a percent of `triangleScale` (100 = same as the global triangle size).
    var sizePercent: Float
    /// Clockwise degrees applied when drawing, for post-import calibration.
    var rotationDegrees: Float

    static let probabilityMin: Float = 0
    static let probabilityMax: Float = 100
    static let sizePercentMin: Float = 0
    static let sizePercentMax: Float = 1000
    static let rotationMin: Float = -180
    static let rotationMax: Float = 180
    static let defaultProbability: Float = 100
    static let defaultSizePercent: Float = 100
    static let defaultRotationDegrees: Float = 0

    init(
        id: String = UUID().uuidString,
        storedName: String,
        displayName: String,
        enabled: Bool = true,
        probability: Float = ThemeAsset.defaultProbability,
        sizePercent: Float = ThemeAsset.defaultSizePercent,
        rotationDegrees: Float = ThemeAsset.defaultRotationDegrees
    ) {
        self.id = id
        self.storedName = storedName
        self.displayName = displayName
        self.enabled = enabled
        self.probability = probability
        self.sizePercent = sizePercent
        self.rotationDegrees = rotationDegrees
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        storedName = try c.decodeIfPresent(String.self, forKey: .storedName) ?? ""
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? storedName
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        probability = try c.decodeIfPresent(Float.self, forKey: .probability) ?? Self.defaultProbability
        sizePercent = try c.decodeIfPresent(Float.self, forKey: .sizePercent) ?? Self.defaultSizePercent
        rotationDegrees = try c.decodeIfPresent(Float.self, forKey: .rotationDegrees) ?? Self.defaultRotationDegrees
    }
}

enum ThemeSampler {
    /// Weighted pick among enabled assets with probability > 0. `roll` is in 0..<1.
    /// Returns nil when nothing is usable so callers fall back to the triangle.
    static func pickId(assets: [ThemeAsset], roll: Float) -> String? {
        let active = assets.filter { $0.enabled && $0.probability > 0 }
        guard !active.isEmpty else { return nil }
        let total = active.reduce(Float(0)) { $0 + $1.probability }
        guard total > 0 else { return nil }
        var remaining = min(max(roll, 0), 0.999_999) * total
        for asset in active {
            remaining -= asset.probability
            if remaining < 0 {
                return asset.id
            }
        }
        return active.last?.id
    }

    /// Draw-size multiplier relative to `triangleScale`. Missing/disabled ids are 1
    /// so in-flight shards fall back to the triangle size instead of vanishing.
    static func sizeMultiplier(for id: String?, assets: [ThemeAsset]) -> Float {
        guard let id, let asset = assets.first(where: { $0.id == id }), asset.enabled else {
            return 1
        }
        return max(asset.sizePercent, 0) / 100
    }

    static func isUsable(_ id: String?, assets: [ThemeAsset]) -> Bool {
        guard let id, let asset = assets.first(where: { $0.id == id }) else { return false }
        return asset.enabled
    }

    static func rotationRadians(for id: String?, assets: [ThemeAsset]) -> Float {
        guard let id, let asset = assets.first(where: { $0.id == id }) else { return 0 }
        return asset.rotationDegrees * .pi / 180
    }
}

enum ThemeLibrary {
    /// Tests replace this so imports never touch the real Application Support folder.
    static var directoryOverride: URL?

    static func directory() -> URL {
        if let directoryOverride { return directoryOverride }
        return FXSettings.appSupportDirectory().appendingPathComponent("themes", isDirectory: true)
    }

    static func fileURL(for asset: ThemeAsset) -> URL {
        directory().appendingPathComponent(asset.storedName)
    }

    static func ensureDirectory() throws {
        try FileManager.default.createDirectory(at: directory(), withIntermediateDirectories: true)
    }

    /// Copy SVG files into the themes directory. Does not present a panel.
    static func importSVGs(from urls: [URL]) -> [ThemeAsset] {
        do {
            try ensureDirectory()
        } catch {
            dlog("[theme] could not create themes directory: \(error)")
            return []
        }
        var added: [ThemeAsset] = []
        for url in urls {
            guard url.pathExtension.lowercased() == "svg" else { continue }
            let id = UUID().uuidString
            let stored = id + ".svg"
            let dest = directory().appendingPathComponent(stored)
            do {
                if FileManager.default.fileExists(atPath: dest.path) {
                    try FileManager.default.removeItem(at: dest)
                }
                try FileManager.default.copyItem(at: url, to: dest)
            } catch {
                dlog("[theme] copy failed for \(url.lastPathComponent): \(error)")
                continue
            }
            added.append(
                ThemeAsset(
                    id: id,
                    storedName: stored,
                    displayName: url.deletingPathExtension().lastPathComponent,
                    enabled: true,
                    probability: ThemeAsset.defaultProbability,
                    sizePercent: ThemeAsset.defaultSizePercent
                )
            )
        }
        return added
    }

    static func remove(_ asset: ThemeAsset) {
        try? FileManager.default.removeItem(at: fileURL(for: asset))
    }
}

enum SVGRasterizer {
    static let textureSize = 256

    static func cgImage(url: URL, pixelSize: Int = textureSize) -> CGImage? {
        guard let image = NSImage(contentsOf: url) else { return nil }
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelSize,
            pixelsHigh: pixelSize,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.clear.setFill()
        NSRect(x: 0, y: 0, width: pixelSize, height: pixelSize).fill()
        let fitted = aspectFit(image.size, into: CGFloat(pixelSize))
        image.draw(
            in: fitted,
            from: .zero,
            operation: .sourceOver,
            fraction: 1.0
        )
        NSGraphicsContext.restoreGraphicsState()
        return rep.cgImage
    }

    static func makeTexture(device: MTLDevice, url: URL, pixelSize: Int = textureSize) -> MTLTexture? {
        guard let image = cgImage(url: url, pixelSize: pixelSize) else { return nil }
        return makeTexture(device: device, image: image)
    }

    static func makeTexture(device: MTLDevice, image: CGImage) -> MTLTexture? {
        let width = image.width
        let height = image.height
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm_srgb,
            width: width,
            height: height,
            mipmapped: false
        )
        descriptor.usage = [.shaderRead]
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let context = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else { return nil }
        // AppKit images are Y-up; Metal samples UV 0,0 at the top-left.
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        texture.replace(
            region: MTLRegionMake2D(0, 0, width, height),
            mipmapLevel: 0,
            withBytes: pixels,
            bytesPerRow: bytesPerRow
        )
        return texture
    }

    private static func aspectFit(_ size: NSSize, into pixelSize: CGFloat) -> NSRect {
        let width = max(size.width, 1)
        let height = max(size.height, 1)
        let scale = min(pixelSize / width, pixelSize / height)
        let w = width * scale
        let h = height * scale
        return NSRect(x: (pixelSize - w) / 2, y: (pixelSize - h) / 2, width: w, height: h)
    }
}
