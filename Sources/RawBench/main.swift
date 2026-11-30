import Foundation
import RawCore

#if canImport(CoreImage)
import CoreImage

let usage = """
raw-bench — CIRAWFilter spike CLI

  raw-bench info <raw>...                         decoder versions, per-file defaults, support flags
  raw-bench analyze <raw>...                      scene context (light stats, headroom, Vision) + auto decisions
  raw-bench border <raw|jpg|heic>... [--template classic_scan|aged_paper|film_negative|instant_print|all] [--stock ID]
                   [--seed N] [--size M] [--paper #RRGGBB] [--texture 0..1] [--frame-number N] [--roll ID --frames N] [--long-edge N] [--out DIR]
                   [--share 4x5,1x1,9x16] [--share-bg light|dark|white|#hex] [--share-width N]   Instagram share canvases
                   film border after development (RAW: auto develop, optional stock; image: used as developed)
  raw-bench render <raw> [--mode appleDefault|explicit|sceneLinear|auto] [--look NAME|path.cube]
                   [--intensity 0..1] [--format heic10|png16|jpeg] [--scale 0..1] [--out FILE]
                   [--adaptive-grain-alpha A] [--adaptive-grain-map 128|192|256] [--grain-sigma50 S]
  raw-bench compare <raw> [--mode ...] [--look ...] [--long-edge N] [--native]   metrics + ΔE00 vs appleDefault; --native adds
                   edge overshoot / HF ratio / flat texture on native-pixel crops (centre 1024² + 4 tiles)
  raw-bench bench <dir>... --out <dir> [--manifest corpus.json] [--long-edge N] [--full] [--crops] [--native [--native-stock NAME|none]]
  raw-bench pairs <dir>... --out <dir> [--long-edge N]   device captures (<dir>/*/capture.dng + apple.heic): vs the camera HEIC
  raw-bench chart <raw> --corners x1,y1,x2,y2,x3,y3,x4,y4 [--model KEY] [--reference sheet.txt] [--calibration-out models.json] [--out chart.json]
                   ColorChecker Classic: corners = centres of dark skin (top-left), bluish green (top-right), black (bottom-right),
                   white (bottom-left), normalised 0..1 from the image's top-left. Fits the model's CCM, re-decodes to verify.
  raw-bench guard <dir>... [--long-edge N]        qualityGuard dry run: how often it fires per RR roll stock
  raw-bench scenescores <dir>...                  lookIntensityOffset old (hard thresholds) vs new (smooth scores) per file (+ <dir>/*/capture.dng)
  raw-bench gate3 <chart.json> <chart.json>...    Gate 3: ΔE00 between models' corrected charts (pass: mean < 2)
  raw-bench looks <raw|dir>... --out <dir> [--looks a,b] [--long-edge N] [--manifest corpus.json]   film-look set: base once, every look, metrics (look review tool)
  raw-bench lut <in.cube|in.mrlut> --out <out.cube|out.mrlut>   convert LUTs (MoodRoll .mrlut packed format), print round-trip error
  raw-bench storage <raw>... [--stock NAME] [--out <dir>]   base render stored as HEIC10/PNG16/TIFF16/EXR/JPEG: size and ΔE00 vs in-memory
  raw-bench grain-proof --out <dir>               order-B grain: RMS at L = 0.5 vs sigma50 for the 14 stocks, curve, size independence
  common options: --crop x,y,w,h (normalized top-left output crop, v2 stage 4)
                  --roll-id ID --frame N --frames COUNT (light leak)   --plugins none|highlightRecovery,cameraMatch,vignette   --calibration models.json

Looks: \(BuiltInLook.allCases.map(\.rawValue).joined(separator: ", ")) or a .cube path.
Stocks (--stock, look + grain/halation/vignette): \(FilmStock.all.map { "\($0.name) (\($0.summary))" }.joined(separator: "; "))
"""

struct Args {
    var positional: [String] = []
    var options: [String: String] = [:]
    var flags: Set<String> = []
    init(_ argv: [String]) {
        var i = 0
        while i < argv.count {
            let a = argv[i]
            if a.hasPrefix("--") {
                let key = String(a.dropFirst(2))
                if i + 1 < argv.count, !argv[i + 1].hasPrefix("--") { options[key] = argv[i + 1]; i += 1 } else { flags.insert(key) }
            } else { positional.append(a) }
            i += 1
        }
    }
}

var dev = Developer()
let decoder = dev.decoder
let renderer = dev.renderer
let rawExtensions: Set<String> = ["dng", "cr2", "cr3", "nef", "arw", "raf", "orf", "rw2"]

func log(_ s: String) { FileHandle.standardError.write(Data((s + "\n").utf8)) }

struct Variant {
    var name: String
    var settings: RenderSettings
    var auto: Bool
}

func variant(from a: Args) throws -> Variant {
    let modeName = a.options["mode"] ?? "appleDefault"
    let auto = modeName == "auto"
    var s = RenderSettings(mode: auto ? .explicit : (RenderSettings.Mode(rawValue: modeName) ?? .appleDefault))
    s.decoderVersion = a.options["decoder"]
    s.stock = a.options["stock"]
    if let lookName = a.options["look"], FilmStock.named(lookName) != nil {
        s.stock = lookName
    } else {
        s.look = a.options["look"]
    }
    if let i = a.options["intensity"], let f = Float(i) { s.lookIntensity = f }
    if let sigmaText = a.options["grain-sigma50"] {
        guard let sigma = Double(sigmaText), sigma.isFinite, (0...16).contains(sigma) else {
            throw RawCoreError.invalidSettings("--grain-sigma50 needs a finite number in 0...16")
        }
        s.rawBenchGrainSigma50Override = sigma
    }
    let adaptiveAlpha = a.options["adaptive-grain-alpha"].flatMap(Float.init)
    if a.options["adaptive-grain-alpha"] != nil && adaptiveAlpha == nil {
        throw RawCoreError.invalidSettings("--adaptive-grain-alpha needs a finite number")
    }
    if let mapText = a.options["adaptive-grain-map"] {
        guard let alpha = adaptiveAlpha, alpha > 0 else {
            throw RawCoreError.invalidSettings("--adaptive-grain-map requires --adaptive-grain-alpha A with A > 0")
        }
        guard let map = Int(mapText), AdaptiveGrainPrototype.allowedMapLongEdges.contains(map) else {
            throw RawCoreError.invalidSettings("--adaptive-grain-map must be 128, 192, or 256")
        }
        s.adaptiveGrainPrototype = AdaptiveGrainPrototype(mapLongEdge: map, alpha: alpha)
    } else if let alpha = adaptiveAlpha {
        s.adaptiveGrainPrototype = AdaptiveGrainPrototype(alpha: alpha)
    }
    try s.validate()
    // Roll position for per-frame effects (light leak): --roll-id ID --frame N --frames COUNT
    s.cameraReference = a.options["camera-reference"]   // camera HEIC of the same press (cameraMatch)
    s.rollID = a.options["roll-id"]
    s.rollFrameIndex = a.options["frame"].flatMap(Int.init)
    s.rollFrameCount = a.options["frames"].flatMap(Int.init)
    // Pipeline v2 stage 4: --crop x,y,w,h (normalized, top-left) = RenderSettings.outputCrop
    if let c = a.options["crop"] {
        let v = c.split(separator: ",").compactMap { Double($0) }
        if v.count == 4 { s.outputCrop = OutputCrop(x: v[0], y: v[1], width: v[2], height: v[3]) }
        else { log("--crop needs x,y,w,h (normalized, top-left): ignored") }
    }
    // Pipeline v2 stage 1: --exposure-model v2 (= RenderSettings.exposureModel .v2Normalizer; default legacy)
    if let m = a.options["exposure-model"] {
        if m == "v2" || m == "v2Normalizer" { s.exposureModel = .v2Normalizer }
        else if m != "legacy" { log("--exposure-model needs legacy | v2: ignored") }
    }
    return Variant(name: modeName, settings: s, auto: auto)
}

