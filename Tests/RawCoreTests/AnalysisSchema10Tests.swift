#if canImport(CoreImage) && canImport(Vision)
import CoreGraphics
import CoreImage
import XCTest
@testable import RawCore

/// CALA M2-03: analysis schema 10 (typed face and sky-gate fields, in-mask sky statistics). Record only: no render reads them.
final class AnalysisSchema10Tests: XCTestCase {
    typealias FV = LookAdaptationTrace.FeatureValidity

    private func ctx(_ edit: (inout SceneContext) -> Void = { _ in }) -> SceneContext {
        var c = SceneContext(logP1: -12, logP50: -6.5, logP99: 1, dynamicRangeStops: 15, clippedFraction: 0.05, iso: 3200, faceCount: nil, labels: nil)
        edit(&c); return c
    }

    // MARK: F12 sky stats (pure, synthetic mask)

    /// Three plateaus (linear 1.0, 2.0, 4.0 = 0, +1, +2 stops), mask 1 everywhere. Unclamped: P05 ~ 0, P50 ~ +1, P95 ~ +2, not 0.
    private func plateaus(clampTo1: Bool = false) -> (SkyMask.Result, LinearImage) {
        let w = 96, h = 30, n = w * h
        var px = [Float](repeating: 0, count: n * 3)
        for i in 0..<n {
            let v: Float = (i % w) < 32 ? 1.0 : ((i % w) < 64 ? 2.0 : 4.0)
            for k in 0..<3 { px[i * 3 + k] = clampTo1 ? min(v, 1) : v }
        }
        return (SkyMask.Result(width: w, height: h, mask: [Float](repeating: 1, count: n), coverage: 1), LinearImage(width: w, height: h, pixels: px))
    }

    func testSkyStatsAboveOneLinearKeepTheirSpread() throws {
        let (r, img) = plateaus()
        let s = try XCTUnwrap(SkyMask.stats(mask: r, sceneLinear: img))
        XCTAssertEqual(s.logP05, 0, accuracy: 0.07)
        XCTAssertEqual(s.logP50, 1, accuracy: 0.07)
        XCTAssertEqual(s.logP95, 2, accuracy: 0.07)
        XCTAssertEqual(s.clipShare, 1.0, accuracy: 1e-12, "every plateau has max channel >= 0.98")
        // The clamped variant collapses P05 = P50 = P95: this would fail if someone re-introduces a clamp before the stats.
        let (rc, imgc) = plateaus(clampTo1: true)
        let c = try XCTUnwrap(SkyMask.stats(mask: rc, sceneLinear: imgc))
        XCTAssertEqual(c.logP05, c.logP50, accuracy: 0.07); XCTAssertEqual(c.logP50, c.logP95, accuracy: 0.07)
        XCTAssertGreaterThan(s.logP95 - s.logP05, 1.8)
        XCTAssertLessThan(c.logP95 - c.logP05, 0.07)
    }

    func testSkyClipShareIsMaskWeighted() throws {
        let w = 40, h = 20, n = w * h
        var px = [Float](repeating: 0.5, count: n * 3)
        var mask = [Float](repeating: 1, count: n)
        for i in 0..<n where (i % w) < w / 2 { for k in 0..<3 { px[i * 3 + k] = 1.0 }; mask[i] = 0.5 }   // left half clipped, half weight
        let r = SkyMask.Result(width: w, height: h, mask: mask, coverage: 0.75)
        let s = try XCTUnwrap(SkyMask.stats(mask: r, sceneLinear: LinearImage(width: w, height: h, pixels: px)))
        XCTAssertEqual(s.clipShare, (0.5 * 400) / (0.5 * 400 + 400), accuracy: 1e-6)      // 1/3
        // a pixel with one channel at 0.98 counts as clipped, 0.979 does not (same level as SceneContext.clipLevel)
        var one = LinearImage(width: 2, height: 1, pixels: [0.1, 0.98, 0.1, 0.1, 0.979, 0.1])
        one.pixels[5] = 0.1
        let two = SkyMask.Result(width: 2, height: 1, mask: [1, 1], coverage: 1)
        XCTAssertEqual(try XCTUnwrap(SkyMask.stats(mask: two, sceneLinear: one)).clipShare, 0.5, accuracy: 1e-12)
    }

