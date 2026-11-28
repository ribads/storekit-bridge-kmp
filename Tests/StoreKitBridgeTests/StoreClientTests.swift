import Foundation
import StoreKit
import XCTest
@testable import StoreKitBridge

final class StoreClientTests: XCTestCase {

    private let accountToken = "0b6c7f2e-3c1d-4f4a-9d0e-5a6b7c8d9e0f"

    func testProductsReturnSupportedProductsAndSkipSubscriptions() async throws {
        let backend = FakeStoreBackend(
            catalogue: [
                BackendProduct(
                    id: "coins_100",
                    title: "100 Coins",
                    description: "Pack of 100 coins",
                    displayPrice: "$1.99",
                    price: Decimal(string: "1.99")!,
                    currencyCode: "USD",
                    kind: .consumable
                ),
                BackendProduct(
                    id: "pro_unlock",
                    title: "Pro Unlock",
                    description: "Permanent unlock",
                    displayPrice: "$4.99",
                    price: Decimal(string: "4.99")!,
                    currencyCode: "USD",
                    kind: .nonConsumable
                ),
                BackendProduct(
                    id: "pro_monthly",
                    title: "Pro Monthly",
                    description: "Monthly plan",
                    displayPrice: "$9.99",
                    price: Decimal(string: "9.99")!,
                    currencyCode: "USD",
                    kind: .unsupported
                ),
            ]
        )
        let client = SKBStoreClient(backend: backend) { _ in }

        let products = try await fetchProducts(client, ids: ["coins_100", "pro_unlock", "pro_monthly", "missing"])

        XCTAssertEqual(products.map(\.identifier), ["coins_100", "pro_unlock"])
        let coins = try XCTUnwrap(products.first)
        XCTAssertEqual(coins.title, "100 Coins")
        XCTAssertEqual(coins.productDescription, "Pack of 100 coins")
        XCTAssertEqual(coins.displayPrice, "$1.99")
        XCTAssertEqual(coins.priceMicros, 1_990_000)
        XCTAssertEqual(coins.currencyCode, "USD")
    }

    func testProductsAndPurchaseFailAsUnavailableWhenPaymentsAreDisabled() async {
        let backend = FakeStoreBackend(canMakePayments: false)
        let client = SKBStoreClient(backend: backend) { _ in }

        await assertBridgeError(SKBErrorCode.unavailable) {
            _ = try await self.fetchProducts(client, ids: ["coins_100"])
        }
        await assertBridgeError(SKBErrorCode.unavailable) {
            _ = try await self.purchase(client, productId: "coins_100", accountToken: self.accountToken)
        }
    }

    func testPurchaseReturnsVerifiedTransactionWithLowercasedAccountToken() async throws {
        let uuid = try XCTUnwrap(UUID(uuidString: accountToken))
        let tx = sampleTransaction(id: 1001, productId: "coins_100", accountToken: uuid, kind: .consumable)
        let backend = FakeStoreBackend(purchaseHandler: { _, _ in .success(tx) })
        let client = SKBStoreClient(backend: backend) { _ in }

        let outcome = try await purchase(client, productId: "coins_100", accountToken: accountToken.uppercased())

        XCTAssertEqual(outcome.kind, .purchased)
        let bought = try XCTUnwrap(outcome.purchase)
        XCTAssertEqual(bought.productId, "coins_100")
        XCTAssertEqual(bought.quantity, 1)
        XCTAssertEqual(bought.jwsRepresentation, "jws-1001")
        XCTAssertEqual(bought.appAccountToken, accountToken)
        XCTAssertEqual(bought.transactionId, "1001")
        XCTAssertFalse(bought.acknowledged)
    }

    func testUnverifiedPurchaseFailsAsUnexpected() async {
        let tx = sampleTransaction(
            id: 1002,
            productId: "coins_100",
            kind: .consumable,
            isVerified: false,
            verificationErrorDescription: "invalid signature"
        )
        let backend = FakeStoreBackend(purchaseHandler: { _, _ in .success(tx) })
        let client = SKBStoreClient(backend: backend) { _ in }

        await assertBridgeError(SKBErrorCode.unexpected) {
            _ = try await self.purchase(client, productId: "coins_100", accountToken: self.accountToken)
        }
    }

