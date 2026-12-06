import Foundation
import StoreKit

/// A localized product record for a containing app's purchase screen.
public struct StoreKitProductOffer: Equatable, Sendable {
    /// The purchase route represented by this product.
    public let route: PurchaseRoute

    /// The product identifier configured in StoreKit.
    public let productID: String

    /// The product's localized display name.
    public let displayName: String

    /// The product's localized price.
    public let displayPrice: String

    /// The subscription group identifier, or nil for the permanent product.
    public let subscriptionGroupID: String?

    /// Whether the product can be shared with family members.
    public let isFamilyShareable: Bool

    /// Whether StoreKit reports eligibility for the group's introductory offer.
    public let isEligibleForIntroOffer: Bool

    /// Whether the current access state permits a new purchase on this route.
    public let isAvailableForPurchase: Bool
}

/// The outcome of an explicit purchase request.
public enum StoreKitPurchaseOutcome: Equatable, Sendable {
    /// StoreKit verified the purchase and the service refreshed its access state.
    case purchased(AccessState)

    /// Existing verified access already covers the requested route.
    case alreadyEntitled(AccessState)

    /// StoreKit is waiting for an external approval, such as Ask to Buy.
    case pending

    /// The customer cancelled the purchase.
    case cancelled

    /// Current access is unknown, so a new purchase is not allowed.
    case accessUnknown

    /// StoreKit could not verify the purchase transaction.
    case verificationFailed
}

/// Errors that prevent the StoreKit experiment from completing a requested operation.
public enum StoreKitAccessError: Error {
    /// StoreKit did not return the requested product identifier.
    case productUnavailable(String)

    /// The configured product type does not match its purchase route.
    case productTypeMismatch(String)
}

/// Captures the account and ledger context that a purchase result must still match.
struct PurchaseContext: Equatable, Sendable {
    let accountContextToken: UUID
    let ledgerContextGeneration: UInt64
}

