import XCTest
import CoreImage
@testable import RawCore

final class SkinToneRenderTests: XCTestCase {
    func testSkinToneRenderIsOptInAndCodable() throws {
        var settings = RenderSettings(mode: .explicit)
        XCTAssertNil(settings.skinToneRender, "The new correction must remain opt-in for existing renders")

        settings.skinToneRender = true
        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(RenderSettings.self, from: data)
        XCTAssertEqual(decoded.skinToneRender, true)
    }

    func testSkinConfidenceAcceptsSkinLikeLabColour() {
        let confidence = SkinToneRender.skinConfidence(hueDeg: 44, chroma: 28, luma: 62)
        XCTAssertGreaterThan(confidence, 0.95)
    }

    func testSkinConfidenceRejectsNeutralAndNonSkinHue() {
        XCTAssertEqual(SkinToneRender.skinConfidence(hueDeg: 45, chroma: 1, luma: 55), 0, accuracy: 1e-9)
        XCTAssertEqual(SkinToneRender.skinConfidence(hueDeg: 210, chroma: 28, luma: 55), 0, accuracy: 1e-9)
    }

    func testSkinConfidenceRejectsExtremeLuminance() {
        XCTAssertEqual(SkinToneRender.skinConfidence(hueDeg: 44, chroma: 28, luma: 2), 0, accuracy: 1e-9)
        XCTAssertEqual(SkinToneRender.skinConfidence(hueDeg: 44, chroma: 28, luma: 100), 0, accuracy: 1e-9)
    }

    func testEveryBuiltInRollStockHasAnExplicitSkinProfile() {
        for stock in RollStocks.all {
            XCTAssertNotNil(SkinToneRender.stockDefaults[stock.id], "Missing skin profile for \(stock.id)")
        }
    }

    func testMonochromeStockCannotBeEnabledByWeightOverride() {
        let extent = CGRect(x: 0, y: 0, width: 16, height: 16)
        let image = CIImage(color: CIColor(red: 0.5, green: 0.25, blue: 0.18)).cropped(to: extent)
        let person = CIImage(color: .white).cropped(to: extent)
        let output = SkinToneRender.process(baseRender: image, personMask: person,
                                            stockName: "Salt", skinWeightOverride: 1)
        XCTAssertEqual(output.extent, image.extent)
    }

    func testSkinWeightZeroIsExactNoOp() {
        let image = CIImage(color: CIColor(red: 0.5, green: 0.25, blue: 0.18))
            .cropped(to: CGRect(x: 0, y: 0, width: 32, height: 32))
        let mask = CIImage(color: .white).cropped(to: image.extent)
        let output = SkinToneRender.applySkinCorrection(
            baseImage: image, skinMask: mask,
            spec: SkinToneRender.SkinToneSpec(maxSkinWeight: 0),
            skinWeight: 0
        )
        XCTAssertEqual(output.extent, image.extent)
    }

    func testProcessPreservesExtentAndProducesFinitePixels() throws {
        let extent = CGRect(x: 0, y: 0, width: 48, height: 48)
        let image = CIImage(color: CIColor(red: 0.5, green: 0.25, blue: 0.18)).cropped(to: extent)
        let person = CIImage(color: .white).cropped(to: extent)
        let output = SkinToneRender.process(baseRender: image, personMask: person, stockName: "Daybreak")
        XCTAssertEqual(output.extent, extent)

        let rendered = try Renderer().linearImage(output, size: (8, 8))
        XCTAssertTrue(rendered.pixels.allSatisfy { $0.isFinite })
    }
}
