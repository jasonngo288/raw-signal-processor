#if canImport(CoreImage)
import CoreImage
import Foundation

/// The develop pipeline of docs/ROADMAP.md, shared by the CLI and the app, in two stages:
///
///   analyse (512 px scene-linear stats; one Apple render at 1024 px: clipping, GPU histogram, Vision faces, person mask, saliency; CCT;
///            optionally the camera HEIC's histograms) — can run at capture time and be stored (`Analysis.write`)
///   stage 1, `developBase`: DecisionEngine (bounded, logged) → plugins.decide
///            → CIRAWFilter (pinned decoder, explicit parameters, per-model CCM + exposure in linearSpaceFilter)
///            → plugins.afterDecode                                   = the base render (no look)
///   stage 2, `finish`: look → skin protection (Vision mask, CIBlendWithMask) → plugins.beforeGrain (light leak)
///            → grain / halation → plugins.afterFinish
///            With `RenderSettings.outputCrop` (pipeline v2 stage 4): light leak → halation → afterFinish plugins that
///            are not `runsAfterCrop` (vignette) on the full frame → crop → qualityGuard (ungrained) → grain once on the cropped master (cell fixed in output px).
///   → export (HEIC 10-bit P3 with recipe embedded).
///
/// `develop` = `finish(developBase(...))`. A base can be finished again with another stock (`Base.settings.stock`)
/// without decoding again. Plugins (Plugins.swift) are the extras outside the roadmap; `Developer(plugins: .none)`
/// is the pure core.
public final class Developer: @unchecked Sendable {
    public let decoder = RawDecoder()
    public let renderer: Renderer
    public var plugins: PluginRegistry
    public var calibration: CalibrationTable
    /// Stage 0-H tone-inversion strength (`HEICToneInverse`); only `raw-bench heic-pairs --tone-k` changes it. 0 = display transfer only.
    public var heicToneK: Float = HEICToneInverse.defaultK
    /// Pipeline v2 stage 2 (fixed stock render), run by `finish` only with `exposureModel == .v2Normalizer`.
    /// Default = the skeleton pass-through (pixels unchanged). Set once in `init` (a `let`, so no develop can see it change).
    public let stockRenderer: any StockRenderer

    public init(renderer: Renderer = Renderer(), plugins: PluginRegistry = .standard, calibration: CalibrationTable = .empty,
                stockRenderer: any StockRenderer = PassThroughStockRenderer()) {
        self.renderer = renderer; self.plugins = plugins; self.calibration = calibration; self.stockRenderer = stockRenderer
    }

    /// Scene analysis of one file. Codable so it can be made at capture time and stored next to the DNG
    /// (`write(to:)` / `read(from:)`: JSON + the person mask as PNG); `develop` then uses it instead of analysing again,
    /// unless `staleReason` says it no longer fits the render.
    public struct Analysis: Codable, @unchecked Sendable {
        /// Bumped when what an analysis measures changes; an older stored analysis is re-made.
        public static let currentSchema = 10   // 10: typed face (faceStatus, faceError, faceConfidences), sky gate (skyGateState, skyGateLabel, skyGateConfidence) and in-mask sky stats (skyLogP05/50/95, skyClipShare); 9: person mask is Vision .balanced, else .fast when balanced has no pixel >= 128 (personMaskDiag.source fastFallback + both levels' stats; both empty = no person, no mask file); 8: person mask is Vision .balanced only (no .fast fallback; an empty balanced mask = no person, no mask file); 7: person mask falls back to Vision .fast when .balanced is empty (personMaskDiag.source + both levels' stats); 6: personMaskDiag (Vision person mask status + measurements), person mask read as linear coverage; 5: displayClippedFraction on the camera HEIC (old value -> appleDecodeClippedFraction), ev100 + fNumber; 4: sky mask
        public static let fileName = "analysis.json"
        public static let maskFileName = "person-mask.png"
        public static let skyMaskFileName = "sky-mask.png"

        public var schema: Int? = Analysis.currentSchema
        public var context: SceneContext
        public var defaults: DecodeParameters
        public var support: DecoderSupport
        public var seconds: Double
        /// Decoder version the analysis decoded with (it must be the render's).
        public var decoderVersion: String? = nil
        /// Plugins enabled when it was made: decides which measurements exist (EDR headroom only with highlightRecovery).
        public var plugins: [String]? = nil
        public var sourceFile: String? = nil
        public var sourceBytes: Int64? = nil
        /// Vision person mask (any size). Not in the JSON; stored as `person-mask.png` by `write(to:)`.
        public var personMask: CIImage? = nil
        /// Heuristic sky mask (plugin `skyMask`, `SkyMask.version` in `context`), 8-bit grey. Stored as `sky-mask.png`;
        /// absent when the frame has no sky or the plugin was off (the context says which).
        public var skyMask: CIImage? = nil
        /// Seconds per analysis step (decode 512 / 1024, Vision requests, EDR, camera reference). DEBUG builds only; never
        /// encoded (not in `CodingKeys`), so it is not in `analysis.json`.
        public var timings: [String: Double]? = nil

        enum CodingKeys: String, CodingKey {
            case schema, context, defaults, support, seconds, decoderVersion, plugins, sourceFile, sourceBytes
        }

        /// Why this analysis cannot be used for a render of `url` with `decoderVersion` and `plugins`; nil = usable.
        public func staleReason(url: URL, decoderVersion: String, plugins: [String]) -> String? {
            if schema != Analysis.currentSchema { return "schema \(schema.map(String.init) ?? "none") != \(Analysis.currentSchema)" }
            if let n = sourceFile, n != url.lastPathComponent { return "made for \(n), not \(url.lastPathComponent)" }
            if let b = sourceBytes, let now = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value, b != now {
                return "file size changed (\(b) -> \(now) bytes)"
            }
            if let v = self.decoderVersion, v != decoderVersion { return "decoder version \(v) != render \(decoderVersion)" }
            if self.decoderVersion == nil { return "no decoder version recorded" }
            if plugins.contains("highlightRecovery"), context.edrHeadroom == nil, !(self.plugins ?? []).contains("highlightRecovery") {
                return "highlightRecovery is on but the analysis has no EDR headroom"
            }
            if plugins.contains("skyMask") {
                if context.skyMaskVersion == nil { return "skyMask is on but the analysis has no sky mask decision" }
            }
            if let v = context.skyMaskVersion, v != SkyMask.version { return "sky mask version \(v) != \(SkyMask.version)" }
            if (context.skyFraction ?? 0) >= SkyMask.minCoverage, skyMask == nil { return "sky mask image missing" }
            // `personFraction` is only set when Vision produced a non-empty person mask, balanced or fast fallback (both empty: no mask,
            // no fraction, no PNG), and `write` always stores that mask as a PNG, so a fraction without the image means the PNG was lost.
            if context.personFraction != nil, personMask == nil { return "person mask image missing" }
            return nil
        }

        /// Store next to the DNG: `analysis.json` and, when there is one, `person-mask.png` (8-bit grey).
        public func write(to directory: URL, renderer: Renderer) throws {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            enc.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
            try enc.encode(self).write(to: directory.appendingPathComponent(Self.fileName), options: .atomic)
            for (mask, name) in [(personMask, Self.maskFileName), (skyMask, Self.skyMaskFileName)] {
                let url = directory.appendingPathComponent(name)
                if let m = mask {
                    guard let png = renderer.context.pngRepresentation(of: m.cropped(to: m.extent), format: .L8, colorSpace: Renderer.linearGray) else {
                        throw RawCoreError.renderFailed("\(name) failed")
                    }
                    try png.write(to: url, options: .atomic)
                } else {
                    try? FileManager.default.removeItem(at: url)
                }
            }
        }

        public static func read(from directory: URL) throws -> Analysis {
            let dec = JSONDecoder()
            dec.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
            var a = try dec.decode(Analysis.self, from: Data(contentsOf: directory.appendingPathComponent(fileName)))
            let maskURL = directory.appendingPathComponent(maskFileName)
            if FileManager.default.fileExists(atPath: maskURL.path) { a.personMask = CIImage(contentsOf: maskURL) }
            let skyURL = directory.appendingPathComponent(skyMaskFileName)
            if FileManager.default.fileExists(atPath: skyURL.path) { a.skyMask = CIImage(contentsOf: skyURL) }
            return a
        }
    }

    public struct Output {
        public var image: CIImage
        public var recipe: DecodeRecipe
        public var context: SceneContext?
    }

    /// Stage 1 result: the base render (decode + plugins.afterDecode, no look) with everything stage 2 needs.
    /// Change `settings.stock` / `look` / `lookIntensity` / `finish` before `finish(_:)` to develop it with another look;
    /// decode values in `settings` are already baked into `image`. `image` may be replaced by a stored copy of itself.
    public struct Base {
        public var image: CIImage
        public var recipe: DecodeRecipe
        public var settings: RenderSettings
        public var context: SceneContext?
        public var personMask: CIImage?
        /// Sky mask of the analysis (plugin `skyMask`); nil = none (see `context.skyFraction` / `skyGate` for why).
        public var skyMask: CIImage? = nil
        /// Develop profile the decode was made with (`FilmStock.develop.profile`, "stock: profile"); nil = none applied.
        public var developedFor: String? = nil
        var active: [any DevelopPlugin]
        var ran: Set<String>
        var pluginContext: PluginRenderContext
        /// v2 only: the stage-1 output at the measuring size (`CameraMatchPlugin.histogramLongEdge`): the stock-independent
        /// decode with the display gain applied. Same for every stock; nil in legacy or when the normalizer did not run.
        var stage1Image: CIImage? = nil
        /// CALA M1-01: decide-time values copied by `developBase` when `settings.traceLookAdaptation == true` (record only).
        var adaptationCapture: LookAdaptationDecideCapture? = nil
        /// Stage 0-H only: the HEIC as the camera made it (display transfer decoded, tone S NOT inverted), same size as `image`.
        /// `finish` holds the person region back toward THIS image (Apple's own tone) instead of `beforeLook` (the tone-inverted,
        /// flat image). nil on RAW frames: they hold toward `beforeLook` as before.
        var heicHoldBase: CIImage? = nil
    }

    /// Long edge of the v2 highlight probe decodes.
    static let probeLongEdge = 512
    /// Hard clip in the restored stage-1 image: a channel that encodes (8-bit, display-encoded) to `code` or above,
    /// i.e. >= (code - 0.5)/255 encoded. `SceneNormalizer.Parameters.clipTopCode8bit` (255 = top code only).
    static func hardClipLinear(code: Int) -> Float { Float(ColorMath.decodeTransfer((Double(code) - 0.5) / 255)) }
    static func inducedClipMeasure(code: Int) -> String {
        String(format: "induced clip: master (scene-linear stage 0) max channel < %.2f and restored stage-1 any channel at 8-bit code >= %d (>= %.1f/255 encoded), 1024 px; no specular/sun/window exclusion (no mask)",
               SceneContext.clipLevel, code, Double(code) - 0.5)
    }

    /// Same as `analyze`, off the caller's thread (roadmap: analysis runs in the background).
    public func analyzeInBackground(url: URL, decoderVersion: String? = nil, cameraReference: String? = nil) async throws -> Analysis {
        try await Task.detached(priority: .utility) { try self.analyze(url: url, decoderVersion: decoderVersion, cameraReference: cameraReference) }.value
    }