// MARK: corpus manifest

struct CorpusEntry: Codable {
    var id: String
    var file: String
    var location: String?
    var category: String
    var condition: String
    var split: String
    var provenance: String
    var camera: String?
    var author: String
    var source: String
    var license: String
}
struct CorpusManifest: Codable { var files: [CorpusEntry] }

// MARK: bench

struct VariantResult: Codable {
    var name: String
    var deltaE00Mean: Double
    var deltaE00MeanUnclipped: Double
    var deltaE00P95: Double
    var ringOnReferenceMask: Double?
    var brightMeanY: Double?
    var brightLocalContrast: Double?
    var metrics: ImageMetrics
    var skinDeltaE: Double? = nil
    var nonSkinDeltaE: Double? = nil
    var seconds: Double
    var recipe: DecodeRecipe
    var context: SceneContext?
}

struct Gates: Codable {
    var gate1: Bool
    var gate2: Bool
    var gate2Reasons: [String]
    var gate2Core: Bool
    var gate2CoreReasons: [String]
}

struct FileResult: Codable {
    var file: String
    var corpus: CorpusEntry?
    var camera: String?
    var iso: Double?
    var analysisSize: [Int]
    var reference: ImageMetrics?
    var variants: [VariantResult]
    var gates: Gates?
    var error: String?
    /// Scene-linear median log2 luminance (SceneContext.logP50): the input of the dark-scene rule, printed so its
    /// threshold can be set from tuning files only.
    var sceneMedianStops: Double? = nil
    /// Native-resolution sharpness (bench --native).
    var native: NativeResult? = nil
}

func gates(_ vs: [VariantResult]) -> Gates? {
    guard let ref = vs.first(where: { $0.name == "appleDefault" }), let exp = vs.first(where: { $0.name == "explicit" }),
          let auto = vs.first(where: { $0.name == "auto" }) else { return nil }
    var why: [String] = []
    if auto.deltaE00MeanUnclipped > 3 { why.append(String(format: "ΔE unclipped %.2f > 3", auto.deltaE00MeanUnclipped)) }
    if auto.metrics.blackP1 > ref.metrics.blackP1 + 0.002 { why.append(String(format: "black p1 raised %.4f -> %.4f", ref.metrics.blackP1, auto.metrics.blackP1)) }
    if let a = auto.ringOnReferenceMask, let r = ref.metrics.highlightRingMeanY, a > r + 0.01 {
        why.append(String(format: "halo ring (reference mask) brighter %.3f -> %.3f", r, a))
    }
    var coreWhy: [String] = []
    if let core = vs.first(where: { $0.name == "auto core" }) {
        if core.deltaE00MeanUnclipped > 3 { coreWhy.append(String(format: "core ΔE unclipped %.2f > 3", core.deltaE00MeanUnclipped)) }
        if core.metrics.blackP1 > ref.metrics.blackP1 + 0.002 { coreWhy.append("core black p1 raised") }
        if let a = core.ringOnReferenceMask, let r = ref.metrics.highlightRingMeanY, a > r + 0.01 { coreWhy.append("core halo ring brighter") }
    }
    return Gates(gate1: exp.deltaE00Mean < 0.5, gate2: why.isEmpty, gate2Reasons: why, gate2Core: coreWhy.isEmpty, gate2CoreReasons: coreWhy)
}

/// Writes an image with its recipe embedded and a sidecar .recipe.json next to it (AGENTS.md rule 1).
func save(_ image: CIImage, recipe: DecodeRecipe, name: String, outDir: URL, format: Renderer.Format = .jpeg, quality: Double = 0.92) throws -> Int {
    let ext = format == .heic10 ? "heic" : (format == .png16 ? "png" : "jpg")
    let data = try renderer.export(image, format: format, quality: quality, recipe: recipe)
    try data.write(to: outDir.appendingPathComponent("\(name).\(ext)"))
    try recipe.prettyJSON().write(to: outDir.appendingPathComponent("\(name).recipe.json"), atomically: true, encoding: .utf8)
    return data.count
}

