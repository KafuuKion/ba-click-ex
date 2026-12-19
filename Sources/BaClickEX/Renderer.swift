import AppKit
import Metal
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

final class Renderer: NSObject {
    struct RenderSnapshot {
        var bursts: [ClickBurst]
        var shards: [ShardParticle]
        var trail: [TrailPoint]
        var keyGlyphs: [KeyGlyphParticle]
        var glowTint: SIMD3<Float>?
        var now: Double
        var skipBloom: Bool

        static func empty(now: Double) -> RenderSnapshot {
            RenderSnapshot(
                bursts: [],
                shards: [],
                trail: [],
                keyGlyphs: [],
                glowTint: nil,
                now: now,
                skipBloom: true
            )
        }

        static func capture(from ps: ParticleSystem, now: Double, skipBloom: Bool) -> RenderSnapshot {
            RenderSnapshot(
                bursts: ps.bursts,
                shards: ps.shards,
                trail: ps.trail,
                keyGlyphs: ps.keyGlyphs,
                glowTint: ps.glowTint,
                now: now,
                skipBloom: skipBloom
            )
        }
    }

    struct FrameMetrics: Equatable {
        var lastTurnaroundMs: Double = 0
        var lastDrawableWaitMs: Double = 0
        var lastGPUMs: Double = 0
        var lastCompletedAt: Double = 0
        var drawableWidth: Int = 0
        var drawableHeight: Int = 0
        var sequence: UInt64 = 0
    }

    struct BloomROI: Equatable {
        var minX: Int
        var minY: Int
        var maxX: Int
        var maxY: Int
        var texWidth: Int
        var texHeight: Int

        var width: Int { max(1, maxX - minX) }
        var height: Int { max(1, maxY - minY) }
        var origin: SIMD2<UInt32> { SIMD2(UInt32(max(0, minX)), UInt32(max(0, minY))) }
        var end: SIMD2<UInt32> { SIMD2(UInt32(max(0, maxX)), UInt32(max(0, maxY))) }

        /// Tight bilinear-safe UV bounds inside `[minX, maxX - 1] x [minY, maxY - 1]`
        /// so taps outside the current frame's written ROI resolve to 0 instead of stale border pixels.
        var validUV: SIMD4<Float> {
            let w = Float(max(texWidth, 1))
            let h = Float(max(texHeight, 1))
            var minU: Float = minX <= 0 ? 0 : (Float(minX) + 0.5) / w
            var maxU: Float = maxX >= texWidth ? 1 : (Float(maxX) - 0.5) / w
            if minU > maxU {
                let mid = (Float(minX) + 0.5) / w
                minU = mid
                maxU = mid
            }
            var minV: Float = minY <= 0 ? 0 : (Float(minY) + 0.5) / h
            var maxV: Float = maxY >= texHeight ? 1 : (Float(maxY) - 0.5) / h
            if minV > maxV {
                let mid = (Float(minY) + 0.5) / h
                minV = mid
                maxV = mid
            }
            return SIMD4(minU, minV, maxU, maxV)
        }
    }

    static let max4KPixelBudget: CGFloat = 3840.0 * 2160.0

    static func resolvedDrawableSize(boundsSize: CGSize, backingScale: CGFloat, cap4K: Bool) -> CGSize {
        let scale = max(backingScale, 1.0)
        let nativeW = max(1.0, (boundsSize.width * scale).rounded())
        let nativeH = max(1.0, (boundsSize.height * scale).rounded())
        guard cap4K else {
            return CGSize(width: nativeW, height: nativeH)
        }
        let nativePixels = nativeW * nativeH
        guard nativePixels > max4KPixelBudget else {
            return CGSize(width: nativeW, height: nativeH)
        }
        let ratio = sqrt(max4KPixelBudget / nativePixels)
        return CGSize(
            width: max(1.0, (nativeW * ratio).rounded()),
            height: max(1.0, (nativeH * ratio).rounded())
        )
    }

    static func computeBloomROIs(
        minPt: SIMD2<Float>,
        maxPt: SIMD2<Float>,
        viewportSize: SIMD2<Float>,
        levelSizes: [(width: Int, height: Int)]
    ) -> [BloomROI] {
        guard !levelSizes.isEmpty, viewportSize.x > 0, viewportSize.y > 0 else { return [] }
        let u0 = min(max(minPt.x / viewportSize.x, 0), 1)
        let u1 = min(max(maxPt.x / viewportSize.x, u0), 1)
        // View coordinates are bottom-up, while Metal render target textures are top-down.
        let v0 = min(max(1.0 - maxPt.y / viewportSize.y, 0), 1)
        let v1 = min(max(1.0 - minPt.y / viewportSize.y, v0), 1)

        var rois: [BloomROI] = []
        rois.reserveCapacity(levelSizes.count)

        let w0 = max(1, levelSizes[0].width)
        let h0 = max(1, levelSizes[0].height)
        let minX0 = min(w0 - 1, max(0, Int(floor(u0 * Float(w0))) - 3))
        let maxX0 = min(w0, max(minX0 + 1, Int(ceil(u1 * Float(w0))) + 3))
        let minY0 = min(h0 - 1, max(0, Int(floor(v0 * Float(h0))) - 3))
        let maxY0 = min(h0, max(minY0 + 1, Int(ceil(v1 * Float(h0))) + 3))
        rois.append(BloomROI(minX: minX0, minY: minY0, maxX: maxX0, maxY: maxY0, texWidth: w0, texHeight: h0))

        for i in 1..<levelSizes.count {
            let prev = rois[i - 1]
            let w = max(1, levelSizes[i].width)
            let h = max(1, levelSizes[i].height)
            let minX = min(w - 1, max(0, (prev.minX / 2) - 2))
            let maxX = min(w, max(minX + 1, ((prev.maxX + 1) / 2) + 2))
            let minY = min(h - 1, max(0, (prev.minY / 2) - 2))
            let maxY = min(h, max(minY + 1, ((prev.maxY + 1) / 2) + 2))
            rois.append(BloomROI(minX: minX, minY: minY, maxX: maxX, maxY: maxY, texWidth: w, texHeight: h))
        }
        return rois
    }

    let particleSystem = ParticleSystem()

    private let renderQueue = DispatchQueue(label: "local.ba-click-ex.render", qos: .utility)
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
    /// BA_BLOOM_DEBUG_VIEW=1 shows only the bloom pyramid (no core).
    let bloomDebugView: Bool
    /// True while a frame is queued for rendering or still executing on the GPU.
    private let inFlightLock = NSLock()
    private var _isFrameInFlight = false
    private var _inFlightStartTime: Double = 0
    private var _regionGeneration: UInt64 = 0
    var isFrameInFlight: Bool {
        inFlightLock.lock()
        defer { inFlightLock.unlock() }
        return _isFrameInFlight
    }

    private func tryAcquireFrameSlot(at now: Double) -> UInt64? {
        inFlightLock.lock()
        defer { inFlightLock.unlock() }
        guard !_isFrameInFlight else { return nil }
        _isFrameInFlight = true
        _inFlightStartTime = now
        return _regionGeneration
    }

