# Skin Tone Rendering Pipeline — Design Doc

**Status**: Initial implementation done, needs review & tuning  
**Branch**: `skin-tone-rendering` (suggested)  
**Author**: Agent + Hữu  
**Date**: 2026-12-01

---

## 1. Problem Statement

Current app renders skin tones with "digital pop" — high saturation, hard highlight clipping, no film-like warmth or highlight roll-off. Reference images show:
- **Luminous skin** — gentle highlight compression, shadows lifted
- **Warm peach rendering** — hue ~28-32°, not orange
- **Preserved facial depth** — local contrast maintained
- **Film consistency** — skin belongs to the same film frame, not a beauty filter

---

## 2. Formula (Your Concept)

```
C_out = C_film + M_skin · W_skin · ΔC_skin
```

| Symbol | Meaning | Source |
|--------|---------|--------|
| `C_film` | Base film render (stock LUT + look) | Existing pipeline |
| `M_skin` | Skin mask confidence [0,1] | Vision person mask × hue/chroma/luma gates |
| `W_skin` | Per-stock skin weight | `SkinToneSpec.maxSkinWeight` (0.75-0.90) |
| `ΔC_skin` | Skin-specific correction (hue, chroma, luminance) | Computed from spec vs measured |

**Key principle**: Skin mask decides *where* to protect, film stock decides *what* beautiful skin looks like.

---

## 3. Current Repo Coverage Assessment

| Component | Status | Location |
|-----------|--------|----------|
| **Skin Detection** | ✅ Vision person mask | `ContextAnalysis.swift` |
| **Skin Confidence** | ✅ `personFraction`, `largestFaceArea`, `skinProtection=0.75` | `ContextAnalysis.swift:155` |
| **Hue Confidence** | ⚠️ Partial (golden-set hue 25-75°) | `Developer.swift:578` |
| **Edge-aware Mask** | ❌ Missing (Vision mask only) | — |
| **Hue Shift Protection** | ✅ Skin protection holds look back | `Developer.swift:930` |
| **Chroma Compensation** | ❌ Missing | — |
| **Highlight Roll-off** | ⚠️ General only (`HighlightRecoveryRule`) | Not skin-specific |
| **Midtone Tonal Shaping** | ⚠️ `skinFloorL=40`, `maxSkinLiftEV=0.5` | `SceneNormalizer` only luminance |

**Gap**: No film-stock-aware skin tone *rendering* — only protection.

---

## 4. Solution Architecture

### 4.1 Pipeline Placement

```
Stage 1: SceneNormalizer (exposure, highlight cut, skin floor)
    ↓
Stage 2a: Stock LUT + Look (FilmStock.resolve)
    ↓
Stage 2b: [NEW] SkinToneRender  ← INSERTED HERE
    ↓
Stage 3: Look intensity / sky hold / skin protection (CIBlendWithMask)
    ↓
Stage 4: Grain / halation / vignette / crop (FilmFinisher)
```

**Why here?** After stock identity is baked, before look intensity alters skin. Skin protection (stage 3) then holds the *corrected* skin toward original if needed.

### 4.2 Files Created

| File | Purpose |
|------|---------|
| `Sources/RawCore/SkinToneRender.swift` | Swift pipeline: spec, mask gen, correction, integration |
| `Sources/RawCore/SkinToneRender.metal` | Metal kernel for real-time per-pixel Lab correction |
| `Sources/RawCore/Look.swift` | Added `skinSpec: SkinToneSpec?` to `FilmStock` |
| `Sources/RawCore/Developer.swift` | Integration call in `finish()` after stock render |

### 4.3 SkinToneSpec (Per Stock)

```swift
public struct SkinToneSpec: Codable, Equatable, Sendable {
    var targetHueDeg: Double = 28        // Film stock characteristic hue
    var targetChroma: Double = 22        // C* at L*≈50
    var rolloffStartL: Double = 65       // Highlight roll-off start (L*)
    var rolloffStrength: Double = 0.35   // 0=linear, 1=full film shoulder
    var shadowLiftEV: Double = 0.15      // Luminous skin lift
    var warmthBiasDeg: Double = 3        // Extra warmth (yellow-orange)
    var highlightChromaCompression: Double = 0.6  // Prevent orange blowout
    var localContrastPreserve: Double = 0.85      // Keep facial depth
    var maxSkinWeight: Double = 0.85     // W_skin max
}
```

**Stock Defaults (provisional — needs golden set tuning)**:
| Stock | targetHue° | targetChroma | warmthBias° | maxWeight |
|-------|------------|--------------|-------------|-----------|
| Daybreak | 28 | 22 | +3 | 0.90 |
| Honey | 32 | 24 | +4 | 0.85 |
| Maple | 35 | 20 | +2 | 0.80 |
| Salt (BW) | 0 | 0 | 0 | 0.00 |
| Tide | 22 | 18 | +1 | 0.75 |
| Portra400 | 30 | 23 | +3 | 0.85 |
| Ektar100 | 25 | 26 | +2 | 0.80 |
| Gold200 | 33 | 25 | +5 | 0.90 |

---

## 5. Implementation Details

### 5.1 Skin Mask Generation (`skinMask()`)

Combines 4 gates (multiplicative):
1. **Person mask** (Vision, blurred 2px for edge awareness)
2. **Hue gate** — smoothstep 15-50° (wider than golden-set for mask)
3. **Chroma gate** — smoothstep C* 5-55
4. **Luma gate** — smoothstep L* 15-92

Output: `CIImage` [0,1] confidence per pixel.