func benchFile(_ url: URL, entry: CorpusEntry?, outDir: URL, longEdge: Int, full: Bool, crops: Bool, native: Bool = false, nativeStock: String? = "warm400") throws -> FileResult {
    let stem = url.deletingPathExtension().lastPathComponent
    let scale = try decoder.scaleFactor(url: url, longEdge: longEdge)
    let analysis = try dev.analyze(url: url)
    var core = RenderSettings(mode: .explicit)
    core.plugins = []
    var variants: [Variant] = [
        Variant(name: "explicit", settings: .explicit, auto: false),
        Variant(name: "sceneLinear", settings: .sceneLinear, auto: false),
        Variant(name: "auto", settings: .explicit, auto: true),
        Variant(name: "auto core", settings: core, auto: true),   // roadmap core, every plugin unplugged
    ] + FilmStock.all.map { stock in
        var st = RenderSettings(mode: .explicit)
        st.stock = stock.name
        return Variant(name: "auto+\(stock.name)", settings: st, auto: true)
    }
    let hasPeople = (analysis.context.personFraction ?? 0) >= DecisionEngine.Threshold.personFraction
        || (analysis.context.largestFaceArea ?? 0) >= DecisionEngine.Threshold.faceArea
    if hasPeople {
        var st = RenderSettings(mode: .explicit)
        st.stock = "warm400"; st.skinProtection = 0
        variants.append(Variant(name: "auto+warm400 noSkin", settings: st, auto: true))
    }
    var t0 = Date()
    let ref = try dev.develop(url: url, settings: .appleDefault, auto: false, scaleFactor: scale)
    let refSeconds = Date().timeIntervalSince(t0)
    var renders: [(Variant, Developer.Output, Double)] = []
    for v in variants {
        t0 = Date()
        let o = try dev.develop(url: url, settings: v.settings, auto: v.auto, scaleFactor: scale, analysis: analysis)
        renders.append((v, o, Date().timeIntervalSince(t0) + (v.auto ? analysis.seconds : 0)))
    }
    let all = [ref.image] + renders.map(\.1.image)
    let w = all.map { Int($0.extent.integral.width) }.min()!, h = all.map { Int($0.extent.integral.height) }.min()!
    let refLin = try renderer.linearImage(ref.image, size: (w, h))
    let refMetrics = ImageMetrics.measure(refLin)
    _ = try save(ref.image, recipe: ref.recipe, name: "\(stem)__appleDefault", outDir: outDir)

    // Person mask at bench size: skin ΔE = how much a look changes people (vs the auto base render).
    var skinMask: [Bool]?
    if hasPeople, let m = analysis.personMask {
        let e = ref.image.extent, me = m.extent
        let scaled = m.transformed(by: CGAffineTransform(translationX: -me.minX, y: -me.minY))
            .transformed(by: CGAffineTransform(scaleX: e.width / me.width, y: e.height / me.height))
            .transformed(by: CGAffineTransform(translationX: e.minX, y: e.minY)).cropped(to: e)
        let lin = try renderer.linearImage(scaled, size: (w, h))
        skinMask = (0..<(w * h)).map { lin.pixels[$0 * 3] > 0.25 }
    }
    let autoLin = try renderer.linearImage(renders.first { $0.0.name == "auto" }!.1.image, size: (w, h))

    var results = [VariantResult(name: "appleDefault", deltaE00Mean: 0, deltaE00MeanUnclipped: 0, deltaE00P95: 0,
                                 ringOnReferenceMask: refMetrics.highlightRingMeanY, brightMeanY: nil, brightLocalContrast: nil,
                                 metrics: refMetrics, seconds: refSeconds, recipe: ref.recipe, context: nil)]
    for (v, o, secs) in renders {
        let cand = try renderer.linearImage(o.image, size: (w, h))
        let cmp = try ComparisonMetrics.compare(candidate: cand, reference: refLin)
        _ = try save(o.image, recipe: o.recipe, name: "\(stem)__\(v.name.replacingOccurrences(of: "+", with: "_").replacingOccurrences(of: " ", with: "_"))", outDir: outDir)
        var r = VariantResult(name: v.name, deltaE00Mean: cmp.deltaE00Mean, deltaE00MeanUnclipped: cmp.deltaE00MeanUnclipped,
                              deltaE00P95: cmp.deltaE00P95, ringOnReferenceMask: cmp.candidateRingOnReferenceMask,
                              brightMeanY: cmp.brightMeanYCandidate, brightLocalContrast: cmp.brightLocalContrastCandidate,
                              metrics: cmp.candidate, seconds: secs, recipe: o.recipe, context: o.context)
        if let skinMask, v.name.hasPrefix("auto+") {
            let vsAuto = try ComparisonMetrics.compare(candidate: cand, reference: autoLin, mask: skinMask)
            r.skinDeltaE = vsAuto.deltaE00MeanMasked
            r.nonSkinDeltaE = vsAuto.deltaE00MeanOutsideMask
        }
        results.append(r)
    }
    if let firstCmp = try? ComparisonMetrics.compare(candidate: refLin, reference: refLin) {
        results[0].brightMeanY = firstCmp.brightMeanYReference
        results[0].brightLocalContrast = firstCmp.brightLocalContrastReference
    }
    // 100 % crops (full resolution, centre 640 x 640) to judge grain and halation at real pixel size.
    if crops {
        for v in [Variant(name: "appleDefault", settings: .appleDefault, auto: false)] + variants.filter({ ["auto+warm400", "auto+night800"].contains($0.name) }) {
            let o = try dev.develop(url: url, settings: v.settings, auto: v.auto, scaleFactor: 1, analysis: analysis)
            let e = o.image.extent
            let rect = CGRect(x: e.midX - 320, y: e.midY - 320, width: 640, height: 640)
            let crop = o.image.cropped(to: rect)
            var rec = o.recipe
            rec.decisions.append("bench crop: 640x640 at (\(Int(rect.minX)), \(Int(rect.minY))) of the full-resolution render")
            _ = try save(crop, recipe: rec, name: "\(stem)__crop100__\(v.name.replacingOccurrences(of: "+", with: "_"))", outDir: outDir, quality: 0.9)
        }
    }
    if full {
        for v in [Variant(name: "appleDefault", settings: .appleDefault, auto: false), variants.first(where: { $0.name == "auto+warm400" })!] {
            let t = Date()
            let o = try dev.develop(url: url, settings: v.settings, auto: v.auto, scaleFactor: 1, analysis: analysis)
            let bytes = try save(o.image, recipe: o.recipe, name: "\(stem)__\(v.name.replacingOccurrences(of: "+", with: "_"))__full", outDir: outDir, format: .heic10)
            log(String(format: "  full-res %@ HEIC10: %.2fs, %.1f MB", v.name, Date().timeIntervalSince(t), Double(bytes) / 1e6))
        }
    }
    var nativeResult: NativeResult?
    if native { nativeResult = try nativeSharpness(url, variants: nativeVariants(stockName: nativeStock), analysis: analysis) }
    return FileResult(file: url.lastPathComponent, corpus: entry, camera: ref.recipe.camera, iso: ref.recipe.iso, analysisSize: [w, h],
                      reference: refMetrics, variants: results, gates: gates(results), error: nil,
                      sceneMedianStops: analysis.context.logP50, native: nativeResult)
}

func f2(_ v: Double?) -> String { v.map { String(format: "%.2f", $0) } ?? "–" }

