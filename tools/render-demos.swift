import AppKit
import CoreText
import Foundation
import Metal
import simd

struct DemoBackdrop {
    static func drawDotGrid(in ctx: CGContext, size: CGSize) {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let colors = [
            CGColor(red: 0.055, green: 0.070, blue: 0.110, alpha: 1),
            CGColor(red: 0.090, green: 0.118, blue: 0.185, alpha: 1)
        ] as CFArray
        if let grad = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0, 1]) {
            ctx.drawLinearGradient(
                grad,
                start: CGPoint(x: 0, y: size.height),
                end: CGPoint(x: size.width, y: 0),
                options: []
            )
        }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.07))
        let step: CGFloat = 24
        var y: CGFloat = 18
        while y < size.height {
            var x: CGFloat = 20
            while x < size.width {
                ctx.fillEllipse(in: CGRect(x: x - 1, y: y - 1, width: 2, height: 2))
                x += step
            }
            y += step
        }
    }

    static func drawRoundedRect(
        in ctx: CGContext,
        rect: CGRect,
        radius: CGFloat,
        fill: CGColor,
        stroke: CGColor? = nil,
        lineWidth: CGFloat = 1
    ) {
        let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        ctx.addPath(path)
        ctx.setFillColor(fill)
        ctx.fillPath()
        if let stroke {
            ctx.addPath(path)
            ctx.setStrokeColor(stroke)
            ctx.setLineWidth(lineWidth)
            ctx.strokePath()
        }
    }

    static func drawText(
        in ctx: CGContext,
        text: String,
        at point: CGPoint,
        font: NSFont,
        color: NSColor
    ) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
        ctx.saveGState()
        ctx.textPosition = point
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    static func drawCursor(in ctx: CGContext, at pt: CGPoint, pressed: Bool) {
        let s: CGFloat = pressed ? 0.88 : 1.0
        ctx.saveGState()
        ctx.translateBy(x: pt.x, y: pt.y)
        ctx.scaleBy(x: s, y: s)
        // Standard macOS arrow cursor extending down-right in AppKit (+y up) coords.
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: 0))
        path.addLine(to: CGPoint(x: 0, y: -16.5))
        path.addLine(to: CGPoint(x: 4.1, y: -12.6))
        path.addLine(to: CGPoint(x: 7.0, y: -18.5))
        path.addLine(to: CGPoint(x: 9.2, y: -17.4))
        path.addLine(to: CGPoint(x: 6.3, y: -11.5))
        path.addLine(to: CGPoint(x: 11.4, y: -11.5))
        path.closeSubpath()

        ctx.setShadow(offset: CGSize(width: 0, height: -1.5), blur: 3, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.55))
        ctx.addPath(path)
        ctx.setFillColor(CGColor(red: 0.08, green: 0.09, blue: 0.12, alpha: 1))
        ctx.fillPath()
        ctx.setShadow(offset: .zero, blur: 0, color: nil)

        ctx.addPath(path)
        ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.95))
        ctx.setLineWidth(1.3)
        ctx.setLineJoin(.round)
        ctx.strokePath()
        ctx.restoreGState()
    }
}

final class DemoCanvas {
    let widthPx: Int
    let heightPx: Int
    let sizePt: CGSize
    let backingScale: CGFloat
    let device: MTLDevice
    let targetTexture: MTLTexture
    private var bgBytes: [UInt8]
    private var overlayBytes: [UInt8]
    private var compositeBytes: [UInt8]

