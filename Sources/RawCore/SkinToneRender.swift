import Foundation
import CoreImage

/// Film-stock-aware skin rendering. Vision limits the region to a person; a conservative
/// Lab colour gate then limits correction to likely skin pixels. This does not restore the
/// whole subject to the pre-look image.
public enum SkinToneRender {
    public struct SkinToneSpec: Codable, Equatable, Sendable {
        /// Soft stock hue reference; source skin hues are never forced to this value.
        public var targetHueDeg: Double
        /// Soft CIELAB chroma ceiling used only for highlight compression.
        public var targetChroma: Double
        public var rolloffStartL: Double
        public var rolloffStrength: Double
        public var shadowLiftEV: Double
        public var warmthBiasDeg: Double
        public var highlightChromaCompression: Double
        /// Retained for compatibility. No spatial blur is used, so local texture is preserved.
        public var localContrastPreserve: Double
        public var maxSkinWeight: Double

        public init(targetHueDeg: Double = 28, targetChroma: Double = 22,
                    rolloffStartL: Double = 65, rolloffStrength: Double = 0.35,
                    shadowLiftEV: Double = 0.08, warmthBiasDeg: Double = 2,
                    highlightChromaCompression: Double = 0.35,
                    localContrastPreserve: Double = 0.85, maxSkinWeight: Double = 0.35) {
            self.targetHueDeg = targetHueDeg
            self.targetChroma = targetChroma
            self.rolloffStartL = rolloffStartL
            self.rolloffStrength = rolloffStrength
            self.shadowLiftEV = shadowLiftEV
            self.warmthBiasDeg = warmthBiasDeg
            self.highlightChromaCompression = highlightChromaCompression
            self.localContrastPreserve = localContrastPreserve
            self.maxSkinWeight = maxSkinWeight
        }

        fileprivate var validated: SkinToneSpec {
            var s = self
            func finite(_ x: Double, _ fallback: Double) -> Double { x.isFinite ? x : fallback }
            s.targetHueDeg = finite(s.targetHueDeg, 28).truncatingRemainder(dividingBy: 360)
            s.targetChroma = min(max(finite(s.targetChroma, 22), 0), 80)
            s.rolloffStartL = min(max(finite(s.rolloffStartL, 65), 40), 98)
            s.rolloffStrength = min(max(finite(s.rolloffStrength, 0.35), 0), 1)
            s.shadowLiftEV = min(max(finite(s.shadowLiftEV, 0.08), 0), 0.5)
            s.warmthBiasDeg = min(max(finite(s.warmthBiasDeg, 2), -12), 12)
            s.highlightChromaCompression = min(max(finite(s.highlightChromaCompression, 0.35), 0), 1)
            s.localContrastPreserve = min(max(finite(s.localContrastPreserve, 0.85), 0), 1)
            s.maxSkinWeight = min(max(finite(s.maxSkinWeight, 0.35), 0), 1)
            return s
        }
    }

