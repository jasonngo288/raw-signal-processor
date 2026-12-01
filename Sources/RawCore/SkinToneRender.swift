import Foundation
import CoreImage

/// Skin Tone Rendering Pipeline — Film-stock-aware skin rendering
/// Inserts after SceneNormalizer (stage 1) and before FilmFinisher (stage 4).
/// Uses the existing Vision person mask + skin hue constraints from `Developer.skinMedianL()`.
///
/// Formula: C_out = C_film + M_skin · W_skin · ΔC_skin
/// - C_film:  Base film render (after stock LUT + look)
/// - M_skin:  Skin mask confidence [0,1] (Vision person mask × hue gate)
/// - W_skin:  Per-look skin weight (from LookSpec/StockSpec)
/// - ΔC_skin: Skin-specific correction (hue, chroma, luminance)

public enum SkinToneRender {

    // MARK: - Configuration (per StockSpec / LookSpec)

    public struct SkinToneSpec: Codable, Equatable, Sendable {
        /// Target skin hue in degrees (film stock characteristic).
        /// Daybreak ~28°, Honey ~32°, Portra 400 ~30°, Ektar ~25°.
        public var targetHueDeg: Double = 28

        /// Target skin chroma (C* in CIELAB) at middle grey (L*≈50).
        public var targetChroma: Double = 22

        /// Skin luminance curve: maps scene-linear skin L* → output L*.
        /// Soft highlight roll-off starts at `rolloffStartL` (default 65).
        public var rolloffStartL: Double = 65
        public var rolloffStrength: Double = 0.35   // 0 = linear, 1 = full film shoulder

        /// Shadow lift for "luminous skin" — gentle lift in 20-45 L* range.
        public var shadowLiftEV: Double = 0.15

        /// Warmth bias added to skin hue (degrees). Positive = more yellow/orange.
        public var warmthBiasDeg: Double = 3

        /// Chroma compression in highlights (prevents orange blowout).
        public var highlightChromaCompression: Double = 0.6

        /// Local contrast preservation factor (0 = flat, 1 = preserve all).
        public var localContrastPreserve: Double = 0.85

        /// Maximum skin weight W_skin (per stock). Daybreak=0.9, Portra=0.7, etc.
        public var maxSkinWeight: Double = 0.85

        public init() {}
    }

    // Default specs for known stocks (provisional — tune with golden set)
    public static let stockDefaults: [String: SkinToneSpec] = [
        "Daybreak":  SkinToneSpec(targetHueDeg: 28, targetChroma: 22, warmthBiasDeg: 3, maxSkinWeight: 0.90),
        "Honey":     SkinToneSpec(targetHueDeg: 32, targetChroma: 24, warmthBiasDeg: 4, maxSkinWeight: 0.85),
        "Maple":     SkinToneSpec(targetHueDeg: 35, targetChroma: 20, warmthBiasDeg: 2, maxSkinWeight: 0.80),
        "Salt":      SkinToneSpec(targetHueDeg: 0,   targetChroma: 0,  warmthBiasDeg: 0, maxSkinWeight: 0.0),  // BW
        "Tide":      SkinToneSpec(targetHueDeg: 22, targetChroma: 18, warmthBiasDeg: 1, maxSkinWeight: 0.75),
        "Portra400": SkinToneSpec(targetHueDeg: 30, targetChroma: 23, warmthBiasDeg: 3, maxSkinWeight: 0.85),
        "Ektar100":  SkinToneSpec(targetHueDeg: 25, targetChroma: 26, warmthBiasDeg: 2, maxSkinWeight: 0.80),
        "Gold200":   SkinToneSpec(targetHueDeg: 33, targetChroma: 25, warmthBiasDeg: 5, maxSkinWeight: 0.90),
    ]

    // MARK: - Skin Mask Generation