    init?(sizePt: CGSize, backingScale: CGFloat, device: MTLDevice) {
        self.sizePt = sizePt
        self.backingScale = backingScale
        self.widthPx = Int(round(sizePt.width * backingScale))
        self.heightPx = Int(round(sizePt.height * backingScale))
        self.device = device
        let byteCount = widthPx * heightPx * 4
        self.bgBytes = [UInt8](repeating: 0, count: byteCount)
        self.overlayBytes = [UInt8](repeating: 0, count: byteCount)
        self.compositeBytes = [UInt8](repeating: 0, count: byteCount)

        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: widthPx,
            height: heightPx,
            mipmapped: false
        )
        desc.usage = [.renderTarget, .shaderRead]
        desc.storageMode = .shared
        guard let tex = device.makeTexture(descriptor: desc) else { return nil }
        self.targetTexture = tex
    }

    func drawBackdrop(_ draw: (CGContext, CGSize) -> Void) {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        bgBytes.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(
                data: raw.baseAddress,
                width: widthPx,
                height: heightPx,
                bitsPerComponent: 8,
                bytesPerRow: widthPx * 4,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            ) else { return }
            ctx.scaleBy(x: backingScale, y: backingScale)
            draw(ctx, sizePt)
        }
    }

    func compositeAndWritePNG(to url: URL) {
        targetTexture.getBytes(
            &overlayBytes,
            bytesPerRow: widthPx * 4,
            from: MTLRegionMake2D(0, 0, widthPx, heightPx),
            mipmapLevel: 0
        )
        let count = widthPx * heightPx
        for i in 0..<count {
            let idx = i * 4
            let sb = Int(overlayBytes[idx])
            let sg = Int(overlayBytes[idx + 1])
            let sr = Int(overlayBytes[idx + 2])
            let sa = Int(overlayBytes[idx + 3])
            if sa == 0 && sb == 0 && sg == 0 && sr == 0 {
                compositeBytes[idx] = bgBytes[idx]
                compositeBytes[idx + 1] = bgBytes[idx + 1]
                compositeBytes[idx + 2] = bgBytes[idx + 2]
                compositeBytes[idx + 3] = 255
                continue
            }
            let invA = 255 - sa
            let bb = (Int(bgBytes[idx]) * invA + 127) / 255
            let bg = (Int(bgBytes[idx + 1]) * invA + 127) / 255
            let br = (Int(bgBytes[idx + 2]) * invA + 127) / 255
            compositeBytes[idx] = UInt8(min(255, sb + bb))
            compositeBytes[idx + 1] = UInt8(min(255, sg + bg))
            compositeBytes[idx + 2] = UInt8(min(255, sr + br))
            compositeBytes[idx + 3] = 255
        }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        let data = Data(compositeBytes)
        guard let provider = CGDataProvider(data: data as CFData),
              let image = CGImage(
                  width: widthPx,
                  height: heightPx,
                  bitsPerComponent: 8,
                  bitsPerPixel: 32,
                  bytesPerRow: widthPx * 4,
                  space: colorSpace,
                  bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
                  provider: provider,
                  decode: nil,
                  shouldInterpolate: false,
                  intent: .defaultIntent
              ) else {
            return
        }
        let rep = NSBitmapImageRep(cgImage: image)
        guard let pngData = rep.representation(using: .png, properties: [:]) else { return }
        try? pngData.write(to: url)
    }
}

func runImg2Webp(frameURLs: [URL], outputURL: URL, delayMs: Int = 33, quality: Int = 82) throws {
    let args = [
        "-loop", "0",
        "-min_size",
        "-kmax", "15",
        "-kmin", "5",
        "-d", "\(delayMs)",
        "-lossy",
        "-q", "\(quality)",
        "-m", "4"
    ] + frameURLs.map(\.path) + ["-o", outputURL.path]

    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/img2webp")
    proc.arguments = args
    try proc.run()
    proc.waitUntilExit()
    if proc.terminationStatus != 0 {
        throw NSError(domain: "img2webp", code: Int(proc.terminationStatus), userInfo: nil)
    }
}

func smoothLissajousPoint(u: Double, size: CGSize) -> CGPoint {
    let angle = u * 2.0 * Double.pi
    let cx = size.width * 0.5
    let cy = size.height * 0.50
    let rx = size.width * 0.34
    let ry = size.height * 0.27
    return CGPoint(
        x: cx + CGFloat(sin(angle)) * rx,
        y: cy + CGFloat(sin(2.0 * angle)) * ry * 0.72 + CGFloat(cos(angle)) * ry * 0.28
    )
}