func markdown(_ files: [FileResult]) -> String {
    var md = "# raw-bench summary\n\n"
    md += "Reference = Apple's default CIRAWFilter decode of the same file (pixel-aligned). Metrics: docs/METRICS.md.\n"
    md += "OS: \(ProcessInfo.processInfo.operatingSystemVersionString)\n\n"
    md += "## Gates\n\n| id | file | category | split | camera | scene median (stops) | Gate 1 | Gate 2 (auto) | Gate 2 (core) | auto decisions |\n|---|---|---|---|---|---|---|---|---|---|\n"
    for f in files {
        let c = f.corpus
        // Gate 1 compares at different decoder versions when DecoderPolicy pins another version than Apple's default
        // (kept on purpose, user 2026-11-09): say so, so a version difference is not read as lost decoder control.
        let vRef = f.variants.first(where: { $0.name == "appleDefault" })?.recipe.decoderVersion
        let vExp = f.variants.first(where: { $0.name == "explicit" })?.recipe.decoderVersion
        let versionNote = (vRef != nil && vExp != nil && vRef != vExp) ? " (policy \(vExp!) ≠ Apple default \(vRef!))" : ""
        let g1 = f.gates.map { ($0.gate1 ? "PASS" : "FAIL") + versionNote } ?? (f.error == nil ? "–" : "ERROR")
        let g2 = f.gates.map { $0.gate2 ? "PASS" : "FAIL: " + $0.gate2Reasons.joined(separator: "; ") } ?? (f.error ?? "–")
        let dec = f.variants.first(where: { $0.name == "auto" })?.recipe.decisions.joined(separator: "; ") ?? ""
        let g2c = f.gates.map { $0.gate2Core ? "PASS" : "FAIL: " + $0.gate2CoreReasons.joined(separator: "; ") } ?? "–"
        md += "| \(c?.id ?? "") | \(f.file) | \(c?.category ?? "") | \(c?.split ?? "") | \(f.camera ?? "?") | \(f2(f.sceneMedianStops)) | \(g1) | \(g2) | \(g2c) | \(dec) |\n"
    }
    md += "\n"
    for f in files {
        md += "## \(f.corpus?.id ?? "") \(f.file) — \(f.camera ?? "?")" + (f.iso.map { ", ISO \(Int($0))" } ?? "") + "\n\n"
        if let c = f.corpus { md += "\(c.category) · \(c.condition) · split **\(c.split)** · \(c.provenance) · \(c.author), \(c.license)\n\n" }
        if let e = f.error { md += "**ERROR:** \(e)\n\n"; continue }
        if let r = f.variants.first?.recipe {
            md += "decoder `\(r.decoderVersion)` (supported: \(r.supportedDecoderVersions.joined(separator: ", "))), native \(r.nativeSize[0])x\(r.nativeSize[1]), analysis \(f.analysisSize[0])x\(f.analysisSize[1])\n\n"
        }
        md += "| variant | ΔE00 mean | ΔE00 unclipped | ΔE00 p95 | black p1 | mean Y | clipped % | local contrast | halo ring Y (own / ref mask) | bright Y | bright LC | chroma | s |\n"
        md += "|---|---|---|---|---|---|---|---|---|---|---|---|---|\n"
        for v in f.variants {
            let m = v.metrics
            md += String(format: "| %@ | %.2f | %.2f | %.2f | %.4f | %.3f | %.2f | %.3f | %@ | %@ | %@ | %.1f | %.2f |\n",
                         v.name, v.deltaE00Mean, v.deltaE00MeanUnclipped, v.deltaE00P95, m.blackP1, m.meanY, m.clippedFraction * 100,
                         m.localContrast, f2(m.highlightRingMeanY) + " / " + f2(v.ringOnReferenceMask),
                         v.brightMeanY.map { String(format: "%.3f", $0) } ?? "–", v.brightLocalContrast.map { String(format: "%.3f", $0) } ?? "–", m.meanChroma, v.seconds)
        }
        if let n = f.native { md += "\n" + nativeMarkdown(n) }
        let skin = f.variants.filter { $0.skinDeltaE != nil }
        if !skin.isEmpty {
            md += "\nlook change on people vs elsewhere (ΔE00 vs auto base, Vision person mask): "
            md += skin.map { String(format: "%@ skin %.2f / rest %.2f", $0.name, $0.skinDeltaE!, $0.nonSkinDeltaE ?? 0) }.joined(separator: "; ") + "\n"
        }
        if let c = f.variants.first(where: { $0.name == "auto" })?.context {
            md += String(format: "\ncontext: DR %.1f stops (p1 %.2f, p50 %.2f, p99.9 %@), sensor clipped %.2f%%, Apple-decode clipped %@%%, camera-HEIC clipped %@%%, EDR headroom %@x, faces %@",
                         c.dynamicRangeStops, c.logP1, c.logP50, f2(c.logP999), c.clippedFraction * 100,
                         f2(c.appleDecodeClippedFraction.map { $0 * 100 }), f2(c.displayClippedFraction.map { $0 * 100 }), f2(c.edrHeadroom), c.faceCount.map(String.init) ?? "n/a")
            md += String(format: ", people %@%%, saliency %@, CCT %@ K", f2(c.personFraction.map { $0 * 100 }),
                         c.saliencyBox.map { $0.map { String(format: "%.2f", $0) }.joined(separator: ",") } ?? "–", f2(c.cct))
            if let l = c.labels, !l.isEmpty {
                md += ", labels " + l.sorted { $0.value > $1.value }.prefix(5).map { String(format: "%@ %.2f", $0.key, $0.value) }.joined(separator: ", ")
            }
            md += "\n"
        }
        md += "\n"
    }
    return md
}

/// Device pairs: our renders vs the camera's own HEIC from the same press (CaptureKit output folders).
func midEV(_ a: LinearImage, vs b: LinearImage) -> Double {
    let ya = a.pixelsLuminanceUnclamped().sorted(), yb = b.pixelsLuminanceUnclamped().sorted()
    var d: [Double] = []
    for q in stride(from: 0.30, through: 0.701, by: 0.05) {
        let i = Int(q * Double(ya.count - 1)), j = Int(q * Double(yb.count - 1))
        if ya[i] > 1e-4, yb[j] > 1e-4 { d.append(log2(Double(ya[i]) / Double(yb[j]))) }
    }
    d.sort()
    return d.isEmpty ? 0 : d[d.count / 2]
}

