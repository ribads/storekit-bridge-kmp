import Foundation

@objc(SKBStoreClient)
public final class SKBStoreClient: NSObject, Sendable {

    private struct State {
        var purchasing = false
        var deliveredTransactionIds: Set<UInt64> = []
        var updatesTask: Task<Void, Never>?
    }

    private let backend: any StoreBackend
    private let onUpdate: @Sendable (SKBPurchase) -> Void
    private let state = Locked(State())

    @objc(initWithUpdateHandler:)
    public convenience init(onUpdate: @escaping @Sendable (SKBPurchase) -> Void) {
        self.init(backend: LiveStoreKitBackend(), onUpdate: onUpdate)
    }

    init(backend: any StoreBackend, onUpdate: @escaping @Sendable (SKBPurchase) -> Void) {
        self.backend = backend
        self.onUpdate = onUpdate
        super.init()
        let updates = backend.makeUpdateStream()
        let task = Task { [weak self] in
            for await transaction in updates {
                guard let self else { break }
                await self.handleTransactionUpdate(transaction)
            }
        }
        state.withLock { $0.updatesTask = task }
    }

    deinit {
        state.withLock { $0.updatesTask }?.cancel()
    }

    @objc(productsForIds:completion:)
    public func products(
        for productIds: [String],
        completion: @escaping @Sendable ([SKBProduct]?, NSError?) -> Void
    ) {
        Task {
            do {
                guard backend.canMakePayments else {
                    throw BridgeError(.unavailable, "In-app purchases are not allowed on this device")
                }
                let fetched = try await backend.products(for: productIds)
                let supported = fetched
                    .filter { $0.kind.isSupported }
                    .map(SKBProduct.init)
                completion(supported, nil)
            } catch {
                completion(nil, bridgeError(from: error))
            }
        }
    }

    @objc(purchaseProductId:appAccountToken:completion:)
    public func purchase(
        productId: String,
        appAccountToken: String,
        completion: @escaping @Sendable (SKBPurchaseOutcome?, NSError?) -> Void
    ) {
        guard let accountUuid = UUID(uuidString: appAccountToken) else {
            completion(nil, BridgeError(.unexpected, "Invalid account token") as NSError)
            return
        }
        let acquired = state.withLock { current -> Bool in
            guard !current.purchasing else { return false }
            current.purchasing = true
            return true
        }
        guard acquired else {
            completion(nil, BridgeError(.busy, "A purchase sheet is already open") as NSError)
            return
        }

        Task {
            defer {
                state.withLock { $0.purchasing = false }
            }
            do {
                guard backend.canMakePayments else {
                    throw BridgeError(.unavailable, "In-app purchases are not allowed on this device")
                }
                let result = try await backend.purchase(productId: productId, accountToken: accountUuid)
                switch result {
                case .success(let transaction):
                    guard transaction.isVerified else {
                        let detail = transaction.verificationErrorDescription ?? "unverified"
                        throw BridgeError(.unexpected, "StoreKit could not verify the transaction: \(detail)")
                    }
                    _ = state.withLock { $0.deliveredTransactionIds.insert(transaction.id) }
                    completion(.purchased(SKBPurchase(transaction, acknowledged: false)), nil)
                case .pending:
                    completion(.pending(), nil)
                case .userCancelled:
                    completion(.cancelled(), nil)
                }
            } catch {
                if isUserCancelled(error) {
                    completion(.cancelled(), nil)
                } else {
                    completion(nil, bridgeError(from: error))
                }
            }
        }
    }

    @objc(purchasesWithCompletion:)
    public func purchases(completion: @escaping @Sendable ([SKBPurchase]?, NSError?) -> Void) {
        Task {
            let held = await collectHeldPurchases()
            completion(held, nil)
        }
    }

    @objc(restoreWithCompletion:)
    public func restore(completion: @escaping @Sendable ([SKBPurchase]?, NSError?) -> Void) {
        Task {
            do {
                try await backend.sync()
                let held = await collectHeldPurchases()
                completion(held, nil)
            } catch {
                completion(nil, bridgeError(from: error))
            }
        }
    }

    @objc(finishTransactionId:completion:)
    public func finish(transactionId: String, completion: @escaping @Sendable (NSError?) -> Void) {
        Task {
            guard let id = UInt64(transactionId) else {
                completion(BridgeError(.unexpected, "Invalid App Store transaction id: \(transactionId)") as NSError)
                return
            }
            await backend.finish(transactionId: id)
            completion(nil)
        }
    }

    private func handleTransactionUpdate(_ transaction: BackendTransaction) async {
        guard transaction.isVerified, transaction.kind.isSupported else { return }
        if transaction.isRevoked {
            await backend.finish(transactionId: transaction.id)
            return
        }
        let alreadyDelivered = state.withLock { $0.deliveredTransactionIds.remove(transaction.id) != nil }
        guard !alreadyDelivered else { return }
        onUpdate(SKBPurchase(transaction, acknowledged: false))
    }

    private func collectHeldPurchases() async -> [SKBPurchase] {
        var byId: [UInt64: SKBPurchase] = [:]
        var order: [UInt64] = []

        for transaction in await backend.unfinishedTransactions() {
            guard transaction.isVerified, transaction.kind.isSupported, !transaction.isRevoked else { continue }
            if byId[transaction.id] == nil {
                order.append(transaction.id)
            }
            byId[transaction.id] = SKBPurchase(transaction, acknowledged: false)
        }

        for transaction in await backend.currentEntitlements() {
            guard transaction.isVerified, transaction.kind.isSupported, !transaction.isRevoked else { continue }
            if byId[transaction.id] != nil { continue }
            order.append(transaction.id)
            byId[transaction.id] = SKBPurchase(transaction, acknowledged: true)
        }

        return order.compactMap { byId[$0] }
    }
}