func customUserClickSettings() -> FXSettings {
    var s = FXSettings()
    s.diskScale = 0.36
    s.ringScale = 0.36
    s.shardScale = 0.36
    s.trailScale = 0.83
    s.clickBrightness = 2.21
    s.clickBloomStrength = 0.12
    s.clickDiskOpacity = 0.50
    s.diskColorMode = "solid"
    s.diskColor = "#7EFFE7"
    s.ringColorMode = "solid"
    s.ringColor = "#6EFFF7"
    s.particleColorMode = "randomHue"
    s.particleHueSaturation = 0.65
    s.particleHueValue = 1.0
    s.triangleScale = 1.58
    s.triangleOpacity = 0.40
    s.clickShardSpreadScale = 2.22
    s.trailColorMode = "solid"
    s.trailColor = "#97FFF4"
    s.trailBrightness = 1.50
    s.trailBloomStrength = 1.27
    s.glowColorMode = "solid"
    s.glowColor = "#74C6C6"
    s.bloomStrength = 1.15
    s.bloomDiffusion = 4.61
    s.holdParticlesEnabled = true
    s.holdParticlesRate = 1.0
    s.rightClickColor = ClickButtonColorConfig(
        action: ClickButtonAction.customColor.rawValue,
        colorMode: ClickOverrideColorMode.offset.rawValue,
        hueOffset: -120,
        offsetApplyToParticles: true,
        offsetApplyToTrail: true
    )
    s.middleClickColor = ClickButtonColorConfig(
        action: ClickButtonAction.customColor.rawValue,
        colorMode: ClickOverrideColorMode.offset.rawValue,
        hueOffset: 90,
        offsetApplyToParticles: true,
        offsetApplyToTrail: true
    )
    return s
}

func customUserTypingSettings() -> FXSettings {
    var s = customUserClickSettings()
    s.typingEffectEnabled = true
    s.typingPopMode = TypingPopMode.burst.rawValue
    s.typingFontName = TypingFontPreset.rounded.rawValue
    s.typingFontStyle = TypingFontStyle.regular.rawValue
    s.typingFontSize = 24
    s.typingAutoFontSizeEnabled = true
    s.typingAutoFontSizeScale = 1.0
    s.typingOpacity = 0.65
    s.typingLifetimeMs = 550
    s.typingBurstCount = 2
    s.typingBurstCountJitter = 1
    s.typingSpreadScale = 1.15
    s.typingColorMode = "randomHue"
    s.typingHueSaturation = 0.55
    s.typingHueValue = 1.0
    s.typingParticlesEnabled = true
    s.typingParticleCount = 4
    s.typingParticleCountJitter = 2
    s.typingDiskEnabled = true
    s.typingDiskScale = 0.40
    s.typingDiskOpacity = 0.25
    s.typingDiskColorMode = "randomHue"
    s.typingRingEnabled = true
    s.typingRingScale = 0.24
    s.typingRingOpacity = 0.55
    s.typingRingIntensity = 1.1
    s.typingRingColorMode = "randomHue"
    s.typingFastBackoffEnabled = true
    s.typingFastBackoffSpeed = 5.0
    s.typingBackoffGlyphCountBias = 0.75
    s.typingBackoffParticleCountBias = 0.75
    s.typingBackoffGlyphOpacityDrop = 0.55
    s.typingBackoffParticleOpacityDrop = 0.6
    s.typingBackoffDiskOpacityDrop = 0.5
    s.typingBackoffRingOpacityDrop = 0.6
    return s
}

