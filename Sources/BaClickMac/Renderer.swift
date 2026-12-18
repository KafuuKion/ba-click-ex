import AppKit
import Metal
import MetalKit
import MetalPerformanceShaders
import QuartzCore
import simd

/// Vertex payloads are built from float4 lanes only, so the Swift layout is
/// guaranteed to match the MSL struct byte-for-byte (no packed/alignment doubt).
struct TexturedVertex {
    var posUV: SIMD4<Float>      // position.xy, uv.xy
    var colorAlpha: SIMD4<Float> // color.rgb, particleAlpha

    init(position: SIMD2<Float>, uv: SIMD2<Float>, color: SIMD3<Float>, particleAlpha: Float) {
        self.posUV = SIMD4(position.x, position.y, uv.x, uv.y)
        self.colorAlpha = SIMD4(color.x, color.y, color.z, particleAlpha)
    }
}

/// Builds a continuous trail ribbon. Adjacent segments share a mitered
/// joint so the strip does not split at corners; extra hue-gradient slices
/// reuse that joint instead of opening a new gap.
enum TrailRibbonGeometry {
    /// Floor in view points. A quad thinner than ~1pt is rasterized as
    /// disconnected pixels, which is the dying-tail "dotted line".
    static let minHalfWidth: Float = 1.0

    static func sideNormal(_ tangent: SIMD2<Float>) -> SIMD2<Float> {
        SIMD2(-tangent.y, tangent.x)
    }

    static func segmentTangent(from: SIMD2<Float>, to: SIMD2<Float>) -> SIMD2<Float>? {
        let delta = to - from
        let length = simd_length(delta)
        guard length > 0.0001 else { return nil }
        return delta / length
    }

    /// Offset direction that keeps ribbon width at a vertex. Incoming and
    /// outgoing tangents must be unit length. Sharp turns clamp the miter
    /// so the joint cannot invert into a hole.
    static let miterLimit: Float = 2

    static func miterOffset(incoming: SIMD2<Float>, outgoing: SIMD2<Float>) -> SIMD2<Float> {
        let n0 = sideNormal(incoming)
        let n1 = sideNormal(outgoing)
        var merged = n0 + n1
        let length = simd_length(merged)
        if length < 0.0001 {
            return n0
        }
        merged /= length
        let keep = simd_dot(merged, n0)
        if abs(keep) < 1 / miterLimit {
            return n0
        }
        let miter = merged / keep
        let miterLength = simd_length(miter)
        if miterLength > miterLimit {
            return miter * (miterLimit / miterLength)
        }
        return miter
    }

    /// Width in view points after age taper. Never collapse below
    /// `minHalfWidth` while the point is still alive; expiry is alpha, not
    /// a sub-pixel needle.
    static func scaledHalfWidth(ageFade: Float, halfWidth: Float) -> Float {
        guard ageFade > 0 else { return 0 }
        return max(halfWidth * ageFade, minHalfWidth)
    }

    /// Extra slices along a long segment so a fading needle quad still
    /// rasterizes as a ribbon instead of two endpoint dots.
    static func sliceCount(length: Float, hueSteps: Int, halfWidth: Float) -> Int {
        let spacing = max(halfWidth * 4, 8)
        let lengthSteps = max(1, Int(ceil(Double(length / max(spacing, 0.0001)))))
        return max(max(1, hueSteps), lengthSteps)
    }
}

/// Low-cost centripetal Catmull-Rom evaluator for smoothing cursor trails
/// without cusps or overshoot loops.
enum TrailCurveSmoother {
    static func evalCentripetalCatmullRom(
        p0: SIMD2<Float>,
        p1: SIMD2<Float>,
        p2: SIMD2<Float>,
        p3: SIMD2<Float>,
        u: Float
    ) -> SIMD2<Float> {
        let clampedU = min(max(u, 0), 1)
        if clampedU <= 0 { return p1 }
        if clampedU >= 1 { return p2 }

        let q0 = simd_length_squared(p1 - p0) < 0.0001 ? (p1 + (p1 - p2)) : p0
        let q3 = simd_length_squared(p3 - p2) < 0.0001 ? (p2 + (p2 - p1)) : p3

        let d01 = pow(max(simd_length_squared(p1 - q0), 1e-6), 0.25)
        let d12 = pow(max(simd_length_squared(p2 - p1), 1e-6), 0.25)
        let d23 = pow(max(simd_length_squared(q3 - p2), 1e-6), 0.25)

        let t0: Float = 0
        let t1 = t0 + d01
        let t2 = t1 + d12
        let t3 = t2 + d23
        let t = t1 + (t2 - t1) * clampedU

        let a1 = ((t1 - t) / d01) * q0 + ((t - t0) / d01) * p1
        let a2 = ((t2 - t) / d12) * p1 + ((t - t1) / d12) * p2
        let a3 = ((t3 - t) / d23) * p2 + ((t - t2) / d23) * q3

        let b1 = ((t2 - t) / (t2 - t0)) * a1 + ((t - t0) / (t2 - t0)) * a2
        let b2 = ((t3 - t) / (t3 - t1)) * a2 + ((t - t1) / (t3 - t1)) * a3

        return ((t2 - t) / d12) * b1 + ((t - t1) / d12) * b2
    }

    static func adaptiveSubdivisions(
        p0: SIMD2<Float>,
        p1: SIMD2<Float>,
        p2: SIMD2<Float>,
        p3: SIMD2<Float>
    ) -> Int {
        let segLen = simd_distance(p1, p2)
        guard segLen >= 3.0 else { return 1 }

        let d12 = (p2 - p1) / segLen
        let d01 = TrailRibbonGeometry.segmentTangent(from: p0, to: p1) ?? d12
        let d23 = TrailRibbonGeometry.segmentTangent(from: p2, to: p3) ?? d12

        let cos1 = min(max(simd_dot(d01, d12), -1), 1)
        let cos2 = min(max(simd_dot(d12, d23), -1), 1)
        let minCos = min(cos1, cos2)
        guard minCos < 0.996 else { return 1 }

        let turnAngle = acos(minCos)
        return min(8, max(2, Int(ceil(Double(turnAngle / 0.14)))))
    }
}

struct RingVertex {
    var a: SIMD4<Float> // position.xy, localPos.xy
    var b: SIMD4<Float> // innerEdge, outerEdge, rotation, direction
    var c: SIMD4<Float> // color.rgb + dissolveThreshold
    var d: SIMD4<Float> // coverageOpacity, uvMin, uvSpan, 0

    init(
        position: SIMD2<Float>,
        localPos: SIMD2<Float>,
        innerEdge: Float,
        outerEdge: Float,
        rotation: Float,
        direction: Float,
        color: SIMD3<Float>,
        dissolveThreshold: Float,
        coverageOpacity: Float,
        uvMin: Float,
        uvSpan: Float
    ) {
        self.a = SIMD4(position.x, position.y, localPos.x, localPos.y)
        self.b = SIMD4(innerEdge, outerEdge, rotation, direction)
        self.c = SIMD4(color.x, color.y, color.z, dissolveThreshold)
        self.d = SIMD4(coverageOpacity, uvMin, uvSpan, 0)
    }
}

final class Renderer: NSObject, MTKViewDelegate {
    let particleSystem = ParticleSystem()

    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let sampler: MTLSamplerState

    private let sceneDiskPipeline: MTLRenderPipelineState
    private let sceneRingPipeline: MTLRenderPipelineState
    private let sceneTrailPipeline: MTLRenderPipelineState
    private let diskPipeline: MTLRenderPipelineState
    private let ringPipeline: MTLRenderPipelineState
    private let trailPipeline: MTLRenderPipelineState
    private let trianglePipeline: MTLRenderPipelineState
    private let svgPipeline: MTLRenderPipelineState
    private let glyphPipeline: MTLRenderPipelineState
    private let bloomAddPipeline: MTLRenderPipelineState
    private let prefilterPipeline: MTLComputePipelineState
    private let downsamplePipeline: MTLComputePipelineState
    private let upsamplePipeline: MTLComputePipelineState
    private let bloomPixelFormat: MTLPixelFormat
    let bloomEnabled: Bool
    /// BA_BLOOM_DEBUG_VIEW=1 shows only the bloom pyramid (no core), to
    /// verify the glow itself is being generated.
    let bloomDebugView: Bool
    var debugBloomLevels: Int { bloomLevelCount }
    var debugBloomSampleScale: Float { bloomSampleScale }
    var debugBloomIntensityFactor: Float {
        Float(Foundation.exp(Double(settings.bloomStrength) / 10.0 * 0.6931471805599453) - 1.0)
    }
    /// Timestamp (CACurrentMediaTime) of the last successful draw callback.
    /// AppDelegate's watchdog uses this to detect a stalled display link.
    private(set) var lastDrawTime: TimeInterval = 0
    /// True while the previous frame's command buffer is still executing on
    /// the GPU. Starting another frame then risks blocking the main thread in
    /// `view.currentDrawable` (CAMetalLayer waits up to ~1s for a free
    /// drawable when the pool is exhausted) — which freezes sampling and lets
    /// the trail head lag the cursor. Callers skip the frame instead.
    private let inFlightLock = NSLock()
    private var _isFrameInFlight = false
    var isFrameInFlight: Bool {
        inFlightLock.lock()
        defer { inFlightLock.unlock() }
        return _isFrameInFlight
    }

    private func setFrameInFlight(_ inFlight: Bool) {
        inFlightLock.lock()
        _isFrameInFlight = inFlight
        inFlightLock.unlock()
    }
    /// Fraction of NATIVE pixels the bloom/scene textures render at. The
    /// core particles are ALWAYS drawn at full drawable resolution (the
    /// bloom-add pass takes its glow solely from the pyramid texture), so
    /// this only ever softens the halo — the one thing that tolerates it.
    /// Default 0.5 ("bloom is soft"); the app drops it to 0.25 under GPU
    /// pressure. Changing it re-runs updateProjection via
    /// `refreshBloomResolution()`.
    var bloomResolutionScale: CGFloat = 0.5

    struct ButtonColorCache {
        var isCustom = false
        var mode: ClickOverrideColorMode = .original
        var start = SIMD3<Float>(repeating: 255)
        var end = SIMD3<Float>(repeating: 255)
        var hueOffset: Float = 0
        var saturationOffset: Float = 0
        var valueOffset: Float = 0
        var offsetApplyToParticles = false
        var offsetApplyToTrail = false

        static func from(_ config: ClickButtonColorConfig) -> ButtonColorCache {
            ButtonColorCache(
                isCustom: config.isCustomColor,
                mode: config.resolvedMode,
                start: ColorHex.bytes255(config.color),
                end: ColorHex.bytes255(config.colorEnd),
                hueOffset: config.hueOffset,
                saturationOffset: config.saturationOffset,
                valueOffset: config.valueOffset,
                offsetApplyToParticles: config.offsetApplyToParticles,
                offsetApplyToTrail: config.offsetApplyToTrail
            )
        }
    }

    private struct ColorCache {
        var trailMode: TrailColorMode = .original
        var trailIsSampled = false
        var trailIsRandomHue = false
        var trailStart = SIMD3<Float>(repeating: 255)
        var trailEnd = SIMD3<Float>(repeating: 255)

        var glowMode: TrailColorMode = .original
        var glowIsSampled = false
        var glowIsRandomHue = false
        var glowStart = SIMD3<Float>(repeating: 255)
        var glowEnd = SIMD3<Float>(repeating: 255)

        var diskMode: TrailColorMode = .original
        var diskIsSampled = false
        var diskStart = SIMD3<Float>(repeating: 255)
        var diskEnd = SIMD3<Float>(repeating: 255)

        var ringMode: TrailColorMode = .original
        var ringIsSampled = false
        var ringStart = SIMD3<Float>(repeating: 255)
        var ringEnd = SIMD3<Float>(repeating: 255)

        var particleIsGradient = false
        var particleStart = SIMD3<Float>(repeating: 255)
        var particleEnd = SIMD3<Float>(repeating: 255)

        var typingMode: TrailColorMode = .original
        var typingIsSampled = false
        var typingStart = SIMD3<Float>(repeating: 255)
        var typingEnd = SIMD3<Float>(repeating: 255)

        var typingDiskMode: TrailColorMode = .original
        var typingDiskIsSampled = false
        var typingDiskStart = SIMD3<Float>(repeating: 255)
        var typingDiskEnd = SIMD3<Float>(repeating: 255)

