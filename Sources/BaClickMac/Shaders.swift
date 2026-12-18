import Foundation
import simd

/// Metal shader source compiled at runtime so the Swift Package Manager build
/// does not depend on Xcode's Metal library packaging.
enum ShaderSource {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct TexturedVertex {
        float4 posUV;      // xy = position, zw = uv
        float4 colorAlpha; // rgb = color, w = particleAlpha
    };

    struct RingVertex {
        float4 a; // position.xy, localPos.xy
        float4 b; // innerEdge, outerEdge, rotation, direction
        float4 c; // color.rgb + dissolveThreshold
        float4 d; // coverageOpacity, uvMin, uvSpan, 0
    };

    struct TexturedVertexOut {
        float4 position [[position]];
        float2 uv;
        float3 color;
        float particleAlpha;
    };

    struct RingVertexOut {
        float4 position [[position]];
        float2 localPos;
        float4 ringParams; // x = innerEdge, y = outerEdge, z = rotation, w = direction
        float3 color;
        float dissolveThreshold;
        float coverageOpacity;
        float2 uvParams;   // x = uvMin, y = uvSpan
    };

    float linearToSrgb(float value) {
        float c = clamp(value, 0.0, 1.0);
        if (c <= 0.0031308) {
            return c * 12.92;
        }
        return 1.055 * pow(c, 1.0 / 2.4) - 0.055;
    }

    vertex TexturedVertexOut textured_vertex(
        const device TexturedVertex *vertices [[buffer(0)]],
        constant float2 &viewportSize [[buffer(1)]],
        uint vid [[vertex_id]]
    ) {
        TexturedVertex v = vertices[vid];
        TexturedVertexOut out;
        float2 ndc = v.posUV.xy / viewportSize * 2.0 - 1.0;
        out.position = float4(ndc, 0.0, 1.0);
        out.uv = v.posUV.zw;
        out.color = v.colorAlpha.rgb;
        out.particleAlpha = v.colorAlpha.w;
        return out;
    }

    vertex RingVertexOut ring_vertex(
        const device RingVertex *vertices [[buffer(0)]],
        constant float2 &viewportSize [[buffer(1)]],
        uint vid [[vertex_id]]
    ) {
        RingVertex v = vertices[vid];
        RingVertexOut out;
        float2 ndc = v.a.xy / viewportSize * 2.0 - 1.0;
        out.position = float4(ndc, 0.0, 1.0);
        out.localPos = v.a.zw;
        out.ringParams = v.b;
        out.color = v.c.rgb;
        out.dissolveThreshold = v.c.w;
        out.coverageOpacity = v.d.x;
        out.uvParams = v.d.yz;
        return out;
    }

    // Disk: Circle_01. The red channel is the texture alpha/coverage.
    fragment float4 disk_fragment(
        TexturedVertexOut in [[stage_in]],
        texture2d<float> tex [[texture(0)]],
        sampler samp [[sampler(0)]],
        constant float &emissionScale [[buffer(2)]]
    ) {
        float4 s = tex.sample(samp, in.uv);
        float textureAlpha = s.r;
        float3 emission = s.rgb * max(in.color, float3(0.0)) * textureAlpha * max(emissionScale, 0.0);
        float alpha = textureAlpha * clamp(in.particleAlpha, 0.0, 1.0);
        float3 srgb = float3(linearToSrgb(emission.r), linearToSrgb(emission.g), linearToSrgb(emission.b));
        return float4(srgb * alpha, alpha);
    }

    // Dissolve ring: Ring3 alpha texture is R8, evaluated analytically in polar space.
    fragment float4 ring_fragment(
        RingVertexOut in [[stage_in]],
        texture2d<float> tex [[texture(0)]],
        sampler samp [[sampler(0)]],
        constant float &emissionScale [[buffer(2)]]
    ) {
        float r = length(in.localPos);
        float innerEdge = in.ringParams.x;
        float outerEdge = in.ringParams.y;
        if (r < innerEdge || r > outerEdge) {
            discard_fragment();
        }
        float width = max(outerEdge - innerEdge, 0.0001);
        float v = in.uvParams.x + in.uvParams.y * ((r - innerEdge) / width);
        float angle = atan2(in.localPos.y, in.localPos.x) - in.ringParams.z;
        float progress = fract(angle * 0.15915494309);
        float u = in.uvParams.x + in.uvParams.y * (in.ringParams.w > 0.0 ? progress : (1.0 - progress));
        float textureAlpha = tex.sample(samp, float2(u, v)).r;
        if (textureAlpha < in.dissolveThreshold) {
            discard_fragment();
        }
        textureAlpha = clamp(textureAlpha, 0.0, 1.0);
        float3 emission = max(in.color, float3(0.0)) * max(emissionScale, 0.0) * textureAlpha;
        float alpha = textureAlpha * clamp(in.coverageOpacity, 0.0, 1.0);
        float3 srgb = float3(linearToSrgb(emission.r), linearToSrgb(emission.g), linearToSrgb(emission.b));
        return float4(srgb * alpha, alpha);
    }

