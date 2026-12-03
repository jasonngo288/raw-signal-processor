import Foundation

/// MORO Signature Set (RSP-SIGNATURE-SET-01): an independent, experimental catalog of 18 looks. It is NOT part of
/// `FilmLooks2026`, `FilmStock.all`, `FilmStock.named` or `SupportedLooks`, so production resolution, `engineVersion`
/// and the D6 look guard are untouched; benchmark and review code reach it through `FilmLooksSignatureSet.stocks`.
///
/// 6 approved looks reuse the spec of the look the app catalog (`film-stocks.json`) maps each stock to, by lookup in
/// `FilmLooks2026.looks` (so the parameters cannot drift from the source); 12 looks are newly authored. Every new look
/// sets every important `LookSpec` field explicitly, so none inherits a default that would make two looks alike.
/// Tuple type, `spec { }` helper and `FilmLooks2026.stock(_:)` are the existing ones.
public enum FilmLooksSignatureSet {
    typealias Entry = (name: String, summary: String, spec: LookSpec, intensity: Float, finish: FilmFinish, minSkin: Float?)

    static func spec(_ f: (inout LookSpec) -> Void) -> LookSpec { FilmLooks2026.spec(f) }

    /// Source look id each approved Signature look reuses (app catalog `film-stocks.json`: rr-sao-mai-200 -> daybreak2,
    /// rr-cobalt-street-400 -> cobaltStreet400, rr-gio-400 -> coolFade2, rr-nang-100 -> citrus2, rr-la-phong-100 ->
    /// mapleRed2, rr-den-vang-800t -> tungstenGlow).
    public static let reusedSources: [String: String] = [
        "daybreak": "daybreak2", "cobalt": "cobaltStreet400", "breeze": "coolFade2",
        "citrus": "citrus2", "maple": "mapleRed2", "tungstenGlow": "tungstenGlow",
    ]

    /// The spec and skin hold of a 2026 look, unchanged; summary and finish are the Signature entry's own. Intensity 1.0
    /// and the finish copy the arguments of the app catalog stock (grain profile, halation, vignette). `develop`, Maple's
    /// light leak and Citrus's `depth` are `LookArguments`, not `FilmFinish`, and are not carried here.
    static func reused(_ name: String, _ summary: String, finish: FilmFinish) -> Entry {
        guard let src = reusedSources[name], let l = FilmLooks2026.looks.first(where: { $0.name == src }) else {
            preconditionFailure("Signature look \(name): source look missing from FilmLooks2026")
        }
        return (name, summary, l.spec, 1.0, finish, l.minSkin)
    }

