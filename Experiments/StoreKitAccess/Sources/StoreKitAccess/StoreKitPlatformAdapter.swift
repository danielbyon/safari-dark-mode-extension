import Foundation
import StoreKit

/// Translates Apple StoreKit values into inputs for the deterministic access adapter.
enum StoreKitPlatformAdapter {
    static func live(
        purchaseAction: @escaping @Sendable (Product) async throws -> Product.PurchaseResult = { product in
            try await product.purchase()
        }
    ) -> StoreKitAccessAdapter {
        StoreKitAccessAdapter(
            productLookupAction: { productIDs in
                let products = try await Product.products(for: productIDs)
                var records: [StoreKitProductRecord] = []
                for product in products {
                    let subscription = product.subscription
                    let eligible = await subscription?.isEligibleForIntroOffer ?? false
                    records.append(
                        StoreKitProductRecord(
                            productID: product.id,
                            kind: productKind(for: product.type),
                            displayName: product.displayName,
                            displayPrice: product.displayPrice,
                            subscriptionGroupID: subscription?.subscriptionGroupID,
                            isFamilyShareable: product.isFamilyShareable,
                            isEligibleForIntroOffer: eligible,
                            purchaseAction: {
                                let result = try await purchaseAction(product)
                                return await purchaseResult(result, at: Date())
                            }
                        )
                    )
                }
                return records
            },
            currentEntitlementsAction: { date in
                await currentEntitlements(at: date)
            },
            transactionUpdatesAction: {
                transactionUpdates()
            },
            restorePurchasesAction: {
                try await AppStore.sync()
            }
        )
    }

    private static func productKind(for type: Product.ProductType) -> StoreKitProductKind {
        switch type {
        case .autoRenewable:
            .autoRenewable
        case .nonConsumable:
            .nonConsumable
        default:
            .other
        }
    }

    private static func purchaseResult(
        _ result: Product.PurchaseResult,
        at date: Date
    ) async -> StoreKitPurchaseResult {
        switch result {
        case let .success(verification):
            guard case let .verified(transaction) = verification else {
                return .unverified
            }

            let observed = await transactionObservation(from: transaction, at: date) ??
                StoreKitPurchaseTransaction(
                    disposition: .unsupported,
                    finishAction: { await transaction.finish() }
                )
            return .verified(observed)
        case .pending:
            return .pending
        case .userCancelled:
            return .cancelled
        @unknown default:
            return .unverified
        }
    }

    private static func transactionUpdates() -> AsyncStream<StoreKitTransactionUpdate> {
        AsyncStream { continuation in
            let task = Task {
                for await result in Transaction.updates {
                    guard !Task.isCancelled else {
                        break
                    }

                    switch result {
                    case let .verified(transaction):
                        if let observation = await transactionObservation(from: transaction, at: Date()) {
                            continuation.yield(.verified(observation))
                        } else {
                            continuation.yield(.unsupported(finishAction: { await transaction.finish() }))
                        }
                    case .unverified:
                        continuation.yield(.unverified)
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { @Sendable _ in
                task.cancel()
            }
        }
    }

    private static func transactionObservation(
        from transaction: Transaction,
        at date: Date
    ) async -> StoreKitPurchaseTransaction? {
        let disposition: StoreKitTransactionDisposition
        if transaction.revocationDate != nil {
            disposition = .revocation(transactionID: String(transaction.id))
        } else if let entitlement = await makeEntitlement(from: transaction, at: date) {
            disposition = .entitlement(entitlement)
        } else {
            return nil
        }

        return StoreKitPurchaseTransaction(
            disposition: disposition,
            finishAction: { await transaction.finish() }
        )
    }

    private static func currentEntitlements(at date: Date) async -> CurrentEntitlementsRead {
        var entitlements: [VerifiedEntitlement] = []
        var revokedTransactionIDs: [String] = []
        var isComplete = true

        for await result in Transaction.currentEntitlements {
            guard !Task.isCancelled else {
                isComplete = false
                break
            }

            switch result {
            case let .verified(transaction):
                if transaction.revocationDate != nil {
                    revokedTransactionIDs.append(String(transaction.id))
                    continue
                }
                guard let entitlement = baseEntitlement(from: transaction) else {
                    isComplete = false
                    continue
                }

                if entitlement.route.isSubscription,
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

        if Task.isCancelled {
            isComplete = false
        }

        return CurrentEntitlementsRead(
            entitlements: entitlements,
            revokedTransactionIDs: revokedTransactionIDs,
            isComplete: isComplete
        )
    }

    private static func makeEntitlement(
        from transaction: Transaction,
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

    private static func baseEntitlement(from transaction: Transaction) -> VerifiedEntitlement? {
        guard let route = PurchaseRoute(productID: transaction.productID),
              productKind(for: transaction.productType) == (route.isSubscription ? .autoRenewable : .nonConsumable)
        else {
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

    private static func graceStatus(for transaction: Transaction, at date: Date) async -> GraceStatus {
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

private enum GraceStatus {
    case grace(Date)
    case noGrace
    case unknown
}