    /// Conservative initial values only; validate against the MORO portrait golden set.
    public static let stockDefaults: [String: SkinToneSpec] = [
        "Daybreak": SkinToneSpec(targetHueDeg: 28, targetChroma: 23, warmthBiasDeg: 2, maxSkinWeight: 0.34),
        "Honey": SkinToneSpec(targetHueDeg: 32, targetChroma: 24, warmthBiasDeg: 2.5, maxSkinWeight: 0.34),
        "Maple": SkinToneSpec(targetHueDeg: 35, targetChroma: 22, warmthBiasDeg: 1.5, maxSkinWeight: 0.30),
        "Salt": SkinToneSpec(maxSkinWeight: 0),
        "Tide": SkinToneSpec(targetHueDeg: 22, targetChroma: 20, warmthBiasDeg: 0.5, maxSkinWeight: 0.28),
        "Portra400": SkinToneSpec(targetHueDeg: 30, targetChroma: 23, warmthBiasDeg: 1.5, maxSkinWeight: 0.30),
        "Ektar100": SkinToneSpec(targetHueDeg: 25, targetChroma: 25, warmthBiasDeg: 1, maxSkinWeight: 0.28),
        "Gold200": SkinToneSpec(targetHueDeg: 33, targetChroma: 24, warmthBiasDeg: 2, maxSkinWeight: 0.34),

        // Built-in RollStocks IDs. Conservative rendering intents, not scan-matched profiles.
        "rr-sao-mai-200": SkinToneSpec(targetHueDeg: 29, targetChroma: 23, warmthBiasDeg: 1.5, maxSkinWeight: 0.32),
        "rr-sao-hom-400": SkinToneSpec(targetHueDeg: 30, targetChroma: 23, warmthBiasDeg: 1, maxSkinWeight: 0.30),
        "rr-mat-200": SkinToneSpec(targetHueDeg: 30, targetChroma: 22, warmthBiasDeg: 0, maxSkinWeight: 0.28),
        "rr-gio-400": SkinToneSpec(targetHueDeg: 29, targetChroma: 22, warmthBiasDeg: -0.5, maxSkinWeight: 0.28),
        "rr-vang-200": SkinToneSpec(targetHueDeg: 33, targetChroma: 24, warmthBiasDeg: 2, maxSkinWeight: 0.34),
        "rr-am-200": SkinToneSpec(targetHueDeg: 32, targetChroma: 23, warmthBiasDeg: 1.5, maxSkinWeight: 0.32),
        "rr-ruc-400": SkinToneSpec(targetHueDeg: 27, targetChroma: 25, warmthBiasDeg: 1, maxSkinWeight: 0.28),
        "rr-hoai-co-100": SkinToneSpec(targetHueDeg: 31, targetChroma: 22, warmthBiasDeg: 1, maxSkinWeight: 0.30),
        "rr-hoai-co-200": SkinToneSpec(targetHueDeg: 31, targetChroma: 22, warmthBiasDeg: 1, maxSkinWeight: 0.30),
        "rr-lang-kinh-200": SkinToneSpec(targetHueDeg: 31, targetChroma: 23, warmthBiasDeg: 1.5, maxSkinWeight: 0.30),
        "rr-lang-kinh-400": SkinToneSpec(targetHueDeg: 31, targetChroma: 23, warmthBiasDeg: 1.5, maxSkinWeight: 0.30),
        "rr-la-phong-100": SkinToneSpec(targetHueDeg: 29, targetChroma: 23, warmthBiasDeg: 0.5, maxSkinWeight: 0.28),
        "rr-nang-100": SkinToneSpec(targetHueDeg: 32, targetChroma: 24, warmthBiasDeg: 2, maxSkinWeight: 0.32),
        "rr-ruc-ro-100": SkinToneSpec(targetHueDeg: 27, targetChroma: 25, warmthBiasDeg: 1, maxSkinWeight: 0.28),
        "rr-da-mem-160": SkinToneSpec(targetHueDeg: 31, targetChroma: 22, warmthBiasDeg: 1, maxSkinWeight: 0.34),
        "rr-chan-dung-400": SkinToneSpec(targetHueDeg: 30, targetChroma: 23, warmthBiasDeg: 1, maxSkinWeight: 0.32),
        "rr-dem-mem-800": SkinToneSpec(targetHueDeg: 30, targetChroma: 23, warmthBiasDeg: 1, maxSkinWeight: 0.30),
        "rr-den-vang-800t": SkinToneSpec(targetHueDeg: 28, targetChroma: 22, warmthBiasDeg: -0.5, maxSkinWeight: 0.28),
        "rr-chuan-400": SkinToneSpec(targetHueDeg: 30, targetChroma: 22, warmthBiasDeg: 0, maxSkinWeight: 0.25)
    ]

    private static let analysisLongEdge = 512
    private static let cubeDimension = 33
    private static let ciContext = CIContext(options: [
        .workingColorSpace: Renderer.linearP3,
        .workingFormat: CIFormat.RGBAh,
        .cacheIntermediates: false
    ])
    private static let graySpace = CGColorSpace(name: CGColorSpace.linearGray)!
    private static let cacheLock = NSLock()
    private static var cubeCache: [String: Data] = [:]

