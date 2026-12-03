import Foundation

/// The 2026 film-look set that replaces MoodRoll's looks (AGENTS.md, decided 2026-11-09; research and traits:
/// `.orchestration/looks/LOOKS_RESEARCH.md`). Every look is a `LookSpec`: measurable parameters, generated in code
/// into a 33³ cube in encoded Display P3 (display-referred, applied on the base render). Names are generic; the film
/// family each one is modelled on stays in the research note, never in user-facing strings.
///
/// Order inside a look: white balance (linear light) → tone curve on luma (black point, S-contrast, soft shoulder)
/// → colour in OKLCh (per-hue shifts, saturation, highlight/shadow desaturation, split toning) → gamut fit by
/// reducing chroma at constant lightness (never a hard channel clip) → encode. Mono looks mix channels to grey.
public struct LookSpec: Codable, Equatable, Sendable {
    /// One hue band in OKLCh: centre and half-width (degrees), hue rotation (degrees), chroma scale and relative
    /// lightness change inside it (−0.05 = 5 % darker; the per-colour "luminance" slider of a film grade). Lightness
    /// fades in with chroma (full from C = 0.05), so greys and near-greys never move.
    public struct HueBand: Codable, Equatable, Sendable {
        public var centre: Float, width: Float, shift: Float, chroma: Float, lightness: Float
        public init(_ centre: Float, width: Float = 35, shift: Float = 0, chroma: Float = 1, lightness: Float = 0) {
            self.centre = centre; self.width = width; self.shift = shift; self.chroma = chroma; self.lightness = lightness
        }
    }

    /// White balance of the look: target temperature (K, 5500 = neutral) and tint (+ magenta, − green).
    public var temperatureK: Float = 5500
    public var tint: Float = 0
    /// Encoded output level of input black (toe lift, 0 = none).
    public var black: Float = 0
    /// S-curve exponent around `pivot` (1 = none, > 1 punchier, < 1 softer).
    public var contrast: Float = 1
    public var pivot: Float = 0.42
    /// Soft shoulder: above `shoulder` the curve rolls off toward `white` (white ≥ 1 and shoulder ≥ 1 = hard clip).
    public var shoulder: Float = 0.86
    public var white: Float = 0.985
    /// Global chroma scale; reduced toward white by `highlightDesat` and toward black by `shadowDesat`.
    public var saturation: Float = 1
    public var highlightDesat: Float = 0.25
    public var shadowDesat: Float = 0
    /// Subtractive dye density: saturated colours get darker, not brighter (film dyes absorb; digital adds light).
    /// Lightness × (1 − density · min(C / 0.2, 1)) in OKLab; greys untouched. Keeps strong reds deep instead of neon.
    public var density: Float = 0
    /// Sky hold (0 = off): bright blue input pixels keep their own white balance, at least their own chroma and most
    /// of their tone, so a soft, warm look does not wash the sky to milk (same rule as `PresetLookParams.skyHold`).
    public var skyHold: Float = 0
    public var bands: [HueBand] = []
    /// Split toning: OKLab (a, b) added in shadows (weight 6.75·L·(1−L)², peak at L = 1/3, zero at black so black
    /// stays neutral) and highlights (weight L²).
    public var shadowTint: SIMD2<Float> = .zero
    public var highlightTint: SIMD2<Float> = .zero
    /// Black and white: luminance from these channel weights (linear P3), then grey. nil = colour look.
    public var monoWeights: SIMD3<Float>? = nil
    /// Declared exceptions, so the acceptance tests know what the look is allowed to do.
    public var allowsClip = false
    public var neutralDrift: Float = 0.012   // max OKLab chroma of a grey input after the look
    /// Cube size the look ships at: 65³ for colour looks (33³ leaves an interpolation tail at saturated gamut corners,
    /// FilmLooksTests.testOffGridInterpolationError), 33³ is plenty for mono.
    public var cubeSize: Int { monoWeights == nil ? 65 : 33 }
    public var skinTolerance: Float = 8      // max skin hue shift (degrees) before skin protection
    /// Vibrance (RSP 0.3.0; 0 = off, the branch is skipped, so the LUT is bit-identical): chroma × (1 + vibrance ·
    /// (1 − min(C / 0.25, 1))²), so low-chroma colours gain more than saturated ones. Placement (sign-off C5, as the
    /// prototype measured it): after the hue bands' hue shift, on the input chroma, before the band chroma scale, band
    /// lightness, density and tonal saturation. Skin hues (OKLCh 52 ± 22°) get `vibranceSkin` of the gain at the centre,
    /// with a raised-cosine edge.
    public var vibrance: Float = 0
    public var vibranceSkin: Float = 0.5

    public init() {}

    public func lut(size: Int = 33, title: String? = nil) -> CubeLUT {
        let gains = Preset26.whiteBalanceGains(temperatureK: temperatureK, tint: tint)
        return CubeLUT.generate(size: size, title: title) { apply($0, gains: gains) }
    }

    // MARK: Look function (encoded P3 in → encoded P3 out)

    func tone(_ y: Float) -> Float {
        let v = min(max(y, 0), 1)
        let p = pivot
        let s = v < p ? p * pow(v / p, contrast) : 1 - (1 - p) * pow((1 - v) / (1 - p), contrast)
        var o = s
        if shoulder < 1, o > shoulder {
            let top = max(white, shoulder + 1e-3)
            o = shoulder + (top - shoulder) * tanh((o - shoulder) / (top - shoulder))
        }
        return black + (1 - black) * o
    }