func benchPairs(_ dirs: [String], outDir: URL, longEdge: Int) throws -> String {
    var md = "# Device pairs: renders vs the camera HEIC (same shutter press)\n\n"
    md += "Reference = `apple.heic` (Apple's camera pipeline). mid EV = render minus HEIC on mid-tone quantiles (alignment-free); "
    md += "ΔE00 assumes the two images are pixel-aligned (same press, same size).\n\n"
    var folders: [URL] = []
    for d in dirs {
        let base = URL(fileURLWithPath: d)
        for n in ((try? FileManager.default.contentsOfDirectory(atPath: d)) ?? []).sorted() {
            let f = base.appendingPathComponent(n)
            if FileManager.default.fileExists(atPath: f.appendingPathComponent("capture.dng").path),
               FileManager.default.fileExists(atPath: f.appendingPathComponent("apple.heic").path) { folders.append(f) }
        }
    }
    for f in folders {
        let name = f.lastPathComponent
        log("pair \(name)")
        let dng = f.appendingPathComponent("capture.dng"), heicPath = f.appendingPathComponent("apple.heic").path
        guard let heic = CIImage(contentsOf: URL(fileURLWithPath: heicPath), options: [.applyOrientationProperty: true]) else {
            md += "## \(name)\n\napple.heic unreadable\n\n"; continue
        }
        let scale = try decoder.scaleFactor(url: dng, longEdge: longEdge)
        let an = try dev.analyze(url: dng)
        var core = RenderSettings(mode: .explicit); core.plugins = []
        var noMatch = RenderSettings(mode: .explicit); noMatch.plugins = ["highlightRecovery", "vignette"]
        var match = RenderSettings(mode: .explicit); match.cameraReference = heicPath
        var matchStock = match; matchStock.stock = "PRESET_26_CPM35"
        let variants: [(String, RenderSettings, Bool)] = [("appleDefault", .appleDefault, false), ("auto core", core, true),
            ("auto (no cameraMatch)", noMatch, true), ("auto+cameraMatch", match, true), ("auto+cameraMatch+PRESET_26_CPM35", matchStock, true)]
        var outs: [(String, Developer.Output)] = []
        for (n, st, auto) in variants { outs.append((n, try dev.develop(url: dng, settings: st, auto: auto, scaleFactor: scale, analysis: an))) }
        let e = outs[0].1.image.extent
        let hs = CameraMatchPlugin.small(heic, longEdge: max(e.width, e.height))
        let w = Int(min(hs.extent.width, outs.map { $0.1.image.extent.width }.min()!)), h = Int(min(hs.extent.height, outs.map { $0.1.image.extent.height }.min()!))
        let refLin = try renderer.linearImage(hs, size: (w, h))
        let refM = ImageMetrics.measure(refLin)
        _ = try save(hs, recipe: outs[0].1.recipe, name: "pair_\(name)__camera_heic", outDir: outDir)
        md += "## \(name) — \(outs[0].1.recipe.camera ?? "?"), ISO \(outs[0].1.recipe.iso.map { String(Int($0)) } ?? "?")\n\n"
        md += "| variant | mid EV vs HEIC | ΔE00 mean vs HEIC | ΔE00 p95 | clipped % | black p1 | mean Y |\n|---|---|---|---|---|---|---|\n"
        md += String(format: "| camera HEIC | 0.00 | 0.00 | 0.00 | %.2f | %.4f | %.3f |\n", refM.clippedFraction * 100, refM.blackP1, refM.meanY)
        for (n, o) in outs {
            let lin = try renderer.linearImage(o.image, size: (w, h))
            let cmp = try ComparisonMetrics.compare(candidate: lin, reference: refLin)
            md += String(format: "| %@ | %+.2f | %.2f | %.2f | %.2f | %.4f | %.3f |\n", n, midEV(lin, vs: refLin), cmp.deltaE00Mean, cmp.deltaE00P95,
                         cmp.candidate.clippedFraction * 100, cmp.candidate.blackP1, cmp.candidate.meanY)
            _ = try save(o.image, recipe: o.recipe, name: "pair_\(name)__\(n.replacingOccurrences(of: "+", with: "_").replacingOccurrences(of: " ", with: "_").replacingOccurrences(of: "(", with: "").replacingOccurrences(of: ")", with: ""))", outDir: outDir)
        }
        let dec = outs.first { $0.0 == "auto+cameraMatch" }!.1.recipe.decisions.filter { $0.hasPrefix("[cameraMatch]") }
        md += "\ncameraMatch: " + dec.joined(separator: "; ") + "\n\n"
    }
    return md
}

/// Gate 3 tooling: chart → CCM (verified by re-decoding with it) → calibration entry + chart file.
func chartCommand(_ url: URL, corners: ColorChecker.Corners, model: String?, referencePath: String?, calibrationOut: String?, out: String?) throws -> ChartMeasurement {
    var refLab = ColorChecker.referenceLabD50
    if let referencePath {
        guard let r = ColorChecker.parseReference(try String(contentsOfFile: referencePath, encoding: .utf8)) else {
            throw RawCoreError.invalidSettings("--reference \(referencePath): need exactly 24 'L a b' (D50) lines in chart order")
        }
        refLab = r
    }
    let scale = try decoder.scaleFactor(url: url, longEdge: 2048)
    let version = DecoderPolicy.pick(supported: try decoder.info(url: url).supported)
    func measure(_ ccm: [Float]?) throws -> [SIMD3<Double>] {
        var st = RenderSettings(mode: .sceneLinear, decoderVersion: version)
        st.ccm = ccm
        let o = try decoder.decode(url: url, settings: st, scaleFactor: scale)
        return ColorChecker.sample(try renderer.linearImage(o.image), corners: corners)
    }
    let measured = try measure(nil)
    guard let fit = ColorChecker.fit(measured: measured, reference: refLab.map(ColorChecker.referenceLinearP3)) else { throw RawCoreError.invalidSettings("chart fit failed: check --corners (patches not found)") }
    let corrected = try measure(fit.ccm.map(Float.init))
    let ref = refLab.map(ColorChecker.referenceLinearP3).map(ColorChecker.labD65)
    let verified = (0..<24).map { ColorChecker.deltaE(ColorChecker.labD65(corrected[$0] * fit.exposureScale), ref[$0]) }
    let calKey = try dev.calibrationKey(url)
    let fileKey = calKey.models.first
    let key = model ?? fileKey ?? url.lastPathComponent
    let m = ChartMeasurement(model: key, rawKind: nil, file: url.lastPathComponent, corners: corners, measured: measured,
                             corrected: corrected, fit: fit, verifiedDeltaE: verified,
                             referenceLab: referencePath == nil ? nil : refLab, referenceSource: referencePath.map { URL(fileURLWithPath: $0).lastPathComponent })
    var md = "# ColorChecker \(url.lastPathComponent) → model `\(key)`\n\n"
    md += "reference: " + (referencePath.map { "`\(URL(fileURLWithPath: $0).lastPathComponent)` (--reference)" } ?? "built-in X-Rite post-2014 table") + "\n\n"
    md += String(format: "exposure scale %.3f (%.2f EV) · ΔE00 vs reference: before %.2f, fitted %.2f (max %.2f), **re-decoded with the CCM %.2f (max %.2f)**\n\n",
                 fit.exposureScale, log2(fit.exposureScale), fit.meanBefore, fit.meanAfter, fit.maxAfter,
                 verified.reduce(0, +) / 24, verified.max() ?? 0)
    md += "CCM (rows): " + (0..<3).map { r in (0..<3).map { String(format: "%.4f", fit.ccm[r * 3 + $0]) }.joined(separator: " ") }.joined(separator: " | ") + "\n\n"
    md += "| # | patch | measured (lin P3) | ΔE before | ΔE re-decoded |\n|---|---|---|---|---|\n"
    for i in 0..<24 {
        let p = measured[i]
        md += String(format: "| %d | %@ | %.3f %.3f %.3f%@ | %.2f | %.2f |\n", i + 1, ColorChecker.names[i], p.x, p.y, p.z, p.max() >= 0.98 ? " (clipped)" : "",
                     fit.deltaEBefore[i], verified[i])
    }
    print(md)
    if let out { try m.prettyJSON().write(to: URL(fileURLWithPath: out), atomically: true, encoding: .utf8) }
    if let calibrationOut {
        let u = URL(fileURLWithPath: calibrationOut)
        var table = (try? CalibrationTable.load(u)) ?? .empty
        // v2 key: model + lens + RAW format of this file (develop needs all three to match exactly).
        if calKey.lens == nil || calKey.rawFormat == nil { log("warning: file lens or RAW format unknown: develop will never use this entry") }
        table.models.removeAll { $0.model == key && $0.lens == calKey.lens && $0.rawFormat == calKey.rawFormat?.rawValue }
        table.models.append(ModelCalibration(model: key, lens: calKey.lens, rawFormat: calKey.rawFormat?.rawValue, ccm: fit.ccm.map(Float.init), exposureOffsetEV: 0, version: "chart-\(ISO8601DateFormatter().string(from: Date()).prefix(10))",
                                             source: String(format: "ColorChecker Classic, %@, reference %@, ΔE00 re-decoded %.2f", url.lastPathComponent,
                                                            referencePath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "built-in", verified.reduce(0, +) / 24)))
        try table.prettyJSON().write(to: u, atomically: true, encoding: .utf8)
        log("calibration entry \(key) written to \(calibrationOut)")
    }
    return m
}