        var typingRingMode: TrailColorMode = .original
        var typingRingIsSampled = false
        var typingRingStart = SIMD3<Float>(repeating: 255)
        var typingRingEnd = SIMD3<Float>(repeating: 255)

        let originalTrailBytes: SIMD3<Float> = BAEval.color(BAEffect.trail.gradient, 0.98)
        var bloomInner: SIMD3<Float> = EffectColoring.originalBloomInner
        var bloomOuter: SIMD3<Float> = EffectColoring.originalBloomInner
        var bloomTintMix: Float = EffectColoring.bloomMix
        var rightClick = ButtonColorCache()
        var middleClick = ButtonColorCache()
        var globalHueOffset: Float = 0
        var globalSaturationOffset: Float = 0
        var globalValueOffset: Float = 0
        var hasGlobalColorOffset = false
    }

    private struct CachedThemeAsset {
        let texture: MTLTexture
        let sizeMultiplier: Float
        let rotationRadians: Float
    }

    private let circleTexture: MTLTexture
    private let ringTexture: MTLTexture
    private let triangleTexture: MTLTexture
    private let trailTexture: MTLTexture
    private var themeTextures: [String: MTLTexture] = [:]
    private var usableThemeLookup: [String: CachedThemeAsset] = [:]
    private let glyphCache: GlyphTextureCache
    private var glyphFontSignature: (name: String, style: String, size: Float) = ("", "", 0)
    private var glyphVertices: [String: [TexturedVertex]] = [:]
    private var glyphTextures: [String: MTLTexture] = [:]
    private var backingScale: CGFloat = 2.0
    private var colorCache = ColorCache()

    // Reusable per-frame scratch arrays to avoid heap allocations in draw(in:).
    private var diskVertices: [TexturedVertex] = []
    private var ringVertices: [RingVertex] = []
    private var triangleVertices: [TexturedVertex] = []
    private var svgVertices: [String: [TexturedVertex]] = [:]
    private var trailVertices: [TexturedVertex] = []
    private var sceneDiskVertices: [TexturedVertex] = []
    private var sceneRingVertices: [RingVertex] = []
    private var sceneTrailVertices: [TexturedVertex] = []
    private var trailDistances: [Float] = []
    private var trailLengths: [Float] = []
    private var trailTangents: [SIMD2<Float>?] = []
    private var trailFades: [Float] = []
    private var trailColors: [SIMD3<Float>] = []
    private var trailOffsets: [SIMD2<Float>] = []
    private var trailSlices: [TrailSlice] = []
    private var rawTrailPositions: [SIMD2<Float>] = []
    private var rawTrailHueSteps: [Int] = []
    private var smoothedAnchorIndices: [Int] = []
    private var smoothedPositions: [SIMD2<Float>] = []
    private var smoothedFades: [Float] = []
    private var smoothedColors: [SIMD3<Float>] = []
    private var smoothedHueSteps: [Int] = []

    // 2-slot reusable Metal vertex staging buffers for draws > 4096 bytes.
    private var stagingBuffers: [MTLBuffer?] = [nil, nil]
    private var stagingSlot = 0
    private var stagingOffset = 0

    private var hdrSceneTexture: MTLTexture?
    private var bloomDownTextures: [MTLTexture] = []
    private var bloomUpTextures: [MTLTexture] = []
    private var bloomLevelCount: Int = 4
    private var bloomSampleScale: Float = 1.0
    private var lastBloomLevels: Int = 16
    private var lastBloomDiffusion: Float = 7.0
    private var sceneSize: CGSize = .zero
    // Reused render pass descriptors (set per pass every frame) to avoid
    // per-frame allocation churn.
    private let scenePassDescriptor = MTLRenderPassDescriptor()
    private let screenPassDescriptor = MTLRenderPassDescriptor()
    private weak var currentView: MTKView?
    private(set) var settings: FXSettings

    private var viewportSize = SIMD2<Float>(1, 1)
    private var scale: Float = 1

    init?(view: MTKView) {
        guard let device = MTLCreateSystemDefaultDevice(),
              let commandQueue = device.makeCommandQueue() else {
            dlog("[renderer] failed to create Metal device or command queue")
            return nil
        }
        guard let library = try? device.makeLibrary(source: ShaderSource.source, options: nil) else {
            dlog("[renderer] FAILED to compile Metal shaders")
            return nil
        }
        guard let texturedVertex = library.makeFunction(name: "textured_vertex"),
              let ringVertex = library.makeFunction(name: "ring_vertex"),
              let diskFragment = library.makeFunction(name: "disk_fragment"),
              let ringFragment = library.makeFunction(name: "ring_fragment"),
              let triangleFragment = library.makeFunction(name: "triangle_fragment"),
              let svgFragment = library.makeFunction(name: "svg_fragment"),
              let glyphFragment = library.makeFunction(name: "glyph_fragment"),
              let trailFragment = library.makeFunction(name: "trail_fragment"),
              let trailSceneFragment = library.makeFunction(name: "trail_scene_fragment"),
              let diskSceneFragment = library.makeFunction(name: "disk_scene_fragment"),
              let ringSceneFragment = library.makeFunction(name: "ring_scene_fragment"),
              let prefilterKernel = library.makeFunction(name: "prefilter_kernel"),
              let downsampleKernel = library.makeFunction(name: "downsample_kernel"),
              let upsampleKernel = library.makeFunction(name: "upsample_kernel"),
              let bloomQuadVertex = library.makeFunction(name: "bloom_quad_vertex"),
              let bloomAddFragment = library.makeFunction(name: "bloom_add_fragment") else {
            return nil
        }

        self.device = device
        self.commandQueue = commandQueue
        self.glyphCache = GlyphTextureCache(device: device)
        self.bloomPixelFormat = (device.supportsFamily(.apple3) || device.supportsFamily(.mac2))
            ? .rg11b10Float
            : .rgba16Float
        // Bloom now works, default ON; disable with BA_DISABLE_BLOOM=1.
        self.bloomEnabled = getenv("BA_DISABLE_BLOOM") == nil
        self.bloomDebugView = getenv("BA_BLOOM_DEBUG_VIEW") != nil
        self.settings = FXSettings.load()
        dlog("[renderer] bloomEnabled=\(self.bloomEnabled) settings=disk\(settings.diskScale) ring\(settings.ringScale)")

        let samplerDescriptor = MTLSamplerDescriptor()
        samplerDescriptor.minFilter = .linear
        samplerDescriptor.magFilter = .linear
        samplerDescriptor.sAddressMode = .clampToEdge
        samplerDescriptor.tAddressMode = .clampToEdge
        guard let sampler = device.makeSamplerState(descriptor: samplerDescriptor) else {
            return nil
        }
        self.sampler = sampler

        // Load the original game-derived textures from the web project.
        guard let circle = Renderer.loadTexture(device: device, name: "circle", ext: "rgba", width: 512, height: 512, pixelFormat: .rgba8Unorm_srgb),
              let ring = Renderer.loadTexture(device: device, name: "ring", ext: "raw", width: 256, height: 128, pixelFormat: .r8Unorm),
              let triangle = Renderer.loadTexture(device: device, name: "triangle", ext: "rgba", width: 256, height: 128, pixelFormat: .rgba8Unorm_srgb),
              let trail = Renderer.loadTexture(device: device, name: "trail", ext: "rgba", width: 512, height: 512, pixelFormat: .rgba8Unorm_srgb) else {
            return nil
        }
        self.circleTexture = circle
        self.ringTexture = ring
        self.triangleTexture = triangle
        self.trailTexture = trail

        do {
            // Scene (HDR bloom targets) render to rg11b10Float (half the bandwidth of rgba16Float).
            self.sceneDiskPipeline = try Renderer.makePipeline(
                device: device,
                vertexFunction: texturedVertex,
                fragmentFunction: diskSceneFragment,
                pixelFormat: bloomPixelFormat
            )
            self.sceneRingPipeline = try Renderer.makePipeline(
                device: device,
                vertexFunction: ringVertex,
                fragmentFunction: ringSceneFragment,
                pixelFormat: bloomPixelFormat
            )
            self.sceneTrailPipeline = try Renderer.makePipeline(
                device: device,
                vertexFunction: texturedVertex,
                fragmentFunction: trailSceneFragment,
                pixelFormat: bloomPixelFormat
            )
            // Fallback (no bloom targets) pipelines target the window directly.
            // The disk is AlphaBlend_Add in the original -> over-blend, so the
            // central circle blends over the desktop instead of pure-add.
            self.diskPipeline = try Renderer.makeOverPipeline(
                device: device,
                vertexFunction: texturedVertex,
                fragmentFunction: diskFragment,
                pixelFormat: view.colorPixelFormat
            )
            self.ringPipeline = try Renderer.makePipeline(
                device: device,
                vertexFunction: ringVertex,
                fragmentFunction: ringFragment,
                pixelFormat: view.colorPixelFormat
            )
            self.trailPipeline = try Renderer.makePipeline(
                device: device,
                vertexFunction: texturedVertex,
                fragmentFunction: trailFragment,
                pixelFormat: view.colorPixelFormat
            )
            // Triangle shards and the final composite target the window.
            self.trianglePipeline = try Renderer.makePipeline(
                device: device,
                vertexFunction: texturedVertex,
                fragmentFunction: triangleFragment,
                pixelFormat: view.colorPixelFormat
            )
            self.svgPipeline = try Renderer.makePipeline(
                device: device,
                vertexFunction: texturedVertex,
                fragmentFunction: svgFragment,
                pixelFormat: view.colorPixelFormat
            )
            self.glyphPipeline = try Renderer.makeOverPipeline(
                device: device,
                vertexFunction: texturedVertex,
                fragmentFunction: glyphFragment,
                pixelFormat: view.colorPixelFormat
            )
            self.bloomAddPipeline = try Renderer.makeOverPipeline(
                device: device,
                vertexFunction: bloomQuadVertex,
                fragmentFunction: bloomAddFragment,
                pixelFormat: view.colorPixelFormat
            )
            self.prefilterPipeline = try device.makeComputePipelineState(function: prefilterKernel)
            self.downsamplePipeline = try device.makeComputePipelineState(function: downsampleKernel)
            self.upsamplePipeline = try device.makeComputePipelineState(function: upsampleKernel)
        } catch {
            return nil
        }

        super.init()

        view.device = device
        view.delegate = self
        currentView = view
        updateProjection(view: view)
        refreshColorCache()
        syncParticleSettings()
        syncThemeTextures()
    }