    func apply(_ c: SIMD3<Float>, gains: SIMD3<Float>) -> SIMD3<Float> {
        typealias O = OKLab
        let sky = skyHold <= 0 || monoWeights != nil ? 0 : min(skyHold, 1) * Preset26.skyWeight(c)
        let linIn = SIMD3(Preset26.decode(c.x), Preset26.decode(c.y), Preset26.decode(c.z))
        var lin = linIn * (gains + (SIMD3<Float>(repeating: 1) - gains) * sky)
        if let w = monoWeights {
            let g = max((lin * w).sum() / w.sum(), 0)
            let t = tone(Preset26.encode(g))
            return SIMD3(repeating: t)
        }
        // Tone on encoded luma; colour follows by the luma ratio, any shortfall added as neutral grey (stable hue,
        // no noise blow-up in deep shadows — same scheme as BuiltInLook.film).
        var e = SIMD3(Preset26.encode(max(lin.x, 0)), Preset26.encode(max(lin.y, 0)), Preset26.encode(max(lin.z, 0)))
        let y = max((e * Preset26.lumaEncoded).sum(), 0)
        let yt = tone(y)
        let ratio = y > 1e-4 ? min(yt / y, 2) : 1
        e = e * ratio + SIMD3(repeating: max(yt - y * ratio, 0))
        lin = SIMD3(Preset26.decode(e.x), Preset26.decode(e.y), Preset26.decode(e.z))

        // Colour in OKLCh.
        var lab = O.fromLinearP3(lin)
        let L = min(max(lab.x, 0), 1)
        var ch = (lab.y * lab.y + lab.z * lab.z).squareRoot()
        var h = atan2(lab.z, lab.y) * 180 / .pi
        var shift: Float = 0, scale: Float = 1, light: Float = 1
        for b in bands {
            var d = abs(h - b.centre).truncatingRemainder(dividingBy: 360)
            if d > 180 { d = 360 - d }
            guard d < b.width else { continue }
            let w = 0.5 * (1 + cos(.pi * d / b.width))            // smooth raised-cosine weight
            shift += b.shift * w
            scale *= 1 + (b.chroma - 1) * w
            light *= 1 + b.lightness * w
        }
        h += shift
        if vibrance != 0 {
            let w = pow(1 - min(ch / 0.25, 1), 2)
            var hd = abs(h - 52).truncatingRemainder(dividingBy: 360); if hd > 180 { hd = 360 - hd }
            let sk = hd < 22 ? 1 - (1 - vibranceSkin) * 0.5 * (1 + cos(.pi * hd / 22)) : 1
            ch *= 1 + vibrance * w * sk
        }
        let chromaWeight = min(ch / 0.05, 1)
        lab.x *= (1 + (light - 1) * chromaWeight) * (1 - density * min(ch / 0.2, 1))
        let tonal = saturation * (1 - highlightDesat * L * L * L) * (1 - shadowDesat * (1 - L) * (1 - L))
        ch *= max(scale * tonal, 0)
        if sky > 0 {
            let labIn = O.fromLinearP3(linIn)
            let chIn = (labIn.y * labIn.y + labIn.z * labIn.z).squareRoot()
            ch += (max(chIn, ch) - ch) * sky
        }
        let rad = h * .pi / 180
        lab = SIMD3(lab.x, ch * cos(rad), ch * sin(rad))
        let ws = 6.75 * L * (1 - L) * (1 - L), wh = L * L
        lab.y += shadowTint.x * ws + highlightTint.x * wh
        lab.z += shadowTint.y * ws + highlightTint.y * wh

        // Gamut fit: keep lightness, shrink chroma until the encoded result sits in [0, ceiling].
        let ceiling: Float = allowsClip ? 1 : 0.99
        func encoded(_ k: Float) -> SIMD3<Float> {
            let l = O.toLinearP3(SIMD3(lab.x, lab.y * k, lab.z * k))
            return SIMD3(Preset26.encode(max(l.x, 0)), Preset26.encode(max(l.y, 0)), Preset26.encode(max(l.z, 0)))
        }
        func fits(_ k: Float) -> Bool {
            let l = O.toLinearP3(SIMD3(lab.x, lab.y * k, lab.z * k))
            return l.min() >= -1e-4 && Preset26.encode(max(l.max(), 0)) <= ceiling
        }
        var out: SIMD3<Float>
        if fits(1) { out = encoded(1) } else {
            var lo: Float = 0, hi: Float = 1
            for _ in 0..<12 { let m = (lo + hi) / 2; if fits(m) { lo = m } else { hi = m } }
            let o = encoded(lo)
            out = SIMD3(min(o.x, ceiling), min(o.y, ceiling), min(o.z, ceiling))
        }
        // The sky keeps most of its own tone (toe, soft contrast and shoulder flatten its gradient).
        return sky > 0 ? out + (SIMD3(min(c.x, ceiling), min(c.y, ceiling), min(c.z, ceiling)) - out) * (0.6 * sky) : out
    }
}

/// OKLab (Ottosson 2020) on linear Display P3 (D65): perceptual lightness, chroma and hue for look design and tests.
public enum OKLab {
    static let p3ToXYZ: [Float] = [0.4865709, 0.2656677, 0.1982173, 0.2289746, 0.6917385, 0.0792869, 0.0, 0.0451134, 1.0439444]
    static let xyzToP3: [Float] = [2.4934969, -0.9313836, -0.4027108, -0.8294890, 1.7626641, 0.0236247, 0.0358458, -0.0761724, 0.9568845]
    static let m1: [Float] = [0.8189330101, 0.3618667424, -0.1288597137, 0.0329845436, 0.9293118715, 0.0361456387, 0.0482003018, 0.2643662691, 0.6338517070]
    static let m1Inv: [Float] = [1.2270138511, -0.5577999807, 0.2812561490, -0.0405801784, 1.1122568696, -0.0716766787, -0.0763812845, -0.4214819784, 1.5861632204]
    static let m2: [Float] = [0.2104542553, 0.7936177850, -0.0040720468, 1.9779984951, -2.4285922050, 0.4505937099, 0.0259040371, 0.7827717662, -0.8086757660]
    static let m2Inv: [Float] = [1, 0.3963377774, 0.2158037573, 1, -0.1055613458, -0.0638541728, 1, -0.0894841775, -1.2914855480]

    static func mul(_ m: [Float], _ v: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(m[0] * v.x + m[1] * v.y + m[2] * v.z, m[3] * v.x + m[4] * v.y + m[5] * v.z, m[6] * v.x + m[7] * v.y + m[8] * v.z)
    }
    static func cbrt(_ v: Float) -> Float { v < 0 ? -pow(-v, 1 / 3) : pow(v, 1 / 3) }

    public static func fromLinearP3(_ c: SIMD3<Float>) -> SIMD3<Float> {
        let lms = mul(m1, mul(p3ToXYZ, c))
        return mul(m2, SIMD3(cbrt(lms.x), cbrt(lms.y), cbrt(lms.z)))
    }
    public static func toLinearP3(_ lab: SIMD3<Float>) -> SIMD3<Float> {
        let l = mul(m2Inv, lab)
        return mul(xyzToP3, mul(m1Inv, l * l * l))
    }
    /// (L, C, h°) of an encoded Display P3 colour.
    public static func lch(encodedP3 c: SIMD3<Float>) -> SIMD3<Float> {
        let lab = fromLinearP3(SIMD3(Preset26.decode(c.x), Preset26.decode(c.y), Preset26.decode(c.z)))
        var h = atan2(lab.z, lab.y) * 180 / .pi
        if h < 0 { h += 360 }
        return SIMD3(lab.x, (lab.y * lab.y + lab.z * lab.z).squareRoot(), h)
    }
}

/// The 2026 set: 21 listed generated looks (the 10 of 2026-11-10 + the 8 promoted trial looks, T2 2026-11-12, + the 3 v2
/// looks of RSP 0.3.0). Every look is generated in code; there is no bundled LUT library.
public enum FilmLooks2026 {
    // OKLCh hue landmarks (degrees): red ≈ 25, skin ≈ 40–60 (ColorChecker skins ≈ 41), orange ≈ 55, yellow ≈ 100, green ≈ 140, cyan ≈ 200, blue ≈ 260.
    static func spec(_ f: (inout LookSpec) -> Void) -> LookSpec { var s = LookSpec(); f(&s); return s }