    func testSkyStatsBinsFloorCapAndSizeMismatch() throws {
        let hi = SkyMask.Result(width: 4, height: 1, mask: [1, 1, 1, 1], coverage: 1)
        let bright = LinearImage(width: 4, height: 1, fill: (5000, 5000, 5000))        // +12.3 stops: piled into the last bin
        let s = try XCTUnwrap(SkyMask.stats(mask: hi, sceneLinear: bright))
        for q in [s.logP05, s.logP50, s.logP95] { XCTAssertLessThanOrEqual(q, 9.0); XCTAssertGreaterThan(q, 8.9) }
        let dark = LinearImage(width: 4, height: 1, fill: (0, -1, 0))                    // negatives and zero: floor 1e-5 = -16.6 stops
        let d = try XCTUnwrap(SkyMask.stats(mask: hi, sceneLinear: dark))
        XCTAssertEqual(d.logP50, -16.6, accuracy: 0.07)
        XCTAssertNil(SkyMask.stats(mask: hi, sceneLinear: LinearImage(width: 2, height: 2, fill: (1, 1, 1))), "grid mismatch: nil, no resampling")
        XCTAssertNil(SkyMask.stats(mask: SkyMask.Result(width: 4, height: 1, mask: [0, 0, 0, 0], coverage: 0), sceneLinear: bright))
    }

    func testSkyStatsAreDeterministicAndRecordOnlyWhenMaskIsOk() throws {
        let (r, img) = plateaus()
        XCTAssertEqual(SkyMask.stats(mask: r, sceneLinear: img), SkyMask.stats(mask: r, sceneLinear: img))
        var c = ctx(); SkyMask.record(stats: r, sceneLinear: img, in: &c)
        XCTAssertNotNil(c.skyLogP05); XCTAssertNotNil(c.skyLogP50); XCTAssertNotNil(c.skyLogP95); XCTAssertNotNil(c.skyClipShare)
        var thin = ctx(); var below = r; below.coverage = 0.005
        SkyMask.record(stats: below, sceneLinear: img, in: &thin)
        XCTAssertNil(thin.skyLogP50, "coverage below SkyMask.minCoverage: no stats")
    }

    func testSkyGateRecord() {
        var c = ctx()
        SkyMask.record(gate: .open(label: "blue_sky", confidence: 0.8), in: &c)
        XCTAssertEqual(c.skyGateState, "open"); XCTAssertEqual(c.skyGateLabel, "blue_sky"); XCTAssertEqual(c.skyGateConfidence, 0.8)
        var d = ctx(); SkyMask.record(gate: .closed(reason: "x"), in: &d)
        XCTAssertEqual(d.skyGateState, "closed"); XCTAssertNil(d.skyGateLabel); XCTAssertNil(d.skyGateConfidence)
        var e = ctx(); SkyMask.record(gate: .unavailable(reason: "x"), in: &e)
        XCTAssertEqual(e.skyGateState, "unavailable"); XCTAssertNil(e.skyGateLabel)
    }

    // MARK: non-finite pixels and gate tie-break (tech-lead review)