    func testInvalidAccountTokenFailsBeforeOpeningSheet() async {
        let backend = FakeStoreBackend()
        let client = SKBStoreClient(backend: backend) { _ in }

        await assertBridgeError(SKBErrorCode.unexpected) {
            _ = try await self.purchase(client, productId: "coins_100", accountToken: "not-a-uuid")
        }
    }

    func testPendingAndCancelledPurchaseOutcomesMapCleanly() async throws {
        let pendingClient = SKBStoreClient(backend: FakeStoreBackend(purchaseHandler: { _, _ in .pending })) { _ in }
        let pending = try await purchase(pendingClient, productId: "coins_100", accountToken: accountToken)
        XCTAssertEqual(pending.kind, .pending)
        XCTAssertNil(pending.purchase)

        let cancelledClient = SKBStoreClient(backend: FakeStoreBackend(purchaseHandler: { _, _ in .userCancelled })) { _ in }
        let cancelled = try await purchase(cancelledClient, productId: "coins_100", accountToken: accountToken)
        XCTAssertEqual(cancelled.kind, .cancelled)
        XCTAssertNil(cancelled.purchase)

        let thrownCancelClient = SKBStoreClient(backend: FakeStoreBackend(purchaseHandler: { _, _ in
            throw StoreKitError.userCancelled
        })) { _ in }
        let thrownCancel = try await purchase(thrownCancelClient, productId: "coins_100", accountToken: accountToken)
        XCTAssertEqual(thrownCancel.kind, .cancelled)
        XCTAssertNil(thrownCancel.purchase)
    }

    func testConcurrentPurchaseIsRejectedAsBusy() async throws {
        let gate = AsyncGate()
        let started = expectation(description: "First purchase started")
        let backend = FakeStoreBackend(purchaseHandler: { _, _ in
            started.fulfill()
            await gate.wait()
            return .userCancelled
        })
        let client = SKBStoreClient(backend: backend) { _ in }

        let token = accountToken
        let first = Task { try await Self.purchase(client, productId: "coins_100", accountToken: token) }
        await fulfillment(of: [started], timeout: 2.0)

        await assertBridgeError(SKBErrorCode.busy) {
            _ = try await self.purchase(client, productId: "coins_300", accountToken: self.accountToken)
        }

        await gate.open()
        let firstOutcome = try await first.value
        XCTAssertEqual(firstOutcome.kind, .cancelled)
    }

    func testHeldPurchasesMergeUnfinishedAndEntitlementsWithoutDuplicates() async throws {
        let unfinishedConsumable = sampleTransaction(id: 1, productId: "coins_100", kind: .consumable)
        let unfinishedUnlock = sampleTransaction(id: 2, productId: "pro_unlock", kind: .nonConsumable)
        let ownedUnlock = sampleTransaction(id: 3, productId: "theme_pack", kind: .nonConsumable)
        let revokedUnlock = sampleTransaction(id: 4, productId: "refunded", kind: .nonConsumable, isRevoked: true)
        let unverified = sampleTransaction(id: 5, productId: "tampered", kind: .consumable, isVerified: false)
        let subscription = sampleTransaction(id: 6, productId: "pro_monthly", kind: .unsupported)

        let backend = FakeStoreBackend(
            unfinished: [unfinishedConsumable, unfinishedUnlock, revokedUnlock, unverified, subscription],
            entitlements: [unfinishedUnlock, ownedUnlock, revokedUnlock, subscription]
        )
        let client = SKBStoreClient(backend: backend) { _ in }

        let held = try await heldPurchases(client)

        XCTAssertEqual(held.map(\.transactionId), ["1", "2", "3"])
        XCTAssertEqual(held.map(\.acknowledged), [false, false, true])
    }