    public static let looks: [(name: String, summary: String, spec: LookSpec, intensity: Float, finish: FilmFinish, minSkin: Float?)] = [
        // Tuned 2026-11-10 (.orchestration/looks/LOOK_TUNE_2026-11-10.md): each look pushed further from the base and
        // from its neighbours; band `lightness` and `density` give film's deeper saturated colours (no neon reds).
        ("softPortrait", "light and airy portrait negative: bright open mids, lifted toe, luminous peach skin, soft olive greens, fine grain",
         spec { $0.temperatureK = 5700; $0.tint = 1; $0.black = 0.03; $0.contrast = 0.86; $0.pivot = 0.55; $0.shoulder = 0.84; $0.white = 0.98
             $0.saturation = 0.9; $0.highlightDesat = 0.3; $0.density = 0.05; $0.skyHold = 1
             $0.highlightTint = SIMD2(0.003, 0.004); $0.neutralDrift = 0.02
             $0.bands = [.init(55, width: 30, shift: 2, chroma: 0.96, lightness: 0.04), .init(100, width: 35, shift: -5, chroma: 0.85),
                         .init(140, width: 40, shift: -6, chroma: 0.75), .init(255, width: 40, shift: -8, chroma: 0.85)] },
         0.85, FilmFinish(grainAmount: 0.25, grainSize: 0.06, vignette: 0.05), nil),
        ("goldenDay", "warm faded everyday film: golden light, softly lifted blacks, gentle contrast, honey yellows, rich reds, olive foliage, visible grain",
         spec { $0.temperatureK = 6200; $0.tint = 1; $0.black = 0.034; $0.contrast = 1.0; $0.pivot = 0.55; $0.shoulder = 0.88; $0.white = 0.99; $0.saturation = 1.0; $0.highlightDesat = 0.35; $0.density = 0.03
             $0.shadowTint = SIMD2(0.002, 0.004); $0.highlightTint = SIMD2(0.003, 0.007); $0.neutralDrift = 0.035
             $0.bands = [.init(28, shift: 3, chroma: 1.12, lightness: -0.06), .init(55, width: 25, shift: -4, chroma: 0.72),
                         .init(95, width: 40, shift: -6, chroma: 1.2), .init(140, width: 40, shift: -10, chroma: 0.85),
                         .init(255, width: 40, shift: -8, lightness: -0.02)] },   // faded (trend 2026-11-10); roll consistency 2026-11-10: highlights up (bright frames were darkened 10-13 %)
         0.85, FilmFinish(grainAmount: 0.4, grainSize: 0.07, halationAmount: 0.1, halationThreshold: 0.9, halationRadius: 0.4, vignette: 0.04), nil),
        ("vividFine", "vivid memory colour: deep crimson reds, rich warm yellows, yellow-greens, deep cyan-leaning blues, clean deep blacks, fine grain",
         spec { $0.temperatureK = 5650; $0.tint = 1; $0.black = 0.006; $0.contrast = 1.18; $0.saturation = 1.16; $0.highlightDesat = 0.55; $0.shadowDesat = 0.1
             $0.density = 0.12; $0.shadowTint = SIMD2(0.003, -0.002)
             $0.bands = [.init(25, width: 35, shift: -3, chroma: 1.15, lightness: -0.07),
                         .init(100, width: 35, shift: -4, chroma: 1.18), .init(140, width: 40, shift: -6, chroma: 1.05, lightness: -0.04),
                         .init(255, width: 40, shift: -6, chroma: 1.1, lightness: -0.05)] },
         0.85, FilmFinish(grainAmount: 0.22, grainSize: 0.055, vignette: 0.05), nil),
        ("pastelCool", "pastel airy colour: soft contrast, lifted slate shadows, muted mint greens, rose skin, clean soft whites",
         spec { $0.temperatureK = 5400; $0.tint = 3; $0.black = 0.035; $0.contrast = 0.86; $0.pivot = 0.5; $0.shoulder = 0.82; $0.white = 0.975
             $0.saturation = 0.85; $0.highlightDesat = 0.2
             $0.shadowTint = SIMD2(-0.004, -0.008); $0.highlightTint = SIMD2(0.001, 0.002); $0.neutralDrift = 0.03
             $0.bands = [.init(55, width: 35, shift: -4, chroma: 1.22, lightness: 0.03), .init(100, width: 35, shift: 5, chroma: 0.8),
                         .init(140, width: 40, shift: 6, chroma: 0.75, lightness: 0.04), .init(255, width: 40, shift: -6, chroma: 0.8, lightness: 0.04)] },
         0.85, FilmFinish(grainAmount: 0.2, grainSize: 0.06), nil),
        ("everydayGreen", "everyday 400 colour: warm-muted analog, softly lifted blacks, emerald greens and green shadows, magenta-leaning reds, medium grain",
         spec { $0.temperatureK = 5650; $0.tint = -2; $0.black = 0.03; $0.contrast = 1.0; $0.pivot = 0.55; $0.shoulder = 0.88; $0.white = 0.99
             $0.saturation = 0.92; $0.highlightDesat = 0.36; $0.density = 0.03
             $0.shadowTint = SIMD2(-0.008, 0.003); $0.highlightTint = SIMD2(0.002, 0.006); $0.neutralDrift = 0.03
             $0.bands = [.init(28, shift: -6), .init(55, width: 25, shift: -3, chroma: 1.08), .init(140, width: 45, shift: 5, chroma: 1.05, lightness: -0.015),
                         .init(200, width: 40, chroma: 0.85)] },   // roll consistency 2026-11-10: bright frames were darkened up to 10.7 %
         0.85, FilmFinish(grainAmount: 0.45, grainSize: 0.075, vignette: 0.04), nil),
        ("tungstenGlow", "tungsten night film: cool teal daylight, neutral lamps, deep clean blacks, strong red-orange halation, big grain",
         spec { $0.temperatureK = 4700; $0.black = 0.012; $0.contrast = 1.08; $0.saturation = 0.98; $0.shadowDesat = 0.1; $0.density = 0.08
             $0.shadowTint = SIMD2(-0.01, -0.015); $0.neutralDrift = 0.06
             $0.bands = [.init(28, chroma: 1.05, lightness: -0.03), .init(255, width: 40, shift: -10)]
             $0.skinTolerance = 25 },   // tungsten film in daylight turns skin cool by design; held back on people (0.5)
         0.9, FilmFinish(grainAmount: 0.6, grainSize: 0.085, halationAmount: 0.45, halationThreshold: 0.85, halationRadius: 0.7, vignette: 0.1), 0.5),   // threshold 0.85: glow on lamps, not on daylit walls (0.6 clipped 8 % of a white room)
        ("mutedChrome", "muted chrome colour: low saturation, brick reds, olive greens, deep calm blues, firm shadows, warm highlights",
         spec { $0.black = 0.012; $0.contrast = 1.1; $0.pivot = 0.45; $0.saturation = 0.82; $0.highlightDesat = 0.35; $0.shadowDesat = 0.15
             $0.density = 0.08; $0.shadowTint = SIMD2(-0.002, -0.003); $0.highlightTint = SIMD2(0.002, 0.006); $0.neutralDrift = 0.02
             $0.bands = [.init(20, width: 25, shift: 4, chroma: 0.85), .init(45, width: 30, chroma: 1.3), .init(100, width: 35, shift: -6, chroma: 0.75),
                         .init(140, width: 40, shift: -8, chroma: 0.7), .init(255, width: 40, shift: -6, chroma: 0.85, lightness: -0.06)] },
         0.9, FilmFinish(grainAmount: 0.15, grainSize: 0.05), nil),
        ("monoSoft", "soft black and white: gentle contrast, open shadows, smooth highlights, strong grain",
         spec { $0.monoWeights = SIMD3(0.30, 0.59, 0.11); $0.black = 0.03; $0.contrast = 0.92; $0.pivot = 0.45; $0.shoulder = 0.84; $0.white = 0.975 },
         1, FilmFinish(grainAmount: 0.5, grainSize: 0.08, vignette: 0.1), nil),
        ("monoPunch", "punchy black and white: deep velvety blacks, darkened skies, crisp highlights, gritty grain",
         spec { $0.monoWeights = SIMD3(0.42, 0.53, 0.05); $0.black = 0.006; $0.contrast = 1.3; $0.pivot = 0.4; $0.shoulder = 0.88 },
         1, FilmFinish(grainAmount: 0.65, grainSize: 0.08, vignette: 0.15), nil),
        ("flashDigicam", "early digital compact: hard contrast, clipped whites, cool-green cast, bright saturated colour, flash falloff",
         spec { $0.temperatureK = 5200; $0.tint = -4; $0.black = 0; $0.contrast = 1.2; $0.shoulder = 1; $0.white = 1
             $0.saturation = 1.1; $0.highlightDesat = 0.1; $0.allowsClip = true; $0.neutralDrift = 0.04
             $0.shadowTint = SIMD2(-0.006, -0.002)
             $0.bands = [.init(140, width: 40, chroma: 1.1), .init(255, width: 40, shift: -6, chroma: 1.1)] },
         0.9, FilmFinish(grainAmount: 0.3, grainSize: 0.05, vignette: 0.3), nil),
        // Promoted from the trial set (T2 D3, user 2026-11-12): names and values unchanged.
        ("trialCoolFade", "cool faded 400: grey lifted blacks, low contrast, cool green-cyan shadows, muted colour, magenta-leaning reds, medium grain",
         spec { $0.temperatureK = 5250; $0.tint = -2; $0.black = 0.042; $0.contrast = 0.9; $0.pivot = 0.45; $0.shoulder = 0.84; $0.white = 0.965
             $0.saturation = 0.8; $0.highlightDesat = 0.3; $0.shadowDesat = 0.1; $0.density = 0.03
             $0.shadowTint = SIMD2(-0.012, -0.002); $0.highlightTint = SIMD2(0.003, -0.002); $0.neutralDrift = 0.035
             $0.bands = [.init(25, width: 30, shift: -6, chroma: 0.95), .init(42, width: 28, shift: 1, chroma: 1.5),
                         .init(100, width: 35, shift: 4, chroma: 0.75), .init(150, width: 45, shift: 8, chroma: 0.9, lightness: -0.02),
                         .init(235, width: 45, shift: -4, chroma: 0.85, lightness: 0.02)] },
         0.85, FilmFinish(grainAmount: 0.42, grainSize: 0.07, vignette: 0.08), nil),
        ("brightTravel", "clean vivid daylight: punchy contrast, saturated clean blues and emerald greens, true reds, bright whites, almost no grain",
         spec { $0.black = 0.008; $0.contrast = 1.15; $0.shoulder = 0.88; $0.saturation = 1.28; $0.highlightDesat = 0.5; $0.shadowDesat = 0.05
             $0.density = 0.05
             $0.bands = [.init(25, width: 30, chroma: 1.0), .init(45, width: 25, chroma: 0.8), .init(140, width: 40, shift: 3, chroma: 1.12),
                         .init(205, width: 35, chroma: 1.12), .init(255, width: 40, shift: -4, chroma: 1.15, lightness: -0.05)] },
         0.9, FilmFinish(grainAmount: 0.05, grainSize: 0.04), nil),
        ("warmEvening", "pushed warm moody: deeper mids, lifted brown blacks, muted warm palette, olive-brown greens, creamy highlights, coarse grain",
         spec { $0.temperatureK = 5900; $0.tint = 1; $0.black = 0.025; $0.contrast = 1.08; $0.pivot = 0.45; $0.shoulder = 0.82; $0.white = 0.97
             $0.saturation = 0.82; $0.highlightDesat = 0.35; $0.shadowDesat = 0.2; $0.density = 0.06
             $0.shadowTint = SIMD2(0.004, 0.006); $0.highlightTint = SIMD2(0.003, 0.008); $0.neutralDrift = 0.035
             $0.bands = [.init(28, width: 30, chroma: 1.0, lightness: -0.03), .init(45, width: 25, chroma: 1.15),
                         .init(95, width: 35, shift: -8, chroma: 0.85), .init(140, width: 45, shift: -12, chroma: 0.65, lightness: -0.04),
                         .init(255, width: 40, shift: -6, chroma: 0.7)] },
         0.85, FilmFinish(grainAmount: 0.5, grainSize: 0.085, halationAmount: 0.06, halationThreshold: 0.85, halationRadius: 0.5, vignette: 0.15), nil),
        ("sunFade", "expired warm film: strongly faded, grey-brown blacks, soft contrast, yellow-cream cast, muted greens and skies, heavy grain",
         spec { $0.temperatureK = 6000; $0.tint = 1; $0.black = 0.05; $0.contrast = 0.85; $0.pivot = 0.45; $0.shoulder = 0.8; $0.white = 0.95
             $0.saturation = 0.8; $0.highlightDesat = 0.35; $0.shadowDesat = 0.15
             $0.shadowTint = SIMD2(0.003, 0.008); $0.highlightTint = SIMD2(0.002, 0.008); $0.neutralDrift = 0.04
             $0.bands = [.init(28, width: 30, shift: 3, chroma: 0.95), .init(45, width: 25, shift: -3, chroma: 1.18),
                         .init(140, width: 45, shift: -12, chroma: 0.7), .init(255, width: 40, shift: -8, chroma: 0.7, lightness: 0.03)] },
         0.85, FilmFinish(grainAmount: 0.5, grainSize: 0.08, vignette: 0.12), nil),
        // Roll-stock looks (2026-11-11, .orchestration/looks/RR_LOOKS_2026-11-11.md): one look per RR stock character
        // that the shared looks could not carry (intensity alone is not character).
        ("mapleRed", "slow warm daylight film: deep crimson reds, clear cyan-teal blues and shadows, low-medium contrast, warm highlights, fine grain",
         spec { $0.temperatureK = 5900; $0.tint = 1; $0.black = 0.022; $0.contrast = 0.94; $0.pivot = 0.6; $0.shoulder = 0.88; $0.white = 0.99
             $0.saturation = 1.04; $0.highlightDesat = 0.35; $0.density = 0.05
             $0.shadowTint = SIMD2(-0.018, -0.010); $0.highlightTint = SIMD2(0.004, 0.008); $0.neutralDrift = 0.035
             $0.bands = [.init(22, width: 30, shift: -4, chroma: 1.35, lightness: -0.06), .init(55, width: 22, chroma: 1.05),
                         .init(100, width: 35, shift: -4, chroma: 1.05), .init(140, width: 40, shift: 8, chroma: 0.8, lightness: -0.01),
                         .init(205, width: 35, shift: -4, chroma: 1.4), .init(255, width: 40, shift: -20, chroma: 1.1, lightness: -0.02)] },
         0.85, FilmFinish(grainAmount: 0.18, grainSize: 0.05, halationAmount: 0.05, halationThreshold: 0.9, halationRadius: 0.4, vignette: 0.06), nil),
        ("warmMuted", "soft warm everyday 200: amber-red warmth, open mids, medium contrast, moderate colour, orange-red reds, pale yellows, muted greens, greyed cyan blues, clean blacks",
         spec { $0.temperatureK = 6100; $0.tint = 3; $0.black = 0.014; $0.contrast = 1.05; $0.pivot = 0.45; $0.shoulder = 0.86; $0.white = 0.985
             $0.saturation = 0.98; $0.highlightDesat = 0.3; $0.density = 0.05; $0.skyHold = 0.5
             $0.shadowTint = SIMD2(0.006, 0.002); $0.highlightTint = SIMD2(0.006, 0.004); $0.neutralDrift = 0.035
             $0.bands = [.init(24, width: 22, shift: 4, chroma: 1.22, lightness: -0.04), .init(52, width: 25, shift: -2, chroma: 0.92),
                         .init(95, width: 35, shift: -2, chroma: 0.8), .init(140, width: 45, shift: -4, chroma: 0.82),
                         .init(255, width: 40, shift: -10, chroma: 0.9)] },
         0.85, FilmFinish(grainAmount: 0.3, grainSize: 0.06, vignette: 0.06), nil),
        ("naturalPortrait", "natural portrait 400: true warm skin, medium contrast, moderate colour, warm shadows and highlights, soft rolloff, cyan-leaning blues",
         spec { $0.temperatureK = 5700; $0.tint = 1; $0.black = 0.016; $0.contrast = 1.02; $0.pivot = 0.48; $0.shoulder = 0.85; $0.white = 0.985
             $0.saturation = 1.07; $0.highlightDesat = 0.3; $0.density = 0.05; $0.skyHold = 0.6
             $0.shadowTint = SIMD2(0.002, 0.004); $0.highlightTint = SIMD2(0.002, 0.005); $0.neutralDrift = 0.025
             $0.bands = [.init(25, width: 25, chroma: 1.06, lightness: -0.03), .init(52, width: 28, shift: 1, chroma: 0.94, lightness: 0.02),
                         .init(100, width: 35, shift: -4, chroma: 0.9), .init(140, width: 40, shift: -4, chroma: 0.85),
                         .init(255, width: 40, shift: -8, chroma: 0.95)] },
         0.85, FilmFinish(grainAmount: 0.3, grainSize: 0.065, vignette: 0.04), nil),
        ("cleanLab", "clean lab scan: neutral colour, accurate skin, clean soft whites, gentle film toe and shoulder, deeper reds and blues, fine grain",
         spec { $0.temperatureK = 5500; $0.black = 0.02; $0.contrast = 1.0; $0.pivot = 0.45; $0.shoulder = 0.88; $0.white = 0.99
             $0.saturation = 1.0; $0.highlightDesat = 0.3; $0.density = 0.06; $0.neutralDrift = 0.012
             $0.bands = [.init(25, width: 30, chroma: 1.06, lightness: -0.04), .init(140, width: 40, shift: 2, chroma: 0.92, lightness: -0.02),
                         .init(255, width: 40, shift: -4, chroma: 1.05, lightness: -0.02)] },
         0.85, FilmFinish(grainAmount: 0.22, grainSize: 0.055, vignette: 0.03), nil),
        // Look v2 (RSP 0.3.0; MoodRoll LOOK_V2_PROTOTYPE_2026-11-13 §5.A, `look_v2_specs_final.json`, LINEUP_V2 L19/L21):
        // new ids, the base looks above stay frozen (D6). Intensity and finish copy the base look (goldenDay,
        // trialCoolFade, softPortrait); a catalog sets its own through LookArguments. Sky bands at the ×1.15 cap with
        // skyHold 0.8 (L15). tungstenGlow2 is deferred (L19, sign-off C4).
        ("goldenDay2", "golden everyday film, deeper: warm gold light, clean deep blacks, firm contrast, amber-olive foliage, held skies, visible grain",
         spec { $0.temperatureK = 6300; $0.tint = 1; $0.black = 0.006; $0.contrast = 1.22; $0.pivot = 0.5; $0.shoulder = 0.84; $0.white = 0.95
             $0.saturation = 1.0; $0.highlightDesat = 0.45; $0.density = 0.05; $0.skyHold = 0.8
             $0.shadowTint = SIMD2(0.003, 0.006); $0.highlightTint = SIMD2(0.003, 0.008); $0.vibrance = 0.10; $0.neutralDrift = 0.028
             $0.bands = [.init(28, width: 30, shift: 0, chroma: 0.95, lightness: -0.04), .init(52, width: 28, shift: 0, chroma: 0.85, lightness: 0.02),
                         .init(100, width: 40, shift: -8, chroma: 1.32), .init(140, width: 45, shift: -16, chroma: 1.08, lightness: -0.03),
                         .init(245, width: 40, shift: -10, chroma: 1.15)] },
         0.85, FilmFinish(grainAmount: 0.4, grainSize: 0.07, halationAmount: 0.1, halationThreshold: 0.9, halationRadius: 0.4, vignette: 0.04), nil),
        ("coolFade2", "cool green-teal faded 400: matte lifted blacks, even contrast, teal shadows, muted greens, held skies, medium grain",
         spec { $0.temperatureK = 5300; $0.tint = -3; $0.black = 0.04; $0.contrast = 1.06; $0.pivot = 0.5; $0.shoulder = 0.84; $0.white = 0.96
             $0.saturation = 0.9; $0.highlightDesat = 0.3; $0.shadowDesat = 0.1; $0.density = 0.04; $0.skyHold = 0.8   // Breeze retune (C10 §4, User 2026-11-13): shadowDesat 0.1, contrast 1.06, shadow tint -0.017
             $0.shadowTint = SIMD2(-0.017, -0.008); $0.highlightTint = SIMD2(0.0, 0.004); $0.vibrance = 0; $0.neutralDrift = 0.025
             $0.bands = [.init(25, width: 30, shift: -4, chroma: 0.95), .init(42, width: 28, shift: 1, chroma: 1.4, lightness: 0.02),
                         .init(100, width: 35, shift: 4, chroma: 0.75), .init(140, width: 45, shift: 10, chroma: 0.85, lightness: -0.02),
                         .init(205, width: 30, shift: 0, chroma: 1.1), .init(245, width: 40, shift: -22, chroma: 1.15, lightness: -0.02)] },
         0.85, FilmFinish(grainAmount: 0.42, grainSize: 0.07, vignette: 0.08), nil),
        ("softPortrait2", "soft pink-peach pastel portrait: lifted blacks, low contrast, warm-pink highlights, sage greens, held skies, fine grain",
         spec { $0.temperatureK = 5800; $0.tint = 7; $0.black = 0.05; $0.contrast = 0.84; $0.pivot = 0.5; $0.shoulder = 0.86; $0.white = 0.97
             $0.saturation = 0.95; $0.highlightDesat = 0.3; $0.density = 0.04; $0.skyHold = 0.8
             $0.shadowTint = SIMD2(0.008, 0.0); $0.highlightTint = SIMD2(0.008, 0.004); $0.vibrance = 0.10; $0.neutralDrift = 0.02
             $0.bands = [.init(25, width: 25, shift: 0, chroma: 1.0), .init(52, width: 30, shift: 1, chroma: 0.85, lightness: 0.03),
                         .init(100, width: 35, shift: -4, chroma: 0.95), .init(140, width: 40, shift: -8, chroma: 0.9, lightness: -0.02),
                         .init(205, width: 35, shift: 0, chroma: 0.9), .init(245, width: 40, shift: -8, chroma: 1.1, lightness: -0.02)] },
         0.85, FilmFinish(grainAmount: 0.25, grainSize: 0.06, vignette: 0.05), nil),
        ("pastelCool2", "pastel airy colour with depth: soft contrast, lifted slate shadows, held skies, muted mint greens, rose skin",
         spec { $0.temperatureK = 5400; $0.tint = 3; $0.black = 0.022; $0.contrast = 0.95; $0.pivot = 0.5; $0.shoulder = 0.82; $0.white = 0.975
             $0.saturation = 0.86; $0.highlightDesat = 0.2; $0.shadowDesat = 0.05; $0.density = 0.03; $0.skyHold = 0.4
             $0.shadowTint = SIMD2(-0.005, -0.009); $0.highlightTint = SIMD2(0.001, 0.002); $0.vibrance = 0; $0.neutralDrift = 0.03
             $0.bands = [.init(42, width: 22, shift: 3, chroma: 1.0), .init(55, width: 35, shift: -4, chroma: 1.22, lightness: 0.03),
                         .init(100, width: 35, shift: 5, chroma: 0.85), .init(140, width: 40, shift: 6, chroma: 0.82, lightness: 0.02),
                         .init(205, width: 35, shift: 0, chroma: 1.1), .init(255, width: 40, shift: -12, chroma: 1.0, lightness: -0.02)] },
         0.85, FilmFinish(grainAmount: 0.2, grainSize: 0.06), nil),
        ("mapleRed2", "slow warm daylight film with a clear red and yellow split: deep crimson reds, luminous gold, cyan-teal blues and shadows, fine grain",
         spec { $0.temperatureK = 5900; $0.tint = 1; $0.black = 0.018; $0.contrast = 1.04; $0.pivot = 0.55; $0.shoulder = 0.88; $0.white = 0.99
             $0.saturation = 1.06; $0.highlightDesat = 0.35; $0.density = 0.08
             $0.shadowTint = SIMD2(-0.018, -0.010); $0.highlightTint = SIMD2(0.005, 0.012); $0.vibrance = 0; $0.neutralDrift = 0.035
             $0.bands = [.init(22, width: 24, shift: -6, chroma: 1.5, lightness: -0.08), .init(48, width: 26, shift: -3, chroma: 1.0),
                         .init(78, width: 18, shift: 0, chroma: 0.9), .init(98, width: 32, shift: -2, chroma: 1.25, lightness: 0.03),
                         .init(140, width: 40, shift: 8, chroma: 0.8, lightness: -0.01), .init(205, width: 35, shift: -4, chroma: 1.4),
                         .init(255, width: 40, shift: -20, chroma: 1.1, lightness: -0.02)] },
         0.85, FilmFinish(grainAmount: 0.18, grainSize: 0.05, halationAmount: 0.05, halationThreshold: 0.9, halationRadius: 0.4, vignette: 0.06), nil),
        ("sunFade2", "aged print: faded matte blacks, rose-brown shadows, cream-yellow highlights, muted greens and skies, heavy grain",
         spec { $0.temperatureK = 6000; $0.tint = 1; $0.black = 0.07; $0.contrast = 0.82; $0.pivot = 0.5; $0.shoulder = 0.78; $0.white = 0.94
             $0.saturation = 0.62; $0.highlightDesat = 0.2; $0.shadowDesat = 0.05; $0.density = 0
             $0.shadowTint = SIMD2(0.008, 0.003); $0.highlightTint = SIMD2(0.002, 0.016); $0.vibrance = 0; $0.neutralDrift = 0.05
             $0.bands = [.init(25, width: 30, shift: 6, chroma: 0.85), .init(48, width: 24, shift: -4, chroma: 1.45),
                         .init(100, width: 35, shift: -6, chroma: 0.9), .init(140, width: 45, shift: -22, chroma: 0.55),
                         .init(200, width: 35, shift: 0, chroma: 0.6), .init(255, width: 40, shift: -20, chroma: 0.7)] },
         0.85, FilmFinish(grainAmount: 0.5, grainSize: 0.08, vignette: 0.12), nil),
        // B looks (User 2026-11-19, W1; vibrance 0 per User 2026-11-22 so LookV2 L21 holds): new ids, base looks above stay frozen (D6). The catalog's explicit grain/halation/vignette
        // arguments override the finish below, so the finish only matters for a stock that sets none.
        // citrus2 retuned 2026-11-25 (0.8.1): crisp 5350K neutral clean whites (no gold cast), punchy contrast 1.30, deep blacks, vivid saturation 1.22, zesty lime band 1.45, tropical blues.
        ("citrus2", "clean saturated daylight: punchy contrast, deep clean blacks, bright clean whites, golden sand, zesty lime and yellow-green foliage, tropical blues, fine grain",
         spec { $0.temperatureK = 5350; $0.tint = 0; $0.black = 0.0; $0.contrast = 1.30; $0.pivot = 0.44; $0.shoulder = 0.92; $0.white = 0.99
             $0.saturation = 1.22; $0.highlightDesat = 0.2; $0.density = 0.08; $0.skyHold = 1.0; $0.vibrance = 0; $0.neutralDrift = 0.02
             $0.highlightTint = SIMD2(0.0, 0.0)
             $0.bands = [.init(28, width: 30, chroma: 0.92), .init(55, width: 25, chroma: 0.92), .init(82, width: 25, chroma: 1.35),
                         .init(110, width: 30, shift: 4, chroma: 1.45), .init(145, width: 40, shift: -8, chroma: 1.25, lightness: -0.02),
                         .init(215, width: 35, chroma: 1.18, lightness: -0.02), .init(255, width: 40, shift: -2, chroma: 1.20, lightness: -0.04)] },
         1.0, FilmFinish(grainAmount: 0.05, grainSize: 0.04), nil),
        ("daybreak2", "easy everyday 200 colour: softly lifted blacks, honey-gold warmth, green-leaning shadows, emerald greens, held skies, medium grain",
         spec { $0.temperatureK = 5750; $0.tint = -3; $0.black = 0.04; $0.contrast = 1.0; $0.pivot = 0.52; $0.shoulder = 0.88; $0.white = 0.99
             $0.saturation = 1.03; $0.highlightDesat = 0.3; $0.density = 0.04; $0.skyHold = 1.0; $0.vibrance = 0; $0.neutralDrift = 0.03
             $0.shadowTint = SIMD2(-0.016, 0.004); $0.highlightTint = SIMD2(0.002, 0.006)
             $0.bands = [.init(28, shift: -6, chroma: 1.0), .init(48, width: 22, shift: -6, chroma: 0.97), .init(75, width: 28, chroma: 1.12),
                         .init(108, width: 35, shift: 1, chroma: 1.12), .init(145, width: 45, shift: 10, chroma: 1.22, lightness: -0.03),
                         .init(255, width: 40, shift: -4, chroma: 1.0)] },
         1.0, FilmFinish(grainAmount: 0.45, grainSize: 0.075, vignette: 0.04), nil),
        // richUltra: User-supplied experimental look (2026-11-24, DESIGN_DECISIONS 52), values verbatim.
        ("richUltra", "deep analog colour: rich crimson reds, dense emerald greens, deep cobalt blues, soft highlights, subtle green-tinted shadows, fine grain",
         spec {
             $0.temperatureK = 5600
             $0.tint = 0
             $0.black = 0.015
             $0.contrast = 1.04
             $0.pivot = 0.45
             $0.shoulder = 0.83
             $0.white = 0.965
             $0.saturation = 1.05
             $0.vibrance = 0.14
             $0.vibranceSkin = 0.4
             $0.highlightDesat = 0.35
             $0.shadowDesat = 0.08
             $0.density = 0.11
             $0.shadowTint = SIMD2(-0.006, 0.002)
             $0.highlightTint = SIMD2(0.002, 0.005)
             $0.neutralDrift = 0.025
             $0.bands = [
                 .init(25, width: 30, shift: 5, chroma: 1.15, lightness: -0.06),
                 .init(52, width: 25, shift: 2, chroma: 0.92, lightness: -0.01),
                 .init(100, width: 35, shift: 8, chroma: 0.95, lightness: -0.02),
                 .init(140, width: 42, shift: 14, chroma: 0.88, lightness: -0.05),
                 .init(200, width: 35, shift: 0, chroma: 0.98, lightness: -0.04),
                 .init(255, width: 40, shift: -4, chroma: 1.18, lightness: -0.06)
             ]
         },
         0.85,
         FilmFinish(grainAmount: 0.24, grainSize: 0.055, vignette: 0.0),
         nil),
        // coolDaylightSlide (0.8.3, 2026-11-27): cool daylight slide for Breeze (BREEZE_COOL_SLIDE_PROPOSAL.md section 3), parameters verbatim.
        // Grain here is the engine default finish; the catalog render block carries the Breeze grain/halation/vignette.
        ("coolDaylightSlide", "cool daylight slide: neutral-to-cool whites, true deep blacks, firm contrast and shoulder, dense cyan-blue sky, restrained warm colours, natural skin",
         spec { $0.temperatureK = 5100; $0.tint = 1; $0.black = 0.0; $0.contrast = 1.24; $0.pivot = 0.50; $0.shoulder = 0.92; $0.white = 0.985
             $0.saturation = 1.12; $0.highlightDesat = 0.25; $0.shadowDesat = 0.05; $0.density = 0.08; $0.skyHold = 0.9; $0.neutralDrift = 0.03
             $0.shadowTint = SIMD2(-0.006, -0.014); $0.highlightTint = SIMD2(0.002, 0.002)
             $0.bands = [.init(25, width: 30, shift: -3, chroma: 1.0, lightness: -0.03), .init(52, width: 28, shift: 2, chroma: 1.02, lightness: 0.03),
                         .init(100, width: 40, shift: 4, chroma: 0.85), .init(140, width: 45, shift: 6, chroma: 1.0, lightness: -0.04),
                         .init(205, width: 35, shift: 0, chroma: 1.2, lightness: -0.05), .init(250, width: 40, shift: -6, chroma: 1.3, lightness: -0.10)] },
         1.0, FilmFinish(grainAmount: 0.4, grainSize: 0.07), nil),
        // coolNegative400 (0.8.4-rc2, 2026-11-28): Breeze cool negative 400 (beta-stocks/superia/ROUND3.md section 4), parameters verbatim.
        // Grain/halation/vignette live in the catalog render block; the engine default finish below is only the fallback.
        // Automatic skin protection 0.5 for this look: see `autoSkinProtection`.
        ("coolNegative400", "cool negative 400: cool teal-leaning whites, lifted shadows, olive-teal greens, saturated cool blues, restrained warm skin",
         spec { $0.temperatureK = 5330; $0.tint = -2.0; $0.black = 0.05; $0.contrast = 1.16; $0.pivot = 0.50; $0.shoulder = 0.90; $0.white = 0.985
             $0.saturation = 1.22; $0.highlightDesat = 0.30; $0.shadowDesat = 0.0; $0.density = 0.07; $0.skyHold = 0.85; $0.vibrance = 0.06; $0.neutralDrift = 0.03
             $0.skinTolerance = 8
             $0.shadowTint = SIMD2(-0.030, -0.016); $0.highlightTint = SIMD2(0.000, 0.000)
             $0.bands = [.init(24, width: 20, shift: -10, chroma: 1.10, lightness: -0.04), .init(52, width: 28, shift: 11, chroma: 1.00, lightness: 0.01),
                         .init(78, width: 22, shift: 10, chroma: 0.72, lightness: -0.05), .init(100, width: 25, shift: 10, chroma: 0.78),
                         .init(142, width: 45, shift: 12, chroma: 1.35, lightness: -0.07), .init(205, width: 30, shift: -2, chroma: 1.30, lightness: -0.03),
                         .init(245, width: 38, shift: -9, chroma: 1.30, lightness: -0.06), .init(325, width: 40, shift: 0, chroma: 0.70)] },
         1.0, FilmFinish(grainAmount: 0.4, grainSize: 0.07), nil),
    ]

