import Foundation

@objc(SKBPurchaseResultKind)
public enum SKBPurchaseResultKind: Int, Sendable {
    case purchased = 0
    case pending = 1
    case cancelled = 2
}

@objc(SKBProduct)
public final class SKBProduct: NSObject, Sendable {

    @objc public let identifier: String
    @objc public let title: String
    @objc public let productDescription: String
    @objc public let displayPrice: String
    @objc public let priceMicros: Int64
    @objc public let currencyCode: String

    init(
        identifier: String,
        title: String,
        productDescription: String,
        displayPrice: String,
        priceMicros: Int64,
        currencyCode: String
    ) {
        self.identifier = identifier
        self.title = title
        self.productDescription = productDescription
        self.displayPrice = displayPrice
        self.priceMicros = priceMicros
        self.currencyCode = currencyCode
        super.init()
    }

    convenience init(_ product: BackendProduct) {
        self.init(
            identifier: product.id,
            title: product.title,
            productDescription: product.description,
            displayPrice: product.displayPrice,
            priceMicros: StoreKitBridge.priceMicros(from: product.price),
            currencyCode: product.currencyCode
        )
    }
}

@objc(SKBPurchase)
public final class SKBPurchase: NSObject, Sendable {

    @objc public let productId: String
    @objc public let quantity: Int
    @objc public let jwsRepresentation: String
    @objc public let appAccountToken: String?
    @objc public let transactionId: String
    @objc public let acknowledged: Bool

    init(
        productId: String,
        quantity: Int,
        jwsRepresentation: String,
        appAccountToken: String?,
        transactionId: String,
        acknowledged: Bool
    ) {
        self.productId = productId
        self.quantity = quantity
        self.jwsRepresentation = jwsRepresentation
        self.appAccountToken = appAccountToken
        self.transactionId = transactionId
        self.acknowledged = acknowledged
        super.init()
    }

    convenience init(_ transaction: BackendTransaction, acknowledged: Bool) {
        self.init(
            productId: transaction.productId,
            quantity: transaction.quantity,
            jwsRepresentation: transaction.jwsRepresentation,
            appAccountToken: transaction.appAccountToken?.uuidString.lowercased(),
            transactionId: String(transaction.id),
            acknowledged: acknowledged
        )
    }

    public override var description: String {
        "SKBPurchase(productId=\(productId), quantity=\(quantity), transactionId=\(transactionId), acknowledged=\(acknowledged))"
    }
}

@objc(SKBPurchaseOutcome)
public final class SKBPurchaseOutcome: NSObject, Sendable {

    @objc public let kind: SKBPurchaseResultKind
    @objc public let purchase: SKBPurchase?

    init(kind: SKBPurchaseResultKind, purchase: SKBPurchase?) {
        self.kind = kind
        self.purchase = purchase
        super.init()
    }

    static func purchased(_ purchase: SKBPurchase) -> SKBPurchaseOutcome {
        SKBPurchaseOutcome(kind: .purchased, purchase: purchase)
    }

    static func pending() -> SKBPurchaseOutcome {
        SKBPurchaseOutcome(kind: .pending, purchase: nil)
    }

    static func cancelled() -> SKBPurchaseOutcome {
        SKBPurchaseOutcome(kind: .cancelled, purchase: nil)
    }
}