    func testSkyStatsNonFinitePixelsDoNotTrap() throws {
        let r = SkyMask.Result(width: 4, height: 1, mask: [1, 1, 1, 1], coverage: 1)
        let base: [Float] = [1, 1, 1,  2, 2, 2,  2, 2, 2,  2, 2, 2]
        for ch in 0..<3 {
            // +Inf: last bin, counted in the clip share
            var p = base; p[ch] = .infinity
            let inf = try XCTUnwrap(SkyMask.stats(mask: r, sceneLinear: LinearImage(width: 4, height: 1, pixels: p)))
            XCTAssertEqual(inf.clipShare, 1, accuracy: 1e-12); XCTAssertLessThanOrEqual(inf.logP95, 9.0); XCTAssertGreaterThan(inf.logP95, 8.9, "+Inf lands in the last bin")
            XCTAssertTrue([inf.logP05, inf.logP50, inf.logP95, inf.clipShare].allSatisfy { $0.isFinite })
            // -Inf on one channel: clamped to 0 like a negative, never traps
            var m = base; m[ch] = -.infinity
            let neg = try XCTUnwrap(SkyMask.stats(mask: r, sceneLinear: LinearImage(width: 4, height: 1, pixels: m)))
            XCTAssertTrue([neg.logP05, neg.logP50, neg.logP95, neg.clipShare].allSatisfy { $0.isFinite })
            // NaN: that pixel is dropped entirely (not in weight, total or clip); the other three give the same result as three pixels
            var q = base; q[ch] = .nan
            let nan = try XCTUnwrap(SkyMask.stats(mask: r, sceneLinear: LinearImage(width: 4, height: 1, pixels: q)))
            let three = try XCTUnwrap(SkyMask.stats(mask: SkyMask.Result(width: 3, height: 1, mask: [1, 1, 1], coverage: 1),
                                                    sceneLinear: LinearImage(width: 3, height: 1, pixels: Array(base[3...]))))
            XCTAssertEqual(nan, three)
        }
        // all pixels dropped, NaN or Inf weights, non-finite coverage: nil
        XCTAssertNil(SkyMask.stats(mask: r, sceneLinear: LinearImage(width: 4, height: 1, fill: (.nan, 1, 1))))
        XCTAssertNil(SkyMask.stats(mask: SkyMask.Result(width: 4, height: 1, mask: [.nan, .nan, .nan, .nan], coverage: 1), sceneLinear: LinearImage(width: 4, height: 1, fill: (1, 1, 1))))
        XCTAssertNil(SkyMask.stats(mask: SkyMask.Result(width: 4, height: 1, mask: [.infinity, .infinity, 0, 0], coverage: 1), sceneLinear: LinearImage(width: 4, height: 1, fill: (1, 1, 1))))
        XCTAssertNil(SkyMask.stats(mask: SkyMask.Result(width: 4, height: 1, mask: [1, 1, 1, 1], coverage: .nan), sceneLinear: LinearImage(width: 4, height: 1, fill: (1, 1, 1))))
        XCTAssertNil(SkyMask.stats(mask: SkyMask.Result(width: 4, height: 1, mask: [1, 1, 1, 1], coverage: .infinity), sceneLinear: LinearImage(width: 4, height: 1, fill: (1, 1, 1))))
        var c = ctx(); SkyMask.record(stats: SkyMask.Result(width: 4, height: 1, mask: [.nan, .nan, .nan, .nan], coverage: .nan), sceneLinear: LinearImage(width: 4, height: 1, fill: (1, 1, 1)), in: &c)
        XCTAssertNil(c.skyLogP50)
    }

    func testSkyGateTieTakesSmallestLabelIdWhateverTheInsertionOrder() {
        let pairs: [(String, Double)] = [("sky", 0.96044921875), ("blue_sky", 0.96044921875), ("cloudy", 0.5), ("horizon", 0.96044921875)]
        for seed in 0..<12 {
            let order = seed % 2 == 0 ? pairs.shuffled() : pairs.reversed()
            var labels: [String: Double] = [:]
            for (k, v) in order { labels[k] = v }
            XCTAssertEqual(SkyMask.gate(labels: labels), .open(label: "blue_sky", confidence: 0.96044921875), "\(order)")
        }
        XCTAssertEqual(SkyMask.gate(labels: ["sky": 0.9, "blue_sky": 0.8]), .open(label: "sky", confidence: 0.9), "a higher confidence still wins")
    }

    /// Every gate label, all with the same score: the smallest label id wins, whatever the insertion order.
    func testSkyGateTieAcrossAllGateLabels() {
        let all = SkyMask.gateLabels.sorted()
        XCTAssertGreaterThan(all.count, 1)
        for seed in 0..<12 {
            let order = seed % 3 == 0 ? all.reversed() : (seed % 3 == 1 ? all.shuffled() : all)
            var labels: [String: Double] = [:]
            for k in order { labels[k] = 0.75 }
            XCTAssertEqual(SkyMask.gate(labels: labels), .open(label: all[0], confidence: 0.75), "\(order)")
        }
    }

