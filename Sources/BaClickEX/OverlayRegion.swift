import Foundation
import simd

/// Axis-aligned rectangle in overlay-local points (bottom-left origin, y up),
/// i.e. the same space every particle/trail/glyph vertex is built in.
struct OverlayRegion: Equatable {
    var x: Float
    var y: Float
    var width: Float
    var height: Float

    var maxX: Float { x + width }
    var maxY: Float { y + height }
    var area: Float { width * height }
    var origin: SIMD2<Float> { SIMD2(x, y) }
    var size: SIMD2<Float> { SIMD2(width, height) }
    /// Vertex-shader uniform: xy = origin, zw = size.
    var viewport: SIMD4<Float> { SIMD4(x, y, max(width, 1), max(height, 1)) }

    static func full(_ screenSize: SIMD2<Float>) -> OverlayRegion {
        OverlayRegion(x: 0, y: 0, width: max(screenSize.x, 1), height: max(screenSize.y, 1))
    }

    func contains(min lo: SIMD2<Float>, max hi: SIMD2<Float>) -> Bool {
        lo.x >= x && lo.y >= y && hi.x <= maxX && hi.y <= maxY
    }

    func fits(in screenSize: SIMD2<Float>) -> Bool {
        x >= 0 && y >= 0 && maxX <= screenSize.x + 0.5 && maxY <= screenSize.y + 0.5
    }

    /// Drawable size in pixels for a given points->pixels scale.
    func pixelSize(scale: CGFloat) -> CGSize {
        let s = max(scale, 0.01)
        return CGSize(
            width: max(1, (CGFloat(width) * s).rounded()),
            height: max(1, (CGFloat(height) * s).rounded())
        )
    }
}

/// Chooses the rectangle the overlay actually composites each frame.
///
/// macOS/WindowServer has no partial-present for `CAMetalLayer`: every present
/// dirties the layer's whole bounds. A full-screen transparent layer therefore
/// forces a full-display recomposite (and blends a full-screen surface into
/// every window drag) at the effect frame rate. Keeping the layer as small as
/// the live effects needs turns that into a small local blend.
///
/// The planner is deliberately sticky so the drawable is rarely reallocated:
///  - content still inside the current region -> keep it unchanged;
///  - content left it but fits the current size -> slide (position only);
///  - content needs more room -> grow with slack, snapped to a coarse grid;
///  - region stays much larger than needed for `shrinkDelay` -> shrink.
struct OverlayRegionPlanner {
    static let originQuantum: Float = 64
    static let quantum: Float = originQuantum
    static let sizeBuckets: [Float] = [256, 384, 512, 768, 1024, 1536, 2048, 3072]
    /// Extra room on every side so small cursor motions don't relocate.
    static let slack: Float = 96
    static let shrinkAreaRatio: Float = 3.0
    static let shrinkDelay: Double = 2.5

    private(set) var region: OverlayRegion?
    private var oversizedSince: Double?

    mutating func reset() {
        region = nil
        oversizedSince = nil
    }

    static func snapUp(_ value: Float) -> Float {
        max(originQuantum, (value / originQuantum).rounded(.up) * originQuantum)
    }

    /// Snaps a dimension up to the smallest coarse bucket >= `value`, clamped to `maxDim`.
    static func snapSizeBucket(_ value: Float, maxDim: Float) -> Float {
        let limit = max(maxDim, 1)
        for bucket in sizeBuckets where bucket >= value {
            return min(bucket, limit)
        }
        return limit
    }

    /// - Parameters:
    ///   - contentMin/contentMax: bounds of everything drawn this frame (including
    ///     any bloom halo) in overlay-local points; `nil` for an empty frame.
    ///   - screenSize: overlay (display) size in points.
    ///   - compact: `false` restores the legacy full-screen surface.
    mutating func plan(
        contentMin: SIMD2<Float>?,
        contentMax: SIMD2<Float>?,
        screenSize: SIMD2<Float>,
        compact: Bool,
        now: Double
    ) -> OverlayRegion {
        let screen = SIMD2(max(screenSize.x, 1), max(screenSize.y, 1))
        let full = OverlayRegion.full(screen)
        guard compact else {
            region = full
            oversizedSince = nil
            return full
        }

        if let r = region, !r.fits(in: screen) {
            region = nil
            oversizedSince = nil
        }

        var lo = SIMD2<Float>(0, 0)
        var hi = SIMD2<Float>(0, 0)
        var hasContent = false
        if let cmin = contentMin, let cmax = contentMax {
            lo = simd_max(cmin, SIMD2(0, 0))
            hi = simd_min(cmax, screen)
            hasContent = hi.x > lo.x && hi.y > lo.y
        }

        guard hasContent else {
            // Empty frame: keep (and clear) whatever is currently presented.
            if let r = region { return r }
            let r = OverlayRegion(x: 0, y: 0, width: min(Self.quantum, screen.x), height: min(Self.quantum, screen.y))
            region = r
            return r
        }

        let needW = hi.x - lo.x
        let needH = hi.y - lo.y
        let targetW = Self.snapSizeBucket(needW + 2 * Self.slack, maxDim: screen.x)
        let targetH = Self.snapSizeBucket(needH + 2 * Self.slack, maxDim: screen.y)

        var allowSizeReuse = true
        if let r = region, r.contains(min: lo, max: hi) {
            if r.area > targetW * targetH * Self.shrinkAreaRatio {
                let since = oversizedSince ?? now
                oversizedSince = since
                if now - since < Self.shrinkDelay {
                    return r
                }
                allowSizeReuse = false
            } else {
                oversizedSince = nil
                return r
            }
        }

        var w = targetW
        var h = targetH
        if allowSizeReuse, let r = region, r.width >= targetW, r.height >= targetH {
            // Slide only: same drawable size, no reallocation.
            w = r.width
            h = r.height
        }

        let center = (lo + hi) * 0.5
        var x = ((center.x - w * 0.5) / Self.originQuantum).rounded(.down) * Self.originQuantum
        var y = ((center.y - h * 0.5) / Self.originQuantum).rounded(.down) * Self.originQuantum
        x = min(max(x, 0), max(0, screen.x - w))
        y = min(max(y, 0), max(0, screen.y - h))
        // Grid snapping moves the origin by < quantum < slack, but make sure
        // the content is always fully covered (e.g. after edge clamping).
        if lo.x < x { x = lo.x }
        if lo.y < y { y = lo.y }
        if hi.x > x + w { x = max(0, hi.x - w) }
        if hi.y > y + h { y = max(0, hi.y - h) }

        let next = OverlayRegion(x: x, y: y, width: w, height: h)
        region = next
        oversizedSince = nil
        return next
    }
}