    /// Scene analysis on small renders: scene-linear 512 px (light statistics), one Apple default render at 1024 px for
    /// display clipping, the GPU histogram and Vision (faces and people are missed at 512 px, WORK_LOG 2026-11-07),
    /// explicit EDR 512 px (highlight headroom, only when the highlightRecovery plugin is available).
    /// With `cameraReference` (the same-press camera HEIC) its luminance histograms are stored too, so cameraMatch
    /// does not need the HEIC file at develop time.
    public func analyze(url: URL, decoderVersion: String? = nil, cameraReference: String? = nil) throws -> Analysis {
        let t0 = Date()
        var timings: [String: Double]?
        #if DEBUG
        timings = [:]
        #endif
        func timed<T>(_ key: String, _ body: () throws -> T) rethrows -> T {
            #if DEBUG
            let t = Date(); defer { timings?[key] = Date().timeIntervalSince(t) }
            #endif
            return try body()
        }
        // Measure on the same decoder version the render will use (requested, else DecoderPolicy).
        let decoderVersion = try decoder.pinnedVersion(url: url, requested: decoderVersion)
        let s512 = try decoder.scaleFactor(url: url, longEdge: 512)
        let lin = try timed("decode512") { try decoder.decode(url: url, settings: RenderSettings(mode: .sceneLinear, decoderVersion: decoderVersion), scaleFactor: s512) }
        let sceneLin = try renderer.linearImage(lin.image)
        var c = SceneContext.measure(sceneLinear: sceneLin, iso: lin.recipe.iso)
        c.exposureTime = lin.recipe.exposureTime
        c.cct = Double(lin.recipe.defaults.neutralTemperature)
        c.tint = Double(lin.recipe.defaults.neutralTint)

        // Apple's display render, once, at the size cameraMatch compares at (CameraMatchPlugin.histogramLongEdge):
        // display clipping, the luma histogram and Vision all read it (was a separate 512 px decode, 2026-11-09).
        let sDisp = try decoder.scaleFactor(url: url, longEdge: Int(CameraMatchPlugin.histogramLongEdge))
        let disp = try timed("decode1024") { try decoder.decode(url: url, settings: RenderSettings(mode: .appleDefault, decoderVersion: decoderVersion), scaleFactor: sDisp) }
        c.appleDecodeClippedFraction = SceneContext.clippedFraction(try renderer.linearImage(disp.image))
        c.fNumber = try? fNumber(url)
        c.ev100 = SceneNormalizer.ev100(fNumber: c.fNumber, exposureTime: c.exposureTime, iso: c.iso)
        c.ev100Version = c.ev100 == nil ? nil : SceneContext.ev100FormulaVersion
        c.lumaHistogram = renderer.lumaHistogram(disp.image)

        var mask: CIImage?
        #if canImport(Vision)
        if let cg = renderer.cgImage(disp.image) {
            mask = VisionAnalyzer.enrich(&c, image: cg, timings: &timings)
            if let mask { c.personFraction = renderer.areaMean(mask) }
        } else {
            c.personMaskDiag = .init(status: .noCGImage)
        }
        #endif

        // Sky mask (plugin skyMask): the label gate first (Vision labels), then the heuristic on the scene-linear 512 px render.
        var sky: CIImage?
        if plugins.defaultEnabled.contains("skyMask") {
            c.skyMaskVersion = SkyMask.version
            let gate = SkyMask.gate(labels: c.labels)
            SkyMask.record(gate: gate, in: &c)
            switch gate {
            case .unavailable(let why):
                c.skyFraction = nil; c.skyGate = "unavailable: " + why
            case .closed(let why):
                c.skyFraction = 0; c.skyGate = why
            case .open(let label, let conf):
                let r = SkyMask.compute(sceneLinear: sceneLin)
                c.skyFraction = r.coverage
                timed("skyStats") { SkyMask.record(stats: r, sceneLinear: sceneLin, in: &c) }
                if r.coverage >= SkyMask.minCoverage {
                    sky = renderer.maskImage(r.mask, width: r.width, height: r.height)
                    c.skyGate = String(format: "label %@ %.2f, heuristic coverage %.1f%%", label, conf, r.coverage * 100)
                } else {
                    c.skyGate = String(format: "label %@ %.2f, but heuristic coverage %.2f%% < %.0f%%", label, conf, r.coverage * 100, SkyMask.minCoverage * 100)
                }
            }
        }

        if plugins.defaultEnabled.contains("highlightRecovery") {   // plugin work only when the plugin is on
            var edr = RenderSettings(mode: .explicit, decoderVersion: decoderVersion)
            edr.extendedDynamicRangeAmount = 1
            let e = try timed("decodeEDR") { try decoder.decode(url: url, settings: edr, scaleFactor: s512) }
            c.edrHeadroom = SceneContext.headroom(try renderer.linearImage(e.image))
        }
        if let ref = cameraReference {
            timed("cameraReference") {
                c.cameraReferenceHistogram = CameraMatchPlugin.referenceHistogram(ref, renderer: renderer, bins: c.lumaHistogram?.count ?? 64)
                c.cameraReferenceHistogramFine = CameraMatchPlugin.referenceHistogram(ref, renderer: renderer, bins: CameraMatchPlugin.fineBins)
            }
            c.displayClippedFraction = c.cameraReferenceHistogramFine.flatMap { SceneContext.histogramFraction($0, atOrAboveLinear: SceneContext.clipLevel) }
        }
        let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
        var made = Analysis(context: c, defaults: lin.recipe.defaults, support: lin.recipe.support,
                            seconds: Date().timeIntervalSince(t0), decoderVersion: decoderVersion, plugins: plugins.defaultEnabled,
                            sourceFile: url.lastPathComponent, sourceBytes: bytes, personMask: mask, skyMask: sky)
        made.timings = timings
        return made
    }

    /// Calibration keys for a file: model identifier, DNG UniqueCameraModel, "Make Model".
    public func cameraKeys(_ url: URL) throws -> [String?] {
        let props = try decoder.info(url: url).properties
        let tiff = props[kCGImagePropertyTIFFDictionary as String] as? [String: Any]
        let dng = props[kCGImagePropertyDNGDictionary as String] as? [String: Any]
        let cam = [tiff?[kCGImagePropertyTIFFMake as String] as? String, tiff?[kCGImagePropertyTIFFModel as String] as? String]
            .compactMap { $0 }.joined(separator: " ")
        return CalibrationTable.candidates(uniqueCameraModel: dng?[kCGImagePropertyDNGUniqueCameraModel as String] as? String,
                                           camera: cam.isEmpty ? nil : cam)
    }

    /// Stage-0 calibration key of a file: model candidates (`cameraKeys`), EXIF LensModel, RAW format from the DNG
    /// PhotometricInterpretation. Read from the decoder's cached file facts (no extra filter).
    public func calibrationKey(_ url: URL) throws -> CalibrationKey {
        let props = try decoder.info(url: url).properties
        let tiff = props[kCGImagePropertyTIFFDictionary as String] as? [String: Any]
        let exif = props[kCGImagePropertyExifDictionary as String] as? [String: Any]
        let aux = props[kCGImagePropertyExifAuxDictionary as String] as? [String: Any]
        let lens = (exif?[kCGImagePropertyExifLensModel as String] as? String) ?? (aux?[kCGImagePropertyExifAuxLensModel as String] as? String)
        let pi = (tiff?[kCGImagePropertyTIFFPhotometricInterpretation as String] as? NSNumber)?.intValue
        return CalibrationKey(models: try cameraKeys(url), lens: lens, rawFormat: CalibrationKey.RawFormat(photometricInterpretation: pi))
    }

    /// Develop with fixed settings, or with `auto` (analysis + DecisionEngine + plugin rules on top of `settings`).
    public func develop(url: URL, settings: RenderSettings, auto: Bool, scaleFactor: Float, analysis: Analysis? = nil) throws -> Output {
        try finish(developBase(url: url, settings: settings, auto: auto, scaleFactor: scaleFactor, analysis: analysis))
    }

    /// Settings with the `qualityGuard` plugin switched on (added to the explicit list, or to the developer's default set).
    public func guardEnabled(_ settings: RenderSettings) -> RenderSettings {
        var s = settings
        let ids = settings.plugins ?? plugins.defaultEnabled
        if !ids.contains("qualityGuard") { s.plugins = ids + ["qualityGuard"] }
        return s
    }

    /// Preview -> final in one call, so a host does not hand-roll it. The guard MEASURES on a small preview
    /// (`previewScaleFactor`, default 0.25; the guard itself measures on 384 px renders of it) and the full-resolution
    /// final reuses that strength through `RenderSettings.qualityGuardStrength`: the final makes no measuring render
    /// (`recipe.qualityGuardStrength` is the same value, `QualityGuardReport.measures` = 0), and a strength of 1 is a
    /// no-op. If `scaleFactor <= previewScaleFactor` the render itself is already small, so it develops once and
    /// measures itself. `settings.qualityGuardStrength` set by the caller skips the preview (it is the strength).
    /// Returns the final output; `output.recipe.qualityGuardStrength` is the chosen strength (1 = passed untouched).
    public func developGuarded(url: URL, settings: RenderSettings, auto: Bool, scaleFactor: Float,
                               previewScaleFactor: Float = 0.25, analysis: Analysis? = nil) throws -> Output {
        var s = guardEnabled(settings)
        if s.qualityGuardStrength != nil || scaleFactor <= previewScaleFactor {
            return try develop(url: url, settings: s, auto: auto, scaleFactor: scaleFactor, analysis: analysis)
        }
        let strength = try previewGuardStrength(url: url, settings: settings, auto: auto, previewScaleFactor: previewScaleFactor, analysis: analysis)
        s.qualityGuardStrength = strength
        return try develop(url: url, settings: s, auto: auto, scaleFactor: scaleFactor, analysis: analysis)
    }

    /// Step 1 of preview -> final when the host wants the two steps itself: develop at `previewScaleFactor` with the guard
    /// and return the strength it chose (0.5...1, 1 = passed untouched). Step 2: develop the final with
    /// `settings.qualityGuardStrength = strength` and the guard enabled (`guardEnabled`); that final does not measure.
    public func previewGuardStrength(url: URL, settings: RenderSettings, auto: Bool, previewScaleFactor: Float = 0.25,
                                     analysis: Analysis? = nil) throws -> Float {
        var s = guardEnabled(settings)
        s.qualityGuardStrength = nil
        // Measured only, never shown: no grain (RSP 0.6.1). On the crop path the guard measures before grain, so the strength
        // is the same as with grain; without a crop grain sits before the guard and is kept, so the strength does not move.
        let base = try developBase(url: url, settings: s, auto: auto, scaleFactor: previewScaleFactor, analysis: analysis)
        return try finish(base, grain: false).recipe.qualityGuardStrength ?? 1
    }