### 5.2 Correction Computation (`applySkinCorrection()`)

1. Convert base image to CIELAB (linear P3 → XYZ → Lab)
2. Measure masked mean: current hue, chroma, luma
3. Compute Δ per channel:
   - **ΔHue**: steer toward `targetHueDeg + warmthBiasDeg` (shortest path)
   - **ΔChroma**: steer toward `targetChroma`, compressed in highlights
   - **ΔLuma**: shadow lift (15-45 L*) + highlight roll-off (>65 L*)
4. Build correction image, blend: `base + mask × correction`

### 5.3 Metal Kernel (`SkinToneRender.metal`)

- Full linear P3 ↔ CIELAB conversion
- Per-pixel local contrast estimation (3×3 neighborhood)
- Single-pass correction with all terms
- `localContrastPreserve` blends toward original in high-detail areas

---

## 6. Integration Points

### 6.1 `FilmStock.skinSpec`

Added to `Look.swift`:
```swift
public var skinSpec: SkinToneRender.SkinToneSpec? = nil
```

### 6.2 `Developer.finish()`

In pipeline v2 (after `stockRenderer.render`):
```swift
if let personMask = base.personMask, let skinSpec = stock.skinSpec {
    let skinRendered = try SkinToneRender.process(
        baseRender: image,
        personMask: personMask,
        stockName: stock.name
    )
    image = skinRendered
    out.recipe.decisions.append("skinToneRender: \(stock.name) spec applied")
}
```

### 6.3 Recipe Logging

Decision recorded: `skinToneRender: <stock> spec applied`

---

## 7. Open Questions / Decisions Needed

| # | Question | Options | Recommendation |
|---|----------|---------|----------------|
| 1 | **Edge-aware mask**: Vision mask is rectangular. Need bilateral/guided filter? | A) Blur only (current) B) Guided filter on luma C) Metal edge-aware | Start with B (guided filter), measure halo artifacts |
| 2 | **Golden set**: How to tune per-stock specs? | A) Manual iteration B) ΔE2000 vs film scans C) User study | Build test harness with 20-30 skin patches from film scans |
| 3 | **Metal vs CI**: Ship Metal kernel or CI-only fallback? | A) Metal required B) CI fallback + Metal opt C) CI only for v1 | B — Metal for app, CI for tests/CI |
| 4 | **BW stocks**: `Salt` has `maxSkinWeight=0`. Correct? | A) Yes, no skin rendering B) Subtle toning still | A — but allow `targetChroma=0` with hue shift for split-toning |
| 5 | **Stage placement**: Before or after look intensity? | A) Before (current) B) After | A — stock identity first, look is creative overlay |
| 6 | **Skin protection interaction**: Skin tone render + skin protection both run. Order? | Current: render → protect (hold toward beforeLook) | Keep — protection is safety net |
| 7 | **Performance**: 12MP → Metal kernel cost? | ~2-3ms on A17, ~5ms on A15 | Acceptable; profile on device |

---

## 8. Next Steps (Priority Order)

1. **Wire `skinSpec` into each FilmStock** in `FilmLooks.swift` (per-stock params)
2. **Add Metal kernel to Xcode project** (build phase)
3. **Build test harness**: render skin patches, measure ΔE vs reference film scans
4. **Tune specs** with golden set (20-30 diverse skin tones × lighting)
5. **Edge-aware mask upgrade** (guided filter on luma)
6. **Device testing** + performance profiling
7. **Doc + recipe schema** for skin spec persistence

---

## 9. Files to Modify (Checklist)

- [ ] `FilmLooks.swift` — add `skinSpec` to each `FilmStock` in `stocks`, `trialStocks`, `retiredStocks`
- [ ] `Package.swift` / Xcode project — add `SkinToneRender.metal` to compile sources
- [ ] `Developer.swift` — verify integration compiles, fix any type mismatches
- [ ] `SkinToneRender.swift` — complete CI fallback implementations (stubs marked `// TODO`)
- [ ] Tests — add `SkinToneRenderTests.swift` with golden patches

---

## 10. Discussion Points for Hữu

1. **Target hues**: Current defaults based on film literature. Want to measure from your reference images?
2. **Warmth bias**: +3-5° default. Your ref shows ~peach not orange — confirm bias direction?
3. **Roll-off start**: 65 L* default. Film shoulder typically starts ~70-75% luminance. Adjust?
4. **Chroma compression**: 0.6 in highlights. Portra holds chroma higher; Ektar compresses more. Per-stock?
5. **Local contrast preserve**: 0.85 default. Lower = more "plastic", higher = more texture/noise.
6. **BW handling**: `Salt` disables skin render. Want subtle split-toning (warm shadows/cool highlights)?
7. **Recipe persistence**: `skinSpec` should serialize in recipe for reproducibility.

---

## 11. Appendix: Metal Kernel Interface

```swift
// Swift caller
let pipeline = try device.makeComputePipelineState(function: "skinToneRender")
let encoder = commandBuffer.makeComputeCommandEncoder()
encoder.setComputePipelineState(pipeline)
encoder.setTexture(baseTexture, index: 0)
encoder.setTexture(maskTexture, index: 1)
encoder.setTexture(outputTexture, index: 2)
encoder.setBytes(&spec, length: MemoryLayout<SkinToneSpec>.stride, index: 0)
encoder.dispatchThreadgroups(gridSize, threadsPerThreadgroup: threadgroupSize)
encoder.endEncoding()
```

`SkinToneSpec` struct mirrored in `.metal` (see file).

---

*End of design doc. Ready for review & decisions.*