import Foundation
import XCTest
@testable import StoreKitBridge

final class PriceConversionTests: XCTestCase {

    func testDecimalPricesConvertToExactMicros() throws {
        let cases: [(String, Int64)] = [
            ("0", 0),
            ("0.99", 990_000),
            ("1.99", 1_990_000),
            ("4.99", 4_990_000),
            ("499.99", 499_990_000),
            ("1200", 1_200_000_000),
            ("1.995", 1_995_000),
            ("0.000001", 1),
            ("0.9999996", 1_000_000),
        ]

        for (raw, expected) in cases {
            let decimal = try XCTUnwrap(Decimal(string: raw))
            XCTAssertEqual(priceMicros(from: decimal), expected, raw)
        }
    }
}