    private func setFrameInFlight(_ inFlight: Bool) {
        inFlightLock.lock()
        _isFrameInFlight = inFlight
        if !inFlight {
            _inFlightStartTime = 0
        } else if _inFlightStartTime == 0 {
            _inFlightStartTime = CACurrentMediaTime()
        }
        inFlightLock.unlock()
    }

    func inFlightElapsedMs(now: Double) -> Double {
        inFlightLock.lock()
        defer { inFlightLock.unlock() }
        guard _isFrameInFlight, _inFlightStartTime > 0 else { return 0 }
        return max(0, (now - _inFlightStartTime) * 1000.0)
    }

    private func currentRegionGeneration() -> UInt64 {
        inFlightLock.lock()
        defer { inFlightLock.unlock() }
        return _regionGeneration
    }

    private let metricsLock = NSLock()
    private var frameMetrics = FrameMetrics()

    func latestFrameMetrics() -> FrameMetrics {
        metricsLock.lock()
        defer { metricsLock.unlock() }
        return frameMetrics
    }

    private func recordFrameCompletion(
        turnaroundMs: Double,
        drawableWaitMs: Double,
        gpuMs: Double,
        completedAt: Double,
        drawableWidth: Int,
        drawableHeight: Int
    ) {
        metricsLock.lock()
        frameMetrics.lastTurnaroundMs = turnaroundMs
        frameMetrics.lastDrawableWaitMs = drawableWaitMs
        frameMetrics.lastGPUMs = gpuMs
        frameMetrics.lastCompletedAt = completedAt
        frameMetrics.drawableWidth = drawableWidth
        frameMetrics.drawableHeight = drawableHeight
        frameMetrics.sequence &+= 1
        metricsLock.unlock()
    }

    /// Fraction of NATIVE pixels the bloom/scene textures render at.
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

    private struct PartColorCache {
        var mode: TrailColorMode = .original
        var isSampled = false
        var isRandomHue = false
        var start = SIMD3<Float>(repeating: 255)
        var end = SIMD3<Float>(repeating: 255)

        static func from(mode raw: String, start startHex: String, end endHex: String) -> PartColorCache {
            PartColorCache(
                mode: TrailColorMode(rawValue: raw) ?? .original,
                isSampled: EffectColoring.isSampledMode(raw),
                isRandomHue: EffectColoring.isRandomHueMode(raw),
                start: ColorHex.bytes255(startHex),
                end: ColorHex.bytes255(endHex)
            )
        }

        func resolve(original: SIMD3<Float>, t: Float, sampledTint: SIMD3<Float>? = nil) -> SIMD3<Float> {
            if isSampled {
                return sampledTint ?? original
            }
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
    }

    private struct ColorCache {
        var trail = PartColorCache()
        var glow = PartColorCache()
        var disk = PartColorCache()
        var ring = PartColorCache()
        var typing = PartColorCache()
        var typingDisk = PartColorCache()
        var typingRing = PartColorCache()

        var particleIsGradient = false
        var particleStart = SIMD3<Float>(repeating: 255)
        var particleEnd = SIMD3<Float>(repeating: 255)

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

    private struct GlyphBatch {
        let texture: MTLTexture
        var vertices: [TexturedVertex] = []
    }

    private let circleTexture: MTLTexture
    private let ringTexture: MTLTexture
    private let triangleTexture: MTLTexture
    private let trailTexture: MTLTexture
    private var themeTextures: [String: MTLTexture] = [:]
    private var usableThemeLookup: [String: CachedThemeAsset] = [:]
    private let glyphCache: GlyphTextureCache
    private var glyphFontSignature: (name: String, style: String, size: Float, auto: Bool, autoScale: Float) = ("", "", 0, false, 1.0)
    private var glyphBatches: [ObjectIdentifier: GlyphBatch] = [:]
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

    // 2-slot reusable Metal vertex staging buffers for draws > 4096 bytes.
    private var stagingBuffers: [MTLBuffer?] = [nil, nil]
    private var stagingSlot = 0
    private var stagingOffset = 0

    private var hdrSceneTexture: MTLTexture?
    private var bloomDownTextures: [MTLTexture] = []
    private var bloomUpTextures: [MTLTexture] = []
    private var bloomLevelCount: Int = 4
    private var bloomSampleScale: Float = 1.0
    private var sceneSize: CGSize = .zero
    private let scenePassDescriptor = MTLRenderPassDescriptor()
    private let screenPassDescriptor = MTLRenderPassDescriptor()
    private var currentBoundsSize: CGSize = .zero
    private(set) var settings: FXSettings

    private var viewportSize = SIMD2<Float>(1, 1)
    /// Rectangle (overlay-local points) the current frame renders into.
    private var renderRegion = OverlayRegion(x: 0, y: 0, width: 1, height: 1)
    private var regionPlanner = OverlayRegionPlanner()
    private var lastSubmittedRegion: OverlayRegion?
    private var layerNeedsSync = true

    /// Invalidates any pending layer-sync completion and resets the region
    /// planner so the next visible frame re-synchronizes frame/visibility atomically.
    func resetRegionState() {
        inFlightLock.lock()
        _regionGeneration &+= 1
        inFlightLock.unlock()
        renderQueue.async { [weak self] in
            guard let self else { return }
            self.regionPlanner.reset()
            self.lastSubmittedRegion = nil
            self.layerNeedsSync = true
        }
    }

    init?(
        device: MTLDevice,
        colorPixelFormat: MTLPixelFormat = .bgra8Unorm,
        boundsSize: CGSize,
        backingScale: CGFloat = 2.0
    ) {
        guard let commandQueue = device.makeCommandQueue() else {
            dlog("[renderer] failed to create Metal command queue")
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
            self.diskPipeline = try Renderer.makePipeline(
                device: device,
                vertexFunction: texturedVertex,
                fragmentFunction: diskFragment,
                pixelFormat: colorPixelFormat,
                blendOver: true
            )
            self.ringPipeline = try Renderer.makePipeline(
                device: device,
                vertexFunction: ringVertex,
                fragmentFunction: ringFragment,
                pixelFormat: colorPixelFormat
            )
            self.trailPipeline = try Renderer.makePipeline(
                device: device,
                vertexFunction: texturedVertex,
                fragmentFunction: trailFragment,
                pixelFormat: colorPixelFormat
            )
            self.trianglePipeline = try Renderer.makePipeline(
                device: device,
                vertexFunction: texturedVertex,
                fragmentFunction: triangleFragment,
                pixelFormat: colorPixelFormat
            )
            self.svgPipeline = try Renderer.makePipeline(
                device: device,
                vertexFunction: texturedVertex,
                fragmentFunction: svgFragment,
                pixelFormat: colorPixelFormat
            )
            self.glyphPipeline = try Renderer.makePipeline(
                device: device,
                vertexFunction: texturedVertex,
                fragmentFunction: glyphFragment,
                pixelFormat: colorPixelFormat,
                blendOver: true
            )
            self.bloomAddPipeline = try Renderer.makePipeline(
                device: device,
                vertexFunction: bloomQuadVertex,
                fragmentFunction: bloomAddFragment,
                pixelFormat: colorPixelFormat,
                blendOver: true
            )
            self.prefilterPipeline = try device.makeComputePipelineState(function: prefilterKernel)
            self.downsamplePipeline = try device.makeComputePipelineState(function: downsampleKernel)
            self.upsamplePipeline = try device.makeComputePipelineState(function: upsampleKernel)
        } catch {
            return nil
        }

        super.init()

        for descriptor in [scenePassDescriptor, screenPassDescriptor] {
            descriptor.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            descriptor.colorAttachments[0].loadAction = .clear
            descriptor.colorAttachments[0].storeAction = .store
        }

        let initialThemes = Renderer.buildThemeLookup(device: device, assets: settings.themeAssets, textureCache: &themeTextures)
        applySettingsOnRenderQueue(settings, themeLookup: initialThemes, initialSetup: true)
        updateProjection(boundsSize: boundsSize, backingScale: backingScale)
    }

