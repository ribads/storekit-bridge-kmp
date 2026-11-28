import Foundation
import StoreKit
import XCTest
@testable import StoreKitBridge

final class ErrorMappingTests: XCTestCase {

    func testPurchaseErrorsMapToBridgeCodes() {
        let expected: [(Product.PurchaseError, SKBErrorCode)] = [
            (.purchaseNotAllowed, .unavailable),
            (.productUnavailable, .productUnavailable),
            (.ineligibleForOffer, .productUnavailable),
            (.invalidQuantity, .unexpected),
            (.invalidOfferIdentifier, .unexpected),
            (.invalidOfferPrice, .unexpected),
            (.invalidOfferSignature, .unexpected),
            (.missingOfferParameters, .unexpected),
        ]

        for (purchaseError, expectedCode) in expected {
            let mapped = bridgeError(from: purchaseError)
            XCTAssertEqual(mapped.domain, BridgeError.errorDomain)
            XCTAssertEqual(mapped.code, expectedCode.rawValue, "\(purchaseError)")
        }
    }

    func testStoreKitErrorsMapToBridgeCodes() {
        var expected: [(StoreKitError, SKBErrorCode)] = [
            (.notAvailableInStorefront, .productUnavailable),
            (.notEntitled, .productUnavailable),
            (.networkError(URLError(.notConnectedToInternet)), .interrupted),
            (.systemError(URLError(.timedOut)), .interrupted),
            (.userCancelled, .interrupted),
            (.unknown, .unexpected),
        ]
        if #available(iOS 18.4, macOS 15.4, *) {
            expected.append((.unsupported, .unavailable))
        }

        for (storeKitError, expectedCode) in expected {
            let mapped = bridgeError(from: storeKitError)
            XCTAssertEqual(mapped.domain, BridgeError.errorDomain)
            XCTAssertEqual(mapped.code, expectedCode.rawValue, "\(storeKitError)")
        }
    }

    func testUrlErrorMapsToInterrupted() {
        let mapped = bridgeError(from: URLError(.cannotFindHost))

        XCTAssertEqual(mapped.domain, BridgeError.errorDomain)
        XCTAssertEqual(mapped.code, SKBErrorCode.interrupted.rawValue)
    }

    func testUserCancelledDetectionRecognizesStoreKitAndSKError() {
        XCTAssertTrue(isUserCancelled(StoreKitError.userCancelled))
        XCTAssertTrue(isUserCancelled(SKError(.paymentCancelled)))
        XCTAssertFalse(isUserCancelled(StoreKitError.unknown))
        XCTAssertFalse(isUserCancelled(URLError(.cancelled)))
    }

    func testBridgeErrorsPassThroughWithTheirDescription() {
        let mapped = bridgeError(from: BridgeError(.busy, "sheet open"))

        XCTAssertEqual(mapped.domain, BridgeError.errorDomain)
        XCTAssertEqual(mapped.code, SKBErrorCode.busy.rawValue)
        XCTAssertEqual(mapped.localizedDescription, "sheet open")
    }

    func testUnknownErrorsMapToUnexpected() {
        let mapped = bridgeError(from: NSError(domain: "other", code: 9, userInfo: [NSLocalizedDescriptionKey: "boom"]))

        XCTAssertEqual(mapped.domain, BridgeError.errorDomain)
        XCTAssertEqual(mapped.code, SKBErrorCode.unexpected.rawValue)
        XCTAssertEqual(mapped.localizedDescription, "boom")
    }
}