func renderDemo1Default(
    device: MTLDevice,
    tempRoot: URL,
    assetsDir: URL,
    snapshotDir: URL
) throws {
    let sizePt = CGSize(width: 640, height: 360)
    let scale: CGFloat = 1.5
    guard let canvas = DemoCanvas(sizePt: sizePt, backingScale: scale, device: device),
          let renderer = Renderer(device: device, colorPixelFormat: .bgra8Unorm, boundsSize: sizePt, backingScale: scale) else {
        fatalError("Failed to initialize demo 1 renderer")
    }
    var s = FXSettings()
    s.trailSmoothingEnabled = true
    renderer.applySettings(s)

    let workDir = tempRoot.appendingPathComponent("demo1", isDirectory: true)
    try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)

    let totalSubSteps = 216 // 60Hz * 3.6s -> 108 saved frames @ 30fps
    let dt = 1.0 / 60.0
    let startTime = 100.0
    let clickSteps = Set([22, 92, 152])
    var frameURLs: [URL] = []

    // Pre-seed loop point before frame 0 so the trail is seamlessly connected at loop wrap.
    for pre in -18..<0 {
        let u = Double((totalSubSteps + pre) % totalSubSteps) / Double(totalSubSteps)
        let pt = smoothLissajousPoint(u: u, size: sizePt)
        let t = startTime + Double(pre) * dt
        renderer.particleSystem.addPointerSample(at: SIMD2(Float(pt.x), Float(pt.y)), emitTrail: true, emitShards: true, now: t)
        renderer.particleSystem.update(now: t)
    }

    for step in 0..<totalSubSteps {
        let u = Double(step) / Double(totalSubSteps)
        let pt = smoothLissajousPoint(u: u, size: sizePt)
        let t = startTime + Double(step) * dt
        renderer.particleSystem.addPointerSample(at: SIMD2(Float(pt.x), Float(pt.y)), emitTrail: true, emitShards: true, now: t)
        if clickSteps.contains(step) {
            renderer.particleSystem.addClick(at: SIMD2(Float(pt.x), Float(pt.y)), button: .left)
        }

        if step % 2 == 0 {
            let pressed = clickSteps.contains(where: { abs($0 - step) <= 3 })
            canvas.drawBackdrop { ctx, size in
                DemoBackdrop.drawDotGrid(in: ctx, size: size)
                DemoBackdrop.drawRoundedRect(
                    in: ctx,
                    rect: CGRect(x: 22, y: size.height - 46, width: 214, height: 26),
                    radius: 8,
                    fill: CGColor(red: 1, green: 1, blue: 1, alpha: 0.08),
                    stroke: CGColor(red: 1, green: 1, blue: 1, alpha: 0.14)
                )
                DemoBackdrop.drawText(
                    in: ctx,
                    text: "BA Default · Trail & Left Click",
                    at: CGPoint(x: 34, y: size.height - 37),
                    font: NSFont.systemFont(ofSize: 12, weight: .semibold),
                    color: NSColor.white.withAlphaComponent(0.92)
                )
                DemoBackdrop.drawCursor(in: ctx, at: pt, pressed: pressed)
            }
            renderer.renderOffscreen(to: canvas.targetTexture, now: t)
            let frameURL = workDir.appendingPathComponent(String(format: "f_%04d.png", frameURLs.count))
            canvas.compositeAndWritePNG(to: frameURL)
            if step == 34 {
                try? FileManager.default.copyItem(at: frameURL, to: snapshotDir.appendingPathComponent("demo1_check.png"))
            }
            frameURLs.append(frameURL)
        } else {
            renderer.particleSystem.update(now: t)
        }
    }

    let outURL = assetsDir.appendingPathComponent("demo-default-click-trail.webp")
    try runImg2Webp(frameURLs: frameURLs, outputURL: outURL, delayMs: 33, quality: 82)
}