    // MARK: - Geometry & Settings Updates

    func updateGeometry(boundsSize: CGSize, backingScale: CGFloat) {
        renderQueue.async { [weak self] in
            self?.updateProjection(boundsSize: boundsSize, backingScale: backingScale)
        }
    }

    /// Re-evaluate bloom texture sizes after `bloomResolutionScale` changed.
    func refreshBloomResolution() {
        renderQueue.async { [weak self] in
            guard let self, self.currentBoundsSize.width > 0, self.currentBoundsSize.height > 0 else { return }
            self.updateProjection(boundsSize: self.currentBoundsSize, backingScale: self.backingScale)
        }
    }

    /// Apply a new settings snapshot immediately — rasterizes any new SVG assets on
    /// the caller thread, then applies render state asynchronously on `renderQueue`.
    func applySettings(_ newSettings: FXSettings) {
        particleSystem.settings = newSettings
        let nextThemeLookup = Renderer.buildThemeLookup(
            device: device,
            assets: newSettings.themeAssets,
            textureCache: &themeTextures
        )
        renderQueue.async { [weak self] in
            self?.applySettingsOnRenderQueue(newSettings, themeLookup: nextThemeLookup, initialSetup: false)
        }
    }

    private func applySettingsOnRenderQueue(
        _ newSettings: FXSettings,
        themeLookup: [String: CachedThemeAsset],
        initialSetup: Bool
    ) {
        let bloomChanged = newSettings.bloomLevels != settings.bloomLevels
            || newSettings.bloomDiffusion != settings.bloomDiffusion
        settings = newSettings

        let nextSignature = (
            newSettings.typingFontName,
            newSettings.typingFontStyle,
            newSettings.typingFontSize,
            newSettings.typingAutoFontSizeEnabled,
            newSettings.typingAutoFontSizeScale
        )
        if glyphFontSignature != nextSignature {
            glyphFontSignature = nextSignature
            glyphCache.clear()
            glyphBatches.removeAll(keepingCapacity: true)
        }

        usableThemeLookup = themeLookup
        refreshColorCache()

        if bloomChanged && !initialSetup && currentBoundsSize.width > 0 && currentBoundsSize.height > 0 {
            sceneSize = .zero
            updateProjection(boundsSize: currentBoundsSize, backingScale: backingScale)
        }
    }