func gate3Command(_ paths: [String]) throws -> Bool {
    let charts = try paths.map { try JSONDecoder().decode(ChartMeasurement.self, from: Data(contentsOf: URL(fileURLWithPath: $0))) }
    var pass = true
    print("# Gate 3: cross-model ColorChecker ΔE00 after each model's CCM (pass: mean < 2)\n")
    for i in 0..<charts.count {
        for j in (i + 1)..<charts.count {
            let a = charts[i], b = charts[j]
            if a.referenceLab != b.referenceLab { print("note: \(a.model) and \(b.model) were fitted to different reference tables") }
            let rl = a.referenceLab ?? ColorChecker.referenceLabD50
            let d = ColorChecker.compare(a.corrected ?? a.measured, b.corrected ?? b.measured, referenceLab: rl)
            let raw = ColorChecker.compare(a.measured, b.measured, referenceLab: rl)
            let mean = d.reduce(0, +) / Double(d.count)
            pass = pass && mean < 2
            print(String(format: "%@ vs %@: before CCM mean %.2f (max %.2f) → after CCM mean %.2f (max %.2f, %@) %@",
                         a.model, b.model, raw.reduce(0, +) / Double(raw.count), raw.max() ?? 0, mean, d.max() ?? 0,
                         ColorChecker.names[d.firstIndex(of: d.max() ?? 0) ?? 0], mean < 2 ? "PASS" : "FAIL"))
        }
    }
    return pass
}

/// qualityGuard evidence: develop every RR roll stock on every file with the default plugins + qualityGuard and
/// report where the guard fires and at which strength. Nothing is saved.
func guardCommand(_ dirs: [String], longEdge: Int) throws -> String {
    var urls: [URL] = []
    for dir in dirs {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
        urls += names.filter { rawExtensions.contains(($0 as NSString).pathExtension.lowercased()) }.sorted().map { URL(fileURLWithPath: dir).appendingPathComponent($0) }
    }
    var md = "# qualityGuard dry run (RR roll stocks, default plugins + qualityGuard, long edge \(longEdge))\n\n"
    md += String(format: "Fires when the finish clips > +%.1f%% of pixels or moves the median > ±%.1f EV vs the frame before the look.\n\n",
                 QualityGuardPlugin.maxClipIncrease * 100, QualityGuardPlugin.maxExposureDriftEV)
    md += "| file | stock | guard | scene |\n|---|---|---|---|\n"
    var fired = 0, total = 0
    for url in urls {
        log("guard \(url.lastPathComponent)")
        let scale: Float, an: Developer.Analysis
        do { scale = try decoder.scaleFactor(url: url, longEdge: longEdge); an = try dev.analyze(url: url) } catch {
            md += "| \(url.lastPathComponent) | – | error: \(error) | |\n"; continue
        }
        for stock in RollStocks.stocks {
            var st = RenderSettings(mode: .explicit)
            st.stock = stock.name
            st.plugins = PluginRegistry.standard.defaultEnabled + ["qualityGuard"]
            let o: Developer.Output
            do { o = try dev.develop(url: url, settings: st, auto: true, scaleFactor: scale, analysis: an) } catch {
                md += "| \(url.lastPathComponent) | \(stock.name) | error: \(error) | |\n"; continue
            }
            total += 1
            if let g = o.recipe.decisions.first(where: { $0.hasPrefix("[qualityGuard]") }) {
                fired += 1
                md += "| \(url.lastPathComponent) | \(stock.name) | \(g.dropFirst(15)) | \(an.context.prediction.summary.dropFirst(7)) |\n"
            }
        }
    }
    md += "\n**Fired on \(fired) of \(total) renders.**\n"
    return md
}

/// The scene look-intensity offset before the smooth scores (RSP 0.3.0, hard thresholds), kept here only to compare.
func legacyLookIntensityOffset(_ c: SceneContext) -> Float {
    typealias T = DecisionEngine.Threshold
    var off: Float = 0
    if c.logP50 < T.darkMedianStops { off -= 0.10 }
    if let iso = c.iso, iso >= T.veryHighISO { off -= 0.05 }
    if (c.personFraction ?? 0) >= T.personFraction || (c.largestFaceArea ?? 0) >= T.faceArea {
        off -= 0.05
    } else if c.logP50 >= T.darkMedianStops,
              (c.labels ?? [:]).contains(where: { T.landscapeLabels.contains($0.key) && $0.value >= T.landscapeLabelConfidence }) {
        off += 0.05
    }
    return min(max(off, T.lookIntensityRange.lowerBound), T.lookIntensityRange.upperBound)
}