    // MARK: F9 face fields (the three request outcomes through the seam, and the real request)

    func testFaceFieldsThreeOutcomes() {
        var failed = ctx()
        VisionAnalyzer.recordFaces(&failed, faces: nil, failure: NSError(domain: "com.apple.vis", code: 9, userInfo: [NSLocalizedDescriptionKey: "/private/secret/path.jpg"]))
        XCTAssertEqual(failed.faceStatus, "failed"); XCTAssertEqual(failed.faceError, "com.apple.vis 9")
        XCTAssertFalse(failed.faceError?.contains("secret") ?? true, "domain and code only")
        XCTAssertNil(failed.faceCount); XCTAssertNil(failed.faceConfidences)
        var empty = ctx()
        VisionAnalyzer.recordFaces(&empty, faces: [])
        XCTAssertEqual(empty.faceStatus, "empty"); XCTAssertNil(empty.faceError); XCTAssertEqual(empty.faceConfidences, [])
        var ok = ctx()
        VisionAnalyzer.recordFaces(&ok, faces: [(area: 0.02, confidence: 0.9)])
        XCTAssertEqual(ok.faceStatus, "ok"); XCTAssertNil(ok.faceError); XCTAssertEqual(ok.faceConfidences, [0.9])
    }

    func testFaceConfidencesOrderAreaDescendingTieByVisionIndex() {
        var c = ctx()
        // Vision order: 0 small, 1 large, 2 large (tie with 1), 3 medium; > 16 faces are all kept (no cap)
        var faces: [(area: Double, confidence: Double)] = [(0.01, 0.10), (0.05, 0.20), (0.05, 0.30), (0.03, 0.40)]
        for i in 0..<20 { faces.append((0.001, 0.5 + Double(i) / 100)) }
        VisionAnalyzer.recordFaces(&c, faces: faces)
        let got = try? XCTUnwrap(c.faceConfidences)
        XCTAssertEqual(got?.count, 24)
        XCTAssertEqual(Array((got ?? []).prefix(5)), [0.20, 0.30, 0.40, 0.10, 0.50])
        XCTAssertEqual(got?.last, 0.69)
    }