    private func refreshColorCache() {
        var cache = ColorCache()
        cache.trail = .from(mode: settings.trailColorMode, start: settings.trailColor, end: settings.trailColorEnd)
        cache.glow = .from(mode: settings.glowColorMode, start: settings.glowColor, end: settings.glowColorEnd)
        cache.disk = .from(mode: settings.diskColorMode, start: settings.diskColor, end: settings.diskColorEnd)
        cache.ring = .from(mode: settings.ringColorMode, start: settings.ringColor, end: settings.ringColorEnd)
        cache.typing = .from(mode: settings.typingColorMode, start: settings.typingColor, end: settings.typingColorEnd)
        cache.typingDisk = .from(mode: settings.typingDiskColorMode, start: settings.typingDiskColor, end: settings.typingDiskColorEnd)
        cache.typingRing = .from(mode: settings.typingRingColorMode, start: settings.typingRingColor, end: settings.typingRingColorEnd)

        cache.particleIsGradient = settings.particleColorMode == ParticleColorMode.gradient.rawValue
        cache.particleStart = ColorHex.bytes255(settings.particleColor)
        cache.particleEnd = ColorHex.bytes255(settings.particleColorEnd)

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

    /// Submits a frame asynchronously on `renderQueue` using `layer.nextDrawable()`,
    /// presenting inside `commandBuffer.addCompletedHandler` so WindowServer never
    /// blocks on unfinished GPU fences. Returns `false` if a frame is already in flight.
    ///
    /// The layer is resized/moved to a compact region around the live effects
    /// (see `OverlayRegionPlanner`). Stationary frames use the fast non-transactional
    /// `CAImageQueue` path; only frames whose geometry/visibility changed enable
    /// `presentsWithTransaction` and commit `frame`/`isHidden`/`present()` atomically
    /// on the main thread.
    @discardableResult
    func submitFrame(snapshot: RenderSnapshot, to layer: CAMetalLayer) -> Bool {
        let dispatchTime = CACurrentMediaTime()
        guard let generation = tryAcquireFrameSlot(at: dispatchTime) else { return false }
        renderQueue.async { [weak self] in
            guard let self else { return }
            guard self.currentRegionGeneration() == generation else {
                self.setFrameInFlight(false)
                return
            }
            let prepared = self.prepareFrame(snapshot: snapshot)
            let region = self.regionPlanner.plan(
                contentMin: prepared.contentMin,
                contentMax: prepared.contentMax,
                screenSize: self.viewportSize,
                compact: self.settings.overlayCompactRegionEnabled,
                now: snapshot.now
            )
            let geometryChanged = self.layerNeedsSync || self.lastSubmittedRegion != region
            if layer.presentsWithTransaction != geometryChanged {
                layer.presentsWithTransaction = geometryChanged
            }
            let pixelSize = region.pixelSize(scale: self.backingScale)
            if !layer.drawableSize.equalTo(pixelSize) {
                layer.drawableSize = pixelSize
            }
            let drawableStart = CACurrentMediaTime()
            guard let drawable = layer.nextDrawable() else {
                self.setFrameInFlight(false)
                return
            }
            let drawableWaitMs = max(0, (CACurrentMediaTime() - drawableStart) * 1000.0)
            let committed = self.encodePreparedFrame(
                prepared,
                snapshot: snapshot,
                region: region,
                geometryChanged: geometryChanged,
                generation: generation,
                targetTexture: drawable.texture,
                presentDrawable: drawable,
                presentLayer: layer,
                dispatchTime: dispatchTime,
                drawableWaitMs: drawableWaitMs,
                waitUntilCompleted: false
            )
            if !committed {
                self.setFrameInFlight(false)
            }
        }
        return true
    }

    /// Renders synchronously into an offscreen BGRA texture for headless demos and tests.
    func renderOffscreen(to targetTexture: MTLTexture, now: Double, skipBloom: Bool = false) {
        particleSystem.update(now: now)
        let snapshot = RenderSnapshot.capture(from: particleSystem, now: now, skipBloom: skipBloom)
        renderQueue.sync {
            let prepared = prepareFrame(snapshot: snapshot)
            _ = encodePreparedFrame(
                prepared,
                snapshot: snapshot,
                region: .full(viewportSize),
                geometryChanged: false,
                generation: 0,
                targetTexture: targetTexture,
                presentDrawable: nil,
                presentLayer: nil,
                dispatchTime: now,
                drawableWaitMs: 0,
                waitUntilCompleted: true
            )
        }
    }

    /// Region the overlay layer would composite for the given content bounds
    /// (exposed for tests/diagnostics; runs on the render queue).
    func lastRenderRegion() -> OverlayRegion {
        renderQueue.sync { renderRegion }
    }

    private struct PreparedFrame {
        var hasContent: Bool
        var clickEmitsBloom: Bool
        var trailEmitsBloom: Bool
        var hasBloomContent: Bool
        var sampledGlow: Bool
        var contentMin: SIMD2<Float>?
        var contentMax: SIMD2<Float>?
    }

    /// Builds every vertex batch for the snapshot and measures the bounds of
    /// everything that will be drawn (core geometry plus bloom halo).
    private func prepareFrame(snapshot: RenderSnapshot) -> PreparedFrame {
        let now = snapshot.now

        stagingSlot = (stagingSlot + 1) & 1
        stagingOffset = 0

        diskVertices.removeAll(keepingCapacity: true)
        ringVertices.removeAll(keepingCapacity: true)
        triangleVertices.removeAll(keepingCapacity: true)
        for idx in svgVertices.indices {
            svgVertices.values[idx].removeAll(keepingCapacity: true)
        }
        if snapshot.keyGlyphs.isEmpty {
            if !glyphBatches.isEmpty {
                glyphBatches.removeAll(keepingCapacity: false)
            }
        } else {
            for idx in glyphBatches.indices {
                glyphBatches.values[idx].vertices.removeAll(keepingCapacity: true)
            }
        }
        trailVertices.removeAll(keepingCapacity: true)

        appendDisks(from: snapshot.bursts, to: &diskVertices, colorSource: .part)
        appendRings(from: snapshot.bursts, to: &ringVertices, colorSource: .part)
        appendShards(from: snapshot.shards, triangles: &triangleVertices, svgs: &svgVertices)
        appendTrail(from: snapshot.trail, to: &trailVertices, now: now, source: .trail)
        appendKeyGlyphs(from: snapshot.keyGlyphs, to: &glyphBatches)

        // Skip all bloom work when nothing is on screen, bloom strength is zero, or load protection skips bloom.
        let hasContent = !diskVertices.isEmpty || !ringVertices.isEmpty ||
            !triangleVertices.isEmpty || !trailVertices.isEmpty ||
            svgVertices.contains(where: { !$0.value.isEmpty }) ||
            glyphBatches.contains(where: { !$0.value.vertices.isEmpty })
        let clickEmitsBloom = settings.clickBloomStrength > 0.0001 && (!diskVertices.isEmpty || !ringVertices.isEmpty)
        let trailEmitsBloom = settings.trailBloomStrength > 0.0001 && !trailVertices.isEmpty
        let hasBloomContent = !snapshot.skipBloom && bloomEnabled && settings.bloomStrength > 0.0001 && (clickEmitsBloom || trailEmitsBloom)

        let sampledGlow = colorCache.glow.isSampled
        if sampledGlow && hasBloomContent {
            sceneDiskVertices.removeAll(keepingCapacity: true)
            sceneRingVertices.removeAll(keepingCapacity: true)
            sceneTrailVertices.removeAll(keepingCapacity: true)
            if clickEmitsBloom {
                appendDisks(from: snapshot.bursts, to: &sceneDiskVertices, colorSource: .glow)
                appendRings(from: snapshot.bursts, to: &sceneRingVertices, colorSource: .glow)
            }
            if trailEmitsBloom {
                appendTrail(from: snapshot.trail, to: &sceneTrailVertices, now: now, source: .glow)
            }
        }

        var prepared = PreparedFrame(
            hasContent: hasContent,
            clickEmitsBloom: clickEmitsBloom,
            trailEmitsBloom: trailEmitsBloom,
            hasBloomContent: hasBloomContent,
            sampledGlow: sampledGlow,
            contentMin: nil,
            contentMax: nil
        )
        if hasContent {
            let bounds = contentBounds(
                bloomClick: hasBloomContent && clickEmitsBloom,
                bloomTrail: hasBloomContent && trailEmitsBloom
            )
            prepared.contentMin = bounds?.min
            prepared.contentMax = bounds?.max
        }
        return prepared
    }

    /// Bloom halo radius in points around bloom-emitting geometry.
    private func bloomHaloMarginPt() -> Float {
        let pointsPerBloomTexel = max(1.0 / Float(max(bloomResolutionScale, 0.01)), 1.0)
        return Float(1 << min(bloomLevelCount, 10)) * 2.0 * pointsPerBloomTexel + 24.0
    }

    private func contentBounds(bloomClick: Bool, bloomTrail: Bool) -> (min: SIMD2<Float>, max: SIMD2<Float>)? {
        var lo = SIMD2<Float>(repeating: .greatestFiniteMagnitude)
        var hi = SIMD2<Float>(repeating: -.greatestFiniteMagnitude)
        var found = false
        @inline(__always) func add(_ x: Float, _ y: Float) {
            let p = SIMD2(x, y)
            lo = simd_min(lo, p)
            hi = simd_max(hi, p)
            found = true
        }
        for v in diskVertices { add(v.posUV.x, v.posUV.y) }
        for v in ringVertices { add(v.a.x, v.a.y) }
        for v in triangleVertices { add(v.posUV.x, v.posUV.y) }
        for vertices in svgVertices.values { for v in vertices { add(v.posUV.x, v.posUV.y) } }
        for batch in glyphBatches.values { for v in batch.vertices { add(v.posUV.x, v.posUV.y) } }
        for v in trailVertices { add(v.posUV.x, v.posUV.y) }
        guard found else { return nil }
        // Antialiasing / subpixel safety margin for the core geometry.
        lo -= SIMD2(repeating: 4)
        hi += SIMD2(repeating: 4)

        if bloomClick || bloomTrail {
            var blo = SIMD2<Float>(repeating: .greatestFiniteMagnitude)
            var bhi = SIMD2<Float>(repeating: -.greatestFiniteMagnitude)
            var bloomFound = false
            @inline(__always) func addBloom(_ x: Float, _ y: Float) {
                let p = SIMD2(x, y)
                blo = simd_min(blo, p)
                bhi = simd_max(bhi, p)
                bloomFound = true
            }
            if bloomClick {
                for v in diskVertices { addBloom(v.posUV.x, v.posUV.y) }
                for v in ringVertices { addBloom(v.a.x, v.a.y) }
            }
            if bloomTrail {
                for v in trailVertices { addBloom(v.posUV.x, v.posUV.y) }
            }
            if bloomFound {
                let halo = SIMD2<Float>(repeating: bloomHaloMarginPt())
                lo = simd_min(lo, blo - halo)
                hi = simd_max(hi, bhi + halo)
            }
        }
        return (lo, hi)
    }

    @discardableResult
    private func encodePreparedFrame(
        _ prepared: PreparedFrame,
        snapshot: RenderSnapshot,
        region: OverlayRegion,
        geometryChanged: Bool,
        generation: UInt64,
        targetTexture: MTLTexture,
        presentDrawable: CAMetalDrawable?,
        presentLayer: CAMetalLayer?,
        dispatchTime: Double,
        drawableWaitMs: Double,
        waitUntilCompleted: Bool
    ) -> Bool {
        renderRegion = region
        let hasContent = prepared.hasContent
        let clickEmitsBloom = prepared.clickEmitsBloom
        let trailEmitsBloom = prepared.trailEmitsBloom
        let sampledGlow = prepared.sampledGlow

        let bloomBounds = prepared.hasBloomContent
            ? populateBloomBoundsAndQuadNDC(includeClick: clickEmitsBloom, includeTrail: trailEmitsBloom, region: region)
            : nil

        guard let commandBuffer = commandQueue.makeCommandBuffer() else {
            return false
        }

        var bloomRendered = false
        var finalBloomTexture: MTLTexture?
        // 1) MXFinalBloom-style multi-level bloom: 1 scene render pass + ROI-bounded compute encoder.
        if let bloomBounds,
           ensureBloomTextures(region: region),
           let hdr = hdrSceneTexture,
           !bloomDownTextures.isEmpty {
            let levelSizes = bloomDownTextures.map { (width: $0.width, height: $0.height) }
            let rois = Renderer.computeBloomROIs(
                minPt: bloomBounds.minPt,
                maxPt: bloomBounds.maxPt,
                viewportSize: region.size,
                levelSizes: levelSizes
            )
            if !rois.isEmpty {
                scenePassDescriptor.colorAttachments[0].texture = hdr
                if let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: scenePassDescriptor) {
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
                    encodeBloomCompute(hdr: hdr, rois: rois, encoder: compute)
                    compute.endEncoding()
                    finalBloomTexture = (bloomLevelCount >= 2 && !bloomUpTextures.isEmpty)
                        ? bloomUpTextures[0]
                        : bloomDownTextures[0]
                    bloomRendered = finalBloomTexture != nil
                }
            }
        }

        // 2) Draw the core effect directly to the target texture, then add bloom on top.
        screenPassDescriptor.colorAttachments[0].texture = targetTexture
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: screenPassDescriptor) else {
            return false
        }