/// Raw files of a directory, plus `<dir>/*/capture.dng` (device bundles).
func rawFiles(in dirs: [String]) -> [URL] {
    var urls: [URL] = []
    for dir in dirs {
        let root = URL(fileURLWithPath: dir)
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).sorted()
        for n in names {
            let u = root.appendingPathComponent(n)
            if rawExtensions.contains((n as NSString).pathExtension.lowercased()) { urls.append(u) }
            else if FileManager.default.fileExists(atPath: u.appendingPathComponent("capture.dng").path) { urls.append(u.appendingPathComponent("capture.dng")) }
        }
    }
    return urls
}

/// Must-fix 2 (tech-lead review 2026-11-15): how much the smooth scores change `lookIntensityOffset` on every file,
/// old (hard thresholds) vs new, and the largest change of the applied look intensity per roll stock. Analysis only.
func sceneScoresCommand(_ dirs: [String]) throws -> String {
    var md = "# lookIntensityOffset: old (hard thresholds) vs new (smooth scores)\n\n"
    md += "| file | median | ISO | person % | face % | old | new | delta | scene |\n|---|---|---|---|---|---|---|---|---|\n"
    var rows: [(String, Float, Float)] = []
    for url in rawFiles(in: dirs) {
        let name = url.lastPathComponent == "capture.dng" ? url.deletingLastPathComponent().lastPathComponent + "/capture.dng" : url.lastPathComponent
        log("scenescores \(name)")
        let an: Developer.Analysis
        do { an = try dev.analyze(url: url) } catch { md += "| \(name) | error: \(error) | | | | | | | |\n"; continue }
        let c = an.context
        let old = legacyLookIntensityOffset(c), new = DecisionEngine.lookIntensityOffset(context: c).0
        rows.append((name, old, new))
        md += String(format: "| %@ | %.2f | %@ | %.1f | %.1f | %+.3f | %+.3f | %+.3f | %@ |\n", name, c.logP50, c.iso.map { String(Int($0)) } ?? "-",
                     (c.personFraction ?? 0) * 100, (c.largestFaceArea ?? 0) * 100, old, new, new - old, String(c.prediction.summary.dropFirst(7)))
    }
    let maxDelta = rows.map { abs($0.2 - $0.1) }.max() ?? 0
    md += String(format: "\n**%d files, max |delta| of the offset %.3f (changed on %d).**\n\n", rows.count, maxDelta, rows.filter { abs($0.2 - $0.1) > 0.0005 }.count)
    md += "| stock | base intensity | max |delta| of applied intensity | file |\n|---|---|---|---|\n"
    for stock in RollStocks.stocks {
        let mono = stock.lut().isMonochrome   // mono looks ignore the offset
        var best: (Float, String) = (0, "-")
        if !mono {
            for r in rows {
                let a = min(max(stock.lookIntensity + r.1, 0), 1), b = min(max(stock.lookIntensity + r.2, 0), 1)
                if abs(b - a) > best.0 { best = (abs(b - a), r.0) }
            }
        }
        md += String(format: "| %@ | %.2f | %.3f%@ | %@ |\n", stock.name, stock.lookIntensity, best.0, mono ? " (mono: offset ignored)" : "", best.1)
    }
    return md
}