    /// Per-look automatic skin-protection strength (replaces `DecisionEngine.Threshold.skinProtection` for that look only;
    /// the gates and `minSkin` semantics are unchanged). Looks not listed use the global default.
    static let autoSkinProtection: [String: Float] = ["coolNegative400": 0.5]

    public static var names: [String] { looks.map(\.name) }

    public static let stocks: [FilmStock] = looks.map(stock)

    /// Looks the user took out of the launch set; kept in the library (resolvable by name, never listed).
    /// cinemaNegative (2026-11-10): too close to mutedChrome; night teal is tungstenGlow's job.
    public static let retiredLooks: [(name: String, summary: String, spec: LookSpec, intensity: Float, finish: FilmFinish, minSkin: Float?)] = [
        ("cinemaNegative", "cinema negative: firm contrast, deep crimson, amber yellows, dense desaturated greens, teal-leaning skies, skin held back",
         spec { $0.temperatureK = 5450; $0.black = 0.012; $0.contrast = 1.12; $0.shoulder = 0.84; $0.white = 0.98; $0.saturation = 0.9
             $0.highlightDesat = 0.35; $0.density = 0.1
             $0.shadowTint = SIMD2(-0.004, -0.004); $0.highlightTint = SIMD2(0.002, 0.005); $0.neutralDrift = 0.03
             $0.bands = [.init(25, width: 30, shift: -4, chroma: 1.1, lightness: -0.05), .init(55, width: 25, chroma: 1.05),
                         .init(100, width: 35, shift: -8, chroma: 0.8), .init(140, width: 45, shift: 6, chroma: 0.8, lightness: -0.05),
                         .init(240, width: 45, shift: -10, chroma: 0.9)] },   // colour separation by hue, not a global orange-teal split
         0.85, FilmFinish(grainAmount: 0.2, grainSize: 0.055, vignette: 0.08), 0.5),
    ]