        if hasContent && !bloomDebugView {
            drawParticles(
                disk: diskVertices,
                ring: ringVertices,
                triangle: triangleVertices,
                svg: svgVertices,
                glyphs: glyphBatches,
                trail: trailVertices,
                encoder: encoder
            )
        }

        if bloomRendered,
           let finalBloom = finalBloomTexture,
           bloomBounds != nil {
            encoder.setRenderPipelineState(bloomAddPipeline)
            encoder.setVertexBytes(&bloomQuadNDC, length: MemoryLayout<SIMD2<Float>>.stride * 6, index: 0)
            encoder.setFragmentTexture(finalBloom, index: 0)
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
            if colorCache.glow.isSampled,
               let glowTint = snapshot.glowTint {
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

        if let presentDrawable {
            let commitTime = CACurrentMediaTime()
            let drawableWidth = targetTexture.width
            let drawableHeight = targetTexture.height
            setFrameInFlight(true)
            let layerFrame = CGRect(
                x: CGFloat(region.x),
                y: CGFloat(region.y),
                width: CGFloat(region.width),
                height: CGFloat(region.height)
            )
            lastSubmittedRegion = region
            layerNeedsSync = false
            commandBuffer.addCompletedHandler { [weak self] cb in
                let completedAt = CACurrentMediaTime()
                let totalLatencyMs = max(0, (completedAt - dispatchTime) * 1000.0)
                let gpuTurnaroundMs = max(0, (completedAt - commitTime) * 1000.0)
                let gpuMs: Double
                if cb.gpuEndTime > cb.gpuStartTime && cb.gpuStartTime > 0 {
                    gpuMs = (cb.gpuEndTime - cb.gpuStartTime) * 1000.0
                } else {
                    gpuMs = gpuTurnaroundMs
                }
                self?.recordFrameCompletion(
                    turnaroundMs: max(totalLatencyMs, gpuTurnaroundMs),
                    drawableWaitMs: drawableWaitMs,
                    gpuMs: gpuMs,
                    completedAt: completedAt,
                    drawableWidth: drawableWidth,
                    drawableHeight: drawableHeight
                )
                guard cb.status == .completed else {
                    self?.renderQueue.async { [weak self] in
                        self?.layerNeedsSync = true
                    }
                    self?.setFrameInFlight(false)
                    return
                }
                guard geometryChanged, let presentLayer else {
                    presentDrawable.present()
                    self?.setFrameInFlight(false)
                    return
                }
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    if self.currentRegionGeneration() == generation {
                        CATransaction.begin()
                        CATransaction.setDisableActions(true)
                        if presentLayer.isHidden {
                            presentLayer.isHidden = false
                        }
                        if !presentLayer.frame.equalTo(layerFrame) {
                            presentLayer.frame = layerFrame
                        }
                        presentDrawable.present()
                        CATransaction.commit()
                    }
                    self.setFrameInFlight(false)
                }
            }
        }
        commandBuffer.commit()
        if waitUntilCompleted {
            commandBuffer.waitUntilCompleted()
        }
        return true
    }

    private var bloomQuadNDC: [SIMD2<Float>] = [SIMD2<Float>](repeating: .zero, count: 6)

