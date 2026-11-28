import Foundation
import StoreKit

@objc(SKBErrorCode)
public enum SKBErrorCode: Int, Sendable {
    case unavailable = 1
    case productUnavailable = 2
    case busy = 3
    case interrupted = 4
    case unexpected = 5
}

struct BridgeError: CustomNSError, LocalizedError {

    static let errorDomain = "StoreKitBridge"

    let errorCode: Int
    let errorDescription: String?

    init(_ code: SKBErrorCode, _ description: String) {
        errorCode = code.rawValue
        errorDescription = description
    }
}

func isUserCancelled(_ error: Error) -> Bool {
    if case StoreKitError.userCancelled = error { return true }
    if let skError = error as? SKError, skError.code == .paymentCancelled { return true }
    return false
}

func bridgeError(from error: Error) -> NSError {
    if let bridge = error as? BridgeError {
        return bridge as NSError
    }
    if let purchaseError = error as? Product.PurchaseError {
        return BridgeError(purchaseErrorCode(purchaseError), purchaseError.localizedDescription) as NSError
    }
    if let storeKitError = error as? StoreKitError {
        return BridgeError(storeKitErrorCode(storeKitError), storeKitError.localizedDescription) as NSError
    }
    if let skError = error as? SKError {
        return BridgeError(skErrorCode(skError), skError.localizedDescription) as NSError
    }
    if error is URLError {
        return BridgeError(.interrupted, error.localizedDescription) as NSError
    }
    return BridgeError(.unexpected, error.localizedDescription) as NSError
}

private func purchaseErrorCode(_ error: Product.PurchaseError) -> SKBErrorCode {
    switch error {
    case .purchaseNotAllowed:
        return .unavailable
    case .productUnavailable, .ineligibleForOffer:
        return .productUnavailable
    case .invalidQuantity, .invalidOfferIdentifier, .invalidOfferPrice, .invalidOfferSignature, .missingOfferParameters:
        return .unexpected
    default:
        return .unexpected
    }
}

private func storeKitErrorCode(_ error: StoreKitError) -> SKBErrorCode {
    switch error {
    case .unsupported:
        return .unavailable
    case .notAvailableInStorefront, .notEntitled:
        return .productUnavailable
    case .networkError, .systemError, .userCancelled:
        return .interrupted
    case .unknown:
        return .unexpected
    default:
        return .unexpected
    }
}

private func skErrorCode(_ error: SKError) -> SKBErrorCode {
    switch error.code {
    case .paymentNotAllowed:
        return .unavailable
    case .storeProductNotAvailable:
        return .productUnavailable
    case .paymentCancelled, .cloudServiceNetworkConnectionFailed:
        return .interrupted
    default:
        return .unexpected
    }
}