    /// Stage 1: decisions, decode, plugins.afterDecode. With `auto`, a given `analysis` is used when it still fits
    /// (`Analysis.staleReason`); otherwise the file is analysed again and the recipe says why.
    public func developBase(url: URL, settings: RenderSettings, auto: Bool, scaleFactor: Float, analysis: Analysis? = nil) throws -> Base {
        // `headroomRestoreEV` is output only (sign-off C1): only `headroom.decide` of this render may set it.
        var settings = settings
        settings.headroomRestoreEV = nil
        var st = settings
        var reasons: [String] = []
        var ctx: SceneContext?
        var personMask: CIImage?
        var skyMask: CIImage?
        let v2 = settings.resolvedExposureModel == .v2Normalizer
        var active = try plugins.active(for: settings)
        // v2 (User 2026-11-18): highlightRecovery is off for every stock; forced here, whatever the caller's plugin list.
        let hrForcedOff = v2 && active.contains { $0.id == "highlightRecovery" }
        if v2 { active.removeAll { $0.id == "highlightRecovery" } }
        var developedFor: String?
        var ran = Set<String>()   // plugins that actually did something (recipe.plugins)
        if !v2, (settings.decodeHeadroomEV ?? 0) > 0, !active.contains(where: { $0.id == "headroom" }) {
            reasons.append("decodeHeadroomEV set but plugin headroom is off: ignored")   // sign-off C2: no pixel changes
        }
        // Pipeline v2 stage 1: the caller's exposure (a stock's bias), decode headroom and cameraMatch strength never set
        // the exposure; the scene normalizer below does (auto), or the decode stays at Apple's exposure (not auto).
        var normalizer: ExposureNormalizerRecord?
        // v2 stage 1: decode settings with no stock-dependent step (DecisionEngine only; no plugin decide, no HR EDR fields),
        // used for the highlight probes and for the image the display gain is solved on (review M1, 2026-11-17).
        var stage1Settings: RenderSettings?
        var stage1Image: CIImage?
        let calKey = try calibrationKey(url)
        let callerExposure = settings.exposure   // v2 clears `base.exposure` below; the trace records what the caller set
        var adaptationCapture: LookAdaptationDecideCapture?
        if v2 {
            var r = ExposureNormalizerRecord(parameters: settings.sceneNormalizer ?? .provisional)
            r.ignoredCallerExposureEV = settings.exposure
            r.ignoredDecodeHeadroomEV = settings.decodeHeadroomEV
            r.ignoredCameraMatchStrength = settings.cameraMatchStrength
            r.highlightRecoveryForcedOff = hrForcedOff
            normalizer = r
            st.exposure = nil
        }
        if auto {
            var a: Analysis
            var reused = false
            if let given = analysis {
                let version = try decoder.pinnedVersion(url: url, requested: settings.decoderVersion)
                if let why = given.staleReason(url: url, decoderVersion: version, plugins: active.map(\.id)) {
                    a = try analyze(url: url, decoderVersion: settings.decoderVersion, cameraReference: settings.cameraReference)
                    reasons.append("stored analysis not used (\(why)): analysed again")
                } else {
                    a = given
                    reused = true
                    reasons.append(String(format: "stored analysis used (made in %.2fs)", given.seconds))
                }
            } else {
                a = try analyze(url: url, decoderVersion: settings.decoderVersion)
            }
            if let d = a.context.personMaskDiag { reasons.append("[personMask] " + d.summary) }
            // Everything the caller set is kept; DecisionEngine only adds/overrides bounded decode values.
            var base = settings
            if v2 { base.exposure = nil }
            base.mode = .explicit
            // A look-picked stock (no .cube `look`) may set its own automatic strength; HEIC keeps the global value.
            let autoSkin: Float? = base.look == nil ? try base.resolvedStock()?.autoSkinProtection : nil
            let d = DecisionEngine.decide(context: a.context, defaults: a.defaults, support: a.support, base: base, autoSkinProtection: autoSkin)
            if settings.traceLookAdaptation == true {   // copies values only; nothing below reads it
                let off = base.lookIntensityOffset == nil ? DecisionEngine.lookIntensityOffsetDetailed(context: a.context) : nil
                adaptationCapture = LookAdaptationDecideCapture(
                    callerSkin: base.skinProtection, callerOffset: base.lookIntensityOffset, bias: callerExposure,
                    autoFired: base.skinProtection == nil && d.settings.skinProtection != nil,
                    terms: off?.terms, sum: off?.sum, clamped: off?.clamped, analysisReused: reused)
            }
            st = d.settings
            reasons += d.reasons
            if v2 {
                var s1 = d.settings
                s1.exposure = nil; s1.headroomRestoreEV = nil
                s1.extendedDynamicRangeAmount = nil; s1.toneMapSourceHeadroom = nil; s1.highlightClarity = nil; s1.highlightRecoveryLocal = nil
                s1.decoderVersion = try decoder.pinnedVersion(url: url, requested: settings.decoderVersion)
                _ = resolveColorSource(&s1, key: calKey)
                stage1Settings = s1
            }
            for p in active {
                let before = st
                let why = p.decide(context: a.context, defaults: a.defaults, settings: &st)
                if st != before { ran.insert(p.id) }
                if p.id == "filmDevelop", let n = st.stock, let prof = try st.resolvedStock()?.develop?.profile { developedFor = "\(n): \(prof)" }
                reasons += why.map { "[\(p.id)] " + $0 }
            }
            if !reused { reasons.append(String(format: "analysis %.2fs", a.seconds)) }
            if v2, var r = normalizer, let s1 = stage1Settings {
                // Stage 1 decision (pure, from the analysis only): the same for every stock, no HEIC input.
                let inputs = SceneNormalizer.Inputs(context: a.context, baselineExposureEV: Double(a.defaults.baselineExposure),
                                                    fNumber: try? fNumber(url))
                // Highlight probes: SDR decodes with the stage-1 settings (same colour source, WB, NR, sharpening and local tone
                // map as the stage-1 image; no stock-dependent step) + exposure, at 512 px: the cut is the same for every stock
                // and for preview and final. One autoreleasepool per probe (review M3).
                let probeScale = try decoder.scaleFactor(url: url, longEdge: Self.probeLongEdge)
                let plan = try SceneNormalizer.withHighlightCut(SceneNormalizer.decide(inputs, r.parameters), r.parameters,
                                                                sensorClippedFraction: a.context.clippedFraction) { ev in
                    try autoreleasepool {
                        var ps = s1
                        ps.exposure = Float(ev)
                        return SceneContext.clippedFraction(try renderer.linearImage(try decoder.decode(url: url, settings: ps, scaleFactor: probeScale).image))
                    }
                }
                var s1Exposed = s1
                s1Exposed.exposure = Float(plan.decodeExposureEV)
                stage1Settings = s1Exposed
                r.stage1Decode = ExposureNormalizerRecord.Stage1Decode(
                    decoderVersion: s1.decoderVersion ?? "", anchorLocalToneMapAmount: a.defaults.localToneMapAmount,
                    localToneMapAmount: s1.localToneMapAmount ?? a.defaults.localToneMapAmount,
                    probeLongEdge: Self.probeLongEdge, measureLongEdge: Int(CameraMatchPlugin.histogramLongEdge))
                st.exposure = Float(plan.decodeExposureEV)
                st.headroomRestoreEV = nil
                r.inputs = inputs
                r.plan = plan
                normalizer = r
                reasons.append(String(format: "[normalizer] v2 stage 1: anchor L* %@ (Apple default RAW median) -> target %.1f (night %.2f), global %+.2f EV (strength %.2f), highlight cut %.2f EV (%ld probes) -> decode exposure %.2f%@",
                                      plan.anchorL.map { String(format: "%.1f", $0) } ?? "n/a", plan.targetL, plan.nightWeight, plan.globalEV,
                                      r.parameters.strength, plan.highlightCutEV, plan.highlightProbes.count, plan.decodeExposureEV,
                                      plan.notes.isEmpty ? "" : "; " + plan.notes.joined(separator: "; ")))
            }
            ctx = a.context
            personMask = a.personMask
            skyMask = a.skyMask
        }

        // Stage 0 colour source (pipeline v2): DNG metadata by default; an optional custom calibration (CCM + exposure
        // offset inside linearSpaceFilter, scene-linear) only on an exact model + lens + RAW format match. Every path
        // records its source and, when custom is skipped, why. Empty table = no change to the decode (0.3.1 pixels).
        let colorSource = resolveColorSource(&st, key: calKey)

        var out = try decoder.decode(url: url, settings: st, scaleFactor: scaleFactor, decisions: reasons)
        out.recipe.pluginsEnabled = active.map(\.id)
        out.recipe.colorSource = colorSource
        let decodedSettings = st
        let dec = decoder
        let pctx = PluginRenderContext(renderer: renderer, decodeBase: {
            var b = decodedSettings
            b.extendedDynamicRangeAmount = nil; b.toneMapSourceHeadroom = nil; b.highlightClarity = nil; b.highlightRecoveryLocal = nil
            return try dec.decode(url: url, settings: b, scaleFactor: scaleFactor).image
        }, scene: ctx, decodeSceneLinear: {
            // Same file, colour (CCM, calibration exposure), white balance, NR and lens as this render, with Apple's
            // tone removed. Exposure from cameraMatch/decisions is left out: it compensates Apple's display tone.
            var b = decodedSettings
            b.mode = .sceneLinear
            b.exposure = nil; b.baselineExposure = nil; b.shadowBias = nil; b.boostAmount = nil; b.boostShadowAmount = nil
            b.localToneMapAmount = nil; b.extendedDynamicRangeAmount = nil; b.gamutMapping = nil
            b.toneMapSourceHeadroom = nil; b.highlightClarity = nil; b.highlightRecoveryLocal = nil
            return try dec.decode(url: url, settings: b, scaleFactor: scaleFactor).image
        })

        var image = out.image
        if v2, auto == false, var r = normalizer {
            r.skipped = "render without auto (no analysis): decode at Apple's exposure, no normalizer"
            normalizer = r
        }
        // v2: the normalizer's display restore runs right after highlightRecovery (where the legacy headroom restore ran).
        var pending = v2 && normalizer?.plan != nil
        for p in active {
            if pending, p.id != "highlightRecovery" {
                image = try deliverNormalizer(image, url: url, stage1: stage1Settings!, record: &normalizer!, stage1Image: &stage1Image,
                                              personMask: personMask, scene: ctx, settings: st, decisions: &out.recipe.decisions)
                pending = false
            }
            let (img, why) = try p.afterDecode(image, settings: st, ctx: pctx)
            image = img
            if !why.isEmpty { ran.insert(p.id) }
            out.recipe.decisions += why.map { "[\(p.id)] " + $0 }
        }
        if pending {
            image = try deliverNormalizer(image, url: url, stage1: stage1Settings!, record: &normalizer!, stage1Image: &stage1Image,
                                          personMask: personMask, scene: ctx, settings: st, decisions: &out.recipe.decisions)
        }
        out.recipe.exposureNormalizer = normalizer
        var based = Base(image: image, recipe: out.recipe, settings: st, context: ctx, personMask: personMask, skyMask: skyMask,
                         developedFor: developedFor, active: active, ran: ran, pluginContext: pctx)
        based.stage1Image = stage1Image
        based.adaptationCapture = adaptationCapture
        return based
    }

    /// Decode fields (RenderSettings JSON keys) whose value differs between the v2 stage-1 decode and the delivered decode,
    /// `exposure` excluded (the same on both). Recorded so a recipe says what the stage-1 measurement did not see.
    static func decodeFieldsDiffering(_ a: RenderSettings, _ b: RenderSettings) -> [String] {
        func dict(_ s: RenderSettings) -> [String: Any] {
            (try? JSONSerialization.jsonObject(with: Data(s.compactJSON().utf8))) as? [String: Any] ?? [:]
        }
        let x = dict(a), y = dict(b)
        // exposure: the same on both; plugins: not a decode field; decoderVersion: stage 1 pins it explicitly, the delivered
        // decode resolves the same pin from nil (recorded in `Stage1Decode.decoderVersion`).
        let ignored: Set<String> = ["exposure", "plugins", "decoderVersion"]
        return Set(x.keys).union(y.keys).subtracting(ignored).filter { k in
            switch (x[k], y[k]) {
            case (nil, nil): return false
            case (let u?, let v?): return !(u as AnyObject).isEqual(v)
            default: return true
            }
        }.sorted()
    }

    /// Stage 0 colour source for `st` (fills `ccm` / `linearExposureEV` from the table on an exact key match).
    func resolveColorSource(_ st: inout RenderSettings, key calKey: CalibrationKey) -> ColorSourceRecord {
        if st.mode == .appleDefault {
            return .dngBaseline(calKey, .appleDefaultMode, "appleDefault reference decode: no calibration")
        } else if st.useCalibration == false {
            return .dngBaseline(calKey, .calibrationDisabled, "useCalibration = false")
        } else if st.ccm != nil {
            return .dngBaseline(calKey, .explicitCCM, "caller ccm on top of the DNG matrices; table not read")
        } else if st.linearExposureEV != nil {
            return .dngBaseline(calKey, .explicitLinearExposure, "caller linearExposureEV; table not read")
        }
        switch calibration.lookup(calKey) {
        case .found(let entry):
            st.ccm = entry.ccm
            st.linearExposureEV = entry.exposureOffsetEV
            return .custom(calKey, entry)
        case .missing(let why, let detail):
            return .dngBaseline(calKey, why, detail)
        }
    }

