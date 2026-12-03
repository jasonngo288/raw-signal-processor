import XCTest
@testable import RawCore

final class FilmLookCatalogTests: XCTestCase {
    func testBundledSignatureCatalogAndStockMappings() throws {
        let catalog = try FilmLookCatalog.loadBundled()
        XCTAssertEqual(catalog.lookOrder.count, 18)
        XCTAssertEqual(catalog.stockBindings.count, 6)
        XCTAssertEqual(catalog.pendingStockBindings.count, 7)
        XCTAssertEqual(catalog.looks["silver"]?.spec.monoWeights, SIMD3<Float>(0.34, 0.52, 0.14))
        XCTAssertEqual(try catalog.resolve(stockID: "rr-sao-mai-200").name, "rr-sao-mai-200")
        XCTAssertThrowsError(try catalog.resolve(stockID: "rr-mat-200")) { error in
            XCTAssertTrue(String(describing: error).contains("needs an approved mapping"))
        }
    }
    func testLookSpecCodableRoundTrip() throws {
        let catalog = try FilmLookCatalog.loadBundled()
        let spec = try XCTUnwrap(catalog.looks["violet"]?.spec)
        let data = try JSONEncoder().encode(spec)
        XCTAssertEqual(try JSONDecoder().decode(LookSpec.self, from: data), spec)
    }
}