func run() throws -> Int32 {
    let a = Args(Array(CommandLine.arguments.dropFirst()))
    guard let cmd = a.positional.first else { print(usage); return 2 }
    let rest = Array(a.positional.dropFirst())
    if let c = a.options["calibration"] { dev.calibration = try CalibrationTable.load(URL(fileURLWithPath: c)) }
    if let p = a.options["plugins"] {   // unplug from the CLI: --plugins none | id,id
        let ids = p == "none" ? [] : p.split(separator: ",").map(String.init)
        let known = Set(dev.plugins.available.map(\.id))
        if let bad = ids.first(where: { !known.contains($0) }) { throw RawCoreError.invalidSettings("unknown plugin \(bad)") }
        dev.plugins.defaultEnabled = ids
    }
    switch cmd {
    case "info":
        guard !rest.isEmpty else { print(usage); return 2 }
        for p in rest { print(try decoder.decode(url: URL(fileURLWithPath: p), settings: .appleDefault, scaleFactor: 0.1).recipe.prettyJSON()) }
        if let f = CIFilter(name: "CIToneMapHeadroom") { log("CIToneMapHeadroom inputs: \(f.inputKeys)") } else { log("CIToneMapHeadroom: not available") }
        log("plugins: " + dev.plugins.available.map { "\($0.id)\(dev.plugins.defaultEnabled.contains($0.id) ? " (on)" : " (off)"): \($0.summary)" }.joined(separator: "; "))
    case "analyze":
        for p in rest {
            let an = try dev.analyze(url: URL(fileURLWithPath: p))
            let d = DecisionEngine.decide(context: an.context, defaults: an.defaults, support: an.support)
            print(an.prettyJSON()); print(d.reasons.joined(separator: "\n"))
        }
    case "border":
        try borderCommand(rest, a)
    case "render":
        guard let p = rest.first else { print(usage); return 2 }
        let url = URL(fileURLWithPath: p)
        let v = try variant(from: a)
        if let mage = v.settings.adaptiveGrainPrototype {
            try mage.validate()
            guard mage.isEnabled else { throw RawCoreError.invalidSettings("--adaptive-grain-alpha must be > 0 when supplied") }
            log(String(format: "MAGE Candidate A: alpha %.3f, map %d px", mage.alpha, mage.mapLongEdge))
        }
        if let sigma = v.settings.rawBenchGrainSigma50Override {
            log(String(format: "RawBench stage-2 grain sigma50 override: %.2f", sigma))
        }
        let format = Renderer.Format(rawValue: a.options["format"] ?? "heic10") ?? .heic10
        let t = Date()
        let o = try dev.develop(url: url, settings: v.settings, auto: v.auto, scaleFactor: a.options["scale"].flatMap(Float.init) ?? 1)
        let ext = format == .heic10 ? "heic" : (format == .png16 ? "png" : "jpg")
        let outPath = a.options["out"] ?? url.deletingPathExtension().lastPathComponent + "__\(v.name).\(ext)"
        try renderer.export(o.image, format: format, recipe: o.recipe).write(to: URL(fileURLWithPath: outPath))
        try o.recipe.prettyJSON().write(toFile: outPath + ".recipe.json", atomically: true, encoding: .utf8)
        if let mage = o.recipe.settings.adaptiveGrainPrototype {
            log(String(format: "recipe MAGE Candidate A: alpha %.3f, map %d px", mage.alpha, mage.mapLongEdge))
        }
        log(String(format: "wrote %@ (%.2fs)", outPath, Date().timeIntervalSince(t)))
    case "compare":
        guard let p = rest.first else { print(usage); return 2 }
        let url = URL(fileURLWithPath: p)
        let scale = try decoder.scaleFactor(url: url, longEdge: a.options["long-edge"].flatMap(Int.init) ?? 1024)
        let ref = try dev.develop(url: url, settings: .appleDefault, auto: false, scaleFactor: scale)
        let v = try variant(from: a)
        let cand = try dev.develop(url: url, settings: v.settings, auto: v.auto, scaleFactor: scale)
        let w = min(Int(ref.image.extent.integral.width), Int(cand.image.extent.integral.width))
        let h = min(Int(ref.image.extent.integral.height), Int(cand.image.extent.integral.height))
        print(try ComparisonMetrics.compare(candidate: renderer.linearImage(cand.image, size: (w, h)), reference: renderer.linearImage(ref.image, size: (w, h))).prettyJSON())
        log("decisions: " + cand.recipe.decisions.joined(separator: "; "))
        if a.flags.contains("native") {
            let an = try dev.analyze(url: url)
            let n = try nativeSharpness(url, variants: [v], analysis: an)
            print(nativeMarkdown(n))
        }
    case "bench":
        guard !rest.isEmpty, let out = a.options["out"] else { print(usage); return 2 }
        let outDir = URL(fileURLWithPath: out)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        var manifest: [String: CorpusEntry] = [:]
        if let m = a.options["manifest"] {
            for e in try JSONDecoder().decode(CorpusManifest.self, from: Data(contentsOf: URL(fileURLWithPath: m))).files { manifest[e.file] = e }
        }
        var urls: [URL] = []
        for dir in rest {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
            urls += names.filter { rawExtensions.contains(($0 as NSString).pathExtension.lowercased()) }.sorted()
                .map { URL(fileURLWithPath: dir).appendingPathComponent($0) }
        }
        let longEdge = a.options["long-edge"].flatMap(Int.init) ?? 1024
        var results: [FileResult] = []
        for url in urls {
            log("bench \(url.lastPathComponent)")
            let entry = manifest[url.lastPathComponent]
            do { results.append(try benchFile(url, entry: entry, outDir: outDir, longEdge: longEdge, full: a.flags.contains("full"), crops: a.flags.contains("crops"),
                                                 native: a.flags.contains("native"), nativeStock: a.options["native-stock"].map { $0 == "none" ? nil : $0 } ?? "warm400")) } catch {
                log("  ERROR \(error)")
                results.append(FileResult(file: url.lastPathComponent, corpus: entry, camera: nil, iso: nil, analysisSize: [0, 0],
                                          reference: nil, variants: [], gates: nil, error: "\(error)"))
            }
        }
        try results.prettyJSON().write(to: outDir.appendingPathComponent("summary.json"), atomically: true, encoding: .utf8)
        let md = markdown(results)
        try md.write(to: outDir.appendingPathComponent("summary.md"), atomically: true, encoding: .utf8)
        print(md)
        // Unsupported RAW formats are reported, not fatal: the corpus is also a compatibility probe.
    case "chart":
        guard let f = rest.first, let c = a.options["corners"].flatMap(ColorChecker.Corners.init) else { print(usage); return 2 }
        _ = try chartCommand(URL(fileURLWithPath: f), corners: c, model: a.options["model"], referencePath: a.options["reference"], calibrationOut: a.options["calibration-out"], out: a.options["out"])
    case "gate3":
        guard rest.count >= 2 else { print(usage); return 2 }
        return try gate3Command(rest) ? 0 : 1
    case "guard":
        guard !rest.isEmpty else { print(usage); return 2 }
        print(try guardCommand(rest, longEdge: a.options["long-edge"].flatMap(Int.init) ?? 768))
    case "scenescores":
        guard !rest.isEmpty else { print(usage); return 2 }
        print(try sceneScoresCommand(rest))
    case "looks":
        guard !rest.isEmpty, let out = a.options["out"] else { print(usage); return 2 }
        let run = try looksCommand(rest, out: out, looks: a.options["looks"].map { $0.split(separator: ",").map(String.init) },
                                   longEdge: a.options["long-edge"].flatMap(Int.init) ?? 1600, manifest: a.options["manifest"],
                                   sceneIntensity: !a.flags.contains("no-scene-intensity"))
        log("wrote \(run.rows.count) renders to \(out)")
    case "lut":
        // Convert between .cube and .mrlut (MoodRoll's packed format) and report the round-trip error.
        guard let src = rest.first, let dst = a.options["out"] else { print(usage); return 2 }
        let lut = try CubeLUT.load(any: URL(fileURLWithPath: src))
        let outURL = URL(fileURLWithPath: dst)
        if outURL.pathExtension.lowercased() == LUTBinaryFormat.fileExtension {
            try LUTBinaryFormat.encode(lut).write(to: outURL)
        } else {
            try lut.cubeText(comments: ["converted by raw-bench lut"]).write(to: outURL, atomically: true, encoding: .utf8)
        }
        let back = try CubeLUT.load(any: outURL)
        let err = zip(lut.rgba, back.rgba).map { abs($0 - $1) }.max() ?? 0
        let bytes = (try? FileManager.default.attributesOfItem(atPath: dst)[.size] as? Int) ?? 0
        print(String(format: "%@ → %@: %d³, %d bytes, max round-trip error %.6f", src, dst, lut.size, bytes, err))
    case "storage":
        guard !rest.isEmpty else { print(usage); return 2 }
        print(try storageCommand(rest, stockName: a.options["stock"] ?? "slide100", out: a.options["out"]))
    case "grain-proof":
        guard let out = a.options["out"] else { print(usage); return 2 }
        print(try grainProofCommand(out: out))
    case "pairs":
        guard !rest.isEmpty, let out = a.options["out"] else { print(usage); return 2 }
        let outDir = URL(fileURLWithPath: out)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let md = try benchPairs(rest, outDir: outDir, longEdge: a.options["long-edge"].flatMap(Int.init) ?? 1024)
        try md.write(to: outDir.appendingPathComponent("pairs.md"), atomically: true, encoding: .utf8)
        print(md)
    default:
        print(usage); return 2
    }
    return 0
}

do { exit(try run()) } catch { log("error: \(error)"); exit(1) }
#else
FileHandle.standardError.write(Data("raw-bench needs Core Image (macOS).\n".utf8))
exit(1)
#endif