    public static let retiredStocks: [FilmStock] = retiredLooks.map(stock)

    /// UNLISTED looks: they resolve through `FilmStock.named` (raw-bench looks, review tool) but are NOT in `names`,
    /// `stocks`, `FilmStock.all` or `SupportedLooks`, so the app does not list them. Empty since T2 (2026-11-12): the 8
    /// trial looks (trialCoolFade, brightTravel, warmEvening, sunFade, mapleRed, warmMuted, naturalPortrait, cleanLab)
    /// were promoted into `looks`, names and values unchanged. A new candidate goes here; promote it by moving it.
    public static let trialLooks: [(name: String, summary: String, spec: LookSpec, intensity: Float, finish: FilmFinish, minSkin: Float?)] = [
    ]

    public static var trialNames: [String] { trialLooks.map(\.name) }

    public static let trialStocks: [FilmStock] = trialLooks.map(stock)

    static func stock(_ l: (name: String, summary: String, spec: LookSpec, intensity: Float, finish: FilmFinish, minSkin: Float?)) -> FilmStock {
        var s = FilmStock(name: l.name, source: .spec(l.spec), lookIntensity: l.intensity, finish: l.finish, summary: l.summary,
                          allowsSkinProtection: l.spec.monoWeights == nil, minSkinProtection: l.minSkin)
        s.autoSkinProtection = autoSkinProtection[l.name]
        return s
    }
}

