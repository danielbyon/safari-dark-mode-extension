import Foundation

/// StoreKit product categories used when validating a purchase route.
enum StoreKitProductKind: Equatable, Sendable {
    /// An auto-renewable subscription product.
    case autoRenewable

    /// A one-time product that remains active until revoked.
    case nonConsumable

    /// A product category outside the routes supported by this experiment.
    case other
}

/// The access-relevant result of a verified StoreKit transaction.
enum StoreKitTransactionDisposition: Sendable {
    /// A verified transaction for a supported product route.
    case entitlement(VerifiedEntitlement)

    /// A verified revocation for one transaction identifier.
    case revocation(transactionID: String)

    /// A verified transaction that does not match a supported route.
    case unsupported
}

/// Holds verified transaction data until the ledger has handled it.
struct StoreKitPurchaseTransaction: Sendable {
    let disposition: StoreKitTransactionDisposition

    /// Completes StoreKit delivery after the local access update succeeds or is rejected.
    let finishAction: @Sendable () async -> Void
}

/// A purchase result after the platform adapter has handled StoreKit verification.
enum StoreKitPurchaseResult: Sendable {
    /// StoreKit returned a verified transaction.
    case verified(StoreKitPurchaseTransaction)

    /// StoreKit is waiting for an external approval.
    case pending

    /// The customer cancelled the purchase.
    case cancelled

    /// StoreKit did not provide a verified transaction.
    case unverified
}

/// Describes whether a transaction update can safely change local entitlement state.
enum StoreKitTransactionUpdate: Sendable {
    /// A verified transaction that the access service can apply.
    case verified(StoreKitPurchaseTransaction)

    /// StoreKit could not verify the transaction update.
    case unverified

    /// A verified transaction could not be mapped to a supported entitlement.
    case unsupported(finishAction: @Sendable () async -> Void)
}

/// Localized product details and a purchase operation for one StoreKit product.
struct StoreKitProductRecord: Sendable {
    let productID: String
    let kind: StoreKitProductKind
    let displayName: String
    let displayPrice: String
    let subscriptionGroupID: String?
    let isFamilyShareable: Bool
    let isEligibleForIntroOffer: Bool
    let purchaseAction: @Sendable () async throws -> StoreKitPurchaseResult
}

/// Supplies StoreKit observations as values the access service can order and test.
struct StoreKitAccessAdapter: Sendable {
    typealias ProductLookupAction = @Sendable ([String]) async throws -> [StoreKitProductRecord]
    typealias CurrentEntitlementsAction = @Sendable (Date) async -> CurrentEntitlementsRead
    typealias TransactionUpdatesAction = @Sendable () -> AsyncStream<StoreKitTransactionUpdate>
    typealias RestorePurchasesAction = @Sendable () async throws -> Void

    let productLookupAction: ProductLookupAction
    let currentEntitlementsAction: CurrentEntitlementsAction
    let transactionUpdatesAction: TransactionUpdatesAction
    let restorePurchasesAction: RestorePurchasesAction

    init(
        productLookupAction: @escaping ProductLookupAction,
        currentEntitlementsAction: @escaping CurrentEntitlementsAction,
        transactionUpdatesAction: @escaping TransactionUpdatesAction = {
            AsyncStream { $0.finish() }
        },
        restorePurchasesAction: @escaping RestorePurchasesAction = {}
    ) {
        self.productLookupAction = productLookupAction
        self.currentEntitlementsAction = currentEntitlementsAction
        self.transactionUpdatesAction = transactionUpdatesAction
        self.restorePurchasesAction = restorePurchasesAction
    }
}