    /// EXIF FNumber of the file (for EV100), nil when absent.
    public func fNumber(_ url: URL) throws -> Double? {
        let props = try decoder.info(url: url).properties
        let exif = props[kCGImagePropertyExifDictionary as String] as? [String: Any]
        return (exif?[kCGImagePropertyExifFNumber as String] as? NSNumber)?.doubleValue
    }

    /// `image` downscaled (long edge `longEdge`) and rendered once into a float bitmap, so repeated measurements do not
    /// decode the RAW again.
    func materialized(_ image: CIImage, longEdge: CGFloat) -> CIImage? {
        let small = CameraMatchPlugin.small(image, longEdge: longEdge)
        let e = small.extent.integral
        let w = Int(e.width), h = Int(e.height)
        guard w > 0, h > 0 else { return nil }
        var data = Data(count: w * h * 16)
        data.withUnsafeMutableBytes { renderer.context.render(small, toBitmap: $0.baseAddress!, rowBytes: w * 16, bounds: e, format: .RGBAf, colorSpace: Renderer.linearP3) }
        return CIImage(bitmapData: data, bytesPerRow: w * 16, size: CGSize(width: w, height: h), format: .RGBAf, colorSpace: Renderer.linearP3)
    }

    /// Median display-linear luminance, same measure as the analysis' Apple render (`lumaHistogram`, 64 bins).
    func medianY(_ image: CIImage) -> Double? {
        renderer.lumaHistogram(image).map { ColorMath.decodeTransfer(ToneMatch.quantile($0, 0.5)) }
    }

    /// Median L* of skin-hue pixels inside the person mask (mask >= 0.5, hue 25-75°, C* 10-45, L* 20-90: the golden-set
    /// skin rule), on a 384 px render. nil = fewer than 100 such pixels.
    func skinMedianL(_ image: CIImage, mask: CIImage) throws -> (Double, Int)? {
        let img = CameraMatchPlugin.small(image, longEdge: 384)
        let e = img.extent, m = mask.extent
        guard m.width > 0, m.height > 0 else { return nil }
        let scaled = mask.transformed(by: CGAffineTransform(translationX: -m.minX, y: -m.minY))
            .transformed(by: CGAffineTransform(scaleX: e.width / m.width, y: e.height / m.height))
            .transformed(by: CGAffineTransform(translationX: e.minX, y: e.minY)).cropped(to: e)
        let px = try renderer.linearImage(img), mk = try renderer.linearImage(scaled)
        var ls: [Double] = []
        for i in 0..<min(px.pixelCount, mk.pixelCount) where mk.pixels[i * 3] >= 0.5 {
            let lab = ColorMath.lab(r: Double(max(px.pixels[i * 3], 0)), g: Double(max(px.pixels[i * 3 + 1], 0)), b: Double(max(px.pixels[i * 3 + 2], 0)))
            let c = (lab.a * lab.a + lab.b * lab.b).squareRoot()
            var hue = atan2(lab.b, lab.a) * 180 / .pi
            if hue < 0 { hue += 360 }
            if (25...75).contains(hue), (10...45).contains(c), (20...90).contains(lab.l) { ls.append(lab.l) }
        }
        guard ls.count >= 100 else { return nil }
        ls.sort()
        return (ls[ls.count / 2], ls.count)
    }

    /// Pipeline v2 stage 1, after the decode: solve the display restore (max-channel shoulder, `HeadroomRestore.curveV2`) so the
    /// median lands on the plan's target (Apple's tone curve is not linear, so a fixed +Δ restore under-delivers:
    /// ROLL_AUDIT 2026-11-17), then the skin floor, then cap the gain by the highlight rule on the restored image, then record
    /// the Apple HEIC ΔEV as a diagnostic. Everything is measured on the stage-1 image: a separate decode with `stage1`
    /// (no stock-dependent step, review M1) at `CameraMatchPlugin.histogramLongEdge`, independent of the render's scale.
    /// The gain is then applied to `image` (the delivered decode, after highlightRecovery when a stock keeps it).
    /// Deterministic: same RAW + same analysis = same gain for every stock. The HEIC is read only after the pixels are fixed.
    func deliverNormalizer(_ image: CIImage, url: URL, stage1: RenderSettings, record r: inout ExposureNormalizerRecord,
                           stage1Image: inout CIImage?, personMask: CIImage?, scene: SceneContext?,
                           settings st: RenderSettings, decisions: inout [String]) throws -> CIImage {
        r.stage1Decode?.differsFromDelivered = Self.decodeFieldsDiffering(stage1, st)
        let sc = try decoder.scaleFactor(url: url, longEdge: Int(CameraMatchPlugin.histogramLongEdge))
        let measured: CIImage? = try autoreleasepool {
            materialized(try decoder.decode(url: url, settings: stage1, scaleFactor: sc).image, longEdge: CameraMatchPlugin.histogramLongEdge)
        }
        guard let plan = r.plan, let target = plan.targetMedianY, let probe = measured, let m0 = medianY(probe) else {
            // Without a measurable target only the highlight cut is given back (fixed, as the legacy split would).
            guard let cut = r.plan?.highlightCutEV, cut > 0 else {
                r.notes.append("no target or no measurable decode: no display restore")
                return image
            }
            let q = HeadroomRestore.quantised(Float(cut))
            r.restoreEV = Double(q)
            r.notes.append(String(format: "no target or no measurable decode: fixed restore +%.2f EV (the highlight cut only)", q))
            return try renderer.applyLook(HeadroomRestore.lutV2(gainEV: q), to: image, intensity: 1)
        }
        let p0 = r.parameters
        r.decodeMedianL = SceneNormalizer.lstar(m0)
        func restored(_ g: Double) throws -> CIImage {
            let q = HeadroomRestore.quantised(Float(g))
            return q != 0 ? try renderer.applyLook(HeadroomRestore.lutV2(gainEV: q), to: probe, intensity: 1) : probe
        }
        // Stage-0 master + its recoverable mask: decoded once (the first highlight rule), reused by later passes.
        var masterCache: (master: LinearImage, recoverable: [Bool])?
        func masterRecoverable() throws -> (master: LinearImage, recoverable: [Bool]) {
            if let c = masterCache { return c }
            let master: LinearImage? = try autoreleasepool {
                var b = stage1
                b.mode = .sceneLinear
                b.exposure = nil; b.baselineExposure = nil; b.shadowBias = nil; b.boostAmount = nil; b.boostShadowAmount = nil
                b.localToneMapAmount = nil; b.extendedDynamicRangeAmount = nil; b.gamutMapping = nil
                b.toneMapSourceHeadroom = nil; b.highlightClarity = nil; b.highlightRecoveryLocal = nil
                return try materialized(try decoder.decode(url: url, settings: b, scaleFactor: sc).image,
                                        longEdge: CameraMatchPlugin.histogramLongEdge).map { try renderer.linearImage($0) }
            }
            guard let master, let probeLin = try? renderer.linearImage(probe), probeLin.width == master.width, probeLin.height == master.height else {
                throw RawCoreError.invalidSettings("v2 normalizer: stage-0 master and stage-1 image do not align (cannot measure clipping)")
            }
            let recoverable: [Bool] = (0..<master.pixelCount).map {
                max(master.pixels[$0 * 3], master.pixels[$0 * 3 + 1], master.pixels[$0 * 3 + 2]) < Float(SceneContext.clipLevel)
            }
            masterCache = (master, recoverable)
            return (master, recoverable)
        }
        // One stage-1 pass: median solve with `p`'s bounds, skin floor, then (when `rule`) the highlight rule at `topCode`.
        // Writes its record fields into `r`. With the bright-scene blend off this is the only pass (0.4.0 behaviour).
        func pass(_ p: SceneNormalizer.Parameters, topCode: Int, rule: Bool, _ r: inout ExposureNormalizerRecord) throws
            -> (g: Double, m: Double, n: Int, want: Double, delivered: Double, limit: Double, miss: Double) {
        // Fixed-point iteration on the measured median (at most 4 measurements, stop within 0.02 EV).
        func solve(_ want: Double, from g0: Double) throws -> (Double, Double, Int) {
            var g = g0, m = m0, n = 0
            for _ in 0..<4 {
                let gq = Double(HeadroomRestore.quantised(Float(g)))
                m = try medianY(restored(gq)) ?? m
                n += 1
                if abs(log2(want / max(m, 1e-6))) < 0.02 { return (gq, m, n) }
                let next = SceneNormalizer.nextRestore(gq, measured: m, target: want, maxEV: p.maxRestoreEV, minEV: p.maxCutEV)
                if abs(next - gq) < 0.005 { return (gq, m, n) }
                g = next
            }
            return (Double(HeadroomRestore.quantised(Float(g))), try medianY(restored(g)) ?? m, n + 1)
        }
        var (g, m, n) = try solve(target, from: SceneNormalizer.nextRestore(0, measured: m0, target: target, maxEV: p.maxRestoreEV, minEV: p.maxCutEV))
        var want = target
        // Skin floor: lift only, x the smooth people score, bounded.
        let people = r.inputs?.people ?? 0
        if people > 0, let mask = personMask, let (skinL, count) = try skinMedianL(restored(g), mask: mask) {
            r.skinMedianL = skinL; r.skinPixels = count
            let deficit = log2(SceneNormalizer.luminance(lstar: p.skinFloorL) / SceneNormalizer.luminance(lstar: skinL))
            let lift = min(max(deficit, 0), p.maxSkinLiftEV) * people
            r.skinLiftEV = lift
            if lift >= 0.01 {
                want = target * pow(2, lift)
                (g, m, n) = try { let s = try solve(want, from: g + lift); return (s.0, s.1, n + s.2) }()
                r.skinMedianLAfter = try skinMedianL(restored(g), mask: mask)?.0
            }
        }
        guard rule else { return (g, m, n, want, 0, 0, log2(want / max(m, 1e-6))) }
        // Highlight rule on the stage-1 OUTPUT (review M2, contract clipping definition, User 2026-11-18): pipeline-induced
        // clip = share of pixels recoverable in the stage-0 master (scene-linear, max channel < `SceneContext.clipLevel`, the
        // sensor-clip level) but hard-clipped in the restored stage-1 image (any channel at the 8-bit top code). No
        // specular / sun / window exclusion (no such mask yet): those pixels count. The gain is capped so the induced clip
        // stays <= allowance (or <= what the decode already induces at gain 0, if that is higher). The gain only goes down
        // here; bisection on the 0.01 EV quantisation grid. What the median then misses is recorded (shortfallEV).
        let (master, recoverable) = try masterRecoverable()
        let hardClip = Self.hardClipLinear(code: topCode)
        r.stage1ClipMeasure = Self.inducedClipMeasure(code: topCode)
        r.masterClippedFraction = Double(recoverable.lazy.filter { !$0 }.count) / Double(max(master.pixelCount, 1))
        func clip(_ g: Double) throws -> Double {
            try autoreleasepool {
                let img = try renderer.linearImage(restored(g))
                var c = 0
                for i in 0..<min(img.pixelCount, recoverable.count) where recoverable[i]
                    && max(img.pixels[i * 3], img.pixels[i * 3 + 1], img.pixels[i * 3 + 2]) >= hardClip { c += 1 }
                return Double(c) / Double(max(img.pixelCount, 1))
            }
        }
        let c0 = try clip(0)
        let limit = max(p.highlightClipAllowance, c0)
        r.stage1ClipLimit = limit; r.stage1ClippedBeforeRestore = c0
        var delivered = c0
        if HeadroomRestore.quantised(Float(g)) > 0 {
            delivered = try clip(g)
            if delivered - limit > 1e-12 {
                let wanted = g, clipWanted = delivered
                var lo = 0.0, hi = g
                while true {
                    let mid = Double(HeadroomRestore.quantised(Float((lo + hi) / 2)))
                    if mid <= lo || mid >= hi { break }
                    n += 1
                    if try clip(mid) <= limit { lo = mid } else { hi = mid }
                }
                g = lo
                delivered = try clip(g)
                m = try medianY(restored(g)) ?? m
                n += 1
                r.medianRestoreEV = wanted
                r.notes.append(String(format: "highlight rule on the restored image: gain %+.2f -> %+.2f EV (induced clip %.2f%% at %+.2f, limit %.2f%% = max(allowance %.2f%%, at gain 0 %.2f%%))",
                                      wanted, g, clipWanted * 100, wanted, limit * 100, p.highlightClipAllowance * 100, c0 * 100))
                if let mask = personMask, r.skinMedianL != nil { r.skinMedianLAfter = try skinMedianL(restored(g), mask: mask)?.0 }
            }
        }
        r.stage1ClippedFraction = delivered
        let miss = log2(want / max(m, 1e-6))
        r.shortfallEV = miss
        if abs(miss) >= 0.05 {
            r.notes.append(String(format: "display gain %+.2f EV (bound -%.2f...+%.2f%@) leaves the median %+.2f EV from target", g, p.maxCutEV, p.maxRestoreEV,
                                  r.medianRestoreEV == nil ? "" : ", highlight rule", miss))
        }
        return (g, m, n, want, delivered, limit, miss)
        }
        let before = r
        var res = try pass(p0, topCode: p0.effectiveClipTopCode8bit, rule: true, &r)
        // Bright-scene blend (option C, PROVISIONAL; nil = off, nothing below runs). w from the EV100 of `inputs`.
        if let b = p0.brightSceneBlend {
            let ev = r.inputs?.ev100
            let w = b.weight(ev100: ev)
            var rec = ExposureNormalizerRecord.BrightSceneBlendRecord(ev100: ev, weight: w, applied: false,
                                                                      effectiveClipTopCode8bit: p0.effectiveClipTopCode8bit,
                                                                      effectiveMaxRestoreEV: p0.maxRestoreEV)
            if ev == nil { rec.notes.append("EV100 unknown (ISO, shutter or aperture missing): w = 0") }
            if w > 0 {
                let g254 = res.g
                var scratch = before
                var pw = p0; pw.maxRestoreEV = b.maxRestoreEV
                let wanted = try pass(pw, topCode: b.clipTopCode8bit, rule: false, &scratch)
                let bound = SceneNormalizer.Parameters.BrightSceneBlend.restoreBound(today: g254, wanted: wanted.g, weight: w)
                var pc = p0; pc.maxRestoreEV = bound
                var blended = before
                let out = try pass(pc, topCode: b.clipTopCode8bit, rule: true, &blended)
                rec.todayRestoreEV = g254; rec.wantedRestoreEV = wanted.g
                rec.blendedRestoreEV = out.g
                if SceneNormalizer.Parameters.BrightSceneBlend.keepsToday(blended: out.g, today: g254) {
                    // N1 (User 2026-11-19): never darker than the blend-off gain. The 255 limit max(allowance, clip at gain 0)
                    // can be stricter than the 254 one when the decode already clips at 254; then today's pass is kept as is
                    // (record, gain, pixels = blend off).
                    res.n += wanted.n + out.n
                    rec.clampedToToday = true
                    rec.notes.append(String(format: "blended gain %+.2f EV under code %d < today's %+.2f EV: today's pass kept (N1 clamp)", out.g, b.clipTopCode8bit, g254))
                } else {
                    r = blended
                    res = (out.g, out.m, res.n + wanted.n + out.n, out.want, out.delivered, out.limit, out.miss)
                    rec.applied = true
                    rec.clampedToToday = false
                    rec.effectiveClipTopCode8bit = b.clipTopCode8bit; rec.effectiveMaxRestoreEV = bound
                }
            }
            r.brightSceneBlend = rec
            decisions.append(String(format: "[normalizer] bright-scene blend (provisional): EV100 %@ -> w %.3f (ramp %.1f...%.1f), clip code %d, restore bound %.2f EV%@",
                                    ev.map { String(format: "%.2f", $0) } ?? "n/a", w, b.ev100None, b.ev100Full,
                                    rec.effectiveClipTopCode8bit, rec.effectiveMaxRestoreEV,
                                    rec.todayRestoreEV == nil ? "" : String(format: " (g254 %+.2f, wanted %+.2f, blended %+.2f%@)", rec.todayRestoreEV ?? 0,
                                                                            rec.wantedRestoreEV ?? 0, rec.blendedRestoreEV ?? 0,
                                                                            rec.clampedToToday == true ? ", clamped to today" : "")))
        }
        let (g, m, n, want, delivered, limit, miss) = res
        r.restoreEV = g; r.restoreIterations = n
        stage1Image = try restored(g)
        r.deliveredMedianL = SceneNormalizer.lstar(m)
        if let y0 = r.inputs?.appleDefaultMedianY, y0 > 1e-6 { r.decidedEV = log2(want / y0); r.deliveredEV = log2(max(m, 1e-6) / y0) }
        let out = HeadroomRestore.quantised(Float(g)) != 0 ? try renderer.applyLook(HeadroomRestore.lutV2(gainEV: Float(g)), to: image, intensity: 1) : image

        // Diagnostic only, after the pixels are fixed: Apple HEIC mid-tones vs this stage-1 output.
        let stored = scene?.cameraReferenceHistogram
        if let ours = try renderer.lumaHistogram(restored(g)) {
            if let theirs = stored, theirs.count == ours.count {
                r.appleDiagnosticDeltaEV = ToneMatch.exposureOffsetEV(candidate: ours, reference: theirs, range: -8...8)
                r.appleDiagnosticSource = "stored analysis histogram"
            } else if let path = st.cameraReference, let theirs = CameraMatchPlugin.referenceHistogram(path, renderer: renderer, bins: ours.count) {
                r.appleDiagnosticDeltaEV = ToneMatch.exposureOffsetEV(candidate: ours, reference: theirs, range: -8...8)
                r.appleDiagnosticSource = "HEIC file"
            }
        }
        decisions.append(String(format: "[normalizer] stage-1 median L* %.1f -> display gain %+.2f EV (%d measure%@) -> median L* %.1f (target %.1f, short %+.2f EV), induced clip %.2f%% (limit %.2f%%)%@%@",
                                r.decodeMedianL ?? 0, g, n, n == 1 ? "" : "s", r.deliveredMedianL ?? 0, SceneNormalizer.lstar(want), miss,
                                delivered * 100, limit * 100,
                                r.skinMedianL.map { String(format: ", skin L* %.1f lift %+.2f EV", $0, r.skinLiftEV ?? 0) } ?? "",
                                r.appleDiagnosticDeltaEV.map { String(format: "; Apple HEIC %+.2f EV (diagnostic only)", $0) } ?? ""))
        return out
    }