    // HDR scene disk: unclamped linear emission for MXFinalBloom.
    fragment float4 disk_scene_fragment(
        TexturedVertexOut in [[stage_in]],
        texture2d<float> tex [[texture(0)]],
        sampler samp [[sampler(0)]],
        constant float &emissionScale [[buffer(2)]]
    ) {
        float4 s = tex.sample(samp, in.uv);
        float textureAlpha = s.r;
        float3 emission = s.rgb * max(in.color, float3(0.0)) * textureAlpha * max(emissionScale, 0.0);
        float alpha = textureAlpha * clamp(in.particleAlpha, 0.0, 1.0);
        return float4(emission, alpha);
    }

    // HDR scene ring: unclamped linear emission for MXFinalBloom.
    fragment float4 ring_scene_fragment(
        RingVertexOut in [[stage_in]],
        texture2d<float> tex [[texture(0)]],
        sampler samp [[sampler(0)]],
        constant float &emissionScale [[buffer(2)]]
    ) {
        float r = length(in.localPos);
        float innerEdge = in.ringParams.x;
        float outerEdge = in.ringParams.y;
        if (r < innerEdge || r > outerEdge) {
            discard_fragment();
        }
        float width = max(outerEdge - innerEdge, 0.0001);
        float v = in.uvParams.x + in.uvParams.y * ((r - innerEdge) / width);
        float angle = atan2(in.localPos.y, in.localPos.x) - in.ringParams.z;
        float progress = fract(angle * 0.15915494309);
        float u = in.uvParams.x + in.uvParams.y * (in.ringParams.w > 0.0 ? progress : (1.0 - progress));
        float textureAlpha = tex.sample(samp, float2(u, v)).r;
        if (textureAlpha < in.dissolveThreshold) {
            discard_fragment();
        }
        textureAlpha = clamp(textureAlpha, 0.0, 1.0);
        float3 emission = max(in.color, float3(0.0)) * max(emissionScale, 0.0) * textureAlpha;
        float alpha = textureAlpha * clamp(in.coverageOpacity, 0.0, 1.0);
        return float4(emission, alpha);
    }

    // Shards: Triangle_02_1. Alpha modulates emission.
    fragment float4 triangle_fragment(
        TexturedVertexOut in [[stage_in]],
        texture2d<float> tex [[texture(0)]],
        sampler samp [[sampler(0)]]
    ) {
        float4 s = tex.sample(samp, in.uv);
        float particleAlpha = clamp(in.particleAlpha, 0.0, 1.0);
        float coverage = s.a * particleAlpha;
        float3 emission = s.rgb * max(in.color, float3(0.0)) * coverage;
        float3 srgb = float3(linearToSrgb(emission.r), linearToSrgb(emission.g), linearToSrgb(emission.b));
        return float4(srgb * coverage, coverage);
    }

    // Imported SVG shards: keep the file's own colors (no BA particle tint).
    fragment float4 svg_fragment(
        TexturedVertexOut in [[stage_in]],
        texture2d<float> tex [[texture(0)]],
        sampler samp [[sampler(0)]]
    ) {
        float4 s = tex.sample(samp, in.uv);
        float particleAlpha = clamp(in.particleAlpha, 0.0, 1.0);
        float coverage = s.a * particleAlpha;
        float3 emission = s.rgb * coverage;
        float3 srgb = float3(linearToSrgb(emission.r), linearToSrgb(emission.g), linearToSrgb(emission.b));
        return float4(srgb * coverage, coverage);
    }

    // Keystroke glyph mask: R8 alpha coverage tinted by in.color and modulated by in.particleAlpha.
    fragment float4 glyph_fragment(
        TexturedVertexOut in [[stage_in]],
        texture2d<float> tex [[texture(0)]],
        sampler samp [[sampler(0)]]
    ) {
        float mask = tex.sample(samp, in.uv).r;
        float alpha = mask * clamp(in.particleAlpha, 0.0, 1.0);
        if (alpha <= 0.001) {
            discard_fragment();
        }
        float3 rgb = max(in.color, float3(0.0));
        float3 srgb = float3(linearToSrgb(rgb.r), linearToSrgb(rgb.g), linearToSrgb(rgb.b));
        return float4(srgb * alpha, alpha);
    }

