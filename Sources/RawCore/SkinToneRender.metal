//
//  SkinToneRender.metal
//  Metal kernel for film-like skin tone rendering
//  Integrates with raw-signal-processor pipeline
//

#include <metal_stdlib>
#include <simd/simd.h>

using namespace metal;

// Linear Display P3 → CIELAB (D65)
constant float3x3 p3ToXYZ = float3x3(
    0.48657095, 0.26566769, 0.19821729,
    0.22897456, 0.69173852, 0.07928691,
    0.0,        0.04511338, 1.04394437
);
constant float3 whiteD65 = float3(0.95047, 1.0, 1.08883);

inline float3 linearP3ToXYZ(float3 rgb) {
    return p3ToXYZ * rgb;
}

inline float fLab(float t) {
    const float e = 216.0 / 24389.0;
    const float k = 24389.0 / 27.0;
    return (t > e) ? cbrt(t) : (k * t + 16.0) / 116.0;
}

inline float3 xyzToLab(float3 xyz) {
    float3 f = float3(fLab(xyz.x / whiteD65.x),
                      fLab(xyz.y / whiteD65.y),
                      fLab(xyz.z / whiteD65.z));
    return float3(116.0 * f.y - 16.0,
                  500.0 * (f.x - f.y),
                  200.0 * (f.y - f.z));
}

inline float3 linearP3ToLab(float3 rgb) {
    return xyzToLab(linearP3ToXYZ(rgb));
}

// CIELAB → Linear Display P3
constant float3x3 xyzToP3 = float3x3(
    2.4934969, -0.9313836, 0.4052563,
    -0.8294889, 1.7626641, 0.0236247,
    0.0358458, -0.0761724, 0.9568845
);

inline float fLabInv(float t) {
    float t3 = t * t * t;
    return (t3 > 216.0/24389.0) ? t3 : (116.0 * t - 16.0) / 24389.0 * 27.0;
}

inline float3 labToXyz(float3 lab) {
    float fy = (lab.x + 16.0) / 116.0;
    float fx = fy + lab.y / 500.0;
    float fz = fy - lab.z / 200.0;
    return float3(fLabInv(fx) * whiteD65.x,
                  fLabInv(fy) * whiteD65.y,
                  fLabInv(fz) * whiteD65.z);
}

inline float3 labToLinearP3(float3 lab) {
    return xyzToP3 * labToXyz(lab);
}

// Hue/Chroma from Lab a,b
inline float2 hueChromaFromAB(float a, float b) {
    float hue = atan2(b, a);           // -π to π
    float chroma = hypot(a, b);
    return float2(hue, chroma);
}

inline float2 abFromHueChroma(float hue, float chroma) {
    return float2(chroma * cos(hue), chroma * sin(hue));
}

// Smoothstep
inline float smoothstep(float x, float min, float max) {
    float t = clamp((x - min) / (max - min), 0.0, 1.0);
    return t * t * (3.0 - 2.0 * t);
}

// Skin tone spec (passed from Swift)
struct SkinToneSpec {
    float targetHueDeg;           // degrees
    float targetChroma;           // C* at L*=50
    float rolloffStartL;          // L* where highlight roll-off starts
    float rolloffStrength;        // 0-1
    float shadowLiftEV;           // EV lift in shadows
    float warmthBiasDeg;          // additional warmth
    float highlightChromaCompress;// chroma compression in highlights
    float localContrastPreserve;  // 0-1
    float maxSkinWeight;          // 0-1
};