    /// A look with a sky hold (`FilmStock.skyHoldAmount` > 0). With the `skyMask` plugin and a mask decision from the
    /// analysis the hold acts only inside the sky mask: the look is rendered with and without the hold (two cached LUTs)
    /// and blended by the mask (CIBlendWithMask). Otherwise the hold stays colour-only, and the recipe says so.
    func skyGatedLook(stock: FilmStock, lut: CubeLUT, image: CIImage, strength: Float, base: Base,
                      decisions: inout [String], ran: inout Set<String>,
                      path: inout LookAdaptationTrace.SkyHold.Path) throws -> CIImage {
        func colourOnly(_ why: String) throws -> CIImage {
            path = .colourOnly
            decisions.append((base.active.contains { $0.id == "skyMask" } ? "[skyMask] " : "") + "sky mask unavailable (\(why)): colour-only sky hold")
            return try renderer.applyLook(lut, to: image, intensity: strength, colorSpace: stock.lookColorSpace)
        }
        guard base.active.contains(where: { $0.id == "skyMask" }) else { return try colourOnly("plugin skyMask off") }
        guard let ctx = base.context, ctx.skyMaskVersion != nil else { return try colourOnly("render not analysed, or analysis without sky mask") }
        guard let coverage = ctx.skyFraction else { return try colourOnly(ctx.skyGate ?? "no decision") }
        guard let unheld = stock.lutWithoutSkyHold(size: lut.size) else { return try colourOnly("look has no unheld variant") }
        ran.insert("skyMask")
        let tag = String(format: "sky hold %.2f of %@", stock.skyHoldAmount, stock.name)
        guard coverage >= SkyMask.minCoverage, let mask = base.skyMask else {
            path = .unheldNoSky
            decisions.append("[skyMask] \(tag) switched off: no sky in the frame (\(ctx.skyGate ?? "coverage below minimum")); non-sky pixels are not held (colour-only would have held every bright blue pixel)")
            return try renderer.applyLook(unheld, to: image, intensity: strength, colorSpace: stock.lookColorSpace)
        }
        path = .blendedByMask
        let held = try renderer.applyLook(lut, to: image, intensity: strength, colorSpace: stock.lookColorSpace)
        let plain = try renderer.applyLook(unheld, to: image, intensity: strength, colorSpace: stock.lookColorSpace)
        decisions.append(String(format: "[skyMask] sky mask v%d: coverage %.1f%% (%@); %@ applied only inside the mask (CIBlendWithMask of the look with and without the hold)",
                                SkyMask.version, coverage * 100, ctx.skyGate ?? "", tag))
        return renderer.blend(held, over: plain, mask: mask)
    }

    /// Stage 2: look (stock supplies look, intensity and finish unless set explicitly) → skin protection → finish
    /// → plugins.afterFinish. Reads the look fields of `base.settings`.
    public func finish(_ base: Base) throws -> Output {
        try finish(base, grain: true)
    }