    // Trail: Trail_03. Emission does not get modulated by alpha.
    // Window (SDR) trail: tone-mapped. The Trail_03 texture itself carries the
    // longitudinal fade and transverse falloff (the "stretched teardrop"), so
    // we sample it directly — no synthetic curve overrides.
    fragment float4 trail_fragment(
        TexturedVertexOut in [[stage_in]],
        texture2d<float> tex [[texture(0)]],
        sampler samp [[sampler(0)]],
        constant float &emissionScale [[buffer(2)]]
    ) {
        float4 s = tex.sample(samp, in.uv);
        float particleAlpha = clamp(in.particleAlpha, 0.0, 1.0);
        // Trail_03 keeps its shape in RGB (teardrop) with a constant alpha;
        // coverage must follow the texture brightness so the fading tail
        // becomes transparent instead of an opaque black block.
        float textureShape = max(max(s.r, s.g), s.b);
        float coverage = s.a * textureShape * particleAlpha;
        float3 emission = s.rgb * max(in.color, float3(0.0)) * particleAlpha * max(emissionScale, 0.0);
        float3 srgb = float3(linearToSrgb(emission.r), linearToSrgb(emission.g), linearToSrgb(emission.b));
        return float4(srgb * coverage, coverage);
    }

    // Scene trail: HDR linear output (no clamp/tonemap) so the Bloom pass gets
    // true >1 energy for the glow, like MXFinalBloom. Same direct sampling of
    // the Trail_03 texture.
    fragment float4 trail_scene_fragment(
        TexturedVertexOut in [[stage_in]],
        texture2d<float> tex [[texture(0)]],
        sampler samp [[sampler(0)]],
        constant float &emissionScale [[buffer(2)]]
    ) {
        float4 s = tex.sample(samp, in.uv);
        float particleAlpha = clamp(in.particleAlpha, 0.0, 1.0);
        float textureShape = max(max(s.r, s.g), s.b);
        float coverage = s.a * textureShape * particleAlpha;
        float3 emission = s.rgb * max(in.color, float3(0.0)) * particleAlpha * max(emissionScale, 0.0);
        return float4(emission, coverage);
    }

    struct FullscreenOut {
        float4 position [[position]];
        float2 uv;
    };

    vertex FullscreenOut fullscreen_vertex(uint vid [[vertex_id]]) {
        float2 positions[3] = {
            float2(-1.0, -1.0),
            float2(3.0, -1.0),
            float2(-1.0, 3.0)
        };
        FullscreenOut out;
        out.position = float4(positions[vid], 0.0, 1.0);
        out.uv = positions[vid] * 0.5 + 0.5;
        return out;
    }

    vertex FullscreenOut bloom_quad_vertex(
        const device float2 *ndcPositions [[buffer(0)]],
        uint vid [[vertex_id]]
    ) {
        float2 pos = ndcPositions[vid];
        FullscreenOut out;
        out.position = float4(pos, 0.0, 1.0);
        out.uv = pos * 0.5 + 0.5;
        return out;
    }

    // MXFinalBloom compute kernels (prefilter + pyramid downsample/upsample in one encoder).
    kernel void prefilter_kernel(
        texture2d<float, access::sample> src [[texture(0)]],
        texture2d<float, access::write> dst [[texture(1)]],
        sampler samp [[sampler(0)]],
        constant float4 &texels [[buffer(0)]], // xy = srcTexel, zw = dstTexel
        constant float4 &threshold [[buffer(1)]],
        constant float &clampValue [[buffer(2)]],
        uint2 gid [[thread_position_in_grid]]
    ) {
        if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) {
            return;
        }
        float2 uv = (float2(gid) + 0.5) * texels.zw;
        float2 srcTexel = texels.xy;
        float3 a = src.sample(samp, uv + srcTexel * float2(-2.0, -2.0)).rgb;
        float3 b = src.sample(samp, uv + srcTexel * float2( 0.0, -2.0)).rgb;
        float3 c = src.sample(samp, uv + srcTexel * float2( 2.0, -2.0)).rgb;
        float3 d = src.sample(samp, uv + srcTexel * float2(-2.0,  0.0)).rgb;
        float3 e = src.sample(samp, uv).rgb;
        float3 f = src.sample(samp, uv + srcTexel * float2( 2.0,  0.0)).rgb;
        float3 g = src.sample(samp, uv + srcTexel * float2(-2.0,  2.0)).rgb;
        float3 h = src.sample(samp, uv + srcTexel * float2( 0.0,  2.0)).rgb;
        float3 i = src.sample(samp, uv + srcTexel * float2( 2.0,  2.0)).rgb;
        float3 j = src.sample(samp, uv + srcTexel * float2(-1.0, -1.0)).rgb;
        float3 k = src.sample(samp, uv + srcTexel * float2( 1.0, -1.0)).rgb;
        float3 l = src.sample(samp, uv + srcTexel * float2(-1.0,  1.0)).rgb;
        float3 m = src.sample(samp, uv + srcTexel * float2( 1.0,  1.0)).rgb;