    /// Returns a soft mask with the same extent as the image. White means skin correction is allowed.
    /// Input image must use RSP's extended linear Display P3 working space.
    public static func skinMask(personMask: CIImage, linearImage: CIImage,
                                hueMinDeg: Double = 16, hueMaxDeg: Double = 82,
                                chromaMin: Double = 4, chromaMax: Double = 58,
                                lumaMin: Double = 8, lumaMax: Double = 98) -> CIImage {
        let e = linearImage.extent
        guard usable(e), usable(personMask.extent),
              [hueMinDeg, hueMaxDeg, chromaMin, chromaMax, lumaMin, lumaMax].allSatisfy(\.isFinite),
              let result = makeSkinMask(personMask: personMask, image: linearImage,
                                        hueRange: (min(hueMinDeg, hueMaxDeg), max(hueMinDeg, hueMaxDeg)),
                                        chromaRange: (min(chromaMin, chromaMax), max(chromaMin, chromaMax)),
                                        lumaRange: (min(lumaMin, lumaMax), max(lumaMin, lumaMax))) else {
            return CIImage(color: .black).cropped(to: e)
        }
        return result
    }

    /// Corrects the image through an existing skin mask. Invalid inputs safely return baseImage.
    public static func applySkinCorrection(baseImage: CIImage, skinMask: CIImage,
                                           spec: SkinToneSpec, skinWeight: Double? = nil) -> CIImage {
        let e = baseImage.extent
        guard usable(e), usable(skinMask.extent) else { return baseImage }
        let s = spec.validated
        guard s.maxSkinWeight > 0 else { return baseImage }
        let requested = skinWeight ?? s.maxSkinWeight
        guard requested.isFinite else { return baseImage }
        let weight = min(max(requested, 0), 1)
        guard weight > 0 else { return baseImage }

        let data = correctionCube(spec: s, weight: weight)
        guard let corrected = CIFilter(name: "CIColorCube", parameters: [
            kCIInputImageKey: baseImage, "inputCubeDimension": cubeDimension, "inputCubeData": data
        ])?.outputImage else { return baseImage }

        let mask = align(skinMask, to: e).clampedToExtent()
            .applyingGaussianBlur(sigma: max(0.5, Double(min(e.width, e.height)) * 0.0012))
            .cropped(to: e)
        guard let result = corrected.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: baseImage, kCIInputMaskImageKey: mask
        ]).cropped(to: e) as CIImage? else { return baseImage }
        return result
    }

    /// End-to-end skin rendering. Kept standalone until its output is validated and explicitly
    /// integrated into Developer.finish(); it does not replace the existing subject-hold path.
    public static func process(baseRender: CIImage, personMask: CIImage,
                               stockName: String, skinWeightOverride: Double? = nil) -> CIImage {
        let spec = stockDefaults[stockName] ?? SkinToneSpec()
        if spec.maxSkinWeight == 0 { return baseRender }
        let mask = skinMask(personMask: personMask, linearImage: baseRender)
        return applySkinCorrection(baseImage: baseRender, skinMask: mask,
                                   spec: spec, skinWeight: skinWeightOverride)
    }

    // MARK: Mask analysis

    private static func makeSkinMask(personMask: CIImage, image: CIImage,
                                     hueRange: (Double, Double),
                                     chromaRange: (Double, Double),
                                     lumaRange: (Double, Double)) -> CIImage? {
        let e = image.extent
        let scale = min(1, Double(analysisLongEdge) / Double(max(e.width, e.height)))
        let w = max(1, Int((Double(e.width) * scale).rounded()))
        let h = max(1, Int((Double(e.height) * scale).rounded()))
        let bounds = CGRect(x: 0, y: 0, width: w, height: h)
        let sx = CGFloat(w) / e.width, sy = CGFloat(h) / e.height

        let smallImage = image
            .transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
            .transformed(by: CGAffineTransform(scaleX: sx, y: sy)).cropped(to: bounds)
        let smallPerson = align(personMask, to: e)
            .transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
            .transformed(by: CGAffineTransform(scaleX: sx, y: sy)).cropped(to: bounds)

        var rgba = [Float](repeating: 0, count: w * h * 4)
        var people = [Float](repeating: 0, count: w * h * 4)
        rgba.withUnsafeMutableBytes { p in
            if let b = p.baseAddress {
                ciContext.render(smallImage, toBitmap: b, rowBytes: w * 16,
                                 bounds: bounds, format: .RGBAf, colorSpace: Renderer.linearP3)
            }
        }
        people.withUnsafeMutableBytes { p in
            if let b = p.baseAddress {
                ciContext.render(smallPerson, toBitmap: b, rowBytes: w * 16,
                                 bounds: bounds, format: .RGBAf, colorSpace: Renderer.linearP3)
            }
        }

        var bytes = [UInt8](repeating: 0, count: w * h)
        for i in 0..<(w * h) {
            let j = i * 4
            let person = min(max(Double(people[j]), 0), 1)
            if person < 0.01 { continue }
            let r = Double(rgba[j]), g = Double(rgba[j + 1]), b = Double(rgba[j + 2])
            guard r.isFinite, g.isFinite, b.isFinite, r >= 0, g >= 0, b >= 0,
                  r <= 1.25, g <= 1.25, b <= 1.25 else { continue }
            let lab = ColorMath.lab(r: r, g: g, b: b)
            let c = hypot(lab.a, lab.b)
            let angle = atan2(lab.b, lab.a) * 180 / .pi
            let hue = angle < 0 ? angle + 360 : angle
            let confidence = skinConfidence(hueDeg: hue, chroma: c, luma: lab.l,
                                             hueRange: hueRange, chromaRange: chromaRange,
                                             lumaRange: lumaRange)
            bytes[i] = UInt8((min(max(confidence * person, 0), 1) * 255).rounded())
        }

        let bitmap = CIImage(bitmapData: Data(bytes), bytesPerRow: w, size: CGSize(width: w, height: h),
                             format: .L8, colorSpace: graySpace)
        return bitmap
            .transformed(by: CGAffineTransform(scaleX: e.width / CGFloat(w), y: e.height / CGFloat(h)))
            .transformed(by: CGAffineTransform(translationX: e.minX, y: e.minY))
            .clampedToExtent()
            .applyingGaussianBlur(sigma: max(0.5, Double(min(e.width, e.height)) * 0.0012))
            .cropped(to: e)
    }

    static func skinConfidence(hueDeg: Double, chroma: Double, luma: Double,
                               hueRange: (Double, Double) = (16, 82),
                               chromaRange: (Double, Double) = (4, 58),
                               lumaRange: (Double, Double) = (8, 98)) -> Double {
        guard hueDeg.isFinite, chroma.isFinite, luma.isFinite else { return 0 }
        let h = smoothstep(hueRange.0, hueRange.0 + 12, hueDeg) *
                (1 - smoothstep(hueRange.1 - 12, hueRange.1, hueDeg))
        let c = smoothstep(chromaRange.0, chromaRange.0 + 5, chroma) *
                (1 - smoothstep(chromaRange.1 - 12, chromaRange.1, chroma))
        let l = smoothstep(lumaRange.0, lumaRange.0 + 8, luma) *
                (1 - smoothstep(lumaRange.1 - 8, lumaRange.1, luma))
        return min(max(h * c * l, 0), 1)
    }

    private static func smoothstep(_ a: Double, _ b: Double, _ x: Double) -> Double {
        guard b > a else { return x >= b ? 1 : 0 }
        let t = min(max((x - a) / (b - a), 0), 1)
        return t * t * (3 - 2 * t)
    }

    // MARK: Correction LUT

    private static func correctionCube(spec: SkinToneSpec, weight: Double) -> Data {
        let key = [spec.targetHueDeg, spec.targetChroma, spec.rolloffStartL, spec.rolloffStrength,
                   spec.shadowLiftEV, spec.warmthBiasDeg, spec.highlightChromaCompression, weight]
            .map { String(format: "%.4f", $0) }.joined(separator: "|")
        cacheLock.lock()
        if let cached = cubeCache[key] { cacheLock.unlock(); return cached }
        cacheLock.unlock()

        let n = cubeDimension
        var rgba = [Float](repeating: 0, count: n * n * n * 4)
        for z in 0..<n { for y in 0..<n { for x in 0..<n {
            let lab = ColorMath.lab(r: Double(x) / Double(n - 1),
                                    g: Double(y) / Double(n - 1),
                                    b: Double(z) / Double(n - 1))
            let adjusted = correctedLab(lab, spec: spec, weight: weight)
            let rgb = gamutMap(l: adjusted.l, a: adjusted.a, b: adjusted.b)
            let i = ((z * n + y) * n + x) * 4
            rgba[i] = Float(rgb.0); rgba[i + 1] = Float(rgb.1)
            rgba[i + 2] = Float(rgb.2); rgba[i + 3] = 1
        } } }
        let data = rgba.withUnsafeBytes { Data($0) }
        cacheLock.lock()
        cubeCache[key] = data
        if cubeCache.count > 24, let first = cubeCache.keys.first { cubeCache.removeValue(forKey: first) }
        cacheLock.unlock()
        return data
    }

    private static func correctedLab(_ lab: (l: Double, a: Double, b: Double),
                                     spec: SkinToneSpec, weight: Double)
        -> (l: Double, a: Double, b: Double) {
        guard lab.l.isFinite, lab.a.isFinite, lab.b.isFinite, lab.l > 3, lab.l < 99 else { return lab }
        let chroma = hypot(lab.a, lab.b)
        guard chroma > 0.001 else { return lab }
        let hue = atan2(lab.b, lab.a) * 180 / .pi
        let distance = abs(shortestHueDelta(hue, spec.targetHueDeg))
        let proximity = min(max(1 - distance / 75, 0), 1)
        // Small stock bias only: preserve each person's original skin hue.
        let newHue = (hue + spec.warmthBiasDeg * 0.20 * proximity * weight) * .pi / 180

        let highlight = smoothstep(spec.rolloffStartL, min(100, spec.rolloffStartL + 25), lab.l)
        let excess = max(0, chroma - spec.targetChroma)
        let chromaLoss = excess * spec.highlightChromaCompression * 0.22 * highlight * weight
        let newChroma = max(0, chroma - chromaLoss)

        let shadow = 1 - smoothstep(18, 48, lab.l)
        let lift = (pow(2, spec.shadowLiftEV) - 1) * 5 * shadow * weight
        let shoulder = pow(highlight, 2) * spec.rolloffStrength * 2 * weight
        let newL = min(max(lab.l + lift - shoulder, 0), 100)
        return (newL, newChroma * cos(newHue), newChroma * sin(newHue))
    }

    private static func shortestHueDelta(_ from: Double, _ to: Double) -> Double {
        var d = (to - from).truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 }
        if d < -180 { d += 360 }
        return d
    }

    private static func labToP3(_ l: Double, _ a: Double, _ b: Double) -> (Double, Double, Double) {
        let fy = (l + 16) / 116, fx = fy + a / 500, fz = fy - b / 200
        func inv(_ v: Double) -> Double {
            let v3 = v * v * v
            return v3 > 216.0 / 24389.0 ? v3 : (116 * v - 16) / (24389.0 / 27.0)
        }
        let x = inv(fx) * ColorMath.whiteD65.x
        let y = inv(fy) * ColorMath.whiteD65.y
        let z = inv(fz) * ColorMath.whiteD65.z
        return (2.4934969*x - 0.9313836*y + 0.4052563*z,
                -0.8294889*x + 1.7626641*y + 0.0236247*z,
                0.0358458*x - 0.0761724*y + 0.9568845*z)
    }

    private static func gamutMap(l: Double, a: Double, b: Double) -> (Double, Double, Double) {
        func valid(_ c: (Double, Double, Double)) -> Bool {
            c.0 >= 0 && c.1 >= 0 && c.2 >= 0 && c.0 <= 1 && c.1 <= 1 && c.2 <= 1
        }
        let original = labToP3(l, a, b)
        if valid(original) { return original }
        var lo = 0.0, hi = 1.0
        var best = (min(max(original.0, 0), 1), min(max(original.1, 0), 1), min(max(original.2, 0), 1))
        for _ in 0..<8 {
            let mid = (lo + hi) * 0.5
            let candidate = labToP3(l, a * mid, b * mid)
            if valid(candidate) { best = candidate; lo = mid } else { hi = mid }
        }
        return best
    }

    // MARK: Geometry

    private static func align(_ image: CIImage, to extent: CGRect) -> CIImage {
        let s = image.extent
        guard usable(s), usable(extent) else { return image }
        return image
            .transformed(by: CGAffineTransform(translationX: -s.minX, y: -s.minY))
            .transformed(by: CGAffineTransform(scaleX: extent.width / s.width, y: extent.height / s.height))
            .transformed(by: CGAffineTransform(translationX: extent.minX, y: extent.minY))
            .cropped(to: extent)
    }

    private static func usable(_ r: CGRect) -> Bool {
        r.width.isFinite && r.height.isFinite && r.width > 0 && r.height > 0 &&
        r.minX.isFinite && r.minY.isFinite && r.maxX.isFinite && r.maxY.isFinite
    }
}