/// Reads verified StoreKit state and publishes it to a durable, ordered entitlement ledger.
public actor StoreKitAccessService {
    private let ledger: EntitlementLedger
    private let purchaseAction: @Sendable (Product) async throws -> Product.PurchaseResult
    /// Loads product records for offer display and purchase requests.
    private let productLookupAction: @Sendable ([String]) async throws -> [Product]
    private let currentEntitlementsAction: (@Sendable (Date) async -> CurrentEntitlementsRead)?
    private var updatesTask: Task<Void, Never>?
    private var confirmedCurrentEntitlementsToken: UUID?
    /// Changes before an account-context transition suspends.
    private var accountContextToken = UUID()

    /// Creates a local ledger at a caller-provided location.
    public init(snapshotURL: URL) throws {
        let store = try FileLedgerSnapshotStore(url: snapshotURL)
        ledger = try EntitlementLedger(store: store)
        currentEntitlementsAction = nil
        purchaseAction = { product in
            try await product.purchase()
        }
        productLookupAction = { productIDs in
            try await Product.products(for: productIDs)
        }
    }

    init(
        ledger: EntitlementLedger,
        purchaseAction: @escaping @Sendable (Product) async throws -> Product.PurchaseResult = { product in
            try await product.purchase()
        },
        productLookupAction: @escaping @Sendable ([String]) async throws -> [Product] = { productIDs in
            try await Product.products(for: productIDs)
        },
        currentEntitlementsAction: (@Sendable (Date) async -> CurrentEntitlementsRead)? = nil
    ) {
        self.ledger = ledger
        self.purchaseAction = purchaseAction
        self.productLookupAction = productLookupAction
        self.currentEntitlementsAction = currentEntitlementsAction
    }

    /// Returns localized prices and the product's subscription and Family Sharing metadata.
    public func productOffers() async throws -> [StoreKitProductOffer] {
        let offerContextToken = accountContextToken
        let products = try await productLookupAction(PurchaseRoute.allCases.map(\.productID))
        var offerDetails: [(
            route: PurchaseRoute,
            productID: String,
            displayName: String,
            displayPrice: String,
            subscriptionGroupID: String?,
            isFamilyShareable: Bool,
            isEligibleForIntroOffer: Bool
        )] = []
        for product in products {
            guard let route = PurchaseRoute(productID: product.id) else {
                continue
            }

            let groupID: String?
            let eligible: Bool
            if route.isSubscription {
                guard let subscription = product.subscription,
                      productTypeMatches(product.type, for: route) else {
                    throw StoreKitAccessError.productTypeMismatch(product.id)
                }

                groupID = subscription.subscriptionGroupID
                eligible = await subscription.isEligibleForIntroOffer
            } else {
                guard productTypeMatches(product.type, for: route) else {
                    throw StoreKitAccessError.productTypeMismatch(product.id)
                }

                groupID = nil
                eligible = false
            }

            offerDetails.append((
                route: route,
                productID: product.id,
                displayName: product.displayName,
                displayPrice: product.displayPrice,
                subscriptionGroupID: groupID,
                isFamilyShareable: product.isFamilyShareable,
                isEligibleForIntroOffer: eligible
            ))
        }

        let access = await accessForOperation(contextToken: offerContextToken)
        let accessIsCurrent = offerContextToken == accountContextToken &&
            confirmedCurrentEntitlementsToken == offerContextToken
        let state = access?.state ?? unknownAccessState()
        return offerDetails.map { offer in
            StoreKitProductOffer(
                route: offer.route,
                productID: offer.productID,
                displayName: offer.displayName,
                displayPrice: offer.displayPrice,
                subscriptionGroupID: offer.subscriptionGroupID,
                isFamilyShareable: offer.isFamilyShareable,
                isEligibleForIntroOffer: offer.isEligibleForIntroOffer,
                isAvailableForPurchase: accessIsCurrent &&
                    PurchaseOfferPolicy.allows(offer.route, given: state)
            )
        }
        .sorted { $0.route.rawValue < $1.route.rawValue }
    }

    /// Returns the latest locally published access state without extending its boundary.
    public func accessState(at date: Date = Date()) async -> AccessState {
        let contextToken = accountContextToken
        guard confirmedCurrentEntitlementsToken == contextToken else {
            return unknownAccessState()
        }

        let state = await ledger.state(at: date)
        guard accountContextToken == contextToken,
              confirmedCurrentEntitlementsToken == contextToken else {
            return unknownAccessState()
        }

        return state
    }

    /// Refreshes from StoreKit's current entitlements and verified subscription status.
    public func refresh() async -> AccessState {
        let readContextToken = accountContextToken
        let ticket = await ledger.beginRefresh()
        let observedAt = Date()
        let read: CurrentEntitlementsRead
        if let currentEntitlementsAction {
            read = await currentEntitlementsAction(observedAt)
        } else {
            read = await currentEntitlements(at: observedAt)
        }
        let transactionIDs = Set(read.entitlements.map(\.transactionID))
        let readIsComplete = read.isComplete &&
            transactionIDs.count == read.entitlements.count &&
            read.entitlements.allSatisfy(\.isWellFormed)
        do {
            for transactionID in read.revokedTransactionIDs {
                try await ledger.recordVerifiedRevocation(
                    transactionID: transactionID,
                    contextGeneration: ticket.contextGeneration,
                    observedAt: observedAt
                )
            }
            let observation: RefreshObservation = readIsComplete
                ? .complete(read.entitlements)
                : .incomplete(read.entitlements)
            let disposition = try await ledger.apply(observation, for: ticket, observedAt: observedAt)
            let currentGeneration = await ledger.currentContextGeneration()
            if disposition == .applied,
               readIsComplete,
               accountContextToken == readContextToken,
               ticket.contextGeneration == currentGeneration {
                confirmedCurrentEntitlementsToken = readContextToken
            }
        } catch {
            return await accessState(at: Date())
        }
        return await accessState(at: Date())
    }

    /// Starts listening for verified transaction changes while this process is active.
    public func startTransactionUpdates() async {
        guard updatesTask == nil else {
            return
        }

        let contextGeneration = await ledger.currentContextGeneration()
        updatesTask = Task {
            for await result in StoreKit.Transaction.updates {
                guard !Task.isCancelled else {
                    break
                }

                await self.process(result, contextGeneration: contextGeneration)
            }
        }
    }

    /// Stops the in-process transaction listener.
    public func stopTransactionUpdates() {
        updatesTask?.cancel()
        updatesTask = nil
    }

    /// Records a known account-context change, retires prior evidence, and refreshes StoreKit.
    public func accountContextDidChange() async throws -> AccessState {
        accountContextToken = UUID()
        confirmedCurrentEntitlementsToken = nil
        updatesTask?.cancel()
        updatesTask = nil
        _ = try await ledger.advanceAccountContext()
        confirmedCurrentEntitlementsToken = nil
        await startTransactionUpdates()
        return await refresh()
    }

    /// Purchases a product after checking whether current evidence already satisfies the route.
    public func purchase(_ route: PurchaseRoute) async throws -> StoreKitPurchaseOutcome {
        try await purchase(route, afterPreflightStateRead: { _ in })
    }

    /// Lets tests pause after the preflight read to exercise account-context races.
    func purchase(
        _ route: PurchaseRoute,
        afterPreflightStateRead: @Sendable (AccessState) async -> Void
    ) async throws -> StoreKitPurchaseOutcome {
        guard let purchaseContext = await capturePurchaseContext() else {
            return .accessUnknown
        }
        guard let preflight = await accessForOperation(contextToken: purchaseContext.accountContextToken) else {
            return .accessUnknown
        }

        let current = preflight.state
        await afterPreflightStateRead(current)
        guard await isCurrent(purchaseContext, ledgerRevision: preflight.revision) else {
            return .accessUnknown
        }
        guard current.status == .inactive || current.status == .valid else {
            return .accessUnknown
        }
        guard PurchaseOfferPolicy.allows(route, given: current) else {
            return .alreadyEntitled(current)
        }

        let products = try await productLookupAction([route.productID])
        guard await isCurrent(purchaseContext, ledgerRevision: preflight.revision) else {
            return .accessUnknown
        }
        guard let product = products.first else {
            throw StoreKitAccessError.productUnavailable(route.productID)
        }
        guard productTypeMatches(product.type, for: route) else {
            throw StoreKitAccessError.productTypeMismatch(route.productID)
        }
        guard await isCurrent(purchaseContext, ledgerRevision: preflight.revision) else {
            return .accessUnknown
        }

        let result = try await purchaseAction(product)
        return try await applyPurchaseResult(
            result,
            context: purchaseContext
        )
    }

    /// Captures the context that a returned purchase must match before publishing evidence.
    func capturePurchaseContext() async -> PurchaseContext? {
        let token = accountContextToken
        let generation = await ledger.currentContextGeneration()
        guard accountContextToken == token else {
            return nil
        }

        return PurchaseContext(accountContextToken: token, ledgerContextGeneration: generation)
    }

    /// Resolves StoreKit's purchase result without mixing it with preflight checks.
    private func applyPurchaseResult(
        _ result: Product.PurchaseResult,
        context: PurchaseContext
    ) async throws -> StoreKitPurchaseOutcome {
        switch result {
        case let .success(verification):
            return try await applyVerifiedPurchase(verification, context: context)
        case .pending:
            return .pending
        case .userCancelled:
            return .cancelled
        @unknown default:
            return .verificationFailed
        }
    }

    /// Publishes a verified transaction only if its original account context is still current.
    private func applyVerifiedPurchase(
        _ verification: VerificationResult<StoreKit.Transaction>,
        context: PurchaseContext
    ) async throws -> StoreKitPurchaseOutcome {
        guard case let .verified(transaction) = verification else {
            return .verificationFailed
        }
        guard await isCurrent(context) else {
            await transaction.finish()
            return .verificationFailed
        }

        if transaction.revocationDate != nil {
            let disposition = try await ledger.recordVerifiedRevocation(
                transactionID: String(transaction.id),
                contextGeneration: context.ledgerContextGeneration,
                observedAt: Date()
            )
            await transaction.finish()
            guard disposition == .applied, await isCurrent(context) else {
                return .verificationFailed
            }

            let state = await ledger.state(at: Date())
            guard await isCurrent(context) else {
                return .verificationFailed
            }

            return .purchased(state)
        }

        guard let entitlement = await makeEntitlement(from: transaction, at: Date()) else {
            await transaction.finish()
            return .verificationFailed
        }

        let outcome = try await applyVerifiedPurchase(entitlement, context: context)
        await transaction.finish()
        guard await isCurrent(context) else {
            return .verificationFailed
        }

        return outcome
    }

    /// Applies verified purchase evidence only while its captured context remains current.
    func applyVerifiedPurchase(
        _ entitlement: VerifiedEntitlement,
        context: PurchaseContext
    ) async throws -> StoreKitPurchaseOutcome {
        guard await isCurrent(context) else {
            return .verificationFailed
        }

        let disposition = try await ledger.applyVerifiedUpdate(
            entitlement,
            contextGeneration: context.ledgerContextGeneration,
            observedAt: Date()
        )
        guard disposition == .applied, await isCurrent(context) else {
            return .verificationFailed
        }

        let state = await ledger.state(at: Date())
        guard await isCurrent(context) else {
            return .verificationFailed
        }

        return .purchased(state)
    }

    /// Requests StoreKit synchronization after an explicit restore action, then refreshes state.
    public func restorePurchases() async throws -> AccessState {
        try await AppStore.sync()
        return await refresh()
    }

    private func process(
        _ result: VerificationResult<StoreKit.Transaction>,
        contextGeneration: UInt64
    ) async {
        guard case let .verified(transaction) = result else {
            return
        }

        do {
            if transaction.revocationDate != nil {
                try await ledger.recordVerifiedRevocation(
                    transactionID: String(transaction.id),
                    contextGeneration: contextGeneration,
                    observedAt: Date()
                )
            } else if let entitlement = await makeEntitlement(from: transaction, at: Date()) {
                try await ledger.applyVerifiedUpdate(
                    entitlement,
                    contextGeneration: contextGeneration,
                    observedAt: Date()
                )
            } else {
                return
            }
            await transaction.finish()
        } catch {
            // StoreKit can deliver the transaction again after a failed local commit.
        }
    }

    /// Returns access only after a complete current-entitlement read for this account context.
    private func accessForOperation(contextToken: UUID) async -> LedgerAccessSnapshot? {
        guard accountContextToken == contextToken else {
            return nil
        }

        if confirmedCurrentEntitlementsToken != contextToken {
            _ = await refresh()
        }
        guard accountContextToken == contextToken,
              confirmedCurrentEntitlementsToken == contextToken else {
            return nil
        }

        let snapshot = await ledger.accessSnapshot(at: Date())
        guard accountContextToken == contextToken,
              confirmedCurrentEntitlementsToken == contextToken else {
            return nil
        }

        return snapshot
    }

    /// Checks the account context and, when supplied, the purchase preflight revision.
    private func isCurrent(_ context: PurchaseContext, ledgerRevision: UInt64? = nil) async -> Bool {
        guard accountContextToken == context.accountContextToken else {
            return false
        }

        let ledgerMatches = await ledger.matches(
            contextGeneration: context.ledgerContextGeneration,
            revision: ledgerRevision
        )
        return accountContextToken == context.accountContextToken && ledgerMatches
    }

    private func unknownAccessState() -> AccessState {
        AccessState(
            status: .unknown,
            activeTransactionIDs: [],
            familySharedTransactionIDs: [],
            activeRoutes: [],
            boundary: nil
        )
    }

    private func currentEntitlements(at date: Date) async -> CurrentEntitlementsRead {
        var entitlements: [VerifiedEntitlement] = []
        var revokedTransactionIDs: [String] = []
        var isComplete = true

        for await result in StoreKit.Transaction.currentEntitlements {
            switch result {
            case let .verified(transaction):
                if transaction.revocationDate != nil {
                    revokedTransactionIDs.append(String(transaction.id))
                    continue
                }
                guard let route = PurchaseRoute(productID: transaction.productID),
                      let entitlement = baseEntitlement(from: transaction) else {
                    isComplete = false
                    continue
                }

                if route.isSubscription,
                   let expirationDate = transaction.expirationDate,
                   expirationDate <= date,
                   entitlement.gracePeriodExpirationDate == nil {
                    switch await graceStatus(for: transaction, at: date) {
                    case let .grace(until):
                        entitlements.append(entitlement.withGracePeriod(until))
                    case .noGrace:
                        break
                    case .unknown:
                        isComplete = false
                    }
                } else {
                    entitlements.append(entitlement)
                }
            case .unverified:
                isComplete = false
            }
        }
        return CurrentEntitlementsRead(
            entitlements: entitlements,
            revokedTransactionIDs: revokedTransactionIDs,
            isComplete: isComplete
        )
    }

    private func makeEntitlement(
        from transaction: StoreKit.Transaction,
        at date: Date
    ) async -> VerifiedEntitlement? {
        guard var entitlement = baseEntitlement(from: transaction) else {
            return nil
        }

        if entitlement.route.isSubscription,
           let expirationDate = entitlement.expirationDate,
           expirationDate <= date {
            guard case let .grace(graceEnd) = await graceStatus(for: transaction, at: date) else {
                return nil
            }

            entitlement = entitlement.withGracePeriod(graceEnd)
        }
        return entitlement
    }

    private func baseEntitlement(from transaction: StoreKit.Transaction) -> VerifiedEntitlement? {
        guard let route = PurchaseRoute(productID: transaction.productID) else {
            return nil
        }
        guard productTypeMatches(transaction.productType, for: route) else {
            return nil
        }

        let ownership: TransactionOwnership
        switch transaction.ownershipType {
        case .purchased:
            ownership = .purchased
        case .familyShared:
            ownership = .familyShared
        default:
            return nil
        }

        let entitlement = VerifiedEntitlement(
            transactionID: String(transaction.id),
            productID: transaction.productID,
            route: route,
            ownership: ownership,
            expirationDate: transaction.expirationDate,
            gracePeriodExpirationDate: nil,
            originalTransactionID: String(transaction.originalID)
        )
        return entitlement.isWellFormed ? entitlement : nil
    }

    private func productTypeMatches(_ productType: Product.ProductType, for route: PurchaseRoute) -> Bool {
        route.isSubscription ? productType == .autoRenewable : productType == .nonConsumable
    }

    private func graceStatus(
        for transaction: StoreKit.Transaction,
        at date: Date
    ) async -> GraceStatus {
        do {
            guard let product = try await Product.products(for: [transaction.productID]).first,
                  let subscription = product.subscription else {
                return .unknown
            }

            let statuses = try await subscription.status
            for status in statuses {
                guard case let .verified(statusTransaction) = status.transaction else {
                    return .unknown
                }
                guard statusTransaction.id == transaction.id else {
                    continue
                }

                switch status.state {
                case .inGracePeriod:
                    guard case let .verified(renewalInfo) = status.renewalInfo,
                          let graceEnd = renewalInfo.gracePeriodExpirationDate else {
                        return .unknown
                    }

                    return graceEnd > date ? .grace(graceEnd) : .noGrace
                case .subscribed:
                    return .unknown
                default:
                    return .noGrace
                }
            }
            return .unknown
        } catch {
            return .unknown
        }
    }
}

extension VerifiedEntitlement {
    fileprivate func withGracePeriod(_ expirationDate: Date) -> VerifiedEntitlement {
        VerifiedEntitlement(
            transactionID: transactionID,
            productID: productID,
            route: route,
            ownership: ownership,
            expirationDate: self.expirationDate,
            gracePeriodExpirationDate: expirationDate,
            originalTransactionID: originalTransactionID
        )
    }
}

struct CurrentEntitlementsRead: Sendable {
    let entitlements: [VerifiedEntitlement]
    let revokedTransactionIDs: [String]
    let isComplete: Bool
}

private enum GraceStatus {
    case grace(Date)
    case noGrace
    case unknown
}