    /// `grain: false` skips the crop-path grain (guard preview only, `previewGuardStrength`); the no-crop path keeps it.
    func finish(_ base: Base, grain: Bool) throws -> Output {
        let st = base.settings
        var out = base
        out.recipe.settings = st
        var ran = base.ran
        var image = base.image
        let stock = try st.resolvedStock()
        if st.resolvedExposureModel == .v2Normalizer {
            // Pipeline v2 stage 2, fixed stock render: stage-1 image + stock + stage-0 illuminant only (no scene label, no
            // exposure input). Before the look, so skin protection and qualityGuard compare against the stage-2 output.
            // TODO(stage 2): the stock LUT below still mixes stock identity (stage 2) and look (stage 3); split when the
            // stage-2 parameters exist.
            // A HEIC frame carries its own estimate (stage 0-H), not the RAW decode's CIRAWFilter neutral.
            let illuminant = base.recipe.heicStage0?.illuminant ?? IlluminantMetadata(context: base.context)
            let r = try stockRenderer.render(image, stock: stock, illuminant: illuminant)
            image = r.image
            out.recipe.stockRender = StockRenderRecord(renderer: stockRenderer.id, stock: st.stock, illuminant: illuminant,
                                                       applied: r.applied, notes: r.notes)
        }
        let beforeLook = image
        if let args = st.lookArguments, let look = st.stock {
            out.recipe.decisions.append("look=\(look) args=\(args.compactJSON())")
        }
        if base.active.contains(where: { $0.id == "filmDevelop" }) {
            let now = stock.flatMap { s in s.develop.map { "\(st.stock ?? s.name): \($0.profile)" } }
            if now != base.developedFor {
                out.recipe.decisions.append("[filmDevelop] base developed for \(base.developedFor ?? "no develop profile"), finished as \(now ?? "no develop profile") (decode is not redone)")
            }
        }
        var appliedLUT: CubeLUT?
        let off = st.lookIntensityOffset ?? 0
        // CALA M1-01 trace locals: written beside the existing decisions, read only when the trace is on.
        var traceBaseIntensity: Float?, traceAppliedIntensity: Float?
        var traceSkip = LookAdaptationTrace.LookOffset.Skip.none
        var traceUsedBy = LookAdaptationTrace.LookOffset.UsedBy.none
        var traceSkyPath = LookAdaptationTrace.SkyHold.Path.notApplicable
        func intensity(_ base: Float, _ lut: CubeLUT) -> Float {
            traceBaseIntensity = base
            guard off != 0 else { traceAppliedIntensity = base; traceSkip = .zeroOffset; return base }
            // Black and white is all or nothing: 95 % mono is just washed-out colour (CI 42492412535, mooncake).
            if lut.isMonochrome {
                out.recipe.decisions.append("look intensity offset skipped: black-and-white look stays at full strength")
                traceAppliedIntensity = base; traceSkip = .monoLook
                return base
            }
            let v = min(max(base + off, 0), 1)
            out.recipe.decisions.append(String(format: "look intensity %.2f %+.2f (scene) -> %.2f", base, off, v))
            traceAppliedIntensity = v
            return v
        }
        if let declared = try renderer.resolveLookDeclared(st.look) {
            let lut = declared.lut
            if let n = declared.note { out.recipe.decisions.append(n) }
            traceUsedBy = .declaredLook
            image = try renderer.applyLook(lut, to: image, intensity: intensity(st.lookIntensity, lut), colorSpace: declared.space); appliedLUT = lut
        } else if let stock {
            let lut = stock.lut()
            let strength = intensity(stock.lookIntensity, lut)
            var pluginLook: (CIImage, [String])?
            var lookPlugin: String?
            if stock.lookInput != .display {
                for p in base.active {
                    if let r = try p.look(stock: stock, settings: st, ctx: base.pluginContext) { pluginLook = r; lookPlugin = p.id; break }
                }
            }
            if let (looked, why) = pluginLook, let id = lookPlugin {
                traceUsedBy = .pluginLook
                image = renderer.dissolve(from: image, to: looked, amount: strength)
                ran.insert(id)
                out.recipe.decisions += why.map { "[\(id)] " + $0 }
            } else {
                if case .log(let c) = stock.lookInput {
                    out.recipe.decisions.append("\(stock.name) is a \(c.rawValue) look but no plugin applied it (logLook off): LUT applied to the display base")
                }
                if stock.lookInput == .display, stock.skyHoldAmount > 0 {
                    traceUsedBy = .skyGatedLook
                    image = try skyGatedLook(stock: stock, lut: lut, image: image, strength: strength, base: base,
                                             decisions: &out.recipe.decisions, ran: &ran, path: &traceSkyPath)
                } else {
                    traceUsedBy = .plainLook
                    image = try renderer.applyLook(lut, to: image, intensity: strength, colorSpace: stock.lookColorSpace)
                }
            }
            appliedLUT = lut
        }
        let looked = appliedLUT != nil
        // Skin / subject protection: on people, hold part of the look back — never for a black-and-white look
        // (judged from the LUT actually applied, so a mono .cube counts too).
        let stockLookUsed = st.look == nil && stock != nil
        let noProtection = (appliedLUT?.isMonochrome ?? false) || (stockLookUsed && !(stock?.allowsSkinProtection ?? true))
        // A preset with skinProtect (2026 spec) raises protection to at least its minimum.
        var skin = st.skinProtection
        if stockLookUsed, let m = stock?.minSkinProtection, (skin ?? 0) < m {
            skin = m
            out.recipe.decisions.append(String(format: "skin protection %.2f requested by %@ (skinProtect)", m, stock!.name))
        }
        if let s = skin, s > 0, looked, noProtection {
            out.recipe.decisions.append("skin protection skipped: the applied look is black and white (colour skin in a mono frame)")
        } else if let s = skin, s > 0, looked {
            if let personMask = base.personMask {
                if let apple = base.heicHoldBase {
                    // Stage 0-H: hold toward the camera's own tone (S restored), wide feather (no halo at the person edge).
                    image = renderer.protectSkin(looked: image, base: apple, mask: personMask, strength: s, feather: HEICSkinHold.feather)
                    out.recipe.decisions.append(String(format: "skin protection %.2f through the Vision person mask (CIBlendWithMask), HEIC: held toward the camera tone, feather %.3f", s, HEICSkinHold.feather))
                } else {
                    image = renderer.protectSkin(looked: image, base: beforeLook, mask: personMask, strength: s)
                    out.recipe.decisions.append(String(format: "skin protection %.2f through the Vision person mask (CIBlendWithMask)", s))
                }
            } else {
                if base.context?.personMaskDiag?.maskIsEmpty == true {
                    out.recipe.decisions.append("skin protection requested but the person mask is empty (no person found): nothing to protect")
                } else {
                    out.recipe.decisions.append("skin protection requested but no person mask (Vision failed, unavailable or not analysed)")
                }
            }
        }
        // Optional second-stage skin colour correction. The existing skinProtection above remains the
        // person-level look hold; this pass is narrower (person mask × Lab skin confidence) and is OFF by default.
        if st.skinToneRender == true, looked, !noProtection {
            if let personMask = base.personMask {
                let skinStockName = st.stock ?? stock?.name ?? st.look ?? ""
                image = SkinToneRender.process(baseRender: image, personMask: personMask, stockName: skinStockName)
                out.recipe.decisions.append("[skinToneRender] Lab-gated skin correction enabled for \(skinStockName.isEmpty ? "default" : skinStockName)")
            } else {
                out.recipe.decisions.append("[skinToneRender] requested but no Vision person mask is available; skipped")
            }
        } else if st.skinToneRender == true, noProtection {
            out.recipe.decisions.append("[skinToneRender] skipped: applied look is monochrome or stock disallows skin protection")
        }
        let finish = try st.resolvedStage2Finish()
        if let sigma = st.rawBenchGrainSigma50Override {
            out.recipe.decisions.append(String(format: "[RawBench] stage-2 grain sigma50 override %.2f; stock cell/curve/chroma/seed retained", sigma))
        }
        var finishCtx = base.pluginContext
        finishCtx.personMask = base.personMask   // lightLeak holds the leak back on people (spec: x personFactor)
        finishCtx.lookBase = beforeLook            // qualityGuard compares the finished frame with the frame before the look
        let guardReport = base.active.contains(where: { $0.id == "qualityGuard" }) ? QualityGuardReport() : nil
        finishCtx.guardReport = guardReport
        // Exposure-stage plugins (light leak) before grain / halation, so the grain sits on top as on film.
        for p in base.active {
            let (img, why) = try p.beforeGrain(image, settings: st, finish: finish, ctx: finishCtx)
            image = img
            if !why.isEmpty { ran.insert(p.id) }
            out.recipe.decisions += why.map { "[\(p.id)] " + $0 }
        }
        func afterFinish(_ plugins: [any DevelopPlugin]) throws {
            for p in plugins {
                let (img, why) = try p.afterFinish(image, settings: st, finish: finish, ctx: finishCtx)
                image = img
                if !why.isEmpty { ran.insert(p.id) }
                out.recipe.decisions += why.map { "[\(p.id)] " + $0 }
            }
        }
        if let crop = st.outputCrop {
            // Pipeline v2 stage 4: halation and full-frame afterFinish plugins (vignette) → crop → plugins that run after
            // the crop (qualityGuard, on a cropped, ungrained base) → grain once on the cropped master (cell fixed in output px).
            let stockTag = stock.map { " (\($0.name))" } ?? ""
            if let finish, finish.halationAmount > 0 {
                image = FilmFinisher.applyHalation(image, finish)
                out.recipe.decisions.append(String(format: "film finish%@: halation %.2f (Y>%.2f, r %.2f%%) on the full frame",
                                                   stockTag, finish.halationAmount, finish.halationThreshold, finish.halationRadius))
            }
            try afterFinish(base.active.filter { !$0.runsAfterCrop })
            let full = image.extent
            let rect = FilmFinisher.pixelRect(crop, in: full)
            image = FilmFinisher.crop(image, to: rect)
            finishCtx.lookBase = finishCtx.lookBase.map { FilmFinisher.crop($0, to: rect) }
            out.recipe.decisions.append(String(format: "output crop %.4f,%.4f %.4fx%.4f (top-left) of %.0fx%.0f -> %.0fx%.0f px at %.0f,%.0f",
                                               crop.x, crop.y, crop.width, crop.height, full.width, full.height,
                                               rect.width, rect.height, rect.minX - full.minX, full.maxY - rect.maxY))
            try afterFinish(base.active.filter { $0.runsAfterCrop })   // qualityGuard measures the ungrained cropped frame
            if !grain, let finish, finish.resolvedGrain != nil {
                out.recipe.decisions.append("film finish\(stockTag): grain skipped (guard preview, measured only; seed \(finish.grainSeed))")
            } else if let finish, let g = finish.resolvedGrain {
                image = FilmFinisher.applyGrain(image, finish, adaptiveGrain: st.adaptiveGrainPrototype)
                out.recipe.decisions.append(String(format: "film finish%@: grain once on the cropped master, after the guard, cell %.2f px, sigma50 %.2f, chroma %.2f (seed %u)",
                                                   stockTag, g.cellPx, g.sigma50, g.chroma, finish.grainSeed))
                if let mage = st.adaptiveGrainPrototype, mage.isEnabled {
                    out.recipe.decisions.append(String(format: "[MAGE Candidate A] grain amplitude map %d px, alpha %.3f (G_final = G_RSP × M)", mage.mapLongEdge, mage.alpha))
                }
            }
        } else {
            if let finish, finish.resolvedGrain != nil || finish.halationAmount > 0 {
                image = FilmFinisher.apply(image, finish, adaptiveGrain: st.adaptiveGrainPrototype)
                let g = finish.resolvedGrain
                out.recipe.decisions.append(String(format: "film finish%@: grain cell %.2f px, sigma50 %.2f, chroma %.2f (seed %u), halation %.2f (Y>%.2f, r %.2f%%)",
                                                   stock.map { " (\($0.name))" } ?? "", g?.cellPx ?? 0, g?.sigma50 ?? 0, g?.chroma ?? 0, finish.grainSeed,
                                                   finish.halationAmount, finish.halationThreshold, finish.halationRadius))
                if let mage = st.adaptiveGrainPrototype, mage.isEnabled, g != nil {
                    out.recipe.decisions.append(String(format: "[MAGE Candidate A] grain amplitude map %d px, alpha %.3f (G_final = G_RSP × M)", mage.mapLongEdge, mage.alpha))
                }
            }
            try afterFinish(base.active)
        }
        out.recipe.plugins = base.active.map(\.id).filter { ran.contains($0) }
        out.recipe.qualityGuardStrength = guardReport?.strength
        if st.traceLookAdaptation == true {
            // Record only: every value below was computed above (or by decide, copied in `developBase`); nothing is fed back.
            let skinOutcome: LookAdaptationTrace.Skin.Outcome
            if skin == nil { skinOutcome = .notRequested }
            else if (skin ?? 0) <= 0 { skinOutcome = .skippedZero }
            else if !looked { skinOutcome = .noLook }
            else if appliedLUT?.isMonochrome ?? false { skinOutcome = .skippedMono }
            else if stockLookUsed && !(stock?.allowsSkinProtection ?? true) { skinOutcome = .skippedStockDisallows }
            else if base.personMask != nil { skinOutcome = .applied }
            else { skinOutcome = .skippedNoMask }
            out.recipe.lookAdaptation = Self.adaptationTrace(
                base: base, settings: st, stock: stock, finish: finish, skin: skin, stockLookUsed: stockLookUsed, skinOutcome: skinOutcome,
                lookOffset: (traceBaseIntensity, traceAppliedIntensity, traceSkip, traceUsedBy), skyPath: traceSkyPath,
                guardReport: guardReport, effectiveExposure: out.recipe.effective.exposure)
        }
        return Output(image: image, recipe: out.recipe, context: base.context)
    }
}