func renderDemo2CustomClicks(
    device: MTLDevice,
    tempRoot: URL,
    assetsDir: URL,
    snapshotDir: URL
) throws {
    let sizePt = CGSize(width: 640, height: 360)
    let scale: CGFloat = 1.5
    guard let canvas = DemoCanvas(sizePt: sizePt, backingScale: scale, device: device),
          let renderer = Renderer(device: device, colorPixelFormat: .bgra8Unorm, boundsSize: sizePt, backingScale: scale) else {
        fatalError("Failed to initialize demo 2 renderer")
    }
    renderer.applySettings(customUserClickSettings())

    let workDir = tempRoot.appendingPathComponent("demo2", isDirectory: true)
    try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)

    let totalSubSteps = 228 // 3.8s @ 60Hz -> 114 frames @ 30fps
    let dt = 1.0 / 60.0
    let startTime = 200.0
    var frameURLs: [URL] = []

    func pointAt(_ u: Double) -> CGPoint {
        let a = u * Double.pi * 2.0
        return CGPoint(
            x: 320 + CGFloat(sin(a * 2.0)) * 225,
            y: 175 + CGFloat(cos(a * 3.0)) * 92
        )
    }

    for step in 0..<totalSubSteps {
        let u = Double(step) / Double(totalSubSteps - 1)
        let pt = pointAt(u)
        let t = startTime + Double(step) * dt

        let activeButton: ClickButton
        let badgeLabel: String
        if step < 72 {
            activeButton = .left
            badgeLabel = "Left Click · Mint Cyan"
        } else if step < 152 {
            activeButton = .right
            badgeLabel = "Right Hold · -120° Hue Offset"
        } else {
            activeButton = .middle
            badgeLabel = "Middle Hold · +90° Hue Offset"
        }

        if step == 16 || step == 46 {
            renderer.particleSystem.addClick(at: SIMD2(Float(pt.x), Float(pt.y)), button: .left)
        } else if step == 72 || step == 112 {
            renderer.particleSystem.addClick(at: SIMD2(Float(pt.x), Float(pt.y)), button: .right)
        } else if step == 152 || step == 192 {
            renderer.particleSystem.addClick(at: SIMD2(Float(pt.x), Float(pt.y)), button: .middle)
        }

        renderer.particleSystem.addPointerSample(
            at: SIMD2(Float(pt.x), Float(pt.y)),
            emitTrail: true,
            emitShards: true,
            button: activeButton,
            now: t
        )
        if activeButton != .left && step < totalSubSteps - 18 {
            renderer.particleSystem.updateHoldShards(at: SIMD2(Float(pt.x), Float(pt.y)), button: activeButton, now: t)
        } else {
            renderer.particleSystem.resetHoldState()
        }

        if step % 2 == 0 {
            let pressed = (step >= 72 && step < 152) || (step >= 152 && step < 210) || abs(step - 16) <= 3
            canvas.drawBackdrop { ctx, size in
                DemoBackdrop.drawDotGrid(in: ctx, size: size)
                DemoBackdrop.drawRoundedRect(
                    in: ctx,
                    rect: CGRect(x: 22, y: size.height - 46, width: 256, height: 26),
                    radius: 8,
                    fill: CGColor(red: 1, green: 1, blue: 1, alpha: 0.08),
                    stroke: CGColor(red: 1, green: 1, blue: 1, alpha: 0.14)
                )
                DemoBackdrop.drawText(
                    in: ctx,
                    text: badgeLabel,
                    at: CGPoint(x: 34, y: size.height - 37),
                    font: NSFont.systemFont(ofSize: 12, weight: .semibold),
                    color: NSColor.white.withAlphaComponent(0.92)
                )
                DemoBackdrop.drawCursor(in: ctx, at: pt, pressed: pressed)
            }
            renderer.renderOffscreen(to: canvas.targetTexture, now: t)
            let frameURL = workDir.appendingPathComponent(String(format: "f_%04d.png", frameURLs.count))
            canvas.compositeAndWritePNG(to: frameURL)
            if step == 94 {
                try? FileManager.default.copyItem(at: frameURL, to: snapshotDir.appendingPathComponent("demo2_check.png"))
            }
            frameURLs.append(frameURL)
        } else {
            renderer.particleSystem.update(now: t)
        }
    }

    let outURL = assetsDir.appendingPathComponent("demo-custom-clicks.webp")
    try runImg2Webp(frameURLs: frameURLs, outputURL: outURL, delayMs: 33, quality: 82)
}