// Per-pixel skin correction
// Input: base color (linear P3), skin mask confidence [0,1], spec, local contrast
// Output: corrected color (linear P3)
inline float3 skinCorrection(float3 baseLinear,
                             float mask,
                             const SkinToneSpec& spec,
                             float localContrast) {
    if (mask < 0.01) return baseLinear;  // early out

    // Convert to Lab
    float3 lab = linearP3ToLab(baseLinear);
    float L = lab.x;
    float a = lab.y;
    float b = lab.z;

    // Current hue/chroma
    float2 hc = hueChromaFromAB(a, b);
    float currentHue = hc.x;           // radians
    float currentChroma = hc.y;

    // Target hue/chroma (with warmth bias)
    float targetHue = radians(spec.targetHueDeg + spec.warmthBiasDeg);
    float targetChroma = spec.targetChroma;

    // Weight from mask and spec
    float W = mask * spec.maxSkinWeight;

    // ΔHue: steer toward target (shortest path)
    float hueDiff = targetHue - currentHue;
    // Wrap to -π..π
    if (hueDiff > M_PI_F) hueDiff -= 2.0 * M_PI_F;
    if (hueDiff < -M_PI_F) hueDiff += 2.0 * M_PI_F;
    float deltaHue = hueDiff * W * 0.5;  // 0.5 = partial correction, not full

    // ΔChroma: steer toward target, with highlight compression
    float chromaRatio = (L > spec.rolloffStartL) ? spec.highlightChromaCompress : 1.0;
    float targetChromaAdj = targetChroma * chromaRatio;
    float deltaChroma = (targetChromaAdj - currentChroma) * W * 0.6;

    // ΔLuma: shadow lift + highlight roll-off
    float deltaL = 0.0;

    // Shadow lift (L 15-45)
    if (L > 15.0 && L < 45.0) {
        float t = (L - 15.0) / 30.0;
        deltaL += (pow(2.0, spec.shadowLiftEV) - 1.0) * t * W;
    } else if (L >= 45.0) {
        deltaL += (pow(2.0, spec.shadowLiftEV) - 1.0) * W;
    }

    // Highlight roll-off (above rolloffStartL)
    if (L > spec.rolloffStartL) {
        float excess = (L - spec.rolloffStartL) / (100.0 - spec.rolloffStartL);
        deltaL -= excess * spec.rolloffStrength * 8.0 * W;  // ~8 L* max compression
    }

    // Apply corrections in Lab space
    float newHue = currentHue + deltaHue;
    float newChroma = max(0.0, currentChroma + deltaChroma);
    float2 newAB = abFromHueChroma(newHue, newChroma);

    float3 newLab = float3(clamp(L + deltaL, 0.0, 100.0), newAB.x, newAB.y);

    // Local contrast preservation: blend toward original in high-contrast areas
    float preserve = spec.localContrastPreserve * smoothstep(localContrast, 0.02, 0.08);
    newLab = mix(newLab, lab, preserve);

    // Back to linear P3
    return labToLinearP3(newLab);
}

// Main kernel
kernel void skinToneRender(
    texture2d<float, access::read>  baseTexture [[texture(0)]],
    texture2d<float, access::read>  maskTexture [[texture(1)]],   // single channel, 0-1
    texture2d<float, access::write> outputTexture [[texture(2)]],
    constant SkinToneSpec&          spec [[buffer(0)]],
    uint2                           gid [[thread_position_in_grid]]
) {
    if (gid.x >= baseTexture.get_width() || gid.y >= baseTexture.get_height()) return;

    float3 base = baseTexture.read(gid).rgb;
    float mask = maskTexture.read(gid).r;

    // Estimate local contrast from base texture (3x3 neighborhood)
    float localContrast = 0.0;
    const int radius = 1;
    int samples = 0;
    float centerL = linearP3ToLab(base).x;

    for (int dy = -radius; dy <= radius; ++dy) {
        for (int dx = -radius; dx <= radius; ++dx) {
            if (dx == 0 && dy == 0) continue;
            uint2 n = gid + uint2(dx, dy);
            if (n.x < baseTexture.get_width() && n.y < baseTexture.get_height()) {
                float3 nColor = baseTexture.read(n).rgb;
                float nL = linearP3ToLab(nColor).x;
                localContrast += abs(nL - centerL);
                samples++;
            }
        }
    }
    localContrast = (samples > 0) ? localContrast / float(samples) : 0.0;

    float3 corrected = skinCorrection(base, mask, spec, localContrast);

    outputTexture.write(float4(corrected, 1.0), gid);
}

// Helper: build spec from Swift
// SkinToneSpec spec = {
//     .targetHueDeg = 28,
//     .targetChroma = 22,
//     .rolloffStartL = 65,
//     .rolloffStrength = 0.35,
//     .shadowLiftEV = 0.15,
//     .warmthBiasDeg = 3,
//     .highlightChromaCompress = 0.6,
//     .localContrastPreserve = 0.85,
//     .maxSkinWeight = 0.90
// };