// MARK: published look list (T2 D4)

/// Engine identity the host app checks its stock catalog against (`minEngine` <= `engineVersion`).
public enum RawCore {
    public static let engineVersion = "0.8.4"
}

/// A look a host app may name in a stock (`RenderSettings.stock` + `lookArguments`), with its defaults.
public struct SupportedLook: Equatable, Sendable {
    public var id: String
    public var summary: String
    public var isMonochrome: Bool
    public var defaultIntensity: Float
    public var defaultFinish: FilmFinish
    public var allowsSkinProtection: Bool

    public init(id: String, summary: String, isMonochrome: Bool, defaultIntensity: Float, defaultFinish: FilmFinish,
                allowsSkinProtection: Bool) {
        self.id = id; self.summary = summary; self.isMonochrome = isMonochrome; self.defaultIntensity = defaultIntensity
        self.defaultFinish = defaultFinish; self.allowsSkinProtection = allowsSkinProtection
    }
}

/// The listed generated looks (`FilmLooks2026.looks`): trial and retired looks are not supported.
public enum SupportedLooks {
    public static let all: [SupportedLook] = zip(FilmLooks2026.looks, FilmLooks2026.stocks).map { l, s in
        SupportedLook(id: s.name, summary: s.summary, isMonochrome: l.spec.monoWeights != nil, defaultIntensity: s.lookIntensity,
                      defaultFinish: s.finish, allowsSkinProtection: s.allowsSkinProtection)
    }