func renderDemo3Typing(
    device: MTLDevice,
    tempRoot: URL,
    assetsDir: URL,
    snapshotDir: URL
) throws {
    let sizePt = CGSize(width: 640, height: 360)
    let scale: CGFloat = 1.5
    guard let canvas = DemoCanvas(sizePt: sizePt, backingScale: scale, device: device),
          let renderer = Renderer(device: device, colorPixelFormat: .bgra8Unorm, boundsSize: sizePt, backingScale: scale) else {
        fatalError("Failed to initialize demo 3 renderer")
    }
    renderer.applySettings(customUserTypingSettings())

    let workDir = tempRoot.appendingPathComponent("demo3", isDirectory: true)
    try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)

    struct KeyEventSpec {
        let step: Int
        let display: String
        let appendChar: String?
        let lineIndex: Int
    }

    // Line 0: calm typing + fast burst demonstrating fast-typing backoff; Line 1: large heading auto-scaling + shortcut
    let events: [KeyEventSpec] = [
        .init(step: 10, display: "B", appendChar: "B", lineIndex: 0),
        .init(step: 22, display: "l", appendChar: "l", lineIndex: 0),
        .init(step: 34, display: "u", appendChar: "u", lineIndex: 0),
        .init(step: 46, display: "e", appendChar: "e", lineIndex: 0),
        .init(step: 58, display: "␣", appendChar: " ", lineIndex: 0),
        .init(step: 70, display: "A", appendChar: "A", lineIndex: 0),
        .init(step: 82, display: "r", appendChar: "r", lineIndex: 0),
        .init(step: 92, display: "c", appendChar: "c", lineIndex: 0),
        // Fast burst (>=6 keys/sec triggers smooth opacity + count backoff)
        .init(step: 98, display: "h", appendChar: "h", lineIndex: 0),
        .init(step: 104, display: "i", appendChar: "i", lineIndex: 0),
        .init(step: 110, display: "v", appendChar: "v", lineIndex: 0),
        .init(step: 116, display: "e", appendChar: "e", lineIndex: 0),
        .init(step: 122, display: "!", appendChar: "!", lineIndex: 0),
        .init(step: 128, display: "!", appendChar: "!", lineIndex: 0),
        // Switch to bigger line height & shortcut pop
        .init(step: 152, display: "⏎", appendChar: nil, lineIndex: 1),
        .init(step: 174, display: "⌘A", appendChar: nil, lineIndex: 1),
        .init(step: 194, display: "⌘C", appendChar: nil, lineIndex: 1),
    ]

    let editorRect = CGRect(x: 56, y: 42, width: 528, height: 276)
    let font0 = NSFont.monospacedSystemFont(ofSize: 16, weight: .regular)
    let font1 = NSFont.systemFont(ofSize: 26, weight: .bold)
    let line0Base = CGPoint(x: editorRect.minX + 28, y: editorRect.maxY - 122)
    let line1Base = CGPoint(x: editorRect.minX + 28, y: editorRect.maxY - 180)
    let line1Preset = "Auto Scale & Shortcuts Ready"

    var line0Text = ""
    var activeLine = 0
    var highlightLine = false
    var eventIdx = 0
    let totalSubSteps = 236 // ~3.9s @ 60Hz -> 118 frames
    let dt = 1.0 / 60.0
    let startTime = 300.0
    var frameURLs: [URL] = []

    func textWidth(_ text: String, font: NSFont) -> CGFloat {
        let attr = NSAttributedString(string: text, attributes: [.font: font])
        return CGFloat(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(attr), nil, nil, nil))
    }

    for step in 0..<totalSubSteps {
        let t = startTime + Double(step) * dt
        while eventIdx < events.count && events[eventIdx].step == step {
            let ev = events[eventIdx]
            activeLine = ev.lineIndex
            if let ch = ev.appendChar {
                line0Text.append(ch)
            }
            if ev.display == "⌘A" {
                highlightLine = true
            } else if ev.display == "⌘C" {
                highlightLine = true
            }
            let caretPoint: CGPoint
            let caretHeight: Float
            if activeLine == 0 {
                let w = textWidth(line0Text, font: font0)
                caretPoint = CGPoint(x: line0Base.x + w, y: line0Base.y + 6)
                caretHeight = 19.0
            } else {
                let w = textWidth(line1Preset, font: font1)
                caretPoint = CGPoint(x: line1Base.x + (ev.display == "⏎" ? 0 : w), y: line1Base.y + 9)
                caretHeight = 31.0
            }
            renderer.particleSystem.addKeystroke(
                at: SIMD2(Float(caretPoint.x), Float(caretPoint.y)),
                text: ev.display,
                caretHeight: caretHeight,
                now: t
            )
            eventIdx += 1
        }

        if step % 2 == 0 {
            let w0 = textWidth(line0Text, font: font0)
            let w1 = textWidth(line1Preset, font: font1)
            let caretX = activeLine == 0 ? (line0Base.x + w0) : (line1Base.x + w1)
            let caretY = activeLine == 0 ? (line0Base.y - 4) : (line1Base.y - 6)
            let caretH: CGFloat = activeLine == 0 ? 20 : 30
            let showCaret = (step / 24) % 2 == 0

            canvas.drawBackdrop { ctx, size in
                DemoBackdrop.drawDotGrid(in: ctx, size: size)
                DemoBackdrop.drawRoundedRect(
                    in: ctx,
                    rect: editorRect,
                    radius: 14,
                    fill: CGColor(red: 0.115, green: 0.130, blue: 0.175, alpha: 0.96),
                    stroke: CGColor(red: 1, green: 1, blue: 1, alpha: 0.14)
                )
                // Window titlebar separator & traffic lights
                ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.08))
                ctx.setLineWidth(1)
                ctx.move(to: CGPoint(x: editorRect.minX, y: editorRect.maxY - 38))
                ctx.addLine(to: CGPoint(x: editorRect.maxX, y: editorRect.maxY - 38))
                ctx.strokePath()
                let lights: [(CGFloat, CGColor)] = [
                    (0, CGColor(red: 1.0, green: 0.37, blue: 0.34, alpha: 1)),
                    (18, CGColor(red: 1.0, green: 0.74, blue: 0.18, alpha: 1)),
                    (36, CGColor(red: 0.15, green: 0.79, blue: 0.25, alpha: 1))
                ]
                for (dx, c) in lights {
                    ctx.setFillColor(c)
                    ctx.fillEllipse(in: CGRect(x: editorRect.minX + 16 + dx, y: editorRect.maxY - 24, width: 10, height: 10))
                }
                DemoBackdrop.drawText(
                    in: ctx,
                    text: "Typing Pop-up · Auto Caret Size & Fast Backoff",
                    at: CGPoint(x: editorRect.minX + 76, y: editorRect.maxY - 24),
                    font: NSFont.systemFont(ofSize: 12, weight: .medium),
                    color: NSColor.white.withAlphaComponent(0.72)
                )

                if highlightLine {
                    DemoBackdrop.drawRoundedRect(
                        in: ctx,
                        rect: CGRect(x: line1Base.x - 4, y: line1Base.y - 7, width: w1 + 8, height: 32),
                        radius: 5,
                        fill: CGColor(red: 0.28, green: 0.56, blue: 0.96, alpha: 0.32)
                    )
                }

                DemoBackdrop.drawText(
                    in: ctx,
                    text: line0Text,
                    at: line0Base,
                    font: font0,
                    color: NSColor.white.withAlphaComponent(0.92)
                )
                DemoBackdrop.drawText(
                    in: ctx,
                    text: line1Preset,
                    at: line1Base,
                    font: font1,
                    color: NSColor.white.withAlphaComponent(activeLine == 1 ? 0.95 : 0.35)
                )
                if showCaret {
                    ctx.setFillColor(CGColor(red: 0.45, green: 0.88, blue: 1.0, alpha: 0.95))
                    ctx.fill(CGRect(x: caretX + 1, y: caretY, width: 2, height: caretH))
                }
            }
            renderer.renderOffscreen(to: canvas.targetTexture, now: t)
            let frameURL = workDir.appendingPathComponent(String(format: "f_%04d.png", frameURLs.count))
            canvas.compositeAndWritePNG(to: frameURL)
            if step == 104 || step == 176 {
                let name = step == 104 ? "demo3_burst_check.png" : "demo3_shortcut_check.png"
                try? FileManager.default.copyItem(at: frameURL, to: snapshotDir.appendingPathComponent(name))
            }
            frameURLs.append(frameURL)
        } else {
            renderer.particleSystem.update(now: t)
        }
    }

    let outURL = assetsDir.appendingPathComponent("demo-typing.webp")
    try runImg2Webp(frameURLs: frameURLs, outputURL: outURL, delayMs: 33, quality: 82)
}