    func testRestoreSyncsBeforeReadingHeldPurchasesAndMapsSyncErrors() async throws {
        let owned = sampleTransaction(id: 10, productId: "pro_unlock", kind: .nonConsumable)
        let backend = FakeStoreBackend(entitlements: [owned])
        let client = SKBStoreClient(backend: backend) { _ in }

        let restored = try await restore(client)

        XCTAssertEqual(backend.syncCalls, 1)
        XCTAssertEqual(restored.map(\.transactionId), ["10"])
        XCTAssertEqual(restored.first?.acknowledged, true)

        let failingBackend = FakeStoreBackend(syncError: StoreKitError.userCancelled)
        let failingClient = SKBStoreClient(backend: failingBackend) { _ in }

        await assertBridgeError(SKBErrorCode.interrupted) {
            _ = try await self.restore(failingClient)
        }
    }

    func testFinishValidatesTransactionIdAndForwardsToBackend() async throws {
        let backend = FakeStoreBackend()
        let client = SKBStoreClient(backend: backend) { _ in }

        try await finish(client, transactionId: "42")
        XCTAssertEqual(backend.finishedTransactionIds, [42])

        await assertBridgeError(SKBErrorCode.unexpected) {
            try await self.finish(client, transactionId: "not-a-number")
        }
    }

    func testUpdatesEmitNewPurchasesSuppressDirectDuplicatesAndFinishRevokedTransactions() async throws {
        let directTx = sampleTransaction(id: 100, productId: "coins_100", kind: .consumable)
        let approvedTx = sampleTransaction(id: 101, productId: "coins_300", kind: .consumable)
        let revokedTx = sampleTransaction(id: 102, productId: "pro_unlock", kind: .nonConsumable, isRevoked: true)
        let unverifiedTx = sampleTransaction(id: 103, productId: "tampered", kind: .consumable, isVerified: false)

        let backend = FakeStoreBackend(purchaseHandler: { _, _ in .success(directTx) })
        let received = Locked<[SKBPurchase]>([])
        let approvedArrived = expectation(description: "Approved update arrived")
        let client = SKBStoreClient(backend: backend) { purchase in
            received.withLock { $0.append(purchase) }
            if purchase.transactionId == "101" {
                approvedArrived.fulfill()
            }
        }

        _ = try await purchase(client, productId: "coins_100", accountToken: accountToken)

        backend.emitUpdate(directTx)
        backend.emitUpdate(unverifiedTx)
        backend.emitUpdate(revokedTx)
        backend.emitUpdate(approvedTx)

        await fulfillment(of: [approvedArrived], timeout: 2.0)

        let updates = received.withLock { $0 }
        XCTAssertEqual(updates.map(\.transactionId), ["101"])
        XCTAssertEqual(backend.finishedTransactionIds, [102])
    }

    private func sampleTransaction(
        id: UInt64,
        productId: String,
        accountToken: UUID? = nil,
        kind: BackendProductKind,
        isRevoked: Bool = false,
        isVerified: Bool = true,
        verificationErrorDescription: String? = nil
    ) -> BackendTransaction {
        BackendTransaction(
            id: id,
            productId: productId,
            quantity: 1,
            jwsRepresentation: "jws-\(id)",
            appAccountToken: accountToken,
            kind: kind,
            isRevoked: isRevoked,
            isVerified: isVerified,
            verificationErrorDescription: verificationErrorDescription
        )
    }

    private func fetchProducts(_ client: SKBStoreClient, ids: [String]) async throws -> [SKBProduct] {
        try await withCheckedThrowingContinuation { cont in
            client.products(for: ids) { found, error in
                if let error { cont.resume(throwing: error) } else { cont.resume(returning: found ?? []) }
            }
        }
    }

    private static func purchase(_ client: SKBStoreClient, productId: String, accountToken: String) async throws -> SKBPurchaseOutcome {
        try await withCheckedThrowingContinuation { cont in
            client.purchase(productId: productId, appAccountToken: accountToken) { outcome, error in
                if let error { cont.resume(throwing: error) } else if let outcome { cont.resume(returning: outcome) }
            }
        }
    }

    private func purchase(_ client: SKBStoreClient, productId: String, accountToken: String) async throws -> SKBPurchaseOutcome {
        try await Self.purchase(client, productId: productId, accountToken: accountToken)
    }