        float3 filtered = e * 0.125
            + (j + k + l + m) * 0.125
            + (b + d + f + h) * 0.0625
            + (a + c + g + i) * 0.03125;
        float3 col = min(filtered, float3(min(64000.0, clampValue)));

        float brightness = max(max(col.r, col.g), col.b);
        float soft = brightness - threshold.y;
        soft = clamp(soft, 0.0, threshold.z);
        soft = soft * soft * threshold.w;
        float contribution = max(soft, brightness - threshold.x);
        contribution /= max(brightness, 0.0001);
        dst.write(float4(col * contribution, 1.0), gid);
    }

    kernel void downsample_kernel(
        texture2d<float, access::sample> src [[texture(0)]],
        texture2d<float, access::write> dst [[texture(1)]],
        sampler samp [[sampler(0)]],
        constant float4 &texels [[buffer(0)]], // xy = srcTexel, zw = dstTexel
        uint2 gid [[thread_position_in_grid]]
    ) {
        if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) {
            return;
        }
        float2 uv = (float2(gid) + 0.5) * texels.zw;
        float2 srcTexel = texels.xy;
        float3 a = src.sample(samp, uv + srcTexel * float2(-2.0, -2.0)).rgb;
        float3 b = src.sample(samp, uv + srcTexel * float2( 0.0, -2.0)).rgb;
        float3 c = src.sample(samp, uv + srcTexel * float2( 2.0, -2.0)).rgb;
        float3 d = src.sample(samp, uv + srcTexel * float2(-2.0,  0.0)).rgb;
        float3 e = src.sample(samp, uv).rgb;
        float3 f = src.sample(samp, uv + srcTexel * float2( 2.0,  0.0)).rgb;
        float3 g = src.sample(samp, uv + srcTexel * float2(-2.0,  2.0)).rgb;
        float3 h = src.sample(samp, uv + srcTexel * float2( 0.0,  2.0)).rgb;
        float3 i = src.sample(samp, uv + srcTexel * float2( 2.0,  2.0)).rgb;
        float3 j = src.sample(samp, uv + srcTexel * float2(-1.0, -1.0)).rgb;
        float3 k = src.sample(samp, uv + srcTexel * float2( 1.0, -1.0)).rgb;
        float3 l = src.sample(samp, uv + srcTexel * float2(-1.0,  1.0)).rgb;
        float3 m = src.sample(samp, uv + srcTexel * float2( 1.0,  1.0)).rgb;

        float3 filtered = e * 0.125
            + (j + k + l + m) * 0.125
            + (b + d + f + h) * 0.0625
            + (a + c + g + i) * 0.03125;
        dst.write(float4(filtered, 1.0), gid);
    }

    kernel void upsample_kernel(
        texture2d<float, access::sample> coarse [[texture(0)]],
        texture2d<float, access::read> fine [[texture(1)]],
        texture2d<float, access::write> dst [[texture(2)]],
        sampler samp [[sampler(0)]],
        constant float4 &texels [[buffer(0)]], // xy = coarseTexel, zw = dstTexel
        constant float &sampleScale [[buffer(1)]],
        uint2 gid [[thread_position_in_grid]]
    ) {
        if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) {
            return;
        }
        float2 uv = (float2(gid) + 0.5) * texels.zw;
        float2 o = texels.xy * sampleScale * 0.75;
        float3 acc =
            coarse.sample(samp, uv + float2(-o.x, -o.y)).rgb * 1.0 +
            coarse.sample(samp, uv + float2( 0.0, -o.y)).rgb * 2.0 +
            coarse.sample(samp, uv + float2( o.x, -o.y)).rgb * 1.0 +
            coarse.sample(samp, uv + float2(-o.x,  0.0)).rgb * 2.0 +
            coarse.sample(samp, uv).rgb                      * 4.0 +
            coarse.sample(samp, uv + float2( o.x,  0.0)).rgb * 2.0 +
            coarse.sample(samp, uv + float2(-o.x,  o.y)).rgb * 1.0 +
            coarse.sample(samp, uv + float2( 0.0,  o.y)).rgb * 2.0 +
            coarse.sample(samp, uv + float2( o.x,  o.y)).rgb * 1.0;
        dst.write(float4(acc * (1.0 / 16.0) + fine.read(gid).rgb, 1.0), gid);
    }

    // Bloom overlay: 9-tap tent composite added on top of the already-drawn
    // core, with intensity conversion 2^(I/10)-1.
    fragment float4 bloom_add_fragment(
        FullscreenOut in [[stage_in]],
        texture2d<float> bloom [[texture(0)]],
        texture2d<float> scene [[texture(1)]],
        sampler samp [[sampler(0)]],
        constant float2 &bloomTexel [[buffer(0)]],
        constant float2 &sampleScaleAndIntensity [[buffer(1)]],
        constant float &falloff [[buffer(2)]],
        constant float4 &bloomInner [[buffer(3)]],
        constant float4 &bloomOuter [[buffer(4)]],
        constant float &bloomTintMix [[buffer(5)]]
    ) {
        float2 uv = float2(in.uv.x, 1.0 - in.uv.y);
        float2 o = bloomTexel * sampleScaleAndIntensity.x * 0.75;
        float3 acc =
            bloom.sample(samp, uv + float2(-o.x, -o.y)).rgb * 1.0 +
            bloom.sample(samp, uv + float2( 0.0, -o.y)).rgb * 2.0 +
            bloom.sample(samp, uv + float2( o.x, -o.y)).rgb * 1.0 +
            bloom.sample(samp, uv + float2(-o.x,  0.0)).rgb * 2.0 +
            bloom.sample(samp, uv).rgb                      * 4.0 +
            bloom.sample(samp, uv + float2( o.x,  0.0)).rgb * 2.0 +
            bloom.sample(samp, uv + float2(-o.x,  o.y)).rgb * 1.0 +
            bloom.sample(samp, uv + float2( 0.0,  o.y)).rgb * 2.0 +
            bloom.sample(samp, uv + float2( o.x,  o.y)).rgb * 1.0;
        float3 e = acc * ((1.0 / 16.0) * sampleScaleAndIntensity.y);

        float lum = max(max(e.r, e.g), e.b);
        if (lum <= 0.0001) {
            return float4(0.0);
        }
        // Point-source falloff: a = lum/(lum+k). Lifts the faint mid/far halo
        // so the overall glow is visible, stays smooth toward a bright but
        // narrow core (no flat filled blob), ~1/r^2-like.
        float a = clamp(lum / (lum + max(falloff, 0.05)), 0.0, 1.0) * smoothstep(0.0001, 0.001, lum);
        // Premultiplied src-over. Inner/outer tints come from settings so the
        // trail core color and the glow color can be chosen separately.
        float3 n = e / lum;
        float3 tint = mix(bloomOuter.rgb, bloomInner.rgb, a);
        n = mix(n, tint, bloomTintMix);
        return float4(n * a, a);
    }
    """
}

/// CPU-side copy of the bloom overlay pixel so tests can check compositing
/// without starting the GUI. The Metal `bloom_add_fragment` must stay in sync.
enum BloomComposite {
    static func haloOverlay(
        normalizedEnergy n: SIMD3<Float>,
        coverage a: Float,
        inner: SIMD3<Float> = EffectColoring.originalBloomInner,
        outer: SIMD3<Float> = EffectColoring.originalBloomInner,
        mixAmount: Float = EffectColoring.bloomMix
    ) -> SIMD4<Float> {
        let coverage = min(max(a, 0), 1)
        let tint = outer + (inner - outer) * coverage
        let mixed = n + (tint - n) * mixAmount
        return SIMD4(mixed.x * coverage, mixed.y * coverage, mixed.z * coverage, coverage)
    }

    /// Opaque desktop under a premultiplied overlay sample (WindowServer src-over).
    static func over(desktop: SIMD3<Float>, overlay: SIMD4<Float>) -> SIMD3<Float> {
        SIMD3(overlay.x, overlay.y, overlay.z) + desktop * (1 - overlay.w)
    }
}