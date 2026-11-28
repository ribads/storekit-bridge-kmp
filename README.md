# StoreKitBridge

Objective-C bridge over StoreKit 2 for [Synapse](https://ribads.com)'s `core:in-app-purchase` Kotlin Multiplatform module.

You don't call this package from Swift. Synapse drives it from Kotlin through a hand-mirrored Objective-C header, so your app adds the package and writes no StoreKit code.

## Requirements

- iOS 16 or later.
- A static Kotlin framework (`isStatic = true`), which is what Synapse's project template generates.

## Install

In Xcode, choose **File > Add Package Dependencies**, add the URL below, and link the `StoreKitBridge` library product to your app target.

```text
https://github.com/ribads/storekit-bridge-kmp
```

Use the dependency rule **Up to Next Minor Version** from `0.0.1`. In a `Package.swift`:

```swift
.package(url: "https://github.com/ribads/storekit-bridge-kmp", .upToNextMinor(from: "0.0.1"))
```

## How it fits together

StoreKit 2 is Swift-only, and Kotlin/Native calls Objective-C. This package exposes a small `@objc` surface (`SKBStoreClient`, `SKBProduct`, `SKBPurchase`, `SKBPurchaseOutcome`) for consumables and non-consumables:

- Fetches products with localized display prices, exact price micros and ISO 4217 currency codes.
- Launches the App Store purchase sheet with an `appAccountToken` UUID, using `UIWindowScene` confirmation on iOS 18.2 and later.
- Listens to `Transaction.updates` for approved Ask to Buy purchases and external updates.
- Reads held purchases from `Transaction.unfinished` and `Transaction.currentEntitlements`, and supports explicit `AppStore.sync()` restoration.
- Finishes verified transactions after server verification.

## Troubleshooting

**`Undefined symbol: _OBJC_CLASS_$_SKBStoreClient`.** The app reaches `InAppPurchases` but doesn't link this package. Add the `StoreKitBridge` library product to the app target.

## Develop

Run the unit tests on macOS:

```sh
swift test
```

The Objective-C surface is a public contract mirrored by hand in `core/in-app-purchase/src/nativeInterop/cinterop/StoreKitBridge.h`, so renaming a selector fails at link or run time rather than compile time. `ObjectiveCContractTests` pins every class name, selector and enum raw value.
