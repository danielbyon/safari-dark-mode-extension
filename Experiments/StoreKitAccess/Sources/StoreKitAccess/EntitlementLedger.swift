import Foundation

/// Pairs an access decision with the ledger revision that produced it.
struct LedgerAccessSnapshot: Sendable {
    let state: AccessState
    let revision: UInt64
    let contextGeneration: UInt64
}

/// Keeps verified entitlements, revocations, context changes, and read status in one snapshot.
actor EntitlementLedger {
    private let store: any LedgerSnapshotStore
    private var snapshot: PersistedLedgerSnapshot
    private var inFlightAttempts: [UInt64: UInt64] = [:]
    /// Disk-loaded transactions stay inactive until StoreKit confirms them in this process.
    private var unconfirmedTransactionKeys: Set<TransactionKey>
    /// Holds verified revocations until their tombstones are persisted.
    /// Keeps the observing process fail-closed until the shared journal accepts an intent.
    private var pendingRevocationKeys: Set<TransactionKey> = []
    private var storageIsUncertain = false

    init(store: any LedgerSnapshotStore) throws {
        self.store = store
        let loaded = try store.load() ?? PersistedLedgerSnapshot()
        guard loaded.schemaVersion == 2 else {
            throw LedgerError.unsupportedSchema(loaded.schemaVersion)
        }

        snapshot = loaded
        unconfirmedTransactionKeys = Set(loaded.entitlements.map {
            TransactionKey(contextGeneration: $0.contextGeneration, transactionID: $0.transaction.transactionID)
        })
    }

    /// Captures the account context and ledger revision before a StoreKit read starts.
    func beginRefresh() throws -> RefreshTicket {
        let ticket = try updateSnapshot { current in
            let next = try incremented(current)
            let ticket = RefreshTicket(
                attemptGeneration: next.revision,
                contextGeneration: next.contextGeneration,
                baselineRevision: next.revision
            )
            return (next, ticket)
        }
        inFlightAttempts[ticket.attemptGeneration] = ticket.contextGeneration
        return ticket
    }

    func currentContextGeneration() -> UInt64 {
        reloadFromStore()
        return snapshot.contextGeneration
    }

    /// Checks whether asynchronous work still matches this context and revision.
    func matches(contextGeneration: UInt64, revision: UInt64?) -> Bool {
        reloadFromStore()
        guard !storageIsUncertain,
              contextGeneration == snapshot.contextGeneration,
              !pendingRevocationKeys.contains(where: { $0.contextGeneration == contextGeneration }) else {
            return false
        }

        return revision.map { $0 == snapshot.revision } ?? true
    }

    /// Reads access state and its revision together without an actor suspension.
    func accessSnapshot(at date: Date) -> LedgerAccessSnapshot {
        LedgerAccessSnapshot(
            state: state(at: date),
            revision: snapshot.revision,
            contextGeneration: snapshot.contextGeneration
        )
    }

    /// Publishes verified rows and records omissions only for a complete, uncancelled read.
    @discardableResult
    func apply(
        _ observation: RefreshObservation,
        for ticket: RefreshTicket,
        observedAt _: Date
    ) throws -> ApplyDisposition {
        inFlightAttempts.removeValue(forKey: ticket.attemptGeneration)

        let rawEntitlements: [VerifiedEntitlement]
        let requestedComplete: Bool
        switch observation {
        case let .complete(entitlements):
            rawEntitlements = entitlements
            requestedComplete = true
        case let .incomplete(entitlements):
            rawEntitlements = entitlements
            requestedComplete = false
        case .unavailable:
            rawEntitlements = []
            requestedComplete = false
        }

        let grouped = Dictionary(grouping: rawEntitlements, by: \.transactionID)
        let validEntitlements = grouped.values.compactMap { values -> VerifiedEntitlement? in
            guard values.count == 1, values[0].isWellFormed else {
                return nil
            }

            return values[0]
        }
        let allRowsUsable = validEntitlements.count == rawEntitlements.count
        let incomingIDs = Set(validEntitlements.map(\.transactionID))

        let disposition = try updateSnapshot { current -> (PersistedLedgerSnapshot, ApplyDisposition) in
            guard ticket.contextGeneration == current.contextGeneration else {
                return (current, .ignoredRetiredContext)
            }
            guard ticket.attemptGeneration >= current.latestCompletedAttemptGeneration else {
                return (current, .ignoredSupersededAttempt)
            }

            let complete = requestedComplete && allRowsUsable && !Task.isCancelled
            var next = try incremented(current)

            for entitlement in validEntitlements {
                let key = TransactionKey(
                    contextGeneration: ticket.contextGeneration,
                    transactionID: entitlement.transactionID
                )
                let retirement = next.retirements.first {
                    $0.contextGeneration == key.contextGeneration && $0.transactionID == key.transactionID
                }
                guard !blocksPositiveEvidence(
                    for: key,
                    retirement: retirement?.reason,
                    readIsComplete: complete
                ) else {
                    continue
                }

                next.retirements.removeAll {
                    $0.contextGeneration == key.contextGeneration && $0.transactionID == key.transactionID
                }

                if let existing = next.entitlements.first(where: {
                    $0.contextGeneration == ticket.contextGeneration &&
                        $0.transaction.transactionID == entitlement.transactionID
                }), !existing.canBeSuperseded(by: ticket) {
                    continue
                }
                next.entitlements.removeAll {
                    $0.contextGeneration == ticket.contextGeneration &&
                        $0.transaction.transactionID == entitlement.transactionID
                }
                next.entitlements.append(StoredEntitlement(
                    contextGeneration: ticket.contextGeneration,
                    transaction: entitlement,
                    mutationRevision: next.revision,
                    readAttemptGeneration: ticket.attemptGeneration
                ))
            }

            if complete {
                let absent = next.entitlements.filter {
                    $0.contextGeneration == ticket.contextGeneration &&
                        !incomingIDs.contains($0.transaction.transactionID) &&
                        $0.canBeSuperseded(by: ticket)
                }
                for stored in absent {
                    let alreadyRetired = next.retirements.contains {
                        $0.contextGeneration == stored.contextGeneration &&
                            $0.transactionID == stored.transaction.transactionID
                    }
                    if !alreadyRetired {
                        next.retirements.append(EntitlementRetirement(
                            contextGeneration: stored.contextGeneration,
                            transactionID: stored.transaction.transactionID,
                            reason: .completeReadOmission
                        ))
                    }
                }
                let absentKeys = Set(absent.map {
                    TransactionKey(contextGeneration: $0.contextGeneration, transactionID: $0.transaction.transactionID)
                })
                next.entitlements.removeAll {
                    absentKeys.contains(TransactionKey(
                        contextGeneration: $0.contextGeneration,
                        transactionID: $0.transaction.transactionID
                    ))
                }
            }
            next.latestCompletedAttemptGeneration = ticket.attemptGeneration
            next.lastReadWasComplete = complete
            return (next, .applied)
        }
        if disposition == .applied {
            validEntitlements.forEach {
                unconfirmedTransactionKeys.remove(TransactionKey(
                    contextGeneration: ticket.contextGeneration,
                    transactionID: $0.transactionID
                ))
            }
        }
        return disposition
    }

    /// Retires exactly one transaction and persists a tombstone before returning.
    @discardableResult
    func recordVerifiedRevocation(
        transactionID: String,
        contextGeneration: UInt64,
        observedAt _: Date
    ) throws -> ApplyDisposition {
        guard !transactionID.isEmpty else {
            throw LedgerError.malformedEntitlement
        }

        let key = TransactionKey(contextGeneration: contextGeneration, transactionID: transactionID)
        pendingRevocationKeys.insert(key)
        let disposition = try updateSnapshot { current -> (PersistedLedgerSnapshot, ApplyDisposition) in
            guard contextGeneration == current.contextGeneration else {
                return (current, .ignoredRetiredContext)
            }

            let retirement = current.retirements.first {
                $0.contextGeneration == key.contextGeneration && $0.transactionID == key.transactionID
            }
            let hasEntitlement = current.entitlements.contains {
                $0.contextGeneration == contextGeneration && $0.transaction.transactionID == transactionID
            }
            guard retirement?.reason != .verifiedRevocation || hasEntitlement else {
                return (current, .applied)
            }

            var next = try incremented(current)
            next.entitlements.removeAll {
                $0.contextGeneration == contextGeneration && $0.transaction.transactionID == transactionID
            }
            next.retirements.removeAll {
                $0.contextGeneration == contextGeneration && $0.transactionID == transactionID
            }
            next.retirements.append(EntitlementRetirement(
                contextGeneration: contextGeneration,
                transactionID: transactionID,
                reason: .verifiedRevocation
            ))
            return (next, .applied)
        }
        pendingRevocationKeys.remove(key)
        if disposition == .applied {
            unconfirmedTransactionKeys.remove(key)
        }
        return disposition
    }

    /// Confirms a revocation through the store's atomic update before a transaction is finished.
    func hasDurableVerifiedRevocation(
        transactionID: String,
        contextGeneration: UInt64
    ) throws -> Bool {
        guard !transactionID.isEmpty else {
            return false
        }

        return try updateSnapshot { current in
            let isDurable = current.retirements.contains {
                $0.contextGeneration == contextGeneration &&
                    $0.transactionID == transactionID &&
                    $0.reason == .verifiedRevocation
            }
            return (current, isDurable)
        }
    }

    /// Adds a verified transaction update unless that exact transaction was already retired.
    @discardableResult
    func applyVerifiedUpdate(
        _ entitlement: VerifiedEntitlement,
        contextGeneration: UInt64,
        observedAt _: Date
    ) throws -> ApplyDisposition {
        guard entitlement.isWellFormed else {
            throw LedgerError.malformedEntitlement
        }

        let key = TransactionKey(contextGeneration: contextGeneration, transactionID: entitlement.transactionID)
        return try updateSnapshot { current -> (PersistedLedgerSnapshot, ApplyDisposition) in
            guard contextGeneration == current.contextGeneration else {
                return (current, .ignoredRetiredContext)
            }

            let retirement = current.retirements.first {
                $0.contextGeneration == key.contextGeneration && $0.transactionID == key.transactionID
            }
            guard !pendingRevocationKeys.contains(key),
                  retirement?.reason != .verifiedRevocation,
                  retirement?.reason != .completeReadOmission,
                  retirement?.reason != .legacyUnknown else {
                return (current, .applied)
            }

            var next = try incremented(current)
            next.retirements.removeAll {
                $0.contextGeneration == key.contextGeneration && $0.transactionID == key.transactionID
            }
            next.entitlements.removeAll {
                $0.contextGeneration == contextGeneration && $0.transaction.transactionID == entitlement.transactionID
            }
            next.entitlements.append(StoredEntitlement(
                contextGeneration: contextGeneration,
                transaction: entitlement,
                mutationRevision: next.revision,
                readAttemptGeneration: nil
            ))
            return (next, .applied)
        }
    }

    /// Prevents reads from a prior account context from changing current access.
    func advanceAccountContext() throws -> UInt64 {
        let newGeneration = try updateSnapshot { current in
            guard current.contextGeneration < UInt64.max else {
                throw LedgerError.contextGenerationExhausted
            }

            var next = try incremented(current)
            next.contextGeneration += 1
            next.latestCompletedAttemptGeneration = next.revision
            next.lastReadWasComplete = false
            return (next, next.contextGeneration)
        }
        unconfirmedTransactionKeys.removeAll()
        inFlightAttempts = inFlightAttempts.filter { $0.value == newGeneration }
        return newGeneration
    }

    /// Resolves the current context without extending a stored transaction boundary.
    func state(at date: Date) -> AccessState {
        reloadFromStore()
        guard !storageIsUncertain,
              !pendingRevocationKeys.contains(where: { $0.contextGeneration == snapshot.contextGeneration }) else {
            return AccessState(
                status: .unknown,
                activeTransactionIDs: [],
                familySharedTransactionIDs: [],
                activeRoutes: [],
                boundary: nil
            )
        }

        let blocked = Set(snapshot.retirements.map {
            TransactionKey(contextGeneration: $0.contextGeneration, transactionID: $0.transactionID)
        })
        let active = snapshot.entitlements.filter { stored in
            let key = TransactionKey(
                contextGeneration: stored.contextGeneration,
                transactionID: stored.transaction.transactionID
            )
            return stored.contextGeneration == snapshot.contextGeneration &&
                !blocked.contains(key) &&
                !unconfirmedTransactionKeys.contains(key) &&
                stored.transaction.isValid(at: date)
        }
        if !active.isEmpty {
            let boundaries = active.compactMap { $0.transaction.effectiveBoundary(at: date) }
            let boundary: AccessBoundary?
            if boundaries.contains(.nonExpiring) {
                boundary = .nonExpiring
            } else {
                let dates = boundaries.compactMap { value -> Date? in
                    if case let .finite(date) = value {
                        return date
                    }
                    return nil
                }
                boundary = dates.max().map(AccessBoundary.finite)
            }
            return AccessState(
                status: .valid,
                activeTransactionIDs: Set(active.map { $0.transaction.transactionID }),
                familySharedTransactionIDs: Set(active.compactMap { stored in
                    stored.transaction.ownership == .familyShared ? stored.transaction.transactionID : nil
                }),
                activeRoutes: Set(active.map { $0.transaction.route }),
                boundary: boundary
            )
        }

        let refreshIsInFlight = inFlightAttempts.values.contains(snapshot.contextGeneration)
        let hasUnconfirmedCurrentEntitlement = snapshot.entitlements.contains { stored in
            let key = TransactionKey(
                contextGeneration: stored.contextGeneration,
                transactionID: stored.transaction.transactionID
            )
            return stored.contextGeneration == snapshot.contextGeneration &&
                unconfirmedTransactionKeys.contains(key) &&
                !blocked.contains(key) &&
                stored.transaction.isValid(at: date)
        }
        let status: EntitlementStatus =
            if refreshIsInFlight {
                .refreshing
            } else if hasUnconfirmedCurrentEntitlement {
                .unknown
            } else if snapshot.lastReadWasComplete {
                .inactive
            } else {
                .unknown
            }
        return AccessState(
            status: status,
            activeTransactionIDs: [],
            familySharedTransactionIDs: [],
            activeRoutes: [],
            boundary: nil
        )
    }

    private func incremented(_ value: PersistedLedgerSnapshot) throws -> PersistedLedgerSnapshot {
        guard value.revision < UInt64.max else {
            throw LedgerError.revisionExhausted
        }

        var next = value
        next.revision += 1
        return next
    }

    /// Rejects current rows that conflict with verified revocation evidence.
    private func blocksPositiveEvidence(
        for key: TransactionKey,
        retirement: EntitlementRetirementReason?,
        readIsComplete: Bool
    ) -> Bool {
        let incompleteReadCannotClearRetirement = !readIsComplete &&
            (retirement == .completeReadOmission || retirement == .legacyUnknown)
        return retirement == .verifiedRevocation ||
            pendingRevocationKeys.contains(key) ||
            incompleteReadCannotClearRetirement
    }

    /// Carries verified revocations into the next snapshot after an earlier write failed.
    private func updateSnapshot<Result>(
        _ update: (PersistedLedgerSnapshot) throws -> (PersistedLedgerSnapshot, Result)
    ) throws -> Result {
        do {
            try publishPendingRevocationIntents()
            let transaction = try store.updateAtomically { current in
                guard current.map(\.revision).map({ $0 >= snapshot.revision }) ?? (snapshot.revision == 0) else {
                    throw LedgerError.invalidSnapshot
                }

                return try update(current ?? PersistedLedgerSnapshot())
            }
            reconcile(previous: transaction.previous, published: transaction.next)
            storageIsUncertain = false
            return transaction.result
        } catch {
            storageIsUncertain = true
            throw error
        }
    }

    /// Retries shared publication before any local snapshot mutation can proceed.
    private func publishPendingRevocationIntents() throws {
        let keys = pendingRevocationKeys.sorted {
            if $0.contextGeneration != $1.contextGeneration {
                return $0.contextGeneration < $1.contextGeneration
            }
            return $0.transactionID < $1.transactionID
        }
        for key in keys {
            let intent = RevocationIntent(
                contextGeneration: key.contextGeneration,
                transactionID: key.transactionID
            )
            try store.publishRevocationIntent(intent)
        }
    }

    /// Integrates rows written by other processes before publishing this process's update.
    private func reconcile(previous: PersistedLedgerSnapshot?, published: PersistedLedgerSnapshot) {
        if let previous {
            absorb(previous)
        }
        publish(published)
    }

    private func reloadFromStore() {
        do {
            let latest = try store.load() ?? PersistedLedgerSnapshot()
            guard latest.revision >= snapshot.revision else {
                storageIsUncertain = true
                return
            }

            absorb(latest)
            storageIsUncertain = false
        } catch {
            storageIsUncertain = true
        }
    }

    private func absorb(_ latest: PersistedLedgerSnapshot) {
        if latest.contextGeneration != snapshot.contextGeneration {
            inFlightAttempts = inFlightAttempts.filter { $0.value == latest.contextGeneration }
            unconfirmedTransactionKeys.removeAll()
        }
        let previouslyKnown = Set(snapshot.entitlements.map {
            TransactionKey(contextGeneration: $0.contextGeneration, transactionID: $0.transaction.transactionID)
        })
        let latestKeys = Set(latest.entitlements.map {
            TransactionKey(contextGeneration: $0.contextGeneration, transactionID: $0.transaction.transactionID)
        })
        unconfirmedTransactionKeys.formUnion(latestKeys.subtracting(previouslyKnown))
        unconfirmedTransactionKeys.formIntersection(latestKeys)
        reconcilePendingRevocations(with: latest)
        snapshot = latest
    }

    private func publish(_ latest: PersistedLedgerSnapshot) {
        let latestKeys = Set(latest.entitlements.map {
            TransactionKey(contextGeneration: $0.contextGeneration, transactionID: $0.transaction.transactionID)
        })
        unconfirmedTransactionKeys.formIntersection(latestKeys)
        reconcilePendingRevocations(with: latest)
        snapshot = latest
    }

    /// Clears the local latch only after the shared store exposes the verified tombstone.
    private func reconcilePendingRevocations(with latest: PersistedLedgerSnapshot) {
        pendingRevocationKeys = Set(pendingRevocationKeys.filter { key in
            !latest.retirements.contains {
                $0.contextGeneration == key.contextGeneration &&
                    $0.transactionID == key.transactionID &&
                    $0.reason == .verifiedRevocation
            }
        })
    }
}

struct TransactionKey: Hashable {
    let contextGeneration: UInt64
    let transactionID: String
}
