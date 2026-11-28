import ObjectiveC
import XCTest
@testable import StoreKitBridge

/// Pins every Objective-C name mirrored in StoreKitBridge.h so renames break at test time instead of link or run time.
final class ObjectiveCContractTests: XCTestCase {

    private func assertInstances(of type: AnyClass, respondTo selectors: [String]) {
        for selector in selectors {
            XCTAssertNotNil(class_getInstanceMethod(type, NSSelectorFromString(selector)), "\(type) lost \(selector)")
        }
    }

    func testClassesKeepTheirObjectiveCNames() {
        XCTAssertEqual(NSStringFromClass(SKBStoreClient.self), "SKBStoreClient")
        XCTAssertEqual(NSStringFromClass(SKBProduct.self), "SKBProduct")
        XCTAssertEqual(NSStringFromClass(SKBPurchase.self), "SKBPurchase")
        XCTAssertEqual(NSStringFromClass(SKBPurchaseOutcome.self), "SKBPurchaseOutcome")
    }

    func testStoreClientKeepsItsSelectors() {
        assertInstances(of: SKBStoreClient.self, respondTo: [
            "initWithUpdateHandler:",
            "productsForIds:completion:",
            "purchaseProductId:appAccountToken:completion:",
            "purchasesWithCompletion:",
            "restoreWithCompletion:",
            "finishTransactionId:completion:",
        ])
    }

    func testValueObjectsKeepTheirProperties() {
        assertInstances(of: SKBProduct.self, respondTo: [
            "identifier",
            "title",
            "productDescription",
            "displayPrice",
            "priceMicros",
            "currencyCode",
        ])
        assertInstances(of: SKBPurchase.self, respondTo: [
            "productId",
            "quantity",
            "jwsRepresentation",
            "appAccountToken",
            "transactionId",
            "acknowledged",
        ])
        assertInstances(of: SKBPurchaseOutcome.self, respondTo: [
            "kind",
            "purchase",
        ])
    }

    func testEnumsKeepTheirRawValues() {
        XCTAssertEqual(SKBErrorCode.unavailable.rawValue, 1)
        XCTAssertEqual(SKBErrorCode.productUnavailable.rawValue, 2)
        XCTAssertEqual(SKBErrorCode.busy.rawValue, 3)
        XCTAssertEqual(SKBErrorCode.interrupted.rawValue, 4)
        XCTAssertEqual(SKBErrorCode.unexpected.rawValue, 5)

        XCTAssertEqual(SKBPurchaseResultKind.purchased.rawValue, 0)
        XCTAssertEqual(SKBPurchaseResultKind.pending.rawValue, 1)
        XCTAssertEqual(SKBPurchaseResultKind.cancelled.rawValue, 2)
    }

    func testPurchaseDescriptionNeverPrintsProof() {
        let purchase = SKBPurchase(
            productId: "coins_100",
            quantity: 1,
            jwsRepresentation: "secret.jws.payload",
            appAccountToken: "0b6c7f2e-3c1d-4f4a-9d0e-5a6b7c8d9e0f",
            transactionId: "42",
            acknowledged: false
        )

        XCTAssertFalse(purchase.description.contains("secret.jws.payload"))
    }
}
