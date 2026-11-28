import Foundation
import StoreKit
#if canImport(UIKit)
import UIKit
#endif

enum BackendProductKind: Sendable {
    case consumable
    case nonConsumable
    case unsupported

    var isSupported: Bool {
        self == .consumable || self == .nonConsumable
    }

    init(_ type: Product.ProductType) {
        switch type {
        case .consumable:
            self = .consumable
        case .nonConsumable:
            self = .nonConsumable
        default:
            self = .unsupported
        }
    }
}

struct BackendProduct: Sendable {
    let id: String
    let title: String
    let description: String
    let displayPrice: String
    let price: Decimal
    let currencyCode: String
    let kind: BackendProductKind

    init(
        id: String,
        title: String,
        description: String,
        displayPrice: String,
        price: Decimal,
        currencyCode: String,
        kind: BackendProductKind
    ) {
        self.id = id
        self.title = title
        self.description = description
        self.displayPrice = displayPrice
        self.price = price
        self.currencyCode = currencyCode
        self.kind = kind
    }

    init(_ product: Product) {
        self.init(
            id: product.id,
            title: product.displayName,
            description: product.description,
            displayPrice: product.displayPrice,
            price: product.price,
            currencyCode: product.priceFormatStyle.currencyCode,
            kind: BackendProductKind(product.type)
        )
    }
}

struct BackendTransaction: Sendable {
    let id: UInt64
    let productId: String
    let quantity: Int
    let jwsRepresentation: String
    let appAccountToken: UUID?
    let kind: BackendProductKind
    let isRevoked: Bool
    let isVerified: Bool
    let verificationErrorDescription: String?

    init(
        id: UInt64,
        productId: String,
        quantity: Int,
        jwsRepresentation: String,
        appAccountToken: UUID?,
        kind: BackendProductKind,
        isRevoked: Bool = false,
        isVerified: Bool = true,
        verificationErrorDescription: String? = nil
    ) {
        self.id = id
        self.productId = productId
        self.quantity = quantity
        self.jwsRepresentation = jwsRepresentation
        self.appAccountToken = appAccountToken
        self.kind = kind
        self.isRevoked = isRevoked
        self.isVerified = isVerified
        self.verificationErrorDescription = verificationErrorDescription
    }

    init(_ verification: VerificationResult<Transaction>) {
        switch verification {
        case .verified(let transaction):
            self.init(
                id: transaction.id,
                productId: transaction.productID,
                quantity: transaction.purchasedQuantity,
                jwsRepresentation: verification.jwsRepresentation,
                appAccountToken: transaction.appAccountToken,
                kind: BackendProductKind(transaction.productType),
                isRevoked: transaction.revocationDate != nil,
                isVerified: true
            )
        case .unverified(let transaction, let error):
            self.init(
                id: transaction.id,
                productId: transaction.productID,
                quantity: transaction.purchasedQuantity,
                jwsRepresentation: verification.jwsRepresentation,
                appAccountToken: transaction.appAccountToken,
                kind: BackendProductKind(transaction.productType),
                isRevoked: transaction.revocationDate != nil,
                isVerified: false,
                verificationErrorDescription: error.localizedDescription
            )
        }
    }
}

enum BackendPurchaseResult: Sendable {
    case success(BackendTransaction)
    case pending
    case userCancelled
}

protocol StoreBackend: Sendable {
    var canMakePayments: Bool { get }
    func makeUpdateStream() -> AsyncStream<BackendTransaction>
    func products(for ids: [String]) async throws -> [BackendProduct]
    func purchase(productId: String, accountToken: UUID) async throws -> BackendPurchaseResult
    func unfinishedTransactions() async -> [BackendTransaction]
    func currentEntitlements() async -> [BackendTransaction]
    func sync() async throws
    func finish(transactionId: UInt64) async
}

struct LiveStoreKitBackend: StoreBackend {

    var canMakePayments: Bool {
        AppStore.canMakePayments
    }

    func makeUpdateStream() -> AsyncStream<BackendTransaction> {
        AsyncStream { continuation in
            let task = Task {
                for await result in Transaction.updates {
                    continuation.yield(BackendTransaction(result))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    func products(for ids: [String]) async throws -> [BackendProduct] {
        try await Product.products(for: ids).map(BackendProduct.init)
    }

    func purchase(productId: String, accountToken: UUID) async throws -> BackendPurchaseResult {
        let fetched = try await Product.products(for: [productId])
        guard let product = fetched.first(where: { $0.id == productId && BackendProductKind($0.type).isSupported }) else {
            throw BridgeError(.productUnavailable, "App Store does not sell \(productId) here")
        }
        let result = try await executePurchase(product: product, options: [.appAccountToken(accountToken)])
        switch result {
        case .success(let verification):
            return .success(BackendTransaction(verification))
        case .pending:
            return .pending
        case .userCancelled:
            return .userCancelled
        @unknown default:
            throw BridgeError(.unexpected, "StoreKit returned an unknown purchase result")
        }
    }

    func unfinishedTransactions() async -> [BackendTransaction] {
        var results: [BackendTransaction] = []
        for await result in Transaction.unfinished {
            results.append(BackendTransaction(result))
        }
        return results
    }

    func currentEntitlements() async -> [BackendTransaction] {
        var results: [BackendTransaction] = []
        for await result in Transaction.currentEntitlements {
            results.append(BackendTransaction(result))
        }
        return results
    }

    func sync() async throws {
        try await AppStore.sync()
    }

    func finish(transactionId: UInt64) async {
        for await result in Transaction.unfinished {
            guard case .verified(let transaction) = result, transaction.id == transactionId else { continue }
            await transaction.finish()
            break
        }
    }

    private func executePurchase(
        product: Product,
        options: Set<Product.PurchaseOption>
    ) async throws -> Product.PurchaseResult {
        #if canImport(UIKit)
        let scene = await activeWindowScene()
        guard let scene else {
            throw BridgeError(.busy, "No active foreground scene to show the purchase sheet over")
        }
        if #available(iOS 18.2, *) {
            return try await product.purchase(confirmIn: scene, options: options)
        }
        return try await product.purchase(options: options)
        #else
        return try await product.purchase(options: options)
        #endif
    }

    #if canImport(UIKit)
    @MainActor
    private func activeWindowScene() -> UIWindowScene? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
    }
    #endif
}