    // MARK: - MTKViewDelegate

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        updateProjection(view: view)
    }

    /// Re-evaluate bloom texture sizes after `bloomResolutionScale` changed.
    /// Cheap no-op when the computed size is unchanged (updateProjection
    /// early-returns on matching dimensions).
    func refreshBloomResolution() {
        guard let view = currentView else { return }
        updateProjection(view: view)
    }

    /// Apply a new settings snapshot (from the management panel) immediately —
    /// no file reload. Rebuilds the bloom pyramid when its params changed.
    func applySettings(_ newSettings: FXSettings) {
        if newSettings.bloomLevels != lastBloomLevels ||
            newSettings.bloomDiffusion != lastBloomDiffusion {
            lastBloomLevels = newSettings.bloomLevels
            lastBloomDiffusion = newSettings.bloomDiffusion
            sceneSize = .zero
            if let view = currentView {
                updateProjection(view: view)
            }
        }
        settings = newSettings
        refreshColorCache()
        syncParticleSettings()
        syncThemeTextures()
    }

    private func refreshColorCache() {
        var cache = ColorCache()
        cache.trailMode = TrailColorMode(rawValue: settings.trailColorMode) ?? .original
        cache.trailIsSampled = EffectColoring.isSampledMode(settings.trailColorMode)
        cache.trailIsRandomHue = EffectColoring.isRandomHueMode(settings.trailColorMode)
        cache.trailStart = ColorHex.bytes255(settings.trailColor)
        cache.trailEnd = ColorHex.bytes255(settings.trailColorEnd)

        cache.glowMode = TrailColorMode(rawValue: settings.glowColorMode) ?? .original
        cache.glowIsSampled = EffectColoring.isSampledMode(settings.glowColorMode)
        cache.glowIsRandomHue = EffectColoring.isRandomHueMode(settings.glowColorMode)
        cache.glowStart = ColorHex.bytes255(settings.glowColor)
        cache.glowEnd = ColorHex.bytes255(settings.glowColorEnd)

        cache.diskMode = TrailColorMode(rawValue: settings.diskColorMode) ?? .original
        cache.diskIsSampled = EffectColoring.isSampledMode(settings.diskColorMode)
        cache.diskStart = ColorHex.bytes255(settings.diskColor)
        cache.diskEnd = ColorHex.bytes255(settings.diskColorEnd)

        cache.ringMode = TrailColorMode(rawValue: settings.ringColorMode) ?? .original
        cache.ringIsSampled = EffectColoring.isSampledMode(settings.ringColorMode)
        cache.ringStart = ColorHex.bytes255(settings.ringColor)
        cache.ringEnd = ColorHex.bytes255(settings.ringColorEnd)

        cache.particleIsGradient = settings.particleColorMode == ParticleColorMode.gradient.rawValue
        cache.particleStart = ColorHex.bytes255(settings.particleColor)
        cache.particleEnd = ColorHex.bytes255(settings.particleColorEnd)

        cache.typingMode = TrailColorMode(rawValue: settings.typingColorMode) ?? .original
        cache.typingIsSampled = EffectColoring.isSampledMode(settings.typingColorMode)
        cache.typingStart = ColorHex.bytes255(settings.typingColor)
        cache.typingEnd = ColorHex.bytes255(settings.typingColorEnd)

        cache.typingDiskMode = TrailColorMode(rawValue: settings.typingDiskColorMode) ?? .original
        cache.typingDiskIsSampled = EffectColoring.isSampledMode(settings.typingDiskColorMode)
        cache.typingDiskStart = ColorHex.bytes255(settings.typingDiskColor)
        cache.typingDiskEnd = ColorHex.bytes255(settings.typingDiskColorEnd)

        cache.typingRingMode = TrailColorMode(rawValue: settings.typingRingColorMode) ?? .original
        cache.typingRingIsSampled = EffectColoring.isSampledMode(settings.typingRingColorMode)
        cache.typingRingStart = ColorHex.bytes255(settings.typingRingColor)
        cache.typingRingEnd = ColorHex.bytes255(settings.typingRingColorEnd)

        let tints = EffectColoring.bloomTints(
            mode: settings.glowColorMode,
            startHex: settings.glowColor,
            endHex: settings.glowColorEnd
        )
        let hOffset = settings.globalHueOffset
        let sOffset = settings.globalSaturationOffset
        let vOffset = settings.globalValueOffset
        let hasGlobalOffset = abs(hOffset) > 0.0001 || abs(sOffset) > 0.0001 || abs(vOffset) > 0.0001
        cache.globalHueOffset = hOffset
        cache.globalSaturationOffset = sOffset
        cache.globalValueOffset = vOffset
        cache.hasGlobalColorOffset = hasGlobalOffset
        if hasGlobalOffset {
            cache.bloomInner = Renderer.applyGlobalColorOffset(
                tints.inner * 255,
                hueOffset: hOffset,
                saturationOffset: sOffset,
                valueOffset: vOffset
            ) / 255
            cache.bloomOuter = Renderer.applyGlobalColorOffset(
                tints.outer * 255,
                hueOffset: hOffset,
                saturationOffset: sOffset,
                valueOffset: vOffset
            ) / 255
        } else {
            cache.bloomInner = tints.inner
            cache.bloomOuter = tints.outer
        }
        cache.bloomTintMix = EffectColoring.bloomTintMix(mode: settings.glowColorMode)
        cache.rightClick = ButtonColorCache.from(settings.rightClickColor)
        cache.middleClick = ButtonColorCache.from(settings.middleClickColor)
        colorCache = cache
    }

    private func syncParticleSettings() {
        particleSystem.ringScale = settings.ringScale
        particleSystem.shardScale = settings.shardScale
        particleSystem.themeAssets = settings.themeAssets
        particleSystem.shardFlickerEnabled = settings.shardFlickerEnabled
        particleSystem.particleColorMode = settings.particleColorMode
        particleSystem.particleColorHex = settings.particleColor
        particleSystem.particlePalette = settings.particlePalette
        particleSystem.trailColorMode = settings.trailColorMode
        particleSystem.trailPalette = settings.trailPalette
        particleSystem.glowColorMode = settings.glowColorMode
        particleSystem.glowPalette = settings.glowPalette
        particleSystem.diskColorMode = settings.diskColorMode
        particleSystem.diskPalette = settings.diskPalette
        particleSystem.ringColorMode = settings.ringColorMode
        particleSystem.ringPalette = settings.ringPalette
        particleSystem.trailHueSaturation = settings.trailHueSaturation
        particleSystem.trailHueValue = settings.trailHueValue
        particleSystem.trailHueStride = settings.trailHueStride
        particleSystem.glowHueSaturation = settings.glowHueSaturation
        particleSystem.glowHueValue = settings.glowHueValue
        particleSystem.glowHueStride = settings.glowHueStride
        particleSystem.diskHueSaturation = settings.diskHueSaturation
        particleSystem.diskHueValue = settings.diskHueValue
        particleSystem.ringHueSaturation = settings.ringHueSaturation
        particleSystem.ringHueValue = settings.ringHueValue
        particleSystem.particleHueSaturation = settings.particleHueSaturation
        particleSystem.particleHueValue = settings.particleHueValue
        particleSystem.diskLifetimeMs = Double(settings.diskLifetimeMs)
        particleSystem.ringLifetimeMs = Double(settings.ringLifetimeMs)
        particleSystem.clickShardLifetimeMs = Double(settings.clickShardLifetimeMs)
        particleSystem.clickShardSpreadScale = settings.clickShardSpreadScale
        particleSystem.holdParticlesEnabled = settings.holdParticlesEnabled
        particleSystem.holdParticlesRate = settings.holdParticlesRate
        particleSystem.rightClickColor = settings.rightClickColor
        particleSystem.middleClickColor = settings.middleClickColor
        particleSystem.typingPopMode = settings.typingPopMode
        particleSystem.typingParticlesEnabled = settings.typingParticlesEnabled
        particleSystem.typingDiskEnabled = settings.typingDiskEnabled
        particleSystem.typingRingEnabled = settings.typingRingEnabled
        particleSystem.typingBurstCount = settings.typingBurstCount
        particleSystem.typingSpreadScale = settings.typingSpreadScale
        particleSystem.typingLifetimeMs = Double(settings.typingLifetimeMs)
        particleSystem.typingPopDistance = settings.typingPopDistance
        particleSystem.typingColorMode = settings.typingColorMode
        particleSystem.typingPalette = settings.typingPalette
        particleSystem.typingHueSaturation = settings.typingHueSaturation
        particleSystem.typingHueValue = settings.typingHueValue
        particleSystem.typingDiskScale = settings.typingDiskScale
        particleSystem.typingDiskLifetimeMs = Double(settings.typingDiskLifetimeMs)
        particleSystem.typingDiskColorMode = settings.typingDiskColorMode
        particleSystem.typingDiskPalette = settings.typingDiskPalette
        particleSystem.typingDiskHueSaturation = settings.typingDiskHueSaturation
        particleSystem.typingDiskHueValue = settings.typingDiskHueValue
        particleSystem.typingRingScale = settings.typingRingScale
        particleSystem.typingRingLifetimeMs = Double(settings.typingRingLifetimeMs)
        particleSystem.typingRingColorMode = settings.typingRingColorMode
        particleSystem.typingRingPalette = settings.typingRingPalette
        particleSystem.typingRingHueSaturation = settings.typingRingHueSaturation
        particleSystem.typingRingHueValue = settings.typingRingHueValue

        let nextSignature = (settings.typingFontName, settings.typingFontStyle, settings.typingFontSize)
        if glyphFontSignature != nextSignature {
            glyphFontSignature = nextSignature
            glyphCache.clear()
            glyphTextures.removeAll(keepingCapacity: true)
        }
    }

    func draw(in view: MTKView) {
        let now = CACurrentMediaTime()
        lastDrawTime = now

        particleSystem.update(now: now)

        stagingSlot = (stagingSlot + 1) & 1
        stagingOffset = 0

        diskVertices.removeAll(keepingCapacity: true)
        ringVertices.removeAll(keepingCapacity: true)
        triangleVertices.removeAll(keepingCapacity: true)
        if !svgVertices.isEmpty {
            for idx in svgVertices.indices {
                svgVertices.values[idx].removeAll(keepingCapacity: true)
            }
        }
        if particleSystem.keyGlyphs.isEmpty {
            if !glyphVertices.isEmpty {
                glyphVertices.removeAll(keepingCapacity: false)
            }
            if !glyphTextures.isEmpty {
                glyphTextures.removeAll(keepingCapacity: false)
            }
        } else {
            for idx in glyphVertices.indices {
                glyphVertices.values[idx].removeAll(keepingCapacity: true)
            }
        }
        trailVertices.removeAll(keepingCapacity: true)

        appendDisks(to: &diskVertices, colorSource: .part)
        appendRings(to: &ringVertices, colorSource: .part)
        appendShards(triangles: &triangleVertices, svgs: &svgVertices)
        appendTrail(to: &trailVertices, now: now, source: .trail)
        appendKeyGlyphs(to: &glyphVertices, textures: &glyphTextures)

        // Skip all bloom work when nothing is on screen or bloom strength is zero.
        let hasContent = !diskVertices.isEmpty || !ringVertices.isEmpty ||
            !triangleVertices.isEmpty || !trailVertices.isEmpty ||
            svgVertices.contains(where: { !$0.value.isEmpty }) ||
            glyphVertices.contains(where: { !$0.value.isEmpty })
        let clickEmitsBloom = settings.clickBloomStrength > 0.0001 && (!diskVertices.isEmpty || !ringVertices.isEmpty)
        let trailEmitsBloom = settings.trailBloomStrength > 0.0001 && !trailVertices.isEmpty
        let hasBloomContent = bloomEnabled && settings.bloomStrength > 0.0001 && (clickEmitsBloom || trailEmitsBloom)

        let sampledGlow = colorCache.glowIsSampled
        if sampledGlow && hasBloomContent {
            sceneDiskVertices.removeAll(keepingCapacity: true)
            sceneRingVertices.removeAll(keepingCapacity: true)
            sceneTrailVertices.removeAll(keepingCapacity: true)
            if clickEmitsBloom {
                appendDisks(to: &sceneDiskVertices, colorSource: .glow)
                appendRings(to: &sceneRingVertices, colorSource: .glow)
            }
            if trailEmitsBloom {
                appendTrail(to: &sceneTrailVertices, now: now, source: .glow)
            }
        }

        guard let commandBuffer = commandQueue.makeCommandBuffer() else {
            return
        }

        var bloomRendered = false
        var finalBloomTexture: MTLTexture?
        // 1) MXFinalBloom-style multi-level bloom: 1 scene render pass + 1 compute encoder.
        if hasBloomContent,
           ensureBloomTextures(),
           let hdr = hdrSceneTexture,
           !bloomDownTextures.isEmpty {
            let scenePass = scenePassDescriptor
            scenePass.colorAttachments[0].texture = hdr
            scenePass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            scenePass.colorAttachments[0].loadAction = .clear
            scenePass.colorAttachments[0].storeAction = .store
            if let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: scenePass) {
                drawParticles(
                    disk: clickEmitsBloom ? (sampledGlow ? sceneDiskVertices : diskVertices) : [],
                    ring: clickEmitsBloom ? (sampledGlow ? sceneRingVertices : ringVertices) : [],
                    triangle: [],
                    trail: trailEmitsBloom ? (sampledGlow ? sceneTrailVertices : trailVertices) : [],
                    encoder: encoder,
                    sceneTarget: true
                )
                encoder.endEncoding()
            }

            if let compute = commandBuffer.makeComputeCommandEncoder() {
                encodeBloomCompute(hdr: hdr, encoder: compute)
                compute.endEncoding()
                finalBloomTexture = (bloomLevelCount >= 2 && !bloomUpTextures.isEmpty)
                    ? bloomUpTextures[0]
                    : bloomDownTextures[0]
                bloomRendered = finalBloomTexture != nil
            }
        }

        // 2) Draw the core effect directly to the window drawable, then add the
        //    final bloom pyramid on top over only the tight halo bounding quad.
        //    Avoid view.currentRenderPassDescriptor (which allocates depth/MS/descriptor churn).
        guard let drawable = view.currentDrawable else {
            return
        }
        let renderPassDescriptor = screenPassDescriptor
        renderPassDescriptor.colorAttachments[0].texture = drawable.texture
        renderPassDescriptor.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        renderPassDescriptor.colorAttachments[0].loadAction = .clear
        renderPassDescriptor.colorAttachments[0].storeAction = .store
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: renderPassDescriptor) else {
            return
        }

        encoder.setVertexBytes(&viewportSize, length: MemoryLayout<SIMD2<Float>>.stride, index: 1)

        // Sharp core. Skipped when empty (clear-only frame) or in BA_BLOOM_DEBUG_VIEW.
        if hasContent && !bloomDebugView {
            drawParticles(
                disk: diskVertices,
                ring: ringVertices,
                triangle: triangleVertices,
                svg: svgVertices,
                glyphs: glyphVertices,
                glyphTextures: glyphTextures,
                trail: trailVertices,
                encoder: encoder
            )
        }

        if bloomRendered,
           let finalBloom = finalBloomTexture,
           let hdrScene = hdrSceneTexture,
           populateBloomQuadNDC(includeClick: clickEmitsBloom, includeTrail: trailEmitsBloom) {
            encoder.setRenderPipelineState(bloomAddPipeline)
            encoder.setVertexBytes(&bloomQuadNDC, length: MemoryLayout<SIMD2<Float>>.stride * 6, index: 0)
            encoder.setFragmentTexture(finalBloom, index: 0)
            encoder.setFragmentTexture(hdrScene, index: 1)
            encoder.setFragmentSamplerState(sampler, index: 0)
            var bloomTexel = SIMD2<Float>(
                1.0 / Float(max(finalBloom.width, 1)),
                1.0 / Float(max(finalBloom.height, 1))
            )
            encoder.setFragmentBytes(&bloomTexel, length: MemoryLayout<SIMD2<Float>>.stride, index: 0)
            let intensityFactor = Float(Foundation.exp(Double(settings.bloomStrength) / 10.0 * 0.6931471805599453) - 1.0) * settings.bloomBoost
            var sampleScaleAndIntensity = SIMD2<Float>(bloomSampleScale, intensityFactor)
            encoder.setFragmentBytes(&sampleScaleAndIntensity, length: MemoryLayout<SIMD2<Float>>.stride, index: 1)
            var falloff = settings.bloomFalloff
            encoder.setFragmentBytes(&falloff, length: MemoryLayout<Float>.size, index: 2)
            let tints: (inner: SIMD3<Float>, outer: SIMD3<Float>)
            if colorCache.glowIsSampled,
               let glowTint = particleSystem.glowTint {
                let n = applyGlobalColorOffset(glowTint) / 255
                tints = (n, n)
            } else {
                tints = (colorCache.bloomInner, colorCache.bloomOuter)
            }
            var bloomInner = SIMD4<Float>(tints.inner.x, tints.inner.y, tints.inner.z, 0)
            var bloomOuter = SIMD4<Float>(tints.outer.x, tints.outer.y, tints.outer.z, 0)
            encoder.setFragmentBytes(&bloomInner, length: MemoryLayout<SIMD4<Float>>.stride, index: 3)
            encoder.setFragmentBytes(&bloomOuter, length: MemoryLayout<SIMD4<Float>>.stride, index: 4)
            var bloomTintMix = colorCache.bloomTintMix
            encoder.setFragmentBytes(&bloomTintMix, length: MemoryLayout<Float>.size, index: 5)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
        }

        encoder.endEncoding()

        setFrameInFlight(true)
        commandBuffer.addCompletedHandler { [weak self] _ in
            self?.setFrameInFlight(false)
        }
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    private var bloomQuadNDC: [SIMD2<Float>] = [SIMD2<Float>](repeating: .zero, count: 6)

    private func populateBloomQuadNDC(includeClick: Bool, includeTrail: Bool) -> Bool {
        var minX = Float.greatestFiniteMagnitude
        var minY = Float.greatestFiniteMagnitude
        var maxX = -Float.greatestFiniteMagnitude
        var maxY = -Float.greatestFiniteMagnitude
        var found = false

        if includeClick {
            for v in diskVertices {
                let x = v.posUV.x
                let y = v.posUV.y
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                if y > maxY { maxY = y }
                found = true
            }
            for v in ringVertices {
                let x = v.a.x
                let y = v.a.y
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                if y > maxY { maxY = y }
                found = true
            }
        }
        if includeTrail {
            for v in trailVertices {
                let x = v.posUV.x
                let y = v.posUV.y
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                if y > maxY { maxY = y }
                found = true
            }
        }
        guard found, viewportSize.x > 0, viewportSize.y > 0 else { return false }

        let bloomWidth = max(Int(sceneSize.width), 1)
        let pointsPerBloomTexel = max(viewportSize.x / Float(bloomWidth), 1.0)
        let haloMarginPt = Float(1 << min(bloomLevelCount + 1, 12)) * 2.5 * pointsPerBloomTexel + 32.0

        minX = max(0, minX - haloMarginPt)
        minY = max(0, minY - haloMarginPt)
        maxX = min(viewportSize.x, maxX + haloMarginPt)
        maxY = min(viewportSize.y, maxY + haloMarginPt)
        guard maxX > minX, maxY > minY else { return false }

        let x0 = (minX / viewportSize.x) * 2.0 - 1.0
        let x1 = (maxX / viewportSize.x) * 2.0 - 1.0
        let y0 = (minY / viewportSize.y) * 2.0 - 1.0
        let y1 = (maxY / viewportSize.y) * 2.0 - 1.0

        bloomQuadNDC[0] = SIMD2(x0, y0)
        bloomQuadNDC[1] = SIMD2(x1, y0)
        bloomQuadNDC[2] = SIMD2(x1, y1)
        bloomQuadNDC[3] = SIMD2(x0, y0)
        bloomQuadNDC[4] = SIMD2(x1, y1)
        bloomQuadNDC[5] = SIMD2(x0, y1)
        return true
    }

    private func dispatchCompute2D(
        pipeline: MTLComputePipelineState,
        width: Int,
        height: Int,
        encoder: MTLComputeCommandEncoder
    ) {
        let tgW = 8
        let tgH = 8
        let groups = MTLSize(
            width: max(1, (width + tgW - 1) / tgW),
            height: max(1, (height + tgH - 1) / tgH),
            depth: 1
        )
        encoder.setComputePipelineState(pipeline)
        encoder.dispatchThreadgroups(groups, threadsPerThreadgroup: MTLSize(width: tgW, height: tgH, depth: 1))
    }

    private func encodeBloomCompute(hdr: MTLTexture, encoder: MTLComputeCommandEncoder) {
        let down0 = bloomDownTextures[0]
        encoder.setTexture(hdr, index: 0)
        encoder.setTexture(down0, index: 1)
        encoder.setSamplerState(sampler, index: 0)
        var texels = SIMD4<Float>(
            1.0 / Float(max(hdr.width, 1)),
            1.0 / Float(max(hdr.height, 1)),
            1.0 / Float(max(down0.width, 1)),
            1.0 / Float(max(down0.height, 1))
        )
        encoder.setBytes(&texels, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
        let linearThreshold = Renderer.gammaToLinearUnit(settings.bloomThreshold)
        let knee = max(linearThreshold * 0.5, Float(0.00001))
        var thresholdVec = SIMD4<Float>(
            linearThreshold,
            linearThreshold - knee,
            knee * 2.0,
            0.25 / knee
        )
        encoder.setBytes(&thresholdVec, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)
        var clampValue: Float = 64000.0
        encoder.setBytes(&clampValue, length: MemoryLayout<Float>.size, index: 2)
        dispatchCompute2D(pipeline: prefilterPipeline, width: down0.width, height: down0.height, encoder: encoder)

        for i in 1..<bloomLevelCount {
            encoder.memoryBarrier(scope: .textures)
            let src = bloomDownTextures[i - 1]
            let dst = bloomDownTextures[i]
            encoder.setTexture(src, index: 0)
            encoder.setTexture(dst, index: 1)
            encoder.setSamplerState(sampler, index: 0)
            var dsTexels = SIMD4<Float>(
                1.0 / Float(max(src.width, 1)),
                1.0 / Float(max(src.height, 1)),
                1.0 / Float(max(dst.width, 1)),
                1.0 / Float(max(dst.height, 1))
            )
            encoder.setBytes(&dsTexels, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
            dispatchCompute2D(pipeline: downsamplePipeline, width: dst.width, height: dst.height, encoder: encoder)
        }

        if bloomLevelCount >= 2 {
            var sampleScale = bloomSampleScale
            for i in stride(from: bloomLevelCount - 2, through: 0, by: -1) {
                encoder.memoryBarrier(scope: .textures)
                let coarse = (i == bloomLevelCount - 2) ? bloomDownTextures[bloomLevelCount - 1] : bloomUpTextures[i + 1]
                let fine = bloomDownTextures[i]
                let dest = bloomUpTextures[i]
                encoder.setTexture(coarse, index: 0)
                encoder.setTexture(fine, index: 1)
                encoder.setTexture(dest, index: 2)
                encoder.setSamplerState(sampler, index: 0)
                var usTexels = SIMD4<Float>(
                    1.0 / Float(max(coarse.width, 1)),
                    1.0 / Float(max(coarse.height, 1)),
                    1.0 / Float(max(dest.width, 1)),
                    1.0 / Float(max(dest.height, 1))
                )
                encoder.setBytes(&usTexels, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
                encoder.setBytes(&sampleScale, length: MemoryLayout<Float>.size, index: 1)
                dispatchCompute2D(pipeline: upsamplePipeline, width: dest.width, height: dest.height, encoder: encoder)
            }
        }
    }

    private func drawParticles(
        disk: [TexturedVertex],
        ring: [RingVertex],
        triangle: [TexturedVertex],
        svg: [String: [TexturedVertex]] = [:],
        glyphs: [String: [TexturedVertex]] = [:],
        glyphTextures: [String: MTLTexture] = [:],
        trail: [TexturedVertex],
        encoder: MTLRenderCommandEncoder,
        sceneTarget: Bool = false
    ) {
        let diskPipeline = sceneTarget ? sceneDiskPipeline : self.diskPipeline
        let ringPipeline = sceneTarget ? sceneRingPipeline : self.ringPipeline
        let trailPipeline = sceneTarget ? sceneTrailPipeline : self.trailPipeline

        encoder.setVertexBytes(&viewportSize, length: MemoryLayout<SIMD2<Float>>.stride, index: 1)

        // Separate glow source intensity for click vs trail: the HDR scene
        // brightness controls how strongly each contributes to bloom.
        // settings.clickBrightness scales the whole click effect, but the
        // VISIBLE pass never drops below 1.0 — below that only the glow
        // fades, otherwise 0 would paint the sprites BLACK (color x 0 with
        // alpha intact) instead of the plain blue "glow off" look.
        var diskEmission = BAEffect.disk.emission * (sceneTarget ? max(settings.clickBloomStrength, 0.0) : max(settings.clickBrightness, 1.0))
        encoder.setFragmentBytes(&diskEmission, length: MemoryLayout<Float>.size, index: 2)
        drawTextured(vertices: disk, texture: circleTexture, pipeline: diskPipeline, encoder: encoder)

        var ringEmission = BAEffect.rings.hdrIntensity * (sceneTarget ? max(settings.clickBloomStrength, 0.0) : max(settings.clickBrightness, 1.0))
        encoder.setFragmentBytes(&ringEmission, length: MemoryLayout<Float>.size, index: 2)
        drawRing(vertices: ring, texture: ringTexture, pipeline: ringPipeline, encoder: encoder)

        var trailEmission = sceneTarget ? max(settings.trailBloomStrength, 0.0) : max(settings.trailBrightness, 1.0)
        encoder.setFragmentBytes(&trailEmission, length: MemoryLayout<Float>.size, index: 2)
        drawTextured(vertices: trail, texture: trailTexture, pipeline: trailPipeline, encoder: encoder)
        drawTextured(vertices: triangle, texture: triangleTexture, pipeline: trianglePipeline, encoder: encoder)
        if !sceneTarget {
            for (id, vertices) in svg {
                guard !vertices.isEmpty, let texture = usableThemeLookup[id]?.texture ?? themeTextures[id] else { continue }
                drawTextured(vertices: vertices, texture: texture, pipeline: svgPipeline, encoder: encoder)
            }
            for (key, vertices) in glyphs {
                guard !vertices.isEmpty, let texture = glyphTextures[key] else { continue }
                drawTextured(vertices: vertices, texture: texture, pipeline: glyphPipeline, encoder: encoder)
            }
        }
    }

    // MARK: - Geometry building

    private enum PartColorSource {
        case part
        case glow
    }

    private enum TrailRibbonSource {
        case trail
        case glow
    }

    static func applyGlobalColorOffset(
        _ bytes255: SIMD3<Float>,
        hueOffset: Float,
        saturationOffset: Float,
        valueOffset: Float
    ) -> SIMD3<Float> {
        guard abs(hueOffset) > 0.0001 || abs(saturationOffset) > 0.0001 || abs(valueOffset) > 0.0001 else {
            return bytes255
        }
        return EffectColoring.applyHSVOffset(
            bytes255,
            hueDegrees: hueOffset,
            saturationDelta: saturationOffset,
            valueDelta: valueOffset
        )
    }

    private func applyGlobalColorOffset(_ bytes255: SIMD3<Float>) -> SIMD3<Float> {
        guard colorCache.hasGlobalColorOffset else { return bytes255 }
        return EffectColoring.applyHSVOffset(
            bytes255,
            hueDegrees: colorCache.globalHueOffset,
            saturationDelta: colorCache.globalSaturationOffset,
            valueDelta: colorCache.globalValueOffset
        )
    }

    static func resolveButtonColor(
        button: ClickButton,
        progress: Float,
        original: SIMD3<Float>,
        leftColor: SIMD3<Float>,
        sampledTint: SIMD3<Float>?,
        cache: ButtonColorCache,
        isParticle: Bool = false
    ) -> SIMD3<Float> {
        guard button != .left, cache.isCustom else {
            return leftColor
        }
        switch cache.mode {
        case .original:
            return original
        case .solid:
            return cache.start
        case .gradient:
            let u = min(max(progress, 0), 1)
            return cache.start + (cache.end - cache.start) * u
        case .random, .randomHue:
            return sampledTint ?? original
        case .offset:
            if isParticle && !cache.offsetApplyToParticles {
                return leftColor
            }
            return EffectColoring.applyHSVOffset(
                leftColor,
                hueDegrees: cache.hueOffset,
                saturationDelta: cache.saturationOffset,
                valueDelta: cache.valueOffset
            )
        }
    }

    static func resolveTrailButtonColor(
        button: ClickButton,
        baseBytes: SIMD3<Float>,
        cache: ButtonColorCache
    ) -> SIMD3<Float> {
        guard button != .left,
              cache.isCustom,
              cache.mode == .offset,
              cache.offsetApplyToTrail else {
            return baseBytes
        }
        return EffectColoring.applyHSVOffset(
            baseBytes,
            hueDegrees: cache.hueOffset,
            saturationDelta: cache.saturationOffset,
            valueDelta: cache.valueOffset
        )
    }

    private func buttonColorCache(for button: ClickButton) -> ButtonColorCache {
        switch button {
        case .left:
            return ButtonColorCache()
        case .right:
            return colorCache.rightClick
        case .middle:
            return colorCache.middleClick
        }
    }

    private func appendDisks(to vertices: inout [TexturedVertex], colorSource: PartColorSource) {
        for burst in particleSystem.bursts {
            guard burst.showDisk else { continue }
            let lifetimeMs = burst.isTyping ? particleSystem.typingDiskLifetimeMs : particleSystem.diskLifetimeMs
            let progress = Float(burst.ageMs / max(lifetimeMs, 1))
            guard progress >= 0, progress < 1 else { continue }

            let alpha = BAEval.number(BAEffect.disk.alphaKeys, progress)
            guard alpha > 0.01 else { continue }

            // disk.radius is a radius in px; the sprite size is the full width (2r) so
            // the disk matches the arcs' radius (both ~0.12 world units).
            let diskScale = burst.isTyping ? settings.typingDiskScale : settings.diskScale
            let diskOpacity = burst.isTyping ? settings.typingDiskOpacity : settings.clickDiskOpacity
            let size = BAEffect.disk.radius * 2 * diskScale * BAEval.hermite(BAEffect.disk.sizeKeys, progress) * scale
            let original = BAEval.color(BAEffect.disk.colorKeys, progress)
            let isSampled = burst.isTyping ? colorCache.typingDiskIsSampled : colorCache.diskIsSampled
            let mode = burst.isTyping ? colorCache.typingDiskMode : colorCache.diskMode
            let startColor = burst.isTyping ? colorCache.typingDiskStart : colorCache.diskStart
            let endColor = burst.isTyping ? colorCache.typingDiskEnd : colorCache.diskEnd
            let leftColor: SIMD3<Float>
            if colorSource == .glow, let tint = burst.glowTint {
                leftColor = tint
            } else if isSampled, let tint = burst.diskTint {
                leftColor = tint
            } else {
                leftColor = Renderer.cachedPartColor(
                    mode: mode,
                    start: startColor,
                    end: endColor,
                    original: original,
                    t: progress
                )
            }
            let color = applyGlobalColorOffset(
                Renderer.resolveButtonColor(
                    button: burst.button,
                    progress: progress,
                    original: original,
                    leftColor: leftColor,
                    sampledTint: colorSource == .glow ? burst.glowTint : burst.diskTint,
                    cache: buttonColorCache(for: burst.button)
                )
            )
            let material = Renderer.linearEnergy(color, intensity: BAEffect.disk.emission)
            appendTexturedSprite(
                center: burst.position,
                size: size,
                angle: burst.diskRotation,
                uvMin: SIMD2(0, 0),
                uvMax: SIMD2(1, 1),
                color: material,
                particleAlpha: alpha * diskOpacity,
                to: &vertices
            )
        }
    }

    private func appendRings(to vertices: inout [RingVertex], colorSource: PartColorSource) {
        for burst in particleSystem.bursts {
            guard burst.showRings, !burst.rings.isEmpty else { continue }
            let lifetimeMs = burst.isTyping ? particleSystem.typingRingLifetimeMs : particleSystem.ringLifetimeMs
            let progress = Float(burst.ageMs / max(lifetimeMs, 1))
            guard progress >= 0, progress < 1 else { continue }

            let sizeFactor = BAEval.hermite(BAEffect.rings.sizeKeys, progress)
            // Original Custom1.x dissolve is a linear key curve (1 -> 0 -> 1).
            let dissolve = BAEval.number(BAEffect.rings.dissolveKeys, progress)
            let original = BAEval.color(BAEffect.rings.colorKeys, progress)
            let isSampled = burst.isTyping ? colorCache.typingRingIsSampled : colorCache.ringIsSampled
            let mode = burst.isTyping ? colorCache.typingRingMode : colorCache.ringMode
            let startColor = burst.isTyping ? colorCache.typingRingStart : colorCache.ringStart
            let endColor = burst.isTyping ? colorCache.typingRingEnd : colorCache.ringEnd
            let leftColor: SIMD3<Float>
            if colorSource == .glow, let tint = burst.glowTint {
                leftColor = tint
            } else if isSampled, let tint = burst.ringTint {
                leftColor = tint
            } else {
                leftColor = Renderer.cachedPartColor(
                    mode: mode,
                    start: startColor,
                    end: endColor,
                    original: original,
                    t: progress
                )
            }
            let color = applyGlobalColorOffset(
                Renderer.resolveButtonColor(
                    button: burst.button,
                    progress: progress,
                    original: original,
                    leftColor: leftColor,
                    sampledTint: colorSource == .glow ? burst.glowTint : burst.ringTint,
                    cache: buttonColorCache(for: burst.button)
                )
            )
            let material = Renderer.linearEnergy(color, intensity: BAEffect.rings.hdrIntensity)

            let widthMultiplier = BAEval.lerp(BAEffect.rings.widthStart, BAEffect.rings.widthEnd, progress)

            for ring in burst.rings {
                let outerRadius = ring.radius * sizeFactor
                let width = outerRadius * BAEffect.rings.bandToOuterRadius * widthMultiplier
                let radius = outerRadius - width * 0.5
                appendRingGeometry(
                    center: burst.position,
                    radius: radius,
                    width: width,
                    rotation: ring.rotation,
                    color: material,
                    dissolveThreshold: dissolve,
                    coverageOpacity: 1,
                    to: &vertices
                )
            }
        }
    }

    private func appendShards(triangles: inout [TexturedVertex], svgs: inout [String: [TexturedVertex]]) {
        for shard in particleSystem.shards {
            let progress = Float(shard.ageMs / shard.lifetimeMs)
            guard progress >= 0, progress < 1 else { continue }

            let alpha = EffectColoring.shardAlpha(
                progress: progress,
                flicker: settings.shardFlickerEnabled,
                duration: settings.shardFlickerDuration,
                frequency: settings.shardFlickerFrequency
            )
            guard alpha > 0.01 else { continue }

            let baseSize = ParticleSystem.shardDrawSize(
                spawnedSize: shard.size,
                progress: progress,
                triangleScale: settings.triangleScale
            )
            let cachedTheme = shard.themeId.flatMap { usableThemeLookup[$0] }
            let size = baseSize * (cachedTheme?.sizeMultiplier ?? 1)
            guard size > 0.5 else { continue }

            let original = BAEval.color(BAEffect.shards.colorKeys, progress)
            let leftColor: SIMD3<Float>
            if colorCache.particleIsGradient {
                leftColor = Renderer.cachedPartColor(
                    mode: .gradient,
                    start: colorCache.particleStart,
                    end: colorCache.particleEnd,
                    original: original,
                    t: Float(progress)
                )
            } else {
                leftColor = shard.tint ?? original
            }
            let color = applyGlobalColorOffset(
                Renderer.resolveButtonColor(
                    button: shard.button,
                    progress: progress,
                    original: original,
                    leftColor: leftColor,
                    sampledTint: shard.tint,
                    cache: buttonColorCache(for: shard.button),
                    isParticle: true
                )
            )
            let material = Renderer.linearEnergy(color, intensity: BAEffect.shards.hdrIntensity) * BAEffect.shards.startColor * max(settings.clickBrightness, 1.0)
            if let cachedTheme, let id = shard.themeId {
                appendTexturedSprite(
                    center: shard.position,
                    size: size,
                    angle: cachedTheme.rotationRadians,
                    uvMin: SIMD2(0, 0),
                    uvMax: SIMD2(1, 1),
                    color: material,
                    particleAlpha: alpha * settings.triangleOpacity,
                    to: &svgs[id, default: []]
                )
                continue
            }
            // Original FX_TEX_Triangle_02_1 is a 2x1 atlas: left frame is the
            // base triangle, right frame is its vertical flip.
            let frame = shard.textureFrame % 2
            let uMin = Float(frame) * 0.5
            let uMax = uMin + 0.5
            appendTexturedSprite(
                center: shard.position,
                size: size,
                angle: 0,
                uvMin: SIMD2<Float>(uMin, 0),
                uvMax: SIMD2<Float>(uMax, 1),
                color: material,
                particleAlpha: alpha * settings.triangleOpacity,
                to: &triangles
            )
        }
    }

    private func syncThemeTextures() {
        let ids = Set(settings.themeAssets.map(\.id))
        for id in themeTextures.keys where !ids.contains(id) {
            themeTextures.removeValue(forKey: id)
        }
        usableThemeLookup.removeAll(keepingCapacity: true)
        for asset in settings.themeAssets {
            var texture = themeTextures[asset.id]
            if texture == nil {
                let url = ThemeLibrary.fileURL(for: asset)
                if let rasterized = SVGRasterizer.makeTexture(device: device, url: url) {
                    themeTextures[asset.id] = rasterized
                    texture = rasterized
                } else {
                    dlog("[theme] rasterize failed: \(asset.displayName)")
                }
            }
            if asset.enabled, let texture, usableThemeLookup[asset.id] == nil {
                usableThemeLookup[asset.id] = CachedThemeAsset(
                    texture: texture,
                    sizeMultiplier: max(asset.sizePercent, 0) / 100,
                    rotationRadians: asset.rotationDegrees * .pi / 180
                )
            }
        }
    }

    private struct TrailSlice {
        var left: SIMD2<Float>
        var right: SIMD2<Float>
        var center: SIMD2<Float>
        var tangent: SIMD2<Float>
        var color: SIMD3<Float>
        var u: Float
        var alpha: Float
    }

    private func appendTrail(to vertices: inout [TexturedVertex], now: Double, source: TrailRibbonSource) {
        let points = particleSystem.trail
        guard points.count >= 2 else { return }
        let lifetime = BAEffect.trail.lifetimeSec
        let style = trailRibbonStyle(source)
        let halfWidth = BAEffect.trail.width * settings.trailScale * scale * 0.5

        trailFades.removeAll(keepingCapacity: true)
        trailColors.removeAll(keepingCapacity: true)
        trailFades.reserveCapacity(points.count)
        trailColors.reserveCapacity(points.count)
        for point in points {
            let age = max(0, min(1, (now - point.time) / lifetime))
            let ageF = Float(age)
            trailFades.append(max(1 - ageF, 0))
            let tint = source == .trail ? point.tint : point.glowTint
            let baseBytes = trailBytes(age01: ageF, tint: tint, style: style)
            trailColors.append(applyGlobalColorOffset(trailPointColor(point: point, baseBytes: baseBytes)))
        }

        if settings.trailSmoothingEnabled && points.count >= 3 {
            smoothedAnchorIndices.removeAll(keepingCapacity: true)
            smoothedAnchorIndices.reserveCapacity(points.count)
            smoothedAnchorIndices.append(0)
            if points.count > 2 {
                for i in 1..<(points.count - 1) {
                    let pt = points[i]
                    guard pt.isSample else { continue }
                    let prevAnchorIdx = smoothedAnchorIndices[smoothedAnchorIndices.count - 1]
                    let prevAnchor = points[prevAnchorIdx]
                    let dist = simd_distance(pt.position, prevAnchor.position)
                    let buttonChanged = pt.button != prevAnchor.button || pt.transitionFromButton != nil
                    if dist >= 3.0 || buttonChanged {
                        smoothedAnchorIndices.append(i)
                    }
                }
            }
            let lastIdx = points.count - 1
            if let prevIdx = smoothedAnchorIndices.last,
               simd_distance(points[lastIdx].position, points[prevIdx].position) < 0.001,
               smoothedAnchorIndices.count >= 2 {
                smoothedAnchorIndices[smoothedAnchorIndices.count - 1] = lastIdx
            } else if smoothedAnchorIndices.last != lastIdx {
                smoothedAnchorIndices.append(lastIdx)
            }

            if smoothedAnchorIndices.count >= 3 {
                smoothedPositions.removeAll(keepingCapacity: true)
                smoothedFades.removeAll(keepingCapacity: true)
                smoothedColors.removeAll(keepingCapacity: true)
                smoothedHueSteps.removeAll(keepingCapacity: true)

                let firstIdx = smoothedAnchorIndices[0]
                smoothedPositions.append(points[firstIdx].position)
                smoothedFades.append(trailFades[firstIdx])
                smoothedColors.append(trailColors[firstIdx])

                let anchorCount = smoothedAnchorIndices.count
                for seg in 1..<anchorCount {
                    let a1 = smoothedAnchorIndices[seg - 1]
                    let a2 = smoothedAnchorIndices[seg]
                    let p1 = points[a1].position
                    let p2 = points[a2].position
                    let p0 = seg >= 2 ? points[smoothedAnchorIndices[seg - 2]].position : (p1 + (p1 - p2))
                    let p3 = seg + 1 < anchorCount ? points[smoothedAnchorIndices[seg + 1]].position : (p2 + (p2 - p1))

                    let subdiv = TrailCurveSmoother.adaptiveSubdivisions(p0: p0, p1: p1, p2: p2, p3: p3)
                    let color0 = trailColors[a1]
                    let color1 = trailColors[a2]
                    let hueSteps = segmentHueSteps(
                        fromPoint: points[a1],
                        toPoint: points[a2],
                        color0: color0,
                        color1: color1,
                        style: style
                    )
                    let steps = max(subdiv, hueSteps)
                    let fade0 = trailFades[a1]
                    let fade1 = trailFades[a2]
                    let hueInterpolate = hueSteps > 1

                    for step in 1...steps {
                        let u = Float(step) / Float(steps)
                        let pos = TrailCurveSmoother.evalCentripetalCatmullRom(p0: p0, p1: p1, p2: p2, p3: p3, u: u)
                        let fade = fade0 + (fade1 - fade0) * u
                        let col = ribbonSegmentColor(from: color0, to: color1, t: u, hueInterpolate: hueInterpolate)
                        smoothedPositions.append(pos)
                        smoothedFades.append(fade)
                        smoothedColors.append(col)
                        smoothedHueSteps.append(1)
                    }
                }

                buildTrailRibbon(
                    positions: smoothedPositions,
                    fades: smoothedFades,
                    colors: smoothedColors,
                    hueStepsPerSegment: smoothedHueSteps,
                    halfWidth: halfWidth,
                    to: &vertices
                )
                return
            }
        }

        rawTrailPositions.removeAll(keepingCapacity: true)
        rawTrailHueSteps.removeAll(keepingCapacity: true)
        rawTrailPositions.reserveCapacity(points.count)
        rawTrailHueSteps.reserveCapacity(max(0, points.count - 1))
        for i in points.indices {
            rawTrailPositions.append(points[i].position)
            if i > 0 {
                let hueSteps = segmentHueSteps(
                    fromPoint: points[i - 1],
                    toPoint: points[i],
                    color0: trailColors[i - 1],
                    color1: trailColors[i],
                    style: style
                )
                rawTrailHueSteps.append(hueSteps)
            }
        }

        buildTrailRibbon(
            positions: rawTrailPositions,
            fades: trailFades,
            colors: trailColors,
            hueStepsPerSegment: rawTrailHueSteps,
            halfWidth: halfWidth,
            to: &vertices
        )
    }

    private func segmentHueSteps(
        fromPoint: TrailPoint,
        toPoint: TrailPoint,
        color0: SIMD3<Float>,
        color1: SIMD3<Float>,
        style: TrailRibbonStyle
    ) -> Int {
        let buttonChanged = fromPoint.button != toPoint.button
            || fromPoint.transitionFromButton != nil
            || toPoint.transitionFromButton != nil
        let buttonHueTransition = buttonChanged && (
            hasTrailHueOffset(fromPoint.button)
                || hasTrailHueOffset(toPoint.button)
                || (fromPoint.transitionFromButton.map { hasTrailHueOffset($0) } ?? false)
                || (toPoint.transitionFromButton.map { hasTrailHueOffset($0) } ?? false)
        )
        return (style.isRandomHue || buttonHueTransition)
            ? EffectColoring.hueGradientSteps(color0, color1)
            : 1
    }

    private func buildTrailRibbon(
        positions: [SIMD2<Float>],
        fades: [Float],
        colors: [SIMD3<Float>],
        hueStepsPerSegment: [Int],
        halfWidth: Float,
        to vertices: inout [TexturedVertex]
    ) {
        guard positions.count >= 2 else { return }

        trailLengths.removeAll(keepingCapacity: true)
        trailDistances.removeAll(keepingCapacity: true)
        trailTangents.removeAll(keepingCapacity: true)
        trailDistances.append(0)

        var totalLength: Float = 0
        for i in 1..<positions.count {
            let delta = positions[i] - positions[i - 1]
            let len = simd_length(delta)
            trailLengths.append(len)
            totalLength += len
            trailDistances.append(totalLength)
            trailTangents.append(len > 0.0001 ? (delta / len) : nil)
        }
        guard totalLength > 0 else { return }
        let invTotalLength = 1 / totalLength

        trailOffsets.removeAll(keepingCapacity: true)
        trailOffsets.reserveCapacity(positions.count)
        let normalSpan = max(Float(3.0), halfWidth)
        for i in 0..<positions.count {
            var incoming: SIMD2<Float>? = i > 0 ? trailTangents[i - 1] : nil
            if i > 0 {
                var j = i - 1
                while j > 0 && (trailDistances[i] - trailDistances[j]) < normalSpan {
                    j -= 1
                }
                if let tangent = TrailRibbonGeometry.segmentTangent(from: positions[j], to: positions[i]) {
                    incoming = tangent
                }
            }
            var outgoing: SIMD2<Float>? = i + 1 < positions.count ? trailTangents[i] : nil
            if i + 1 < positions.count {
                var k = i + 1
                while k < positions.count - 1 && (trailDistances[k] - trailDistances[i]) < normalSpan {
                    k += 1
                }
                if let tangent = TrailRibbonGeometry.segmentTangent(from: positions[i], to: positions[k]) {
                    outgoing = tangent
                }
            }
            if let incoming, let outgoing {
                trailOffsets.append(TrailRibbonGeometry.miterOffset(incoming: incoming, outgoing: outgoing))
            } else if let incoming {
                trailOffsets.append(TrailRibbonGeometry.sideNormal(incoming))
            } else if let outgoing {
                trailOffsets.append(TrailRibbonGeometry.sideNormal(outgoing))
            } else {
                trailOffsets.append(.zero)
            }
        }

        trailSlices.removeAll(keepingCapacity: true)
        var needAnchor = true
        for i in 1..<positions.count {
            let fromIdx = i - 1
            let length = trailLengths[fromIdx]
            guard length > 0.0001 else { continue }

            let color0 = colors[fromIdx]
            let color1 = colors[i]
            let hueSteps = fromIdx < hueStepsPerSegment.count ? hueStepsPerSegment[fromIdx] : 1
            let steps = TrailRibbonGeometry.sliceCount(
                length: length,
                hueSteps: hueSteps,
                halfWidth: halfWidth
            )
            let from = positions[fromIdx]
            let to = positions[i]
            let fade0 = fades[fromIdx]
            let fade1 = fades[i]
            let fadeDelta = fade1 - fade0
            let half0 = TrailRibbonGeometry.scaledHalfWidth(ageFade: fade0, halfWidth: halfWidth)
            let half1 = TrailRibbonGeometry.scaledHalfWidth(ageFade: fade1, halfWidth: halfWidth)
            let left0 = from + trailOffsets[fromIdx] * half0
            let left1 = to + trailOffsets[i] * half1
            let leftDelta = left1 - left0
            let right0 = from - trailOffsets[fromIdx] * half0
            let right1 = to - trailOffsets[i] * half1
            let rightDelta = right1 - right0
            let tangent = trailTangents[fromIdx] ?? SIMD2(1, 0)
            let dist0 = trailDistances[fromIdx]
            let distDelta = trailDistances[i] - dist0
            let hueInterpolate = hueSteps > 1

            let startStep = needAnchor ? 0 : 1
            for step in startStep...steps {
                let t = Float(step) / Float(steps)
                let left = left0 + leftDelta * t
                let right = right0 + rightDelta * t
                let center = (left + right) * 0.5
                let progress = (dist0 + distDelta * t) * invTotalLength
                let bytes = ribbonSegmentColor(from: color0, to: color1, t: t, hueInterpolate: hueInterpolate)
                trailSlices.append(
                    TrailSlice(
                        left: left,
                        right: right,
                        center: center,
                        tangent: tangent,
                        color: Renderer.linearEnergy(bytes, intensity: Renderer.trailMaterialIntensity),
                        u: 1 - progress,
                        alpha: fade0 + fadeDelta * t
                    )
                )
            }
            needAnchor = false
        }
        guard trailSlices.count >= 2 else { return }

        vertices.reserveCapacity(vertices.count + (trailSlices.count - 1) * 6 + 6)
        for s in 1..<trailSlices.count {
            let a = trailSlices[s - 1]
            let b = trailSlices[s]
            let v0 = TexturedVertex(position: a.left, uv: SIMD2(a.u, 1), color: a.color, particleAlpha: a.alpha)
            let v1 = TexturedVertex(position: b.left, uv: SIMD2(b.u, 1), color: b.color, particleAlpha: b.alpha)
            let v2 = TexturedVertex(position: b.right, uv: SIMD2(b.u, 0), color: b.color, particleAlpha: b.alpha)
            let v3 = TexturedVertex(position: a.right, uv: SIMD2(a.u, 0), color: a.color, particleAlpha: a.alpha)
            vertices.append(v0)
            vertices.append(v1)
            vertices.append(v2)
            vertices.append(v0)
            vertices.append(v2)
            vertices.append(v3)
        }

        appendTrailCap(slice: trailSlices[trailSlices.count - 1], pointingForward: true, to: &vertices)
        appendTrailCap(slice: trailSlices[0], pointingForward: false, to: &vertices)
    }

    private func appendTrailCap(slice: TrailSlice, pointingForward: Bool, to vertices: inout [TexturedVertex]) {
        let half = simd_length(slice.left - slice.center)
        let tip = slice.center + slice.tangent * half * (pointingForward ? 1 : -1)
        let c0 = TexturedVertex(position: slice.left, uv: SIMD2(slice.u, 1), color: slice.color, particleAlpha: slice.alpha)
        let c1 = TexturedVertex(position: tip, uv: SIMD2(slice.u, 0.5), color: slice.color, particleAlpha: slice.alpha)
        let c2 = TexturedVertex(position: slice.right, uv: SIMD2(slice.u, 0), color: slice.color, particleAlpha: slice.alpha)
        vertices.append(c0)
        vertices.append(c1)
        vertices.append(c2)
    }

    private struct TrailRibbonStyle {
        var mode: TrailColorMode
        var isSampled: Bool
        var isRandomHue: Bool
        var start: SIMD3<Float>
        var end: SIMD3<Float>
    }

    private func trailRibbonStyle(_ source: TrailRibbonSource) -> TrailRibbonStyle {
        switch source {
        case .trail:
            return TrailRibbonStyle(
                mode: colorCache.trailMode,
                isSampled: colorCache.trailIsSampled,
                isRandomHue: colorCache.trailIsRandomHue,
                start: colorCache.trailStart,
                end: colorCache.trailEnd
            )
        case .glow:
            return TrailRibbonStyle(
                mode: colorCache.glowMode,
                isSampled: colorCache.glowIsSampled,
                isRandomHue: colorCache.glowIsRandomHue,
                start: colorCache.glowStart,
                end: colorCache.glowEnd
            )
        }
    }

    private func hasTrailHueOffset(_ button: ClickButton) -> Bool {
        guard button != .left else { return false }
        let cache = buttonColorCache(for: button)
        return cache.isCustom && cache.mode == .offset && cache.offsetApplyToTrail && abs(cache.hueOffset) > 0.001
    }

    private func trailPointColor(point: TrailPoint, baseBytes: SIMD3<Float>) -> SIMD3<Float> {
        if let fromBtn = point.transitionFromButton {
            let c0 = Renderer.resolveTrailButtonColor(
                button: fromBtn,
                baseBytes: baseBytes,
                cache: buttonColorCache(for: fromBtn)
            )
            let c1 = Renderer.resolveTrailButtonColor(
                button: point.button,
                baseBytes: baseBytes,
                cache: buttonColorCache(for: point.button)
            )
            if c0 == c1 {
                return c1
            }
            let alongHue = hasTrailHueOffset(fromBtn) || hasTrailHueOffset(point.button)
            if alongHue {
                return EffectColoring.lerpHueBytes(c0, c1, t: point.transitionProgress)
            }
            return c0 + (c1 - c0) * point.transitionProgress
        }
        return Renderer.resolveTrailButtonColor(
            button: point.button,
            baseBytes: baseBytes,
            cache: buttonColorCache(for: point.button)
        )
    }

    private func ribbonSegmentColor(
        from: SIMD3<Float>,
        to: SIMD3<Float>,
        t: Float,
        hueInterpolate: Bool
    ) -> SIMD3<Float> {
        if hueInterpolate {
            return EffectColoring.lerpHueBytes(from, to, t: t)
        }
        return from + (to - from) * t
    }

    // MARK: - Vertex builders

    private func appendTexturedSprite(
        center: SIMD2<Float>,
        size: Float,
        angle: Float,
        uvMin: SIMD2<Float>,
        uvMax: SIMD2<Float>,
        color: SIMD3<Float>,
        particleAlpha: Float,
        to vertices: inout [TexturedVertex]
    ) {
        let half = size * 0.5
        let c = cos(angle)
        let s = sin(angle)
        let hc = half * c
        let hs = half * s
        let p0 = center + SIMD2(-hc + hs, -hs - hc)
        let p1 = center + SIMD2(hc + hs, hs - hc)
        let p2 = center + SIMD2(hc - hs, hs + hc)
        let p3 = center + SIMD2(-hc - hs, -hs + hc)

        let v0 = TexturedVertex(position: p0, uv: SIMD2(uvMin.x, uvMin.y), color: color, particleAlpha: particleAlpha)
        let v1 = TexturedVertex(position: p1, uv: SIMD2(uvMax.x, uvMin.y), color: color, particleAlpha: particleAlpha)
        let v2 = TexturedVertex(position: p2, uv: SIMD2(uvMax.x, uvMax.y), color: color, particleAlpha: particleAlpha)
        let v3 = TexturedVertex(position: p3, uv: SIMD2(uvMin.x, uvMax.y), color: color, particleAlpha: particleAlpha)

        vertices.append(v0)
        vertices.append(v1)
        vertices.append(v2)
        vertices.append(v0)
        vertices.append(v2)
        vertices.append(v3)
    }

    private func appendKeyGlyphs(to batches: inout [String: [TexturedVertex]], textures: inout [String: MTLTexture]) {
        guard !particleSystem.keyGlyphs.isEmpty, settings.typingOpacity > 0.001 else { return }
        let style = TypingFontStyle(rawValue: settings.typingFontStyle) ?? .bold
        let opacity = min(max(settings.typingOpacity, 0), 1)

        for glyph in particleSystem.keyGlyphs {
            let progress = Float(glyph.ageMs / max(glyph.lifetimeMs, 1))
            guard progress >= 0, progress < 1 else { continue }

            let scaleCurve: Float
            let baseAlpha: Float
            let angle: Float

            switch glyph.mode {
            case .burst:
                scaleCurve = BAEval.hermite(BAEffect.shards.sizeKeys, progress) * glyph.sizeMultiplier
                baseAlpha = EffectColoring.shardAlpha(
                    progress: progress,
                    flicker: settings.typingFlickerEnabled,
                    duration: settings.typingFlickerDuration,
                    frequency: settings.typingFlickerFrequency
                )
                angle = glyph.rotation
            case .single:
                if progress < 0.18 {
                    let u = progress / 0.18
                    scaleCurve = 0.65 + (1.12 - 0.65) * (1 - (1 - u) * (1 - u))
                } else if progress < 0.38 {
                    let u = (progress - 0.18) / 0.20
                    scaleCurve = 1.12 + (1.0 - 1.12) * u
                } else if progress < 0.65 {
                    scaleCurve = 1.0
                } else {
                    let u = (progress - 0.65) / 0.35
                    scaleCurve = 1.0 + (0.88 - 1.0) * u
                }
                let envelope: Float
                if progress < 0.08 {
                    envelope = progress / 0.08
                } else if progress < 0.58 {
                    envelope = 1.0
                } else {
                    let u = (progress - 0.58) / 0.42
                    envelope = pow(max(1 - u, 0), 1.5)
                }
                if settings.typingFlickerEnabled {
                    let sparkle = EffectColoring.shardAlpha(
                        progress: progress,
                        flicker: true,
                        duration: settings.typingFlickerDuration,
                        frequency: settings.typingFlickerFrequency
                    )
                    baseAlpha = envelope * sparkle
                } else {
                    baseAlpha = envelope
                }
                angle = glyph.rotation * (1 - progress * 0.5)
            }

            let alpha = baseAlpha * opacity
            guard scaleCurve > 0.01, alpha > 0.01 else { continue }

            guard let cached = glyphCache.glyph(
                for: glyph.text,
                fontName: settings.typingFontName,
                style: style,
                fontSize: settings.typingFontSize,
                backingScale: backingScale
            ) else {
                continue
            }
            textures[glyph.text] = cached.texture

            let original = BAEval.color(BAEffect.shards.colorKeys, progress)
            let baseColor: SIMD3<Float>
            if colorCache.typingIsSampled {
                baseColor = glyph.tint ?? original
            } else {
                baseColor = Renderer.cachedPartColor(
                    mode: colorCache.typingMode,
                    start: colorCache.typingStart,
                    end: colorCache.typingEnd,
                    original: original,
                    t: progress
                )
            }
            let linearColor = Renderer.linearEnergy(applyGlobalColorOffset(baseColor), intensity: 1.0)
            let drawSize = cached.sizePt * scaleCurve * scale
            if batches[glyph.text] == nil {
                batches[glyph.text] = []
            }
            appendTexturedRect(
                center: glyph.currentPosition,
                size: drawSize,
                angle: angle,
                color: linearColor,
                particleAlpha: alpha,
                to: &batches[glyph.text]!
            )
        }
    }

    private func appendTexturedRect(
        center: SIMD2<Float>,
        size: SIMD2<Float>,
        angle: Float,
        color: SIMD3<Float>,
        particleAlpha: Float,
        to vertices: inout [TexturedVertex]
    ) {
        let halfW = size.x * 0.5
        let halfH = size.y * 0.5
        let c = cos(angle)
        let s = sin(angle)
        // Row 0 of the Quartz grayscale glyph mask is the top of the upright
        // character, so top vertices (+halfH) map to v = 0 and bottom (-halfH) to v = 1.
        let p0 = center + SIMD2(-halfW * c + halfH * s, -halfW * s - halfH * c)
        let p1 = center + SIMD2(halfW * c + halfH * s, halfW * s - halfH * c)
        let p2 = center + SIMD2(halfW * c - halfH * s, halfW * s + halfH * c)
        let p3 = center + SIMD2(-halfW * c - halfH * s, -halfW * s + halfH * c)

        let v0 = TexturedVertex(position: p0, uv: SIMD2(0, 1), color: color, particleAlpha: particleAlpha)
        let v1 = TexturedVertex(position: p1, uv: SIMD2(1, 1), color: color, particleAlpha: particleAlpha)
        let v2 = TexturedVertex(position: p2, uv: SIMD2(1, 0), color: color, particleAlpha: particleAlpha)
        let v3 = TexturedVertex(position: p3, uv: SIMD2(0, 0), color: color, particleAlpha: particleAlpha)

        vertices.append(v0)
        vertices.append(v1)
        vertices.append(v2)
        vertices.append(v0)
        vertices.append(v2)
        vertices.append(v3)
    }

    private func appendRingGeometry(
        center: SIMD2<Float>,
        radius: Float,
        width: Float,
        rotation: Float,
        color: SIMD3<Float>,
        dissolveThreshold: Float,
        coverageOpacity: Float,
        to vertices: inout [RingVertex]
    ) {
        let innerEdge = max(0, radius - width * 0.5)
        let outerEdge = innerEdge + max(width, 0.001)
        let extent = outerEdge + 1.0
        let uvMin = BAEffect.rings.textureUvMin
        let uvMax = BAEffect.rings.textureUvMax
        let uvSpan = uvMax - uvMin
        let direction: Float = BAEffect.rings.dissolveDirection >= 0 ? 1 : -1

        let l0 = SIMD2<Float>(-extent, -extent)
        let l1 = SIMD2<Float>(extent, -extent)
        let l2 = SIMD2<Float>(extent, extent)
        let l3 = SIMD2<Float>(-extent, extent)

        let v0 = RingVertex(
            position: center + l0, localPos: l0,
            innerEdge: innerEdge, outerEdge: outerEdge, rotation: rotation, direction: direction,
            color: color, dissolveThreshold: dissolveThreshold, coverageOpacity: coverageOpacity,
            uvMin: uvMin, uvSpan: uvSpan
        )
        let v1 = RingVertex(
            position: center + l1, localPos: l1,
            innerEdge: innerEdge, outerEdge: outerEdge, rotation: rotation, direction: direction,
            color: color, dissolveThreshold: dissolveThreshold, coverageOpacity: coverageOpacity,
            uvMin: uvMin, uvSpan: uvSpan
        )
        let v2 = RingVertex(
            position: center + l2, localPos: l2,
            innerEdge: innerEdge, outerEdge: outerEdge, rotation: rotation, direction: direction,
            color: color, dissolveThreshold: dissolveThreshold, coverageOpacity: coverageOpacity,
            uvMin: uvMin, uvSpan: uvSpan
        )
        let v3 = RingVertex(
            position: center + l3, localPos: l3,
            innerEdge: innerEdge, outerEdge: outerEdge, rotation: rotation, direction: direction,
            color: color, dissolveThreshold: dissolveThreshold, coverageOpacity: coverageOpacity,
            uvMin: uvMin, uvSpan: uvSpan
        )

        vertices.append(v0)
        vertices.append(v1)
        vertices.append(v2)
        vertices.append(v0)
        vertices.append(v2)
        vertices.append(v3)
    }

    private func bindVertexBuffer<T>(_ vertices: [T], encoder: MTLRenderCommandEncoder) {
        let byteCount = MemoryLayout<T>.stride * vertices.count
        if byteCount <= 4096 {
            vertices.withUnsafeBytes { raw in
                encoder.setVertexBytes(raw.baseAddress!, length: raw.count, index: 0)
            }
            return
        }
        let alignedOffset = (stagingOffset + 15) & ~15
        let needed = alignedOffset + byteCount
        var buffer = stagingBuffers[stagingSlot]
        var writeOffset = alignedOffset
        if buffer == nil || needed > buffer!.length {
            var targetSize = 16384
            while targetSize < byteCount { targetSize <<= 1 }
            buffer = device.makeBuffer(length: targetSize, options: .storageModeShared)
            stagingBuffers[stagingSlot] = buffer
            writeOffset = 0
        }
        guard let buffer else { return }
        vertices.withUnsafeBytes { raw in
            buffer.contents().advanced(by: writeOffset).copyMemory(from: raw.baseAddress!, byteCount: raw.count)
        }
        encoder.setVertexBuffer(buffer, offset: writeOffset, index: 0)
        stagingOffset = writeOffset + byteCount
    }

    private func drawTextured(
        vertices: [TexturedVertex],
        texture: MTLTexture,
        pipeline: MTLRenderPipelineState,
        encoder: MTLRenderCommandEncoder
    ) {
        guard !vertices.isEmpty else { return }
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentTexture(texture, index: 0)
        encoder.setFragmentSamplerState(sampler, index: 0)
        bindVertexBuffer(vertices, encoder: encoder)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vertices.count)
    }

    private func drawRing(
        vertices: [RingVertex],
        texture: MTLTexture,
        pipeline: MTLRenderPipelineState,
        encoder: MTLRenderCommandEncoder
    ) {
        guard !vertices.isEmpty else { return }
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentTexture(texture, index: 0)
        encoder.setFragmentSamplerState(sampler, index: 0)
        bindVertexBuffer(vertices, encoder: encoder)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vertices.count)
    }

    private func updateProjection(view: MTKView) {
        let bounds = view.bounds
        viewportSize = SIMD2(Float(max(bounds.width, 1)), Float(max(bounds.height, 1)))
        // macOS Display Settings express bounds in logical points, so keeping
        // scale = 1.0pt makes effects change physical size proportionally with
        // the user's logical display resolution (e.g. 3840x2160 vs 1920x1080 HiDPI).
        scale = BAEffect.logicalPointScale
        backingScale = max(view.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0, 1.0)
        particleSystem.setViewportHeight(bounds.height)

        guard bounds.width > 0, bounds.height > 0 else { return }

        // Bloom is soft, so base dimensions on logical points (0.5x normally,
        // 0.25x under GPU pressure) rather than native Retina pixels. Textures are
        // allocated lazily only when a frame actually emits bloom.
        let bloomWidth = max(1, Int(bounds.width * bloomResolutionScale))
        let bloomHeight = max(1, Int(bounds.height * bloomResolutionScale))

        // Original MXFinalBloom: compute iterations and sampleScale against the
        // reference logical width so bloom halo radius also stays constant in
        // logical points across 1080p/1440p/2160p logical display modes.
        let referenceMaxSize = Double(BAEffect.referenceWidth) * Double(bloomResolutionScale)
        let logSize = log2(max(referenceMaxSize, 1.0))
        let logIterations = logSize + Double(settings.bloomDiffusion) - 10.0
        let iterationFloor = floor(logIterations)
        let maxDisplayLevels = max(1, Int(floor(log2(Double(max(bloomWidth, bloomHeight))))))
        var iterations = Int(iterationFloor)
        iterations = max(1, min(iterations, min(16, maxDisplayLevels)))
        if settings.bloomLevels > 0 {
            iterations = min(iterations, settings.bloomLevels)
        }
        bloomLevelCount = iterations
        bloomSampleScale = Float(0.5 + logIterations - iterationFloor)

        let targetSize = CGSize(width: bloomWidth, height: bloomHeight)
        if sceneSize != targetSize || bloomDownTextures.count != bloomLevelCount {
            sceneSize = targetSize
            hdrSceneTexture = nil
            bloomDownTextures.removeAll()
            bloomUpTextures.removeAll()
        }
    }

    private func ensureBloomTextures() -> Bool {
        let bloomWidth = Int(sceneSize.width)
        let bloomHeight = Int(sceneSize.height)
        guard bloomWidth > 0, bloomHeight > 0 else { return false }
        let hdrWidth = max(1, bloomWidth * 2)
        let hdrHeight = max(1, bloomHeight * 2)
        let neededUp = max(0, bloomLevelCount - 1)
        if let hdr = hdrSceneTexture,
           hdr.width == hdrWidth,
           hdr.height == hdrHeight,
           bloomDownTextures.count == bloomLevelCount,
           bloomUpTextures.count == neededUp {
            return true
        }

        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: bloomPixelFormat,
            width: hdrWidth,
            height: hdrHeight,
            mipmapped: false
        )
        descriptor.storageMode = .private
        descriptor.usage = [.renderTarget, .shaderRead]
        hdrSceneTexture = device.makeTexture(descriptor: descriptor)

        bloomDownTextures.removeAll()
        bloomUpTextures.removeAll()
        var w = bloomWidth
        var h = bloomHeight
        for level in 0..<bloomLevelCount {
            let levelDesc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: bloomPixelFormat,
                width: w,
                height: h,
                mipmapped: false
            )
            levelDesc.storageMode = .private
            levelDesc.usage = [.shaderRead, .shaderWrite]
            guard let downTex = device.makeTexture(descriptor: levelDesc) else { return false }
            bloomDownTextures.append(downTex)
            if level < bloomLevelCount - 1 {
                guard let upTex = device.makeTexture(descriptor: levelDesc) else { return false }
                bloomUpTextures.append(upTex)
            }
            w = max(1, w / 2)
            h = max(1, h / 2)
        }
        return hdrSceneTexture != nil && bloomDownTextures.count == bloomLevelCount && bloomUpTextures.count == neededUp
    }

    // MARK: - Helpers

    private static func makePipeline(
        device: MTLDevice,
        vertexFunction: MTLFunction,
        fragmentFunction: MTLFunction,
        pixelFormat: MTLPixelFormat
    ) throws -> MTLRenderPipelineState {
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = vertexFunction
        descriptor.fragmentFunction = fragmentFunction
        descriptor.colorAttachments[0].pixelFormat = pixelFormat

        let attachment = descriptor.colorAttachments[0]!
        attachment.isBlendingEnabled = true
        attachment.rgbBlendOperation = .add
        attachment.alphaBlendOperation = .add
        attachment.sourceRGBBlendFactor = .one
        attachment.sourceAlphaBlendFactor = .one
        attachment.destinationRGBBlendFactor = .one
        attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha

        return try device.makeRenderPipelineState(descriptor: descriptor)
    }

    /// Standard "over" blend: matches the game's AlphaBlend_Add (Cross2 disk:
    /// Blend One OneMinusSrcAlpha). The disk blends over the background instead
    /// of pure-additive so it doesn't over-brighten like a solid flame.
    private static func makeOverPipeline(
        device: MTLDevice,
        vertexFunction: MTLFunction,
        fragmentFunction: MTLFunction,
        pixelFormat: MTLPixelFormat
    ) throws -> MTLRenderPipelineState {
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = vertexFunction
        descriptor.fragmentFunction = fragmentFunction
        descriptor.colorAttachments[0].pixelFormat = pixelFormat

        let attachment = descriptor.colorAttachments[0]!
        attachment.isBlendingEnabled = true
        attachment.rgbBlendOperation = .add
        attachment.alphaBlendOperation = .add
        attachment.sourceRGBBlendFactor = .one
        attachment.sourceAlphaBlendFactor = .one
        attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
        attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha

        return try device.makeRenderPipelineState(descriptor: descriptor)
    }

    private static func cachedPartColor(
        mode: TrailColorMode,
        start: SIMD3<Float>,
        end: SIMD3<Float>,
        original: SIMD3<Float>,
        t: Float
    ) -> SIMD3<Float> {
        switch mode {
        case .solid:
            return start
        case .gradient:
            let u = min(max(t, 0), 1)
            return start + (end - start) * u
        case .random, .randomHue, .original:
            return original
        }
    }

    private func trailBytes(age01: Float, tint: SIMD3<Float>?, style: TrailRibbonStyle) -> SIMD3<Float> {
        let original = colorCache.originalTrailBytes
        if style.isSampled {
            return tint ?? original
        }
        return Renderer.cachedPartColor(
            mode: style.mode,
            start: style.start,
            end: style.end,
            original: original,
            t: age01
        )
    }

    private func trailMaterial(age01: Float, tint: SIMD3<Float>?, style: TrailRibbonStyle) -> SIMD3<Float> {
        Renderer.linearEnergy(
            trailBytes(age01: age01, tint: tint, style: style),
            intensity: Renderer.trailMaterialIntensity
        )
    }

    private static func loadTexture(
        device: MTLDevice,
        name: String,
        ext: String,
        width: Int,
        height: Int,
        pixelFormat: MTLPixelFormat
    ) -> MTLTexture? {
        guard let url = resourceURL(name: name, ext: ext),
              let data = try? Data(contentsOf: url) else {
            dlog("[renderer] texture \(name).\(ext): file not found")
            return nil
        }

        // Validate the raw resource matches the hardcoded dimensions instead of
        // silently uploading garbage (or crashing on a force-unwrap).
        let bytesPerPixel = pixelFormat == .r8Unorm ? 1 : 4
        let expected = width * height * bytesPerPixel
        guard data.count == expected else {
            dlog("[renderer] texture \(name).\(ext): expected \(expected) bytes, found \(data.count) — refusing to upload")
            return nil
        }

        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: pixelFormat,
            width: width,
            height: height,
            mipmapped: false
        )
        descriptor.usage = [.shaderRead]
        guard let texture = device.makeTexture(descriptor: descriptor) else {
            dlog("[renderer] texture \(name).\(ext): failed to create MTLTexture")
            return nil
        }

        let region = MTLRegionMake2D(0, 0, width, height)
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            texture.replace(
                region: region,
                mipmapLevel: 0,
                withBytes: base,
                bytesPerRow: width * bytesPerPixel
            )
        }
        return texture
    }

    private static func resourceURL(name: String, ext: String) -> URL? {
        findResourceURL(name: name, ext: ext)
    }

    /// Trail HDR emission intensity. Original material _Color is 23.97; we
    /// keep the window core readable (not blown white) while the scene energy
    /// is restored to ~24 via trailBloomStrength.
    private static let trailMaterialIntensity: Float = 6.0

    private static let srgbToLinearLUT: [Float] = (0...256).map { i in
        let c = min(max(Float(i) / 255.0, 0), 1)
        return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }

    private static func srgbToLinear(_ value: Float) -> Float {
        let clamped = min(max(value, 0), 255)
        let idx = Int(clamped)
        let frac = clamped - Float(idx)
        let a = srgbToLinearLUT[idx]
        let b = srgbToLinearLUT[idx + 1]
        return a + (b - a) * frac
    }

    /// Unity's GammaToLinearSpace for a normalized [0,1] sRGB value.
    private static func gammaToLinearUnit(_ value: Float) -> Float {
        let c = min(max(value, 0), 1)
        if c <= 0.04045 {
            return c / 12.92
        }
        return pow((c + 0.055) / 1.055, 2.4)
    }

    private static func linearEnergy(_ color: SIMD3<Float>, intensity: Float) -> SIMD3<Float> {
        SIMD3(
            srgbToLinear(color.x),
            srgbToLinear(color.y),
            srgbToLinear(color.z)
        ) * intensity
    }
}