    /// Bloom-emitter bounds (expanded by the halo) clipped to `region`, returned
    /// in region-local points; also fills the region-NDC quad for the bloom add pass.
    private func populateBloomBoundsAndQuadNDC(
        includeClick: Bool,
        includeTrail: Bool,
        region: OverlayRegion
    ) -> (minPt: SIMD2<Float>, maxPt: SIMD2<Float>)? {
        var minX = Float.greatestFiniteMagnitude
        var minY = Float.greatestFiniteMagnitude
        var maxX = -Float.greatestFiniteMagnitude
        var maxY = -Float.greatestFiniteMagnitude
        var found = false

        func expand(_ x: Float, _ y: Float) {
            if x < minX { minX = x }
            if x > maxX { maxX = x }
            if y < minY { minY = y }
            if y > maxY { maxY = y }
            found = true
        }

        if includeClick {
            for v in diskVertices { expand(v.posUV.x, v.posUV.y) }
            for v in ringVertices { expand(v.a.x, v.a.y) }
        }
        if includeTrail {
            for v in trailVertices { expand(v.posUV.x, v.posUV.y) }
        }
        guard found, region.width > 0, region.height > 0 else { return nil }

        let haloMarginPt = bloomHaloMarginPt()

        // Region-local coordinates.
        minX = max(0, minX - haloMarginPt - region.x)
        minY = max(0, minY - haloMarginPt - region.y)
        maxX = min(region.width, maxX + haloMarginPt - region.x)
        maxY = min(region.height, maxY + haloMarginPt - region.y)
        guard maxX > minX, maxY > minY else { return nil }

        let x0 = (minX / region.width) * 2.0 - 1.0
        let x1 = (maxX / region.width) * 2.0 - 1.0
        let y0 = (minY / region.height) * 2.0 - 1.0
        let y1 = (maxY / region.height) * 2.0 - 1.0

        bloomQuadNDC[0] = SIMD2(x0, y0)
        bloomQuadNDC[1] = SIMD2(x1, y0)
        bloomQuadNDC[2] = SIMD2(x1, y1)
        bloomQuadNDC[3] = SIMD2(x0, y0)
        bloomQuadNDC[4] = SIMD2(x1, y1)
        bloomQuadNDC[5] = SIMD2(x0, y1)
        return (SIMD2(minX, minY), SIMD2(maxX, maxY))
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

    private func encodeBloomCompute(hdr: MTLTexture, rois: [BloomROI], encoder: MTLComputeCommandEncoder) {
        let down0 = bloomDownTextures[0]
        let roi0 = rois[0]
        var origin0 = roi0.origin
        var end0 = roi0.end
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
        encoder.setBytes(&origin0, length: MemoryLayout<SIMD2<UInt32>>.stride, index: 2)
        encoder.setBytes(&end0, length: MemoryLayout<SIMD2<UInt32>>.stride, index: 3)
        dispatchCompute2D(pipeline: prefilterPipeline, width: roi0.width, height: roi0.height, encoder: encoder)

        for i in 1..<bloomLevelCount {
            encoder.memoryBarrier(scope: .textures)
            let src = bloomDownTextures[i - 1]
            let dst = bloomDownTextures[i]
            let srcROI = rois[i - 1]
            let dstROI = rois[i]
            var dsOrigin = dstROI.origin
            var dsEnd = dstROI.end
            var srcValidUV = srcROI.validUV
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
            encoder.setBytes(&dsOrigin, length: MemoryLayout<SIMD2<UInt32>>.stride, index: 1)
            encoder.setBytes(&dsEnd, length: MemoryLayout<SIMD2<UInt32>>.stride, index: 2)
            encoder.setBytes(&srcValidUV, length: MemoryLayout<SIMD4<Float>>.stride, index: 3)
            dispatchCompute2D(pipeline: downsamplePipeline, width: dstROI.width, height: dstROI.height, encoder: encoder)
        }

        if bloomLevelCount >= 2 {
            var sampleScale = bloomSampleScale
            for i in stride(from: bloomLevelCount - 2, through: 0, by: -1) {
                encoder.memoryBarrier(scope: .textures)
                let coarse = (i == bloomLevelCount - 2) ? bloomDownTextures[bloomLevelCount - 1] : bloomUpTextures[i + 1]
                let fine = bloomDownTextures[i]
                let dest = bloomUpTextures[i]
                let coarseROI = rois[i + 1]
                let destROI = rois[i]
                var usOrigin = destROI.origin
                var usEnd = destROI.end
                var coarseValidUV = coarseROI.validUV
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
                encoder.setBytes(&usOrigin, length: MemoryLayout<SIMD2<UInt32>>.stride, index: 2)
                encoder.setBytes(&usEnd, length: MemoryLayout<SIMD2<UInt32>>.stride, index: 3)
                encoder.setBytes(&coarseValidUV, length: MemoryLayout<SIMD4<Float>>.stride, index: 4)
                dispatchCompute2D(pipeline: upsamplePipeline, width: destROI.width, height: destROI.height, encoder: encoder)
            }
        }
    }

    private func drawParticles(
        disk: [TexturedVertex],
        ring: [RingVertex],
        triangle: [TexturedVertex],
        svg: [String: [TexturedVertex]] = [:],
        glyphs: [ObjectIdentifier: GlyphBatch] = [:],
        trail: [TexturedVertex],
        encoder: MTLRenderCommandEncoder,
        sceneTarget: Bool = false
    ) {
        let diskPipeline = sceneTarget ? sceneDiskPipeline : self.diskPipeline
        let ringPipeline = sceneTarget ? sceneRingPipeline : self.ringPipeline
        let trailPipeline = sceneTarget ? sceneTrailPipeline : self.trailPipeline

        var viewport = renderRegion.viewport
        encoder.setVertexBytes(&viewport, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)

        var diskEmission = BAEffect.disk.emission * (sceneTarget ? max(settings.clickBloomStrength, 0.0) : max(settings.clickBrightness, 1.0))
        encoder.setFragmentBytes(&diskEmission, length: MemoryLayout<Float>.size, index: 2)
        drawVertices(disk, texture: circleTexture, pipeline: diskPipeline, encoder: encoder)

        var ringEmission = BAEffect.rings.hdrIntensity * (sceneTarget ? max(settings.clickBloomStrength, 0.0) : max(settings.clickBrightness, 1.0))
        encoder.setFragmentBytes(&ringEmission, length: MemoryLayout<Float>.size, index: 2)
        drawVertices(ring, texture: ringTexture, pipeline: ringPipeline, encoder: encoder)

        var trailEmission = sceneTarget ? max(settings.trailBloomStrength, 0.0) : max(settings.trailBrightness, 1.0)
        encoder.setFragmentBytes(&trailEmission, length: MemoryLayout<Float>.size, index: 2)
        drawVertices(trail, texture: trailTexture, pipeline: trailPipeline, encoder: encoder)
        drawVertices(triangle, texture: triangleTexture, pipeline: trianglePipeline, encoder: encoder)
        if !sceneTarget {
            for (id, vertices) in svg {
                guard !vertices.isEmpty, let theme = usableThemeLookup[id] else { continue }
                drawVertices(vertices, texture: theme.texture, pipeline: svgPipeline, encoder: encoder)
            }
            for batch in glyphs.values where !batch.vertices.isEmpty {
                drawVertices(batch.vertices, texture: batch.texture, pipeline: glyphPipeline, encoder: encoder)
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

    private func resolveBurstPartColor(
        burst: ClickBurst,
        progress: Float,
        original: SIMD3<Float>,
        partCache: PartColorCache,
        partTint: SIMD3<Float>?,
        colorSource: PartColorSource
    ) -> SIMD3<Float> {
        let sampledTint = colorSource == .glow ? burst.glowTint : partTint
        let leftColor: SIMD3<Float>
        if colorSource == .glow, let tint = burst.glowTint {
            leftColor = tint
        } else {
            leftColor = partCache.resolve(original: original, t: progress, sampledTint: partTint)
        }
        return applyGlobalColorOffset(
            Renderer.resolveButtonColor(
                button: burst.button,
                progress: progress,
                original: original,
                leftColor: leftColor,
                sampledTint: sampledTint,
                cache: buttonColorCache(for: burst.button)
            )
        )
    }

    private func appendDisks(from bursts: [ClickBurst], to vertices: inout [TexturedVertex], colorSource: PartColorSource) {
        for burst in bursts {
            guard burst.showDisk else { continue }
            let lifetimeMs = burst.isTyping ? Double(settings.typingDiskLifetimeMs) : Double(settings.diskLifetimeMs)
            let progress = Float(burst.ageMs / max(lifetimeMs, 1))
            guard progress >= 0, progress < 1 else { continue }

            let alpha = BAEval.number(BAEffect.disk.alphaKeys, progress)
            guard alpha > 0.01 else { continue }

            let diskScale = (burst.isTyping ? settings.typingDiskScale : settings.diskScale) * burst.diskScaleMultiplier
            let diskOpacity = min(
                max((burst.isTyping ? settings.typingDiskOpacity : settings.clickDiskOpacity) * burst.diskOpacityMultiplier, 0),
                1
            )
            guard diskOpacity > 0.001 else { continue }
            let size = BAEffect.disk.radius * 2 * diskScale * BAEval.hermite(BAEffect.disk.sizeKeys, progress)
            let color = resolveBurstPartColor(
                burst: burst,
                progress: progress,
                original: BAEval.color(BAEffect.disk.colorKeys, progress),
                partCache: burst.isTyping ? colorCache.typingDisk : colorCache.disk,
                partTint: burst.diskTint,
                colorSource: colorSource
            )
            let material = Renderer.linearEnergy(color, intensity: BAEffect.disk.emission)
            appendTexturedQuad(
                center: burst.position,
                size: SIMD2(repeating: size),
                angle: burst.diskRotation,
                uvMin: SIMD2(0, 0),
                uvMax: SIMD2(1, 1),
                color: material,
                particleAlpha: alpha * diskOpacity,
                to: &vertices
            )
        }
    }

    private func appendRings(from bursts: [ClickBurst], to vertices: inout [RingVertex], colorSource: PartColorSource) {
        for burst in bursts {
            guard burst.showRings, !burst.rings.isEmpty else { continue }
            let lifetimeMs = burst.isTyping ? Double(settings.typingRingLifetimeMs) : Double(settings.ringLifetimeMs)
            let progress = Float(burst.ageMs / max(lifetimeMs, 1))
            guard progress >= 0, progress < 1 else { continue }

            let ringIntensity = max(burst.isTyping ? settings.typingRingIntensity : settings.clickRingIntensity, 0)
            let ringOpacity = min(
                max(burst.isTyping ? settings.typingRingOpacity * burst.ringOpacityMultiplier : settings.clickRingOpacity, 0),
                1
            )
            guard ringOpacity > 0.001, ringIntensity > 0.001 else { continue }

            let sizeFactor = BAEval.hermite(BAEffect.rings.sizeKeys, progress)
            let dissolve = BAEval.number(BAEffect.rings.dissolveKeys, progress)
            let color = resolveBurstPartColor(
                burst: burst,
                progress: progress,
                original: BAEval.color(BAEffect.rings.colorKeys, progress),
                partCache: burst.isTyping ? colorCache.typingRing : colorCache.ring,
                partTint: burst.ringTint,
                colorSource: colorSource
            )
            let material = Renderer.linearEnergy(color, intensity: BAEffect.rings.hdrIntensity * ringIntensity)

            for ring in burst.rings {
                let outerRadius = ring.radius * sizeFactor
                let width = outerRadius * BAEffect.rings.bandToOuterRadius
                let radius = outerRadius - width * 0.5
                appendRingGeometry(
                    center: burst.position,
                    radius: radius,
                    width: width,
                    rotation: ring.rotation,
                    color: material,
                    dissolveThreshold: dissolve,
                    coverageOpacity: ringOpacity,
                    to: &vertices
                )
            }
        }
    }

    private func appendShards(from shards: [ShardParticle], triangles: inout [TexturedVertex], svgs: inout [String: [TexturedVertex]]) {
        for shard in shards {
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
                let u = min(max(progress, 0), 1)
                leftColor = colorCache.particleStart + (colorCache.particleEnd - colorCache.particleStart) * u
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
                appendTexturedQuad(
                    center: shard.position,
                    size: SIMD2(repeating: size),
                    angle: cachedTheme.rotationRadians,
                    uvMin: SIMD2(0, 0),
                    uvMax: SIMD2(1, 1),
                    color: material,
                    particleAlpha: alpha * settings.triangleOpacity * shard.opacityMultiplier,
                    to: &svgs[id, default: []]
                )
                continue
            }
            let frame = shard.textureFrame % 2
            let uMin = Float(frame) * 0.5
            appendTexturedQuad(
                center: shard.position,
                size: SIMD2(repeating: size),
                angle: 0,
                uvMin: SIMD2<Float>(uMin, 0),
                uvMax: SIMD2<Float>(uMin + 0.5, 1),
                color: material,
                particleAlpha: alpha * settings.triangleOpacity * shard.opacityMultiplier,
                to: &triangles
            )
        }
    }

    private static func buildThemeLookup(
        device: MTLDevice,
        assets: [ThemeAsset],
        textureCache: inout [String: MTLTexture]
    ) -> [String: CachedThemeAsset] {
        let ids = Set(assets.map(\.id))
        for id in textureCache.keys where !ids.contains(id) {
            textureCache.removeValue(forKey: id)
        }
        var lookup: [String: CachedThemeAsset] = [:]
        for asset in assets {
            var texture = textureCache[asset.id]
            if texture == nil {
                let url = ThemeLibrary.fileURL(for: asset)
                if let rasterized = SVGRasterizer.makeTexture(device: device, url: url) {
                    textureCache[asset.id] = rasterized
                    texture = rasterized
                } else {
                    dlog("[theme] rasterize failed: \(asset.displayName)")
                }
            }
            if asset.enabled, let texture, lookup[asset.id] == nil {
                lookup[asset.id] = CachedThemeAsset(
                    texture: texture,
                    sizeMultiplier: max(asset.sizePercent, 0) / 100,
                    rotationRadians: asset.rotationDegrees * .pi / 180
                )
            }
        }
        return lookup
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

    private func appendTrail(from points: [TrailPoint], to vertices: inout [TexturedVertex], now: Double, source: TrailRibbonSource) {
        guard points.count >= 2 else { return }
        let lifetime = BAEffect.trail.lifetimeSec
        let style = source == .trail ? colorCache.trail : colorCache.glow
        let halfWidth = BAEffect.trail.width * settings.trailScale * 0.5

        trailFades.removeAll(keepingCapacity: true)
        trailColors.removeAll(keepingCapacity: true)
        trailFades.reserveCapacity(points.count)
        trailColors.reserveCapacity(points.count)
        for point in points {
            let age = max(0, min(1, (now - point.time) / lifetime))
            let ageF = Float(age)
            trailFades.append(max(1 - ageF, 0))
            let tint = source == .trail ? point.tint : point.glowTint
            let baseBytes = style.resolve(original: colorCache.originalTrailBytes, t: ageF, sampledTint: tint)
            trailColors.append(applyGlobalColorOffset(trailPointColor(point: point, baseBytes: baseBytes)))
        }

        if settings.trailSmoothingEnabled && points.count >= 3 {
            smoothedAnchorIndices.removeAll(keepingCapacity: true)
            smoothedAnchorIndices.reserveCapacity(points.count)
            smoothedAnchorIndices.append(0)
            for i in 1..<(points.count - 1) {
                let pt = points[i]
                guard pt.isSample else { continue }
                let prevAnchor = points[smoothedAnchorIndices[smoothedAnchorIndices.count - 1]]
                let dist = simd_distance(pt.position, prevAnchor.position)
                let buttonChanged = pt.button != prevAnchor.button || pt.transitionFromButton != nil
                if dist >= 3.0 || buttonChanged {
                    smoothedAnchorIndices.append(i)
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
                        smoothedPositions.append(TrailCurveSmoother.evalCentripetalCatmullRom(p0: p0, p1: p1, p2: p2, p3: p3, u: u))
                        smoothedFades.append(fade0 + (fade1 - fade0) * u)
                        smoothedColors.append(ribbonSegmentColor(from: color0, to: color1, t: u, hueInterpolate: hueInterpolate))
                    }
                }

                buildTrailRibbon(
                    positions: smoothedPositions,
                    fades: smoothedFades,
                    colors: smoothedColors,
                    hueStepsPerSegment: nil,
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
                rawTrailHueSteps.append(
                    segmentHueSteps(
                        fromPoint: points[i - 1],
                        toPoint: points[i],
                        color0: trailColors[i - 1],
                        color1: trailColors[i],
                        style: style
                    )
                )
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
        style: PartColorCache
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
        hueStepsPerSegment: [Int]?,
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
            let hueSteps = (hueStepsPerSegment != nil && fromIdx < hueStepsPerSegment!.count)
                ? hueStepsPerSegment![fromIdx]
                : 1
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

    private func appendTexturedQuad(
        center: SIMD2<Float>,
        size: SIMD2<Float>,
        angle: Float,
        uvMin: SIMD2<Float>,
        uvMax: SIMD2<Float>,
        color: SIMD3<Float>,
        particleAlpha: Float,
        to vertices: inout [TexturedVertex]
    ) {
        let halfW = size.x * 0.5
        let halfH = size.y * 0.5
        let c = cos(angle)
        let s = sin(angle)
        let p0 = center + SIMD2(-halfW * c + halfH * s, -halfW * s - halfH * c)
        let p1 = center + SIMD2(halfW * c + halfH * s, halfW * s - halfH * c)
        let p2 = center + SIMD2(halfW * c - halfH * s, halfW * s + halfH * c)
        let p3 = center + SIMD2(-halfW * c - halfH * s, -halfW * s + halfH * c)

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

    private func appendKeyGlyphs(from keyGlyphs: [KeyGlyphParticle], to batches: inout [ObjectIdentifier: GlyphBatch]) {
        guard !keyGlyphs.isEmpty, settings.typingOpacity > 0.001 else { return }
        let style = TypingFontStyle(rawValue: settings.typingFontStyle) ?? .bold
        let opacity = min(max(settings.typingOpacity, 0), 1)

        for glyph in keyGlyphs {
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

            let alpha = baseAlpha * opacity * glyph.opacityMultiplier
            guard scaleCurve > 0.01, alpha > 0.01 else { continue }

            let fontSize = glyph.fontSize ?? settings.typingFontSize
            guard let cached = glyphCache.glyph(
                for: glyph.text,
                fontName: settings.typingFontName,
                style: style,
                fontSize: fontSize,
                backingScale: backingScale
            ) else {
                continue
            }

            let baseColor = colorCache.typing.resolve(
                original: BAEval.color(BAEffect.shards.colorKeys, progress),
                t: progress,
                sampledTint: glyph.tint
            )
            let linearColor = Renderer.linearEnergy(applyGlobalColorOffset(baseColor), intensity: 1.0)
            let drawSize = cached.sizePt * scaleCurve
            // Row 0 of the Quartz grayscale glyph mask is the top of the upright
            // character, so top vertices (+halfH) map to v = 0 and bottom (-halfH) to v = 1.
            let batchKey = ObjectIdentifier(cached.texture)
            var batch = batches[batchKey] ?? GlyphBatch(texture: cached.texture)
            appendTexturedQuad(
                center: glyph.currentPosition,
                size: drawSize,
                angle: angle,
                uvMin: SIMD2(0, 1),
                uvMax: SIMD2(1, 0),
                color: linearColor,
                particleAlpha: alpha,
                to: &batch.vertices
            )
            batches[batchKey] = batch
        }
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
        let uvSpan = BAEffect.rings.textureUvMax - uvMin

        func corner(_ lx: Float, _ ly: Float) -> RingVertex {
            let local = SIMD2<Float>(lx, ly)
            return RingVertex(
                position: center + local, localPos: local,
                innerEdge: innerEdge, outerEdge: outerEdge, rotation: rotation, direction: 1,
                color: color, dissolveThreshold: dissolveThreshold, coverageOpacity: coverageOpacity,
                uvMin: uvMin, uvSpan: uvSpan
            )
        }

        let v0 = corner(-extent, -extent)
        let v1 = corner(extent, -extent)
        let v2 = corner(extent, extent)
        let v3 = corner(-extent, extent)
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

    private func drawVertices<T>(
        _ vertices: [T],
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

    private func updateProjection(boundsSize: CGSize, backingScale: CGFloat) {
        let clampedScale = max(backingScale, 1.0)
        if !currentBoundsSize.equalTo(boundsSize) || abs(self.backingScale - clampedScale) > 0.001 {
            layerNeedsSync = true
        }
        currentBoundsSize = boundsSize
        viewportSize = SIMD2(Float(max(boundsSize.width, 1)), Float(max(boundsSize.height, 1)))
        self.backingScale = clampedScale

        guard boundsSize.width > 0, boundsSize.height > 0 else { return }

        // Bloom is soft, so base dimensions on logical points (0.5x normally,
        // 0.25x under GPU pressure) rather than native Retina pixels. Textures are
        // allocated lazily only when a frame actually emits bloom.
        let bloomWidth = max(1, Int(boundsSize.width * bloomResolutionScale))
        let bloomHeight = max(1, Int(boundsSize.height * bloomResolutionScale))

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

        // Bloom textures are sized per frame to the compact render region
        // (see ensureBloomTextures(region:)); a level-count change reallocates there.
        if bloomDownTextures.count != bloomLevelCount {
            sceneSize = .zero
            hdrSceneTexture = nil
            bloomDownTextures.removeAll()
            bloomUpTextures.removeAll()
        }
    }

    /// Allocates (or reuses) the HDR scene + bloom pyramid sized to `region`
    /// so clears, stores and compute passes only ever touch the compact area.
    private func ensureBloomTextures(region: OverlayRegion) -> Bool {
        let scale = Float(max(bloomResolutionScale, 0.01))
        let bloomWidth = max(1, Int((region.width * scale).rounded(.up)))
        let bloomHeight = max(1, Int((region.height * scale).rounded(.up)))
        sceneSize = CGSize(width: bloomWidth, height: bloomHeight)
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
        pixelFormat: MTLPixelFormat,
        blendOver: Bool = false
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
        attachment.destinationRGBBlendFactor = blendOver ? .oneMinusSourceAlpha : .one
        attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha

        return try device.makeRenderPipelineState(descriptor: descriptor)
    }

    private static func loadTexture(
        device: MTLDevice,
        name: String,
        ext: String,
        width: Int,
        height: Int,
        pixelFormat: MTLPixelFormat
    ) -> MTLTexture? {
        guard let url = findResourceURL(name: name, ext: ext),
              let data = try? Data(contentsOf: url) else {
            dlog("[renderer] texture \(name).\(ext): file not found")
            return nil
        }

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