extension Developer {
    /// Person-mask validity from data that already exists (`personMaskDiag` + the mask image), M1_02 section 3.1.
    static func personMaskValidity(_ base: Base) -> LookAdaptationTrace.Validity {
        guard let ctx = base.context, let d = ctx.personMaskDiag else { return .unavailable }
        switch d.status {
        case .noCGImage: return .unavailable
        case .requestFailed, .noResult: return .failed
        case .ok: return d.maskIsEmpty ? .empty : (base.personMask != nil ? .ok : .unavailable)
        }
    }

    // MARK: CALA M2-02/M2-03 validity (M2_01 spec section 4: schema 10 column, falling back to the schema 9 column when the typed fields are nil). Pure; read the stored analysis only, never render settings.
    // Nothing in DecisionEngine, ScenePrediction or the skin hold calls these (L1).

    typealias FV = LookAdaptationTrace.FeatureValidity

    /// Face: `faceCount` nil = unavailable("unknown") (a failed request cannot be told from not run, schema 9), 0 = empty, > 0 = ok. No confidence stored.
    static func faceValidity(_ ctx: SceneContext?) -> FV {
        guard let ctx else { return FV(.unavailable, reason: .noAnalysis) }
        if let status = ctx.faceStatus {   // schema 10 column
            switch status {
            case "failed": return FV(.failed)                  // code in `faceError`, not repeated in the trace
            case "empty": return FV(.empty)
            case "ok":
                guard let n = ctx.faceCount, n >= 1, let conf = ctx.faceConfidences, conf.count == n else { return FV(.unavailable, reason: .inconsistent) }
                return FV(.ok, confidence: conf.max())          // feature confidence = max over faces (M2_01 3.9); the all-1.0 rule 4.5 is M2-06's
            default: return FV(.unavailable, reason: .inconsistent)
            }
        }
        guard let n = ctx.faceCount else { return FV(.unavailable, reason: .unknown) }
        return n <= 0 ? FV(.empty) : FV(.ok)
    }

    /// Sky gate + coverage (F10, F11). Schema 9: no label or confidence (never parse `skyGate`), so confidence is nil.
    /// `maskPresent` = the sky mask image exists. Plugin state at render is NOT read here.
    static func skyValidity(_ ctx: SceneContext?, maskPresent: Bool) -> FV {
        guard let ctx else { return FV(.unavailable, reason: .noAnalysis) }
        guard ctx.skyMaskVersion != nil else { return FV(.unavailable, reason: .pluginOffAtAnalysis) }
        if let state = ctx.skyGateState {   // schema 10 column
            switch state {
            case "unavailable": return FV(.unavailable, reason: .gateUnavailable)
            case "closed": return FV(.empty)
            case "open":
                guard let f = ctx.skyFraction else { return FV(.unavailable, reason: .inconsistent) }   // an open gate always yields a coverage
                if f < SkyMask.minCoverage { return FV(.empty) }
                return maskPresent ? FV(.ok, confidence: ctx.skyGateConfidence) : FV(.unavailable, reason: .inconsistent)
            default: return FV(.unavailable, reason: .inconsistent)
            }
        }
        guard let f = ctx.skyFraction else { return FV(.unavailable, reason: .gateUnavailable) }
        if f < SkyMask.minCoverage { return FV(.empty) }
        return maskPresent ? FV(.ok) : FV(.unavailable, reason: .inconsistent)
    }

    /// Sky in-mask stats (F12). Follows `skyValidity`; ok needs all four fields. Schema 9 data (no `skyGateState`) has no such fields:
    /// unavailable("notMeasured"). Not a field of `ContextValidity` (the released trace v2 is unchanged); for tests and M2-06.
    static func skyStatsValidity(_ ctx: SceneContext?, maskPresent: Bool) -> FV {
        let sky = skyValidity(ctx, maskPresent: maskPresent)
        guard sky.state == .ok, let c = ctx else { return FV(sky.state, reason: sky.reason) }
        guard c.skyGateState != nil else { return FV(.unavailable, reason: .notMeasured) }
        let all = c.skyLogP05 != nil && c.skyLogP50 != nil && c.skyLogP95 != nil && c.skyClipShare != nil
        return all ? FV(.ok) : FV(.unavailable, reason: .inconsistent)
    }

    /// Measured features (F3, F4, F7, night, CCT/tint). `heicOnly`: display-referred, so sensor clip, the two Apple-decode clips and night are
    /// unavailable("display-referred"), CCT/tint unavailable("estimate"); display clip comes from `lumaHistogram`; EDR is unavailable.
    static func measuredValidity(_ ctx: SceneContext?, kind: LookAdaptationTrace.Frame.Kind,
                                 skyMaskPresent: Bool) -> LookAdaptationTrace.ContextValidity {
        let none = FV(.unavailable, reason: .noAnalysis)
        let heic = kind == .heicOnly
        guard let c = ctx else {
            return .init(face: none, sky: none, lumaQuantiles: none, displayHistogram: none, ev100: none, sensorClip: none, displayClip: none,
                         edrHeadroom: none, appleDecodeClip: none, recoverableClip: none, night: none, cctTint: none)
        }
        let displayRef = FV(.unavailable, reason: .displayReferred)
        let displayClip: FV = heic ? (c.lumaHistogram == nil ? FV(.unavailable, reason: .noHistogram) : FV(.ok))
                                   : (c.displayClippedFraction == nil ? FV(.unavailable, reason: .noCameraReference) : FV(.ok))
        let edr: FV
        if heic { edr = displayRef }
        else if let h = c.edrHeadroom { edr = h > 1.0 ? FV(.ok) : (h == 1.0 ? FV(.empty) : FV(.unavailable, reason: .inconsistent)) }   // floored at 1, so < 1 is bad data   // floored at 1: exactly 1.0 = measured, nothing above SDR white
        else { edr = FV(.unavailable, reason: .notMeasured) }
        let cct: FV = heic ? FV(.unavailable, reason: .estimate)
                           : ((c.cct ?? 0) > 0 ? FV(.ok) : FV(.unavailable, reason: .noValue))
        return .init(face: faceValidity(c), sky: skyValidity(c, maskPresent: skyMaskPresent),
                     lumaQuantiles: heic ? FV(.ok, reason: .displayReferred) : FV(.ok),
                     displayHistogram: c.lumaHistogram == nil ? FV(.unavailable, reason: .noHistogram) : FV(.ok),
                     ev100: c.ev100 != nil && c.ev100Version == 1 ? FV(.ok) : FV(.unavailable, reason: .noValue),
                     sensorClip: heic ? displayRef : FV(.ok),
                     displayClip: displayClip, edrHeadroom: edr,
                     appleDecodeClip: heic ? displayRef : (c.appleDecodeClippedFraction == nil ? FV(.unavailable, reason: .notMeasured) : FV(.ok)),
                     recoverableClip: heic ? displayRef : (c.recoverableClippedFraction == nil ? FV(.unavailable, reason: .notMeasured) : FV(.ok)),
                     night: heic ? displayRef : FV(.ok), cctTint: cct)
    }

    /// CALA M1-01: assembles the typed trace from values `finish` and `developBase` already computed. Pure; never touches pixels.
    static func adaptationTrace(base: Base, settings st: RenderSettings, stock: FilmStock?, finish: FilmFinish?, skin: Float?,
                                stockLookUsed: Bool, skinOutcome: LookAdaptationTrace.Skin.Outcome,
                                lookOffset lo: (base: Float?, applied: Float?, skip: LookAdaptationTrace.LookOffset.Skip, usedBy: LookAdaptationTrace.LookOffset.UsedBy),
                                skyPath: LookAdaptationTrace.SkyHold.Path, guardReport: QualityGuardReport?,
                                effectiveExposure: Float) -> LookAdaptationTrace {
        typealias T = LookAdaptationTrace
        let cap = base.adaptationCapture
        let ctx = base.context
        let isOn: (String) -> Bool = { id in base.active.contains { $0.id == id } }
        let validity = personMaskValidity(base)

        let frame = T.Frame(kind: base.recipe.heicStage0 != nil ? .heicOnly : .raw,
                            finishOrder: st.outputCrop != nil ? .crop : .noCrop,
                            outputCrop: st.outputCrop.map { [$0.x, $0.y, $0.width, $0.height] },
                            analysed: ctx != nil, analysisReused: cap?.analysisReused, exposureModel: st.resolvedExposureModel.rawValue,
                            look: st.stock ?? st.look, depth: st.lookArguments?.depth)

        let skinReason: T.Reason
        let skinStatus: T.Status
        switch skinOutcome {
        case .applied: skinStatus = .applied; skinReason = .ok
        case .notRequested: skinStatus = .notApplicable; skinReason = .belowGate
        case .skippedZero: skinStatus = .skipped; skinReason = .zeroValue
        case .noLook: skinStatus = .skipped; skinReason = .noLook
        case .skippedMono: skinStatus = .skipped; skinReason = .monoLook
        case .skippedStockDisallows: skinStatus = .skipped; skinReason = .stockDisallows
        case .skippedNoMask:
            skinStatus = .skipped
            skinReason = validity == .failed ? .noMaskFailed : (validity == .empty ? .noMaskEmpty : .noMaskUnavailable)
        }
        let skinTrace = T.Skin(status: skinStatus, reason: skinReason, callerSkin: cap?.callerSkin, autoFired: cap?.autoFired,
                               personFraction: ctx?.personFraction, largestFaceArea: ctx?.largestFaceArea, faceCount: ctx?.faceCount,
                               thresholdPersonFraction: DecisionEngine.Threshold.personFraction,
                               thresholdFaceArea: DecisionEngine.Threshold.faceArea,
                               autoStrength: (stockLookUsed && base.recipe.heicStage0 == nil ? stock?.autoSkinProtection : nil) ?? DecisionEngine.Threshold.skinProtection,   // HEIC passes no per-look value
                               stockMin: stockLookUsed ? stock?.minSkinProtection : nil,
                               stockAllows: stock?.allowsSkinProtection ?? true, effective: skin,
                               maskValidity: validity, maskDiag: ctx?.personMaskDiag, outcome: skinOutcome)

        let range = DecisionEngine.Threshold.lookIntensityRange
        let offStatus: T.Status, offReason: T.Reason
        if lo.base == nil { offStatus = .notApplicable; offReason = .noLook }
        else if lo.skip == .zeroOffset { offStatus = .skipped; offReason = .zeroValue }
        else if lo.skip == .monoLook { offStatus = .skipped; offReason = .monoLook }
        else { offStatus = .applied; offReason = cap?.callerOffset != nil ? .callerSet : .ok }
        let offsetTrace = T.LookOffset(status: offStatus, reason: offReason, callerLock: cap?.callerOffset, terms: cap?.terms,
                                       sum: cap?.sum, clamped: cap?.clamped, rangeLower: range.lowerBound, rangeUpper: range.upperBound,
                                       offset: st.lookIntensityOffset, skip: lo.skip, baseIntensity: lo.base,
                                       appliedIntensity: lo.applied, usedBy: lo.usedBy)

        let skyStatus: T.Status, skyReason: T.Reason
        switch skyPath {
        case .notApplicable: skyStatus = .notApplicable; skyReason = .notReached
        case .blendedByMask: skyStatus = .applied; skyReason = .ok
        case .unheldNoSky: skyStatus = .skipped; skyReason = .noSkyInFrame
        case .colourOnly:
            skyStatus = .skipped
            if !isOn("skyMask") { skyReason = .pluginOff }
            else if ctx?.skyMaskVersion == nil { skyReason = .noAnalysis }
            else if ctx?.skyFraction == nil { skyReason = .noDecision }
            else { skyReason = .noUnheldVariant }
        }
        let sky = T.SkyHold(status: skyStatus, reason: skyReason, holdAmount: stock?.skyHoldAmount ?? 0, pluginOn: isOn("skyMask"),
                            maskVersion: ctx?.skyMaskVersion, fraction: ctx?.skyFraction, gate: ctx?.skyGate,
                            minCoverage: SkyMask.minCoverage, path: skyPath)

        let highlight = T.HighlightRecovery(pluginOn: isOn("highlightRecovery"), headroomPluginOn: isOn("headroom"),
                                            displayClipped: ctx?.appleDecodeClippedFraction, recoverable: ctx?.recoverableClippedFraction,
                                            edrHeadroom: ctx?.edrHeadroom, fired: st.toneMapSourceHeadroom != nil,
                                            toneMapSourceHeadroom: st.toneMapSourceHeadroom, clarity: st.highlightClarity,
                                            decodeHeadroomEV: st.decodeHeadroomEV, headroomRestoreEV: st.headroomRestoreEV)
        let exposure = T.Exposure(bias: cap?.bias, finalDecodeEV: effectiveExposure, cameraMatchPluginOn: isOn("cameraMatch"),
                                  cameraMatchStrength: st.cameraMatchStrength)

        let guardOn = isOn("qualityGuard")
        let given = st.qualityGuardStrength
        let guardStrength = guardReport?.strength
        let guardTrace = T.QualityGuard(
            status: !guardOn ? .notApplicable : ((guardStrength ?? 1) < 1 ? .applied : .skipped),
            reason: !guardOn ? .guardOff : (given != nil ? .givenFromPreview
                : (guardStrength == nil ? .noStrength : ((guardStrength ?? 1) < 1 ? .ok : .guardPassed))),
            source: !guardOn ? .off : (given != nil ? .given : .measured), strengthGiven: given, strengthFinal: guardStrength,
            measures: guardReport?.measures, maxClipIncrease: QualityGuardPlugin.maxClipIncrease,
            maxExposureDriftEV: QualityGuardPlugin.maxExposureDriftEV)

        var leak = T.LightLeak(status: .notApplicable, reason: .pluginOff, specPresent: finish?.lightLeak != nil)
        if isOn("lightLeak"), let spec = finish?.lightLeak {
            if let frameIndex = st.rollFrameIndex, let count = st.rollFrameCount {
                leak.frame = frameIndex; leak.count = count
                if let plan = LightLeakPlanner.plan(spec: spec, rollID: st.rollID ?? "", frame: frameIndex, count: count) {
                    leak.frameClass = plan.frameClass.rawValue; leak.chance = plan.chance; leak.chanceDraw = plan.chanceDraw
                    leak.drawn = plan.leak != nil
                    leak.personFactor = spec.personFactor; leak.encodedCap = spec.encodedCap
                    if let l = plan.leak {
                        leak.status = .applied; leak.reason = .ok
                        leak.edge = l.edge.rawValue; leak.strength = l.strength; leak.position = l.position; leak.sigma = l.sigma
                        leak.coreHue = l.coreHue; leak.outerHue = l.outerHue
                        leak.personMaskUsed = base.personMask == nil ? .noMask : (spec.personFactor < 1 ? .attenuated : .factorIs1)
                    } else {
                        leak.status = .skipped; leak.reason = .noLeakDrawn
                    }
                } else {
                    leak.status = .skipped; leak.reason = .outsideRoll
                }
            } else {
                leak.status = .skipped; leak.reason = .noRollPosition
            }
        } else if isOn("lightLeak") {
            leak.reason = .noLeakSpec
        }

        return LookAdaptationTrace(version: T.currentVersion, mode: "traceOnly", frame: frame, skin: skinTrace, lookOffset: offsetTrace,
                                   skyHold: sky, highlightRecovery: highlight, exposure: exposure, qualityGuard: guardTrace, lightLeak: leak,
                                   contextValidity: measuredValidity(ctx, kind: frame.kind, skyMaskPresent: base.skyMask != nil))
    }
}

/// Extra: sky mask for the look's sky hold. Analysis (Developer.analyze) makes a heuristic mask, gated by the Vision
/// sky / landscape labels, and stores it as `sky-mask.png`; `Developer.finish` then applies a stock's `skyHold` only
/// inside the mask (the look rendered with and without the hold, blended by the mask). Unplugged, or without a mask
/// decision, the hold stays colour-only (`Preset26.skyWeight`) and the recipe says so. The work lives in Developer
/// (analysis and finish), this type is the registry entry that switches it on.
public struct SkyMaskPlugin: DevelopPlugin {
    public let id = "skyMask"
    public let summary = "sky hold only inside a heuristic sky mask (top-connected, smooth, bright blue / cloud) gated by Vision labels"
    public init() {}
}
#endif

#if canImport(Vision) && canImport(CoreImage)
import CoreGraphics
import CoreVideo
import Vision

public enum VisionAnalyzer {
    /// Faces, classification, attention saliency and person segmentation. Returns the person mask (nil if Vision
    /// could not produce one). Each request runs on its own: one failing (e.g. no ANE in CI) leaves only its fields nil.
    /// What the person request did is left in `ctx.personMaskDiag` (status, error code, mask measurements); this never
    /// changes `personFraction` or any decision. `timings` (DEBUG callers only) gets seconds per request.
    @discardableResult
    public static func enrich(_ ctx: inout SceneContext, image: CGImage) -> CIImage? {
        var none: [String: Double]? = nil
        return enrich(&ctx, image: image, timings: &none)
    }

    /// Schema 10 face fields from the face request outcome (the seam the tests use). `faces` = one (normalised box area, Vision confidence)
    /// per result in Vision's order; nil = the request threw (`failure`). Order stored: area descending, equal area by Vision index ascending.
    /// Changes no existing field (`faceCount`, `largestFaceArea` are set by the caller). Error: domain + code only.
    static func recordFaces(_ ctx: inout SceneContext, faces: [(area: Double, confidence: Double)]?, failure: Error? = nil) {
        guard let faces else {
            ctx.faceStatus = "failed"
            ctx.faceError = failure.map { e in let n = e as NSError; return "\(n.domain) \(n.code)" }
            return
        }
        ctx.faceStatus = faces.isEmpty ? "empty" : "ok"
        ctx.faceConfidences = faces.enumerated()
            .sorted { $0.element.area != $1.element.area ? $0.element.area > $1.element.area : $0.offset < $1.offset }
            .map { $0.element.confidence }
    }

    @discardableResult
    static func enrich(_ ctx: inout SceneContext, image: CGImage, timings: inout [String: Double]?) -> CIImage? {
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        let faces = VNDetectFaceRectanglesRequest()
        let classify = VNClassifyImageRequest()
        let saliency = VNGenerateAttentionBasedSaliencyImageRequest()
        let person = VNGeneratePersonSegmentationRequest()
        person.qualityLevel = .balanced
        person.outputPixelFormat = kCVPixelFormatType_OneComponent8

        func timed<T>(_ key: String, _ body: () -> T) -> T {
            let t = Date(); let r = body()
            if timings != nil { timings?[key] = Date().timeIntervalSince(t) }
            return r
        }
        ctx.faceCount = nil; ctx.largestFaceArea = nil; ctx.labels = nil; ctx.saliencyBox = nil
        ctx.faceStatus = nil; ctx.faceError = nil; ctx.faceConfidences = nil
        var faceFailure: Error?
        if timed("visionFaces", { () -> Bool in
            do { try handler.perform([faces]); return true } catch { faceFailure = error; return false }
        }) {
            let rects = faces.results ?? []
            ctx.faceCount = rects.count
            ctx.largestFaceArea = rects.map { Double($0.boundingBox.width * $0.boundingBox.height) }.max() ?? 0
            timed("faceFields") {
                recordFaces(&ctx, faces: rects.map { (area: Double($0.boundingBox.width * $0.boundingBox.height), confidence: Double($0.confidence)) })
            }
        } else {
            timed("faceFields") { recordFaces(&ctx, faces: nil, failure: faceFailure) }
        }
        if timed("visionClassify", { (try? handler.perform([classify])) != nil }) {
            var labels: [String: Double] = [:]
            for o in (classify.results ?? []) where o.confidence >= 0.3 { labels[o.identifier] = Double(o.confidence) }
            ctx.labels = labels
        }
        if timed("visionSaliency", { (try? handler.perform([saliency])) != nil }), let objs = saliency.results?.first?.salientObjects, let first = objs.first {
            let u = objs.dropFirst().reduce(first.boundingBox) { $0.union($1.boundingBox) }
            ctx.saliencyBox = [u.minX, u.minY, u.width, u.height].map { Double($0) }
        }
        var failure: Error?
        let performed = timed("visionPerson") { () -> Bool in
            do { try handler.perform([person]); return true } catch { failure = error; return false }
        }
        guard performed else {
            ctx.personMaskDiag = .init(status: .requestFailed, error: failure.map { e in
                let n = e as NSError; return "\(n.domain) \(n.code)"   // domain + code only: no message text, no paths
            })
            return nil
        }
        guard let buf = person.results?.first?.pixelBuffer else {
            ctx.personMaskDiag = .init(status: .noResult)
            return nil
        }
        let (d, chosen) = pickPersonMask(balanced: buf) {
            let fast = VNGeneratePersonSegmentationRequest()
            fast.qualityLevel = .fast
            fast.outputPixelFormat = kCVPixelFormatType_OneComponent8
            let ok = timed("visionPersonFast") { (try? handler.perform([fast])) != nil }
            return ok ? fast.results?.first?.pixelBuffer : nil
        }
        ctx.personMaskDiag = d
        // Both levels empty: no person, no mask, so no skin protection / leak attenuation from it.
        if d.maskIsEmpty { return nil }
        // Vision's 8-bit values are coverage (0..255 = 0..1), not display-encoded grey: no colour management.
        return CIImage(cvPixelBuffer: chosen, options: [.colorSpace: NSNull()])
    }

    /// Balanced first; only when it has no pixel >= 128 is `fast` asked, and its mask is used if it has any. Roll 5FA70862
    /// (User ground truth, DD 60b): balanced found 1/8 people frames, `.fast` found 7/7 it ran on, 0 false positives. The fast buffer is smaller
    /// (about 192x256); every consumer rescales the mask to the image extent. Both empty: the balanced stats, `maskIsEmpty`.
    static func pickPersonMask(balanced buf: CVPixelBuffer, fast: () -> CVPixelBuffer?) -> (PersonMaskDiagnostics, CVPixelBuffer) {
        var d = PersonMaskDiagnostics(status: .ok)
        d.measure(buf)
        d.source = .balanced
        guard d.maskIsEmpty else { return (d, buf) }
        d.balancedMaxValue = d.maxValue; d.balancedPixelsAtLeast128 = d.pixelsAtLeast128
        guard let fbuf = fast() else { return (d, buf) }
        var fd = PersonMaskDiagnostics(status: .ok)
        fd.measure(fbuf)
        d.fastMaxValue = fd.maxValue; d.fastPixelsAtLeast128 = fd.pixelsAtLeast128
        guard !fd.maskIsEmpty else { return (d, buf) }
        fd.source = .fastFallback
        fd.balancedMaxValue = d.balancedMaxValue; fd.balancedPixelsAtLeast128 = d.balancedPixelsAtLeast128
        fd.fastMaxValue = d.fastMaxValue; fd.fastPixelsAtLeast128 = d.fastPixelsAtLeast128
        return (fd, fbuf)
    }
}

// MARK: - Optional Lab-gated skin colour correction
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

#endif