    func testRealFaceRequestOnAFlatFrameIsEmptyOrAbsent() throws {
        let cs = CGColorSpaceCreateDeviceRGB()
        let g = try XCTUnwrap(CGContext(data: nil, width: 256, height: 256, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        g.setFillColor(CGColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1)); g.fill(CGRect(x: 0, y: 0, width: 256, height: 256))
        var c = ctx { $0.faceCount = 7; $0.faceConfidences = [1]; $0.faceStatus = "ok" }   // stale values must be reset by enrich
        VisionAnalyzer.enrich(&c, image: try XCTUnwrap(g.makeImage()))
        switch c.faceStatus {
        case "empty": XCTAssertEqual(c.faceCount, 0); XCTAssertEqual(c.faceConfidences, [])
        case "failed": XCTAssertNil(c.faceCount); XCTAssertNotNil(c.faceError); XCTAssertNil(c.faceConfidences)
        default: XCTFail("a flat grey frame has no face: \(String(describing: c.faceStatus))")
        }
    }

    // MARK: validity, schema 10 column and schema 9 fallback

    func testFaceValiditySchema10() {
        let f = Developer.faceValidity
        XCTAssertEqual(f(ctx { $0.faceStatus = "failed"; $0.faceError = "com.apple.vis 9" }), FV(.failed))
        XCTAssertEqual(f(ctx { $0.faceStatus = "empty"; $0.faceCount = 0; $0.faceConfidences = [] }), FV(.empty))
        XCTAssertEqual(f(ctx { $0.faceStatus = "ok"; $0.faceCount = 2; $0.faceConfidences = [0.9, 0.7] }), FV(.ok, confidence: 0.9))
        let bad = FV(.unavailable, reason: .inconsistent)
        XCTAssertEqual(f(ctx { $0.faceStatus = "ok"; $0.faceCount = 2; $0.faceConfidences = [0.9] }), bad, "confidences.count != faceCount")
        XCTAssertEqual(f(ctx { $0.faceStatus = "ok"; $0.faceCount = 1; $0.faceConfidences = nil }), bad)
        XCTAssertEqual(f(ctx { $0.faceStatus = "ok"; $0.faceCount = 0; $0.faceConfidences = [] }), bad, "ok with < 1 face")
        XCTAssertEqual(f(ctx { $0.faceStatus = "ok"; $0.faceCount = nil }), bad)
        XCTAssertEqual(f(ctx { $0.faceStatus = "bogus" }), bad)
        // schema 9 fallback (faceStatus nil)
        XCTAssertEqual(f(ctx { $0.faceCount = nil }), FV(.unavailable, reason: .unknown))
        XCTAssertEqual(f(ctx { $0.faceCount = 0 }), FV(.empty)); XCTAssertEqual(f(ctx { $0.faceCount = 3 }), FV(.ok))
    }

    func testSkyValiditySchema10() {
        let s = Developer.skyValidity
        func g(_ state: String?, frac: Double?, label: String? = nil, conf: Double? = nil) -> SceneContext {
            ctx { $0.skyMaskVersion = 1; $0.skyFraction = frac; $0.skyGateState = state; $0.skyGateLabel = label; $0.skyGateConfidence = conf }
        }
        XCTAssertEqual(s(g("unavailable", frac: nil), false), FV(.unavailable, reason: .gateUnavailable))
        XCTAssertEqual(s(g("closed", frac: 0), false), FV(.empty))
        XCTAssertEqual(s(g("open", frac: 0.004, label: "sky", conf: 0.6), false), FV(.empty))
        XCTAssertEqual(s(g("open", frac: 0.4, label: "sky", conf: 0.6), true), FV(.ok, confidence: 0.6))
        XCTAssertEqual(s(g("open", frac: 0.4, label: "sky", conf: 0.6), false), FV(.unavailable, reason: .inconsistent), "coverage without the mask image")
        XCTAssertEqual(s(g("open", frac: nil, label: "sky", conf: 0.6), true), FV(.unavailable, reason: .inconsistent), "open gate without coverage")
        XCTAssertEqual(s(g("weird", frac: 0.4), true), FV(.unavailable, reason: .inconsistent))
        XCTAssertEqual(s(ctx { $0.skyMaskVersion = nil; $0.skyGateState = "open" }, true), FV(.unavailable, reason: .pluginOffAtAnalysis))
        XCTAssertEqual(s(g(nil, frac: 0.4), true), FV(.ok), "schema 9 fallback: no confidence")
    }

    func testSkyStatsValidity() {
        func c(_ edit: (inout SceneContext) -> Void) -> SceneContext {
            ctx { $0.skyMaskVersion = 1; $0.skyFraction = 0.4; $0.skyGateState = "open"; $0.skyGateConfidence = 0.7; edit(&$0) }
        }
        let v = Developer.skyStatsValidity
        XCTAssertEqual(v(c { $0.skyLogP05 = -1; $0.skyLogP50 = 0; $0.skyLogP95 = 1; $0.skyClipShare = 0.2 }, true), FV(.ok))
        XCTAssertEqual(v(c { $0.skyLogP05 = -1; $0.skyLogP50 = 0; $0.skyLogP95 = 1 }, true), FV(.unavailable, reason: .inconsistent), "F12 missing")
        XCTAssertEqual(v(c { $0.skyGateState = "closed"; $0.skyFraction = 0 }, true), FV(.empty))
        XCTAssertEqual(v(c { $0.skyGateState = "unavailable"; $0.skyFraction = nil }, false), FV(.unavailable, reason: .gateUnavailable))
        XCTAssertEqual(v(c { $0.skyGateState = nil }, true), FV(.unavailable, reason: .notMeasured), "schema 9: fields do not exist")
        XCTAssertEqual(v(nil, false), FV(.unavailable, reason: .noAnalysis))
    }

    // MARK: schema, Codable

    func testCodableRoundTripAndSchema9JSONDecodesNil() throws {
        let full = ctx {
            $0.faceCount = 2; $0.faceStatus = "ok"; $0.faceError = nil; $0.faceConfidences = [0.9, 0.5]
            $0.skyGateState = "open"; $0.skyGateLabel = "blue_sky"; $0.skyGateConfidence = 0.75
            $0.skyLogP05 = -0.5; $0.skyLogP50 = 0.25; $0.skyLogP95 = 1.5; $0.skyClipShare = 0.125
        }
        let data = try JSONEncoder().encode(full)
        XCTAssertEqual(try JSONDecoder().decode(SceneContext.self, from: data), full)
        let withErr = ctx { $0.faceStatus = "failed"; $0.faceError = "com.apple.vis 9" }
        XCTAssertEqual(try JSONDecoder().decode(SceneContext.self, from: JSONEncoder().encode(withErr)), withErr)
        // a schema 9 context (none of the 10 keys) decodes with all of them nil
        let old = #"{"logP1":-8,"logP50":-3,"logP99":0,"dynamicRangeStops":8,"clippedFraction":0.01,"faceCount":1,"skyMaskVersion":1,"skyFraction":0.3,"skyGate":"label sky 0.90, heuristic coverage 30.0%"}"#
        let o = try JSONDecoder().decode(SceneContext.self, from: Data(old.utf8))
        for v in [o.faceStatus, o.faceError, o.skyGateState, o.skyGateLabel] { XCTAssertNil(v) }
        XCTAssertNil(o.faceConfidences); XCTAssertNil(o.skyGateConfidence)
        for v in [o.skyLogP05, o.skyLogP50, o.skyLogP95, o.skyClipShare] { XCTAssertNil(v) }
    }

    func testSchemaIs10AndAnOldAnalysisIsStale() throws {
        XCTAssertEqual(Developer.Analysis.currentSchema, 10)
        let url = try makeHEIC(); defer { try? FileManager.default.removeItem(at: url) }
        var a = try Developer().analyze(heic: url)
        XCTAssertEqual(a.schema, 10)
        XCTAssertNil(a.staleReason(url: url, decoderVersion: Developer.heicDecoderVersion, plugins: []))
        a.schema = 9
        XCTAssertEqual(a.staleReason(url: url, decoderVersion: Developer.heicDecoderVersion, plugins: []), "schema 9 != 10")
    }

    // MARK: whole analyses: HEIC (always) and RAW (when a DNG exists)

    private func makeHEIC() throws -> URL {
        let dev = Developer()
        let size = CGRect(x: 0, y: 0, width: 640, height: 480)
        let ramp = CIFilter(name: "CILinearGradient", parameters: [
            "inputPoint0": CIVector(x: 0, y: 0), "inputPoint1": CIVector(x: 640, y: 0),
            "inputColor0": CIColor(red: 0.1, green: 0.1, blue: 0.1), "inputColor1": CIColor(red: 0.9, green: 0.8, blue: 0.7),
        ])!.outputImage!.cropped(to: size)
        let data = try XCTUnwrap(dev.renderer.context.heifRepresentation(of: ramp, format: .RGBA8, colorSpace: Renderer.displayP3, options: [:]))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("schema10-\(UUID().uuidString).heic")
        try data.write(to: url)
        return url
    }

    /// The typed fields agree with each other and with the legacy ones; the stats exist exactly when the sky validity is ok.
    private func assertConsistent(_ a: Developer.Analysis, file: StaticString = #filePath, line: UInt = #line) {
        let c = a.context
        XCTAssertEqual(a.schema, 10, file: file, line: line)
        if let st = c.faceStatus {
            switch st {
            case "ok": XCTAssertEqual(c.faceConfidences?.count, c.faceCount, file: file, line: line); XCTAssertGreaterThanOrEqual(c.faceCount ?? 0, 1, file: file, line: line)
            case "empty": XCTAssertEqual(c.faceCount, 0, file: file, line: line); XCTAssertEqual(c.faceConfidences, [], file: file, line: line)
            default: XCTAssertNil(c.faceCount, file: file, line: line); XCTAssertNotNil(c.faceError, file: file, line: line)
            }
        } else { XCTAssertNil(c.faceCount, "Vision face request not run", file: file, line: line) }
        XCTAssertNotEqual(Developer.faceValidity(c).reason, .inconsistent, file: file, line: line)
        if c.skyMaskVersion != nil {
            XCTAssertNotNil(c.skyGateState, file: file, line: line)
            let maskPresent = a.skyMask != nil
            XCTAssertNotEqual(Developer.skyValidity(c, maskPresent: maskPresent).reason, .inconsistent, file: file, line: line)
            let stats = [c.skyLogP05, c.skyLogP50, c.skyLogP95, c.skyClipShare]
            if Developer.skyValidity(c, maskPresent: maskPresent).state == .ok {
                XCTAssertTrue(stats.allSatisfy { $0 != nil }, file: file, line: line)
                if let p5 = c.skyLogP05, let p50 = c.skyLogP50, let p95 = c.skyLogP95 { XCTAssertLessThanOrEqual(p5, p50, file: file, line: line); XCTAssertLessThanOrEqual(p50, p95, file: file, line: line) }
            } else { XCTAssertTrue(stats.allSatisfy { $0 == nil }, file: file, line: line) }
            if c.skyGateState == "open" { XCTAssertNotNil(c.skyGateLabel, file: file, line: line); XCTAssertNotNil(c.skyGateConfidence, file: file, line: line) }
            else { XCTAssertNil(c.skyGateLabel, file: file, line: line) }
        } else { XCTAssertNil(c.skyGateState, file: file, line: line) }
    }

    func testHEICAnalysisSchema10TwiceIsIdenticalAndTimed() throws {
        let url = try makeHEIC(); defer { try? FileManager.default.removeItem(at: url) }
        let dev = Developer()
        let a = try dev.analyze(heic: url), b = try dev.analyze(heic: url)
        assertConsistent(a)
        XCTAssertEqual(a.context, b.context, "deterministic: two runs, same context")
        XCTAssertEqual(a.skyMask == nil, b.skyMask == nil)
        #if DEBUG
        let t = try XCTUnwrap(a.timings, "HEIC path has timings in DEBUG")
        XCTAssertNotNil(t["visionFaces"]); XCTAssertNotNil(t["faceFields"])
        if a.context.skyGateState == "open" { XCTAssertNotNil(t["skyStats"]) }
        #endif
    }

    /// New fields change no pixel: the same HEIC develops to the same buffer with the ten fields present and with them removed.
    func testNewFieldsChangeNoPixelOnHEIC() throws {
        let url = try makeHEIC(); defer { try? FileManager.default.removeItem(at: url) }
        let dev = Developer()
        let a = try dev.analyze(heic: url)
        var stripped = a
        stripped.context.faceStatus = nil; stripped.context.faceError = nil; stripped.context.faceConfidences = nil
        stripped.context.skyGateState = nil; stripped.context.skyGateLabel = nil; stripped.context.skyGateConfidence = nil
        stripped.context.skyLogP05 = nil; stripped.context.skyLogP50 = nil; stripped.context.skyLogP95 = nil; stripped.context.skyClipShare = nil
        var s = RenderSettings(mode: .explicit); s.stock = "PRESET_26_CPM35"; s.outputCrop = .full
        let x = try dev.renderer.linearImage(dev.develop(heic: url, settings: s, scaleFactor: 1, analysis: a).image)
        let y = try dev.renderer.linearImage(dev.develop(heic: url, settings: s, scaleFactor: 1, analysis: stripped).image)
        XCTAssertTrue(x.pixels == y.pixels)
    }

    func testRAWAnalysisSchema10TwiceIsIdentical() throws {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: HeadroomTests.originals.path)) ?? []).filter { $0.lowercased().hasSuffix(".dng") }.sorted()
        guard let n = names.first(where: { $0 == "USER_mooncake.dng" }) ?? names.first else { throw XCTSkip("no DNGs in originals/") }
        let url = HeadroomTests.originals.appendingPathComponent(n)
        let dev = Developer()
        let a = try dev.analyze(url: url), b = try dev.analyze(url: url)
        assertConsistent(a)
        XCTAssertEqual(a.context, b.context, "deterministic: two runs, same context")
        #if DEBUG
        let t = try XCTUnwrap(a.timings)
        XCTAssertNotNil(t["faceFields"]); XCTAssertNotNil(t["visionFaces"])
        #endif
    }
}
#endif