    public static func named(_ id: String) -> SupportedLook? { all.first { $0.id == id } }
}

// MARK: sky hold gated by the sky mask (plugin `skyMask`, Developer.finish)

/// Look LUTs without the sky hold, built once per (name, size), kept in a 4-entry LRU (C9). The held and the unheld look
/// differ only on bright blue pixels; the mask decides per pixel which one the image gets.
final class SkyHoldLUTCache: @unchecked Sendable {
    static let capacity = 4
    static let shared = SkyHoldLUTCache()
    private let lock = NSLock()
    private var items: LUTLRU
    init(capacity: Int = SkyHoldLUTCache.capacity) { items = LUTLRU(capacity: capacity) }
    /// Cached keys, least recently used first (tests).
    var keys: [String] { lock.lock(); defer { lock.unlock() }; return items.order }
    func lut(_ key: String, _ make: () -> CubeLUT) -> CubeLUT {
        lock.lock(); defer { lock.unlock() }
        return items.value(key, make)
    }
}

extension FilmStock {
    /// Sky hold of this stock's look (0 = none; black-and-white looks never hold).
    public var skyHoldAmount: Float {
        switch source {
        case .preset: return Preset26.named(name)?.params.skyHold ?? 0
        case .spec(let s): return s.monoWeights == nil ? s.skyHold : 0
        default: return 0
        }
    }

    /// The same look with `skyHold` 0, same cube size as `lut()`; nil when the look has no sky hold.
    public func lutWithoutSkyHold(size: Int = 33) -> CubeLUT? {
        guard skyHoldAmount > 0 else { return nil }
        switch source {
        case .preset:
            guard var p = Preset26.named(name) else { return nil }
            p.params.skyHold = 0
            return SkyHoldLUTCache.shared.lut("\(name)#nohold|\(size)") { p.lut(size: size) }
        case .spec(var s):
            s.skyHold = 0
            let n = max(size, s.cubeSize)
            return SkyHoldLUTCache.shared.lut("\(name)#nohold|\(n)") { s.lut(size: n, title: name) }
        default: return nil
        }
    }
}



