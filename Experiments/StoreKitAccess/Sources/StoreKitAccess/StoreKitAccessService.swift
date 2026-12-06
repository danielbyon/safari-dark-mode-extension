import Foundation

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

    /// The adapter returned a product with a different identifier than requested.
    case productIdentifierMismatch(String)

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
    private struct CurrentEntitlementConfirmation: Equatable {
        let accountContextToken: UUID
        let ledgerContextGeneration: UInt64
    }

    private let ledger: EntitlementLedger
    private let adapter: StoreKitAccessAdapter
    private var updatesTask: Task<Void, Never>?
    /// Retains StoreKit finish actions until the ledger confirms their durable tombstones.
    /// The ledger remains the sole owner of shared invalidation and retry state.
    private var pendingRevocationFinishes: [TransactionKey: StoreKitPurchaseTransaction] = [:]
    private var currentEntitlementConfirmation: CurrentEntitlementConfirmation?
    /// Changes before an account-context transition suspends.
    private var accountContextToken = UUID()

    /// Creates a local ledger at a caller-provided location.
    public init(snapshotURL: URL) throws {
        let store = try FileLedgerSnapshotStore(url: snapshotURL)
        ledger = try EntitlementLedger(store: store)
        adapter = StoreKitPlatformAdapter.live()
    }

    init(
        ledger: EntitlementLedger,
        adapter: StoreKitAccessAdapter
    ) {
        self.ledger = ledger
        self.adapter = adapter
    }

    /// Returns localized prices and the product's subscription and Family Sharing metadata.
    public func productOffers() async throws -> [StoreKitProductOffer] {
        let offerContextToken = accountContextToken
        let products = try await adapter.productLookupAction(PurchaseRoute.allCases.map(\.productID))
        var offerDetails: [(route: PurchaseRoute, product: StoreKitProductRecord)] = []
        for product in products {
            guard let route = PurchaseRoute(productID: product.productID) else {
                continue
            }
            guard productTypeMatches(product.kind, for: route) else {
                throw StoreKitAccessError.productTypeMismatch(product.productID)
            }

            offerDetails.append((route: route, product: product))
        }

        let access = await accessForOperation(contextToken: offerContextToken)
        let confirmation = currentEntitlementConfirmation
        let currentContextGeneration = await ledger.currentContextGeneration()
        let accessIsCurrent = offerContextToken == accountContextToken &&
            confirmation?.accountContextToken == offerContextToken &&
            confirmation?.ledgerContextGeneration == access?.contextGeneration &&
            currentEntitlementConfirmation == confirmation &&
            access?.contextGeneration == currentContextGeneration
        let state = access?.state ?? unknownAccessState()
        return offerDetails.map { offer in
            StoreKitProductOffer(
                route: offer.route,
                productID: offer.product.productID,
                displayName: offer.product.displayName,
                displayPrice: offer.product.displayPrice,
                subscriptionGroupID: offer.product.subscriptionGroupID,
                isFamilyShareable: offer.product.isFamilyShareable,
                isEligibleForIntroOffer: offer.product.isEligibleForIntroOffer,
                isAvailableForPurchase: accessIsCurrent &&
                    PurchaseOfferPolicy.allows(offer.route, given: state)
            )
        }
        .sorted { $0.route.rawValue < $1.route.rawValue }
    }

    /// Returns the latest locally published access state without extending its boundary.
    public func accessState(at date: Date = Date()) async -> AccessState {
        let contextToken = accountContextToken
        guard let confirmation = currentEntitlementConfirmation,
              confirmation.accountContextToken == contextToken else {
            return unknownAccessState()
        }

        let access = await ledger.accessSnapshot(at: date)
        guard accountContextToken == contextToken,
              currentEntitlementConfirmation == confirmation,
              confirmation.ledgerContextGeneration == access.contextGeneration else {
            return unknownAccessState()
        }

        return access.state
    }

    /// Refreshes from StoreKit's current entitlements and verified subscription status.
    public func refresh() async -> AccessState {
        let readContextToken = accountContextToken
        let ticket: RefreshTicket
        do {
            ticket = try await ledger.beginRefresh()
        } catch {
            await finishPendingRevocationTransactions()
            return await accessState(at: Date())
        }
        await finishPendingRevocationTransactions()
        let observedAt = Date()
        let read = await adapter.currentEntitlementsAction(observedAt)
        let transactionIDs = Set(read.entitlements.map(\.transactionID))
        let revokedTransactionIDsAreWellFormed = read.revokedTransactionIDs.allSatisfy { !$0.isEmpty }
        let readIsComplete = !Task.isCancelled && read.isAvailable && read.isComplete &&
            transactionIDs.count == read.entitlements.count &&
            read.entitlements.allSatisfy(\.isWellFormed) && revokedTransactionIDsAreWellFormed
        do {
            if read.isAvailable {
                for transactionID in read.revokedTransactionIDs where !transactionID.isEmpty {
                    do {
                        try await ledger.recordVerifiedRevocation(
                            transactionID: transactionID,
                            contextGeneration: ticket.contextGeneration,
                            observedAt: observedAt
                        )
                    } catch {
                        // The ledger retains failed revocations and retries their tombstones below.
                    }
                }
            }
            let observation: RefreshObservation
            if !read.isAvailable {
                observation = .unavailable
            } else if readIsComplete {
                observation = .complete(read.entitlements)
            } else {
                observation = .incomplete(read.entitlements)
            }
            let disposition = try await ledger.apply(observation, for: ticket, observedAt: observedAt)
            let currentGeneration = await ledger.currentContextGeneration()
            if disposition == .applied,
               !Task.isCancelled,
               readIsComplete,
               accountContextToken == readContextToken,
               ticket.contextGeneration == currentGeneration {
                currentEntitlementConfirmation = CurrentEntitlementConfirmation(
                    accountContextToken: readContextToken,
                    ledgerContextGeneration: ticket.contextGeneration
                )
            }
        } catch {
            await finishPendingRevocationTransactions()
            return await accessState(at: Date())
        }
        await finishPendingRevocationTransactions()
        return await accessState(at: Date())
    }

    /// Starts listening for verified transaction changes while this process is active.
    public func startTransactionUpdates() async {
        guard updatesTask == nil else {
            return
        }

        let contextGeneration = await ledger.currentContextGeneration()
        updatesTask = Task {
            for await update in adapter.transactionUpdatesAction() {
                guard !Task.isCancelled else {
                    break
                }

                await self.process(update, contextGeneration: contextGeneration)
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
        currentEntitlementConfirmation = nil
        updatesTask?.cancel()
        updatesTask = nil
        _ = try await ledger.advanceAccountContext()
        currentEntitlementConfirmation = nil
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

        let products = try await adapter.productLookupAction([route.productID])
        guard await isCurrent(purchaseContext, ledgerRevision: preflight.revision) else {
            return .accessUnknown
        }
        guard let product = products.first else {
            throw StoreKitAccessError.productUnavailable(route.productID)
        }
        guard product.productID == route.productID else {
            throw StoreKitAccessError.productIdentifierMismatch(route.productID)
        }
        guard productTypeMatches(product.kind, for: route) else {
            throw StoreKitAccessError.productTypeMismatch(route.productID)
        }
        guard await isCurrent(purchaseContext, ledgerRevision: preflight.revision) else {
            return .accessUnknown
        }

        let result = try await product.purchaseAction()
        return try await applyPurchaseResult(
            result,
            expectedRoute: route,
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
        _ result: StoreKitPurchaseResult,
        expectedRoute: PurchaseRoute,
        context: PurchaseContext
    ) async throws -> StoreKitPurchaseOutcome {
        switch result {
        case let .verified(transaction):
            let outcome: StoreKitPurchaseOutcome
            do {
                outcome = try await applyPurchaseTransaction(
                    transaction,
                    expectedRoute: expectedRoute,
                    context: context
                )
            } catch {
                if case let .revocation(transactionID) = transaction.disposition,
                   !transactionID.isEmpty {
                    retainPendingRevocationFinish(transaction, contextGeneration: context.ledgerContextGeneration)
                    return .accessUnknown
                }
                throw error
            }

            if case let .revocation(transactionID) = transaction.disposition {
                do {
                    guard try await ledger.hasDurableVerifiedRevocation(
                        transactionID: transactionID,
                        contextGeneration: context.ledgerContextGeneration
                    ) else {
                        retainPendingRevocationFinish(transaction, contextGeneration: context.ledgerContextGeneration)
                        return .accessUnknown
                    }
                } catch {
                    retainPendingRevocationFinish(transaction, contextGeneration: context.ledgerContextGeneration)
                    return .accessUnknown
                }
            }

            await transaction.finishAction()
            return outcome
        case .pending:
            return .pending
        case .cancelled:
            return .cancelled
        case .unverified:
            return .verificationFailed
        }
    }

    /// Applies a verified StoreKit transaction and records its completion afterward.
    private func applyPurchaseTransaction(
        _ transaction: StoreKitPurchaseTransaction,
        expectedRoute: PurchaseRoute,
        context: PurchaseContext
    ) async throws -> StoreKitPurchaseOutcome {
        guard await isCurrent(context) else {
            return .verificationFailed
        }

        switch transaction.disposition {
        case let .revocation(transactionID):
            let disposition = try await ledger.recordVerifiedRevocation(
                transactionID: transactionID,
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
        case let .entitlement(entitlement):
            guard entitlement.route == expectedRoute,
                  entitlement.productID == expectedRoute.productID else {
                return .verificationFailed
            }

            return try await applyVerifiedPurchase(entitlement, context: context)
        case .unsupported:
            return .verificationFailed
        }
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
        try await adapter.restorePurchasesAction()
        return await refresh()
    }

    private func process(
        _ transaction: StoreKitPurchaseTransaction,
        contextGeneration: UInt64
    ) async {
        do {
            switch transaction.disposition {
            case let .revocation(transactionID):
                try await ledger.recordVerifiedRevocation(
                    transactionID: transactionID,
                    contextGeneration: contextGeneration,
                    observedAt: Date()
                )
            case let .entitlement(entitlement):
                try await ledger.applyVerifiedUpdate(
                    entitlement,
                    contextGeneration: contextGeneration,
                    observedAt: Date()
                )
            case .unsupported:
                return
            }
            await transaction.finishAction()
        } catch {
            retainPendingRevocationFinish(transaction, contextGeneration: contextGeneration)
        }
    }

    private func retainPendingRevocationFinish(
        _ transaction: StoreKitPurchaseTransaction,
        contextGeneration: UInt64
    ) {
        guard case let .revocation(transactionID) = transaction.disposition,
              !transactionID.isEmpty else {
            return
        }

        pendingRevocationFinishes[TransactionKey(
            contextGeneration: contextGeneration,
            transactionID: transactionID
        )] = transaction
    }

    /// Finishes revocation deliveries only after a successful store update confirms each tombstone.
    private func finishPendingRevocationTransactions() async {
        for key in Array(pendingRevocationFinishes.keys) {
            do {
                guard try await ledger.hasDurableVerifiedRevocation(
                    transactionID: key.transactionID,
                    contextGeneration: key.contextGeneration
                ) else {
                    continue
                }
            } catch {
                continue
            }

            guard let transaction = pendingRevocationFinishes.removeValue(forKey: key) else {
                continue
            }

            await transaction.finishAction()
        }
    }

    /// Refreshes current evidence when a transaction update cannot establish a supported route.
    func process(_ update: StoreKitTransactionUpdate, contextGeneration: UInt64) async {
        switch update {
        case let .verified(transaction):
            await process(transaction, contextGeneration: contextGeneration)
        case .unverified:
            guard await ledger.currentContextGeneration() == contextGeneration else {
                return
            }

            currentEntitlementConfirmation = nil
            _ = await refresh()
        case let .unsupported(finishAction):
            if await ledger.currentContextGeneration() == contextGeneration {
                currentEntitlementConfirmation = nil
                _ = await refresh()
            }
            await finishAction()
        }
    }

    /// Returns access only after a complete current-entitlement read for this account context.
    private func accessForOperation(contextToken: UUID) async -> LedgerAccessSnapshot? {
        guard accountContextToken == contextToken else {
            return nil
        }

        let currentContextGeneration = await ledger.currentContextGeneration()
        guard accountContextToken == contextToken else {
            return nil
        }

        if currentEntitlementConfirmation?.accountContextToken != contextToken ||
            currentEntitlementConfirmation?.ledgerContextGeneration != currentContextGeneration {
            currentEntitlementConfirmation = nil
            _ = await refresh()
        }
        guard accountContextToken == contextToken,
              let confirmation = currentEntitlementConfirmation,
              confirmation.accountContextToken == contextToken else {
            return nil
        }

        let snapshot = await ledger.accessSnapshot(at: Date())
        guard accountContextToken == contextToken,
              currentEntitlementConfirmation == confirmation,
              snapshot.contextGeneration == confirmation.ledgerContextGeneration else {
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

    private func productTypeMatches(_ productKind: StoreKitProductKind, for route: PurchaseRoute) -> Bool {
        route.isSubscription ? productKind == .autoRenewable : productKind == .nonConsumable
    }
}

/// A current-entitlement observation after the StoreKit adapter applies platform verification.
struct CurrentEntitlementsRead: Sendable {
    let entitlements: [VerifiedEntitlement]
    let revokedTransactionIDs: [String]

    /// False when any required item could not be interpreted safely.
    let isComplete: Bool

    /// False when the adapter could not obtain a usable current-entitlement result.
    let isAvailable: Bool

    init(
        entitlements: [VerifiedEntitlement],
        revokedTransactionIDs: [String],
        isComplete: Bool,
        isAvailable: Bool = true
    ) {
        self.entitlements = entitlements
        self.revokedTransactionIDs = revokedTransactionIDs
        self.isComplete = isComplete
        self.isAvailable = isAvailable
    }
}