    private func heldPurchases(_ client: SKBStoreClient) async throws -> [SKBPurchase] {
        try await withCheckedThrowingContinuation { cont in
            client.purchases { purchases, error in
                if let error { cont.resume(throwing: error) } else { cont.resume(returning: purchases ?? []) }
            }
        }
    }

    private func restore(_ client: SKBStoreClient) async throws -> [SKBPurchase] {
        try await withCheckedThrowingContinuation { cont in
            client.restore { purchases, error in
                if let error { cont.resume(throwing: error) } else { cont.resume(returning: purchases ?? []) }
            }
        }
    }

    private func finish(_ client: SKBStoreClient, transactionId: String) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            client.finish(transactionId: transactionId) { error in
                if let error { cont.resume(throwing: error) } else { cont.resume() }
            }
        }
    }

    private func assertBridgeError(_ expectedCode: SKBErrorCode, _ operation: @escaping () async throws -> Void) async {
        do {
            try await operation()
            XCTFail("Expected BridgeError(\(expectedCode.rawValue))")
        } catch let error as NSError {
            XCTAssertEqual(error.domain, BridgeError.errorDomain)
            XCTAssertEqual(error.code, expectedCode.rawValue)
        }
    }
}

private final class FakeStoreBackend: StoreBackend, @unchecked Sendable {

    private struct MutableState {
        var syncCalls = 0
        var finishedTransactionIds: [UInt64] = []
        var updateContinuation: AsyncStream<BackendTransaction>.Continuation?
        var pendingUpdates: [BackendTransaction] = []
    }

    let canMakePayments: Bool
    private let catalogue: [BackendProduct]
    private let unfinished: [BackendTransaction]
    private let entitlements: [BackendTransaction]
    private let syncError: Error?
    private let purchaseHandler: @Sendable (String, UUID) async throws -> BackendPurchaseResult
    private let state = Locked(MutableState())

    var syncCalls: Int { state.withLock { $0.syncCalls } }
    var finishedTransactionIds: [UInt64] { state.withLock { $0.finishedTransactionIds } }

    init(
        canMakePayments: Bool = true,
        catalogue: [BackendProduct] = [],
        unfinished: [BackendTransaction] = [],
        entitlements: [BackendTransaction] = [],
        syncError: Error? = nil,
        purchaseHandler: @escaping @Sendable (String, UUID) async throws -> BackendPurchaseResult = { _, _ in .userCancelled }
    ) {
        self.canMakePayments = canMakePayments
        self.catalogue = catalogue
        self.unfinished = unfinished
        self.entitlements = entitlements
        self.syncError = syncError
        self.purchaseHandler = purchaseHandler
    }

    func makeUpdateStream() -> AsyncStream<BackendTransaction> {
        AsyncStream { continuation in
            let buffered = state.withLock { current -> [BackendTransaction] in
                current.updateContinuation = continuation
                let queued = current.pendingUpdates
                current.pendingUpdates = []
                return queued
            }
            for tx in buffered {
                continuation.yield(tx)
            }
        }
    }

    func emitUpdate(_ transaction: BackendTransaction) {
        let continuation = state.withLock { current -> AsyncStream<BackendTransaction>.Continuation? in
            if let cont = current.updateContinuation {
                return cont
            }
            current.pendingUpdates.append(transaction)
            return nil
        }
        continuation?.yield(transaction)
    }

    func products(for ids: [String]) async throws -> [BackendProduct] {
        let requested = Set(ids)
        return catalogue.filter { requested.contains($0.id) }
    }

    func purchase(productId: String, accountToken: UUID) async throws -> BackendPurchaseResult {
        try await purchaseHandler(productId, accountToken)
    }

    func unfinishedTransactions() async -> [BackendTransaction] {
        unfinished
    }

    func currentEntitlements() async -> [BackendTransaction] {
        entitlements
    }

    func sync() async throws {
        state.withLock { $0.syncCalls += 1 }
        if let syncError { throw syncError }
    }

    func finish(transactionId: UInt64) async {
        state.withLock { $0.finishedTransactionIds.append(transactionId) }
    }
}

private actor AsyncGate {
    private var opened = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if opened { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        opened = true
        let pending = waiters
        waiters = []
        pending.forEach { $0.resume() }
    }
}