/// JSON-backed MORO Signature catalog. JSON is the sole source of truth for Signature LookSpec and stock arguments.
public struct FilmLookDefinition: Codable, Equatable, Sendable {
    public var id: String
    public var summary: String
    public var spec: LookSpec
    public var intensity: Float
    public var finish: FilmFinish
    public var minSkinProtection: Float?
    public var allowsSkinProtection: Bool
    public var sourceLookId: String?
}
public struct FilmLookStockBinding: Codable, Equatable, Sendable {
    public var lookId: String
    public var arguments: LookArguments
    public var render: [String: Double]
}
public struct FilmLookPendingStockBinding: Codable, Equatable, Sendable {
    public var legacyLookId: String
    public var status: String
    public var arguments: LookArguments
    public var render: [String: Double]
}
public struct FilmLookCatalog: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var catalogVersion: String
    public var lookOrder: [String]
    public var expectedStockIDs: [String]
    public var looks: [String: FilmLookDefinition]
    public var stockBindings: [String: FilmLookStockBinding]
    public var pendingStockBindings: [String: FilmLookPendingStockBinding]

    public static func load(from url: URL) throws -> FilmLookCatalog {
        let value = try JSONDecoder().decode(FilmLookCatalog.self, from: Data(contentsOf: url))
        try value.validate()
        return value
    }
    public static func loadBundled() throws -> FilmLookCatalog {
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle(for: FilmLookCatalogBundleToken.self)
        #endif
        guard let url = bundle.url(forResource: "looks", withExtension: "json", subdirectory: "FilmCatalog")
            ?? bundle.url(forResource: "looks", withExtension: "json") else {
            throw RawCoreError.invalidSettings("Bundled FilmCatalog/looks.json is missing")
        }
        return try load(from: url)
    }
    public func validate() throws {
        guard schemaVersion == 1 else { throw RawCoreError.invalidSettings("Unsupported film look catalog schema \\(schemaVersion)") }
        guard Set(lookOrder).count == lookOrder.count, Set(lookOrder) == Set(looks.keys) else {
            throw RawCoreError.invalidSettings("lookOrder must contain every look exactly once")
        }
        for id in lookOrder {
            guard let look = looks[id], look.id == id else { throw RawCoreError.invalidSettings("Look id mismatch: \\(id)") }
            guard (0...1).contains(look.intensity) else { throw RawCoreError.invalidSettings("Look \\(id) intensity must be 0...1") }
            if let minSkin = look.minSkinProtection, !(0...1).contains(minSkin) {
                throw RawCoreError.invalidSettings("Look \\(id) minSkinProtection must be 0...1")
            }
            try look.finish.validate()
        }
        let mapped = Set(stockBindings.keys), pending = Set(pendingStockBindings.keys), expected = Set(expectedStockIDs)
        guard mapped.isDisjoint(with: pending), mapped.union(pending) == expected, expected.count == expectedStockIDs.count else {
            throw RawCoreError.invalidSettings("Every expected stock must have exactly one mapped or pending binding")
        }
        for (stockID, binding) in stockBindings {
            guard looks[binding.lookId] != nil else { throw RawCoreError.invalidSettings("Stock \\(stockID) references missing look \\(binding.lookId)") }
            guard binding.arguments.stockId == stockID else { throw RawCoreError.invalidSettings("LookArguments.stockId mismatch for \\(stockID)") }
            _ = try resolveMapped(stockID: stockID, binding: binding)
        }
        for (stockID, pending) in pendingStockBindings {
            guard pending.status == "needsMapping" else { throw RawCoreError.invalidSettings("Pending stock \\(stockID) must be marked needsMapping") }
            guard pending.arguments.stockId == stockID else { throw RawCoreError.invalidSettings("Pending LookArguments.stockId mismatch for \\(stockID)") }
        }
    }
    public func resolve(stockID: String) throws -> FilmStock {
        guard let binding = stockBindings[stockID] else {
            if let pending = pendingStockBindings[stockID] {
                throw RawCoreError.invalidSettings("Stock \\(stockID) still needs an approved mapping (legacy look: \\(pending.legacyLookId))")
            }
            throw RawCoreError.invalidSettings("Unknown stock id: \\(stockID)")
        }
        return try resolveMapped(stockID: stockID, binding: binding)
    }
    public func stock(forLook id: String) -> FilmStock? {
        guard let look = looks[id] else { return nil }
        return FilmStock(name: id, source: .spec(look.spec), lookIntensity: look.intensity, finish: look.finish,
                         summary: look.summary, allowsSkinProtection: look.allowsSkinProtection,
                         minSkinProtection: look.minSkinProtection)
    }
    private func resolveMapped(stockID: String, binding: FilmLookStockBinding) throws -> FilmStock {
        guard let definition = looks[binding.lookId] else { throw RawCoreError.invalidSettings("Missing look \\(binding.lookId)") }
        let a = binding.arguments
        func bad(_ m: String) -> RawCoreError { .invalidSettings("lookArguments (\\(stockID)) on \\(binding.lookId): \\(m)") }
        if let i = a.intensity, !(0...1).contains(i) { throw bad("intensity must be 0...1") }
        if let iso = a.iso, !LookArguments.isoRange.contains(iso) { throw bad("iso must be in \\(LookArguments.isoRange.lowerBound)...\\(LookArguments.isoRange.upperBound)") }
        if a.iso == nil, a.tungsten != nil { throw bad("tungsten needs iso") }
        if a.iso == nil, a.develop != nil { throw bad("develop needs iso") }
        var finish = definition.finish
        switch a.grain {
        case nil: break
        case .iso(let scale)?:
            guard let iso = a.iso, LookArguments.grainScaleRange.contains(scale) else { throw bad("ISO grain needs iso and scale 0...2") }
            let g = RollStock.grain(iso: iso, tungsten: a.tungsten ?? false)
            finish.grainAmount = g.amount * scale; finish.grainSize = g.size; finish.grain = nil
        case .explicit(let amount, let size)?:
            finish.grainAmount = amount; finish.grainSize = size; finish.grain = nil
        case .profile(let cellPx, let sigma50, let chroma)?:
            finish.grain = GrainProfile(cellPx: cellPx, sigma50: sigma50, chroma: chroma)
        case .isoV2(let scale)?:
            guard let iso = a.iso, LookArguments.grainScaleRange.contains(scale) else { throw bad("ISO V2 grain needs iso and scale 0...2") }
            let g = RollStock.grainV2(iso: iso)
            finish.grainAmount = g.amount * scale; finish.grainSize = g.size; finish.grain = nil
        }
        if let h = a.halation { finish.halationAmount = h.amount; finish.halationThreshold = h.threshold; finish.halationRadius = h.radius }
        if let v = a.vignette { finish.vignette = v }
        if let seed = a.grainSeed { finish.grainSeed = seed }
        if let leak = a.lightLeak {
            guard let spec = LookArguments.lightLeaks[leak] else { throw bad("unknown light leak \\(leak)") }
            finish.lightLeak = spec
        }
        do { try finish.validate() } catch RawCoreError.invalidSettings(let message) { throw bad(message) }
        var spec = definition.spec
        if let depth = a.depth, depth > 0 { spec = spec.deepened(depth) }
        var stock = FilmStock(name: stockID, source: .spec(spec), lookIntensity: a.intensity ?? definition.intensity,
                              finish: finish, summary: definition.summary,
                              allowsSkinProtection: definition.allowsSkinProtection,
                              minSkinProtection: definition.minSkinProtection)
        if let iso = a.iso { stock.develop = FilmDevelop.stockProfile(iso: iso, character: a.develop ?? .auto) }
        return stock
    }
}
private final class FilmLookCatalogBundleToken {}