@main
struct RenderDemosMain {
    static func main() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            fatalError("No Metal device")
        }
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let assetsDir = cwd.appendingPathComponent("assets", isDirectory: true)
        try FileManager.default.createDirectory(at: assetsDir, withIntermediateDirectories: true)

        let snapshotPath = ProcessInfo.processInfo.environment["DEMO_SNAPSHOT_DIR"] ?? NSTemporaryDirectory()
        let snapshotDir = URL(fileURLWithPath: snapshotPath, isDirectory: true)
        try FileManager.default.createDirectory(at: snapshotDir, withIntermediateDirectories: true)

        let tempRoot = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("ba-click-ex-demos-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        print("[demo] rendering demo-default-click-trail.webp...")
        try renderDemo1Default(device: device, tempRoot: tempRoot, assetsDir: assetsDir, snapshotDir: snapshotDir)
        print("[demo] rendering demo-custom-clicks.webp...")
        try renderDemo2CustomClicks(device: device, tempRoot: tempRoot, assetsDir: assetsDir, snapshotDir: snapshotDir)
        print("[demo] rendering demo-typing.webp...")
        try renderDemo3Typing(device: device, tempRoot: tempRoot, assetsDir: assetsDir, snapshotDir: snapshotDir)
        print("[demo] done.")
    }
}