    public static let looks: [(name: String, summary: String, spec: LookSpec, intensity: Float, finish: FilmFinish, minSkin: Float?)] = [
        // MARK: approved (reused specs)
        reused("daybreak", "Honey-gold warmth with green-leaning shadows and emerald foliage; blacks sit softly lifted.",
               finish: FilmFinish(halationAmount: 0.15, halationThreshold: 0.8, halationRadius: 0.8, vignette: 0.08,
                                  grain: GrainProfile(cellPx: 3.0, sigma50: 1.25, chroma: 0.2))),
        reused("cobalt", "Cool city colour: silver-clean whites, dense cobalt and cyan-blue skies, restrained foliage.",
               finish: FilmFinish(halationAmount: 0.06, halationThreshold: 0.78, halationRadius: 0.6, vignette: 0.03,
                                  grain: GrainProfile(cellPx: 3.0, sigma50: 1.88, chroma: 0.12))),
        reused("breeze", "Matte lifted blacks with teal shadows, muted green foliage and crisp cool blue.",
               finish: FilmFinish(halationAmount: 0.12, halationThreshold: 0.82, halationRadius: 0.8, vignette: 0.12,
                                  grain: GrainProfile(cellPx: 3.5, sigma50: 2.18, chroma: 0.25))),
        reused("citrus", "Punchy tropical colour: zesty lime foliage, golden sand, vivid blue, deep clean blacks.",
               finish: FilmFinish(halationAmount: 0.18, halationThreshold: 0.78, halationRadius: 0.9, vignette: 0.06,
                                  grain: GrainProfile(cellPx: 2.0, sigma50: 1.05, chroma: 0.2))),
        reused("maple", "Deep crimson reds against luminous gold, with cyan-teal blues and shadows.",
               finish: FilmFinish(halationAmount: 0.22, halationThreshold: 0.78, halationRadius: 0.9, vignette: 0.1,
                                  grain: GrainProfile(cellPx: 2.0, sigma50: 1.2, chroma: 0.2))),
        reused("tungstenGlow", "Night colour: cool teal ambient, neutral lamps, strong red-orange glow around lights.",
               finish: FilmFinish(halationAmount: 0.45, halationThreshold: 0.8, halationRadius: 0.8, vignette: 0.12,
                                  grain: GrainProfile(cellPx: 4.5, sigma50: 3.0, chroma: 0.3))),

        // MARK: new looks. Hue landmarks (OKLCh deg): red 25, skin 40-55, yellow 100, green 140, cyan 200, blue 255-260.
        // WIP draft values, ported verbatim (User 2026-12-02)
    ("chromeArchive", "Slide-film color: vivid brick reds, warm yellow, dense blue, documentary contrast",
     spec {
         $0.temperatureK = 5550; $0.tint = 1
         $0.black = 0.008; $0.contrast = 1.16; $0.pivot = 0.46
         $0.shoulder = 0.88; $0.white = 0.985
         $0.saturation = 1.10; $0.highlightDesat = 0.38
         $0.shadowDesat = 0.04; $0.density = 0.12; $0.skyHold = 0.65
         $0.shadowTint = SIMD2(0.002, -0.004)
         $0.highlightTint = SIMD2(0.006, 0.004)
         $0.neutralDrift = 0.025
         $0.bands = [
             .init(22, width: 28, shift: -2, chroma: 1.28, lightness: -0.07),
             .init(48, width: 25, shift: -1, chroma: 1.12, lightness: -0.02),
             .init(95, width: 35, shift: -4, chroma: 1.18, lightness: -0.02),
             .init(140, width: 42, shift: -8, chroma: 0.86, lightness: -0.04),
             .init(205, width: 32, shift: -3, chroma: 0.95, lightness: -0.04),
             .init(255, width: 38, shift: -5, chroma: 1.20, lightness: -0.07)
         ]
     },
     0.9, FilmFinish(grainAmount: 0.22, grainSize: 0.055, vignette: 0.04), nil),
        // WIP draft values, ported verbatim (User 2026-12-02)
    ("porcelain", "Refined clean color, creamy highlights, smooth transitions, restrained natural saturation",
     spec {
         $0.temperatureK = 5550; $0.tint = 1
         $0.black = 0.012; $0.contrast = 0.98; $0.pivot = 0.48
         $0.shoulder = 0.80; $0.white = 0.97
         $0.saturation = 0.96; $0.highlightDesat = 0.42
         $0.shadowDesat = 0.03; $0.density = 0.04
         $0.shadowTint = SIMD2(0.001, 0.001)
         $0.highlightTint = SIMD2(0.004, 0.006)
         $0.neutralDrift = 0.015
         $0.bands = [
             .init(25, width: 28, shift: 0, chroma: 1.02, lightness: -0.02),
             .init(52, width: 28, shift: 1, chroma: 0.96, lightness: 0.01),
             .init(100, width: 35, shift: -2, chroma: 0.92),
             .init(140, width: 40, shift: -3, chroma: 0.90, lightness: -0.02),
             .init(205, width: 35, shift: -2, chroma: 0.96),
             .init(255, width: 40, shift: -3, chroma: 1.02, lightness: -0.02)
         ]
     },
     0.9, FilmFinish(grainAmount: 0.12, grainSize: 0.045, vignette: 0.025), nil),
        // WIP draft values, ported verbatim (User 2026-12-02)
    ("moss", "Organic olive foliage, earthy brown, moss green, muted yellow and grounded shadows",
     spec {
         $0.temperatureK = 5650; $0.tint = -2
         $0.black = 0.018; $0.contrast = 1.08; $0.pivot = 0.46
         $0.shoulder = 0.86; $0.white = 0.98
         $0.saturation = 0.92; $0.highlightDesat = 0.34
         $0.shadowDesat = 0.08; $0.density = 0.09
         $0.shadowTint = SIMD2(-0.004, 0.003)
         $0.highlightTint = SIMD2(0.004, 0.005)
         $0.neutralDrift = 0.025
         $0.bands = [
             .init(25, width: 28, shift: -4, chroma: 0.96, lightness: -0.04),
             .init(52, width: 28, shift: -6, chroma: 0.88, lightness: -0.03),
             .init(100, width: 38, shift: -12, chroma: 1.10, lightness: -0.04),
             .init(140, width: 42, shift: -18, chroma: 0.92, lightness: -0.05),
             .init(180, width: 38, shift: -8, chroma: 0.88, lightness: -0.04),
             .init(255, width: 40, shift: -8, chroma: 0.82, lightness: -0.05)
         ]
     },
     0.9, FilmFinish(grainAmount: 0.3, grainSize: 0.06, vignette: 0.06), nil),
        // WIP draft values, ported verbatim (User 2026-12-02)
    ("souvenir", "Nostalgic snapshot, warm mids, dusty blue, softened red, gently aged color",
     spec {
         $0.temperatureK = 5850; $0.tint = 2
         $0.black = 0.025; $0.contrast = 0.94; $0.pivot = 0.48
         $0.shoulder = 0.84; $0.white = 0.97
         $0.saturation = 0.88; $0.highlightDesat = 0.32
         $0.shadowDesat = 0.05; $0.density = 0.04
         $0.shadowTint = SIMD2(0.005, 0.003)
         $0.highlightTint = SIMD2(0.005, 0.009)
         $0.neutralDrift = 0.035
         $0.bands = [
             .init(25, width: 28, shift: 4, chroma: 0.90, lightness: -0.02),
             .init(52, width: 28, shift: -2, chroma: 1.04, lightness: 0.01),
             .init(100, width: 35, shift: -4, chroma: 0.88),
             .init(140, width: 40, shift: -10, chroma: 0.78, lightness: -0.03),
             .init(205, width: 35, shift: -6, chroma: 0.82, lightness: -0.02),
             .init(255, width: 40, shift: -8, chroma: 0.85, lightness: -0.03)
         ]
     },
     0.9, FilmFinish(grainAmount: 0.25, grainSize: 0.06, vignette: 0.055), nil),
        // TEMP name pending User approval (trademark list): look id `primeSlide`, display name "Prime Slide" (was solaris).
        ("primeSlide", "Rich primary colour: strong blue sky, controlled vivid red and yellow, firm contrast and clean separation.",
         spec { $0.temperatureK = 5400; $0.tint = 0; $0.black = 0.0; $0.contrast = 1.24; $0.pivot = 0.46; $0.shoulder = 0.90; $0.white = 0.99
             $0.saturation = 1.14; $0.highlightDesat = 0.30; $0.shadowDesat = 0.03; $0.density = 0.12; $0.skyHold = 0.9; $0.vibrance = 0
             $0.shadowTint = SIMD2(0.0, -0.006); $0.highlightTint = SIMD2(0.002, 0.003); $0.neutralDrift = 0.025
             $0.bands = [.init(24, width: 28, shift: 2, chroma: 1.25, lightness: -0.07), .init(50, width: 22, shift: 0, chroma: 1.0),
                         .init(98, width: 32, shift: 0, chroma: 1.18, lightness: 0.01), .init(142, width: 40, shift: 4, chroma: 1.0, lightness: -0.03),
                         .init(210, width: 30, shift: -4, chroma: 1.12, lightness: -0.04), .init(255, width: 40, shift: -4, chroma: 1.30, lightness: -0.06)] },
         0.9, FilmFinish(grainAmount: 0.15, grainSize: 0.05, vignette: 0.04), nil),
        ("silver", "Silver-gelatin black and white: luminous mids, rich blacks, strong controlled contrast, smooth highlights.",
         spec { $0.monoWeights = SIMD3(0.34, 0.52, 0.14); $0.black = 0.004; $0.contrast = 1.14; $0.pivot = 0.40; $0.shoulder = 0.82; $0.white = 0.985 },
         1.0, FilmFinish(grainAmount: 0.35, grainSize: 0.07, vignette: 0.06), nil),
        ("violet", "Intentional purple shift: foliage and yellow-greens turn plum and violet while luminance and skin hold.",
         spec { $0.temperatureK = 5500; $0.tint = 2; $0.black = 0.012; $0.contrast = 1.06; $0.pivot = 0.48; $0.shoulder = 0.86; $0.white = 0.98
             $0.saturation = 0.98; $0.highlightDesat = 0.30; $0.shadowDesat = 0.04; $0.density = 0.06; $0.skyHold = 0.5; $0.vibrance = 0
             $0.shadowTint = SIMD2(0.004, -0.004); $0.highlightTint = SIMD2(0.002, 0.003); $0.neutralDrift = 0.03
             $0.bands = [.init(25, width: 28, shift: -4, chroma: 1.05), .init(50, width: 22, shift: 0, chroma: 1.0),
                         .init(135, width: 60, shift: 175, chroma: 1.0, lightness: -0.02), .init(255, width: 38, shift: 8, chroma: 1.05, lightness: -0.03)] },
         0.9, FilmFinish(grainAmount: 0.22, grainSize: 0.055, vignette: 0.05), nil),
        ("bypass", "Silvery high-contrast colour: dense shadows, metallic cool highlights, muted overall with strong colour separation.",
         spec { $0.temperatureK = 5450; $0.tint = 0; $0.black = 0.0; $0.contrast = 1.30; $0.pivot = 0.48; $0.shoulder = 0.88; $0.white = 0.98
             $0.saturation = 0.84; $0.highlightDesat = 0.35; $0.shadowDesat = 0.10; $0.density = 0.10; $0.skyHold = 0.5; $0.vibrance = 0
             $0.shadowTint = SIMD2(-0.002, -0.006); $0.highlightTint = SIMD2(-0.002, -0.004); $0.neutralDrift = 0.025
             $0.bands = [.init(25, width: 28, shift: 0, chroma: 1.35, lightness: -0.08), .init(50, width: 24, shift: 0, chroma: 1.25),
                         .init(98, width: 32, shift: 0, chroma: 1.10), .init(140, width: 40, shift: -6, chroma: 0.75),
                         .init(205, width: 32, shift: 0, chroma: 1.10, lightness: -0.05), .init(255, width: 40, shift: 0, chroma: 1.20, lightness: -0.10)] },
         0.9, FilmFinish(grainAmount: 0.30, grainSize: 0.065, vignette: 0.06), nil),
        ("flashback", "Snapshot punch: saturated reds and yellows, deep darks behind, warm nostalgic cast.",
         spec { $0.temperatureK = 5800; $0.tint = 3; $0.black = 0.0; $0.contrast = 1.22; $0.pivot = 0.52; $0.shoulder = 0.90; $0.white = 0.99
             $0.saturation = 1.06; $0.highlightDesat = 0.30; $0.shadowDesat = 0.0; $0.density = 0.10; $0.skyHold = 0.3; $0.vibrance = 0
             $0.shadowTint = SIMD2(0.006, 0.0); $0.highlightTint = SIMD2(0.0, 0.004); $0.neutralDrift = 0.035
             $0.bands = [.init(22, width: 28, shift: 3, chroma: 1.30, lightness: -0.06), .init(50, width: 22, shift: 0, chroma: 0.90),
                         .init(90, width: 30, shift: -2, chroma: 1.10, lightness: 0.02), .init(140, width: 40, shift: -6, chroma: 0.85),
                         .init(205, width: 30, shift: 0, chroma: 0.80), .init(255, width: 40, shift: -6, chroma: 0.95)] },
         0.9, FilmFinish(grainAmount: 0.30, grainSize: 0.065, vignette: 0.0), nil),
        // WIP draft values, ported verbatim (User 2026-12-02)
    ("street400", "Urban consumer color, cyan-green shadows, muted foliage and sharp red accents",
     spec {
         $0.temperatureK = 5350; $0.tint = -3
         $0.black = 0.018; $0.contrast = 1.10; $0.pivot = 0.46
         $0.shoulder = 0.88; $0.white = 0.985
         $0.saturation = 1.02; $0.highlightDesat = 0.30
         $0.shadowDesat = 0.06; $0.density = 0.08; $0.skyHold = 0.55
         $0.shadowTint = SIMD2(-0.012, -0.009)
         $0.highlightTint = SIMD2(0.001, 0.002)
         $0.neutralDrift = 0.03
         $0.bands = [
             .init(25, width: 28, shift: -8, chroma: 1.12, lightness: -0.04),
             .init(52, width: 28, shift: 2, chroma: 1.08, lightness: -0.01),
             .init(100, width: 35, shift: 4, chroma: 0.88),
             .init(140, width: 42, shift: 12, chroma: 0.88, lightness: -0.04),
             .init(205, width: 35, shift: -4, chroma: 1.18, lightness: -0.04),
             .init(255, width: 40, shift: -8, chroma: 1.15, lightness: -0.05)
         ]
     },
     0.9, FilmFinish(grainAmount: 0.38, grainSize: 0.07, vignette: 0.06), nil),
        // WIP draft values, ported verbatim (User 2026-12-02)
    ("instant", "Instant-print color, creamy whites, soft defined contrast, restrained warm palette",
     spec {
         $0.temperatureK = 5700; $0.tint = 2
         $0.black = 0.025; $0.contrast = 0.92; $0.pivot = 0.50
         $0.shoulder = 0.80; $0.white = 0.96
         $0.saturation = 0.82; $0.highlightDesat = 0.22
         $0.shadowDesat = 0.06; $0.density = 0.02
         $0.shadowTint = SIMD2(0.004, 0.002)
         $0.highlightTint = SIMD2(0.006, 0.010)
         $0.neutralDrift = 0.04
         $0.bands = [
             .init(25, width: 28, shift: 4, chroma: 0.90, lightness: -0.02),
             .init(52, width: 28, shift: -2, chroma: 1.04, lightness: 0.01),
             .init(100, width: 35, shift: -4, chroma: 0.88),
             .init(140, width: 40, shift: -10, chroma: 0.78, lightness: -0.03),
             .init(205, width: 35, shift: -6, chroma: 0.82, lightness: -0.02),
             .init(255, width: 40, shift: -8, chroma: 0.85, lightness: -0.03)
         ]
     },
     0.9, FilmFinish(grainAmount: 0.25, grainSize: 0.06, vignette: 0.055), nil),
        // WIP draft values, ported verbatim (User 2026-12-02)
    ("cinemaDay", "Daylight cinema color, neutral skin foundation, clean blue, warm highlights and soft rolloff",
     spec {
         $0.temperatureK = 5550; $0.tint = 1
         $0.black = 0.012; $0.contrast = 1.06; $0.pivot = 0.48
         $0.shoulder = 0.78; $0.white = 0.96
         $0.saturation = 0.90; $0.highlightDesat = 0.42
         $0.shadowDesat = 0.05; $0.density = 0.05; $0.skyHold = 0.6
         $0.shadowTint = SIMD2(-0.002, -0.003)
         $0.highlightTint = SIMD2(0.004, 0.006)
         $0.neutralDrift = 0.02
         $0.bands = [
             .init(25, width: 28, shift: 0, chroma: 1.04, lightness: -0.03),
             .init(52, width: 28, shift: 0, chroma: 0.96, lightness: 0.01),
             .init(100, width: 35, shift: -3, chroma: 0.90),
             .init(140, width: 40, shift: -5, chroma: 0.84, lightness: -0.03),
             .init(205, width: 35, shift: -1, chroma: 1.04, lightness: -0.03),
             .init(255, width: 40, shift: -4, chroma: 1.08, lightness: -0.04)
         ]
     },
     0.9, FilmFinish(grainAmount: 0.16, grainSize: 0.05, vignette: 0.035), nil),
    ]

    public static var names: [String] { looks.map(\.name) }

    public static let stocks: [FilmStock] = looks.map(FilmLooks2026.stock)
}