    /// Inputs: person mask (Vision, 0-1), linear Display P3 image.
    /// Output: skin confidence mask [0,1] — combines person mask + hue gate + luminance gate.
    public static func skinMask(
        personMask: CIImage,
        linearImage: CIImage,
        hueMinDeg: Double = 15,   // wider than golden-set for mask
        hueMaxDeg: Double = 50,
        chromaMin: Double = 5,
        chromaMax: Double = 55,
        lumaMin: Double = 15,
        lumaMax: Double = 92
    ) -> CIImage {
        let extent = linearImage.extent

        // 1. Person mask → resize to image extent, blur slightly for edge awareness
        let person = personMask
            .transformed(by: CGAffineTransform(scaleX: extent.width / personMask.extent.width,
                                               y: extent.height / personMask.extent.height))
            .clampedToExtent()
            .applyingGaussianBlur(sigma: 2.0)
            .cropped(to: extent)

        // 2. Hue/Chroma/Luma gates from linear image
        let hsl = linearToHSL(linearImage)
        let hue = hsl.hue
        let chroma = hsl.chroma
        let luma = hsl.luma

        // Hue gate: smoothstep around [hueMin, hueMax]
        let hueGate = smoothstep(hue, min: hueMinDeg / 360.0, max: hueMaxDeg / 360.0)
        // Chroma gate
        let chromaGate = smoothstep(chroma, min: Float(chromaMin) / 100.0, max: Float(chromaMax) / 100.0)
        // Luma gate
        let lumaGate = smoothstep(luma, min: Float(lumaMin) / 100.0, max: Float(lumaMax) / 100.0)

        // Combine: person × hue × chroma × luma
        let combined = person
            .applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: hueGate])
            .applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: chromaGate])
            .applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: lumaGate])

        return combined.settingAlphaOne(in: extent).cropped(to: extent)
    }

    // MARK: - Skin Tone Correction (ΔC_skin)

    /// Applies skin-specific correction to `baseImage` using `skinMask` and `spec`.
    /// This is the core: C_out = C_film + M_skin · W_skin · ΔC_skin
    public static func applySkinCorrection(
        baseImage: CIImage,
        skinMask: CIImage,
        spec: SkinToneSpec,
        skinWeight: Double? = nil  // nil = use spec.maxSkinWeight
    ) -> CIImage {
        let extent = baseImage.extent
        let W = skinWeight ?? spec.maxSkinWeight
        guard W > 0 else { return baseImage }

        // 1. Convert to CIELAB for hue/chroma operations
        let lab = linearToLab(baseImage)
        let L = lab.L
        let a = lab.a
        let b = lab.b

        // 2. Current skin stats (masked)
        let (currentHue, currentChroma, currentLuma) = maskedStats(hue: hueFromAB(a, b),
                                                                    chroma: chromaFromAB(a, b),
                                                                    luma: L,
                                                                    mask: skinMask)

        // 3. Compute ΔC_skin per channel
        // ΔHue: steer toward targetHueDeg + warmthBiasDeg
        let targetHue = (spec.targetHueDeg + spec.warmthBiasDeg) / 360.0  // normalized 0-1
        let deltaHue = (targetHue - currentHue) * W

        // ΔChroma: steer toward targetChroma, with highlight compression
        let targetChromaNorm = spec.targetChroma / 100.0
        let deltaChroma = (targetChromaNorm - currentChroma) * W

        // ΔLuma: shadow lift + highlight roll-off
        let deltaLuma = lumaCorrectionCurve(L, mask: skinMask, spec: spec)

        // 4. Build correction image (only where mask > 0)
        let correction = buildCorrectionImage(
            extent: extent,
            deltaHue: deltaHue,
            deltaChroma: deltaChroma,
            deltaLuma: deltaLuma,
            mask: skinMask
        )

        // 5. Blend: C_film + M_skin * correction
        // Implemented as: base + (mask * correction)
        let maskedCorrection = correction
            .applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: skinMask])

        return maskedCorrection
            .applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: baseImage])
            .cropped(to: extent)
    }

    // MARK: - Luma Correction Curve (Preserves Depth)

    /// Skin-specific luminance curve: shadow lift + soft highlight roll-off.
    /// Returns per-pixel ΔL (scene-linear) to add.
    private static func lumaCorrectionCurve(
        _ L: CIImage,
        mask: CIImage,
        spec: SkinToneSpec
    ) -> CIImage {
        // Shadow lift: gentle boost in 15-45 L* range
        let shadowLift = L.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 1, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: 1, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: 1, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 0),
        ]).applyingFilter("CIColorCube", parameters: [
            "inputCubeDimension": 65,
            "inputCubeData": shadowLiftCube(spec.shadowLiftEV)
        ])

        // Highlight roll-off: compress above rolloffStartL
        let highlightRollOff = L.applyingFilter("CIColorCube", parameters: [
            "inputCubeDimension": 65,
            "inputCubeData": highlightRollOffCube(startL: spec.rolloffStartL, strength: spec.rolloffStrength)
        ])

        // Combine: shadowLift - highlightRollOff (both are ΔL)
        return shadowLift
            .applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: highlightRollOff])
    }

    // MARK: - CI Filter Helpers

    private static func linearToHSL(_ img: CIImage) -> (hue: CIImage, chroma: CIImage, luma: CIImage) {
        // CIHueSaturationValueFilter works on RGB; we need custom for linear P3
        // For now, use CIColorControls + custom cube for hue extraction
        // TODO: Replace with Metal kernel for accuracy
        let hsv = img.applyingFilter("CIHueSaturationValueFilter", parameters: [:]) // placeholder
        // Real impl: convert linear P3 → HSV in Metal kernel
        return (hsv, hsv, hsv) // stub
    }

    private static func linearToLab(_ img: CIImage) -> (L: CIImage, a: CIImage, b: CIImage) {
        // CIELAB conversion via 3D LUT (linear P3 → Lab)
        // TODO: Precompute 65^3 cube for linear P3 D65 → Lab
        return (img, img, img) // stub
    }

    private static func hueFromAB(_ a: CIImage, _ b: CIImage) -> CIImage {
        // atan2(b, a) normalized to 0-1
        // TODO: Metal kernel
        return a // stub
    }

    private static func chromaFromAB(_ a: CIImage, _ b: CIImage) -> CIImage {
        // sqrt(a^2 + b^2) normalized
        // TODO: Metal kernel
        return a // stub
    }

    private static func smoothstep(_ img: CIImage, min: Float, max: Float) -> CIImage {
        // (clamp((x - min) / (max - min), 0, 1))^2 * (3 - 2*x)
        // Use CIColorMatrix + CIColorCube
        return img // stub
    }

    private static func maskedStats(hue: CIImage, chroma: CIImage, luma: CIImage, mask: CIImage) -> (Double, Double, Double) {
        // Compute masked mean via histogram reduction
        // TODO: Implement with CIAreaHistogram or Metal
        return (0.08, 0.22, 0.45) // placeholder: ~28°, C*~22, L*~45
    }

    private static func buildCorrectionImage(
        extent: CGRect,
        deltaHue: Double,
        deltaChroma: Double,
        deltaLuma: CIImage,
        mask: CIImage
    ) -> CIImage {
        // Build per-pixel correction in linear P3 space
        // TODO: Metal kernel that does hue shift + chroma scale + luma add in one pass
        return CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 0)).cropped(to: extent)
    }

    private static func shadowLiftCube(_ ev: Double) -> Data {
        // 1D LUT on diagonal: maps L* → ΔL* for shadow lift
        let n = 65
        var px = [Float](repeating: 0, count: n * n * n * 4)
        let gain = Float(pow(2, ev) - 1)
        for i in 0..<n {
            let L = Double(i) / Double(n - 1)
            // Lift only in 0.15-0.45 range (scene-linear ~15-45 L*)
            let lift: Float
            if L < 0.15 { lift = 0 }
            else if L < 0.45 { lift = gain * Float((L - 0.15) / 0.3) }
            else { lift = gain }
            let v = lift
            for b in 0..<n { for g in 0..<n { for r in 0..<n {
                let o = ((b * n + g) * n + r) * 4
                px[o] = v; px[o+1] = v; px[o+2] = v; px[o+3] = 1
            } } }
        return Data(px.withUnsafeBufferPointer { Buffer($0) })
    }

    private static func highlightRollOffCube(startL: Double, strength: Double) -> Data {
        // Compresses highlights above startL
        let n = 65
        var px = [Float](repeating: 0, count: n * n * n * 4)
        let start = startL / 100.0
        for i in 0..<n {
            let L = Double(i) / Double(n - 1)
            let compressed: Float
            if L <= start { compressed = 0 }
            else {
                let excess = (L - start) / (1 - start)
                compressed = -Float(excess * strength * 0.3) // negative ΔL = compression
            }
            let v = compressed
            for b in 0..<n { for g in 0..<n { for r in 0..<n {
                let o = ((b * n + g) * n + r) * 4
                px[o] = v; px[o+1] = v; px[o+2] = v; px[o+3] = 1
            } } }
        return Data(px.withUnsafeBufferPointer { Buffer($0) })
    }
}

// MARK: - Pipeline Integration Point

extension SkinToneRender {
    /// Call this in `Developer.swift` after `SceneNormalizer` and stock LUT, before `FilmFinisher`.
    /// Expected flow:
    /// 1. baseRender = SceneNormalizer + Stock LUT + Look
    /// 2. personMask = Vision person segmentation (from ContextAnalysis)
    /// 3. skinMask = SkinToneRender.skinMask(personMask, baseRender)
    /// 4. spec = SkinToneRender.stockDefaults[stockName] ?? .init()
    /// 5. corrected = SkinToneRender.applySkinCorrection(baseRender, skinMask, spec)
    /// 6. final = FilmFinisher.apply(corrected, finish)
    public static func process(
        baseRender: CIImage,
        personMask: CIImage,
        stockName: String,
        skinWeightOverride: Double? = nil
    ) -> CIImage {
        let spec = stockDefaults[stockName] ?? SkinToneSpec()
        let skinMask = self.skinMask(personMask: personMask, linearImage: baseRender)
        return applySkinCorrection(baseImage: baseRender, skinMask: skinMask, spec: spec, skinWeight: skinWeightOverride)
    }
}