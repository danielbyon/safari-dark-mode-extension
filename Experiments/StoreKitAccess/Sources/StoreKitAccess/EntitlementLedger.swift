import Foundation

/// Pairs an access decision with the ledger revision that produced it.
struct LedgerAccessSnapshot: Sendable {
    let state: AccessState
    let revision: UInt64
}

/// Keeps verified entitlements, revocations, context changes, and read status in one snapshot.
actor EntitlementLedger {
    private let store: any LedgerSnapshotStore
    private var snapshot: PersistedLedgerSnapshot
    private var attemptGeneration: UInt64
    private var inFlightAttempts: [UInt64: UInt64] = [:]
    /// Disk-loaded transactions stay inactive until StoreKit confirms them in this process.
    private var unconfirmedTransactionKeys: Set<TransactionKey>
    private var storageIsUncertain = false

    init(store: any LedgerSnapshotStore) throws {
        self.store = store
        let loaded = try store.load() ?? PersistedLedgerSnapshot()
        guard loaded.schemaVersion == 1 else {
            throw LedgerError.unsupportedSchema(loaded.schemaVersion)
        }

        snapshot = loaded
        attemptGeneration = loaded.latestCompletedAttemptGeneration
        unconfirmedTransactionKeys = Set(loaded.entitlements.map {
            TransactionKey(contextGeneration: $0.contextGeneration, transactionID: $0.transaction.transactionID)
        })
    }

    /// Captures the account context and ledger revision before a StoreKit read starts.
    func beginRefresh() -> RefreshTicket {
        attemptGeneration += 1
        let ticket = RefreshTicket(
            attemptGeneration: attemptGeneration,
            contextGeneration: snapshot.contextGeneration,
            baselineRevision: snapshot.revision
        )
        inFlightAttempts[ticket.attemptGeneration] = ticket.contextGeneration
        return ticket
    }

    func currentContextGeneration() -> UInt64 {
        snapshot.contextGeneration
    }

    /// Checks whether asynchronous work still matches this context and revision.
    func matches(contextGeneration: UInt64, revision: UInt64?) -> Bool {
        guard contextGeneration == snapshot.contextGeneration else {
            return false
        }

        return revision.map { $0 == snapshot.revision } ?? true
    }

    /// Reads access state and its revision together without an actor suspension.
    func accessSnapshot(at date: Date) -> LedgerAccessSnapshot {
        LedgerAccessSnapshot(state: state(at: date), revision: snapshot.revision)
    }

    /// Publishes verified rows and reconciles omissions only when the read was complete.
    @discardableResult
    func apply(
        _ observation: RefreshObservation,
        for ticket: RefreshTicket,
        observedAt _: Date
    ) throws -> ApplyDisposition {
        inFlightAttempts.removeValue(forKey: ticket.attemptGeneration)
        guard ticket.contextGeneration == snapshot.contextGeneration else {
            return .ignoredRetiredContext
        }
        guard ticket.attemptGeneration >= snapshot.latestCompletedAttemptGeneration else {
            return .ignoredSupersededAttempt
        }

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
        let complete = requestedComplete && allRowsUsable

        var next = try incremented(snapshot)
        let revision = next.revision
        let tombstones = Set(next.tombstones.map(TransactionKey.init))
        let incomingIDs = Set(validEntitlements.map(\.transactionID))

        for entitlement in validEntitlements {
            let key = TransactionKey(
                contextGeneration: ticket.contextGeneration,
                transactionID: entitlement.transactionID
            )
            unconfirmedTransactionKeys.remove(key)
            guard !tombstones.contains(key) else {
                continue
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
                mutationRevision: revision,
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
                unconfirmedTransactionKeys.remove(TransactionKey(
                    contextGeneration: stored.contextGeneration,
                    transactionID: stored.transaction.transactionID
                ))
                let tombstone = RevocationTombstone(
                    contextGeneration: ticket.contextGeneration,
                    transactionID: stored.transaction.transactionID
                )
                if !next.tombstones.contains(tombstone) {
                    next.tombstones.append(tombstone)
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

        if ticket.attemptGeneration >= next.latestCompletedAttemptGeneration {
            next.latestCompletedAttemptGeneration = ticket.attemptGeneration
            next.lastReadWasComplete = complete
        }
        try commit(next)
        return .applied
    }

    /// Retires exactly one transaction and persists a tombstone before returning.
    @discardableResult
    func recordVerifiedRevocation(
        transactionID: String,
        contextGeneration: UInt64,
        observedAt _: Date
    ) throws -> ApplyDisposition {
        guard contextGeneration == snapshot.contextGeneration else {
            return .ignoredRetiredContext
        }
        guard !transactionID.isEmpty else {
            throw LedgerError.malformedEntitlement
        }

        let key = TransactionKey(contextGeneration: contextGeneration, transactionID: transactionID)
        guard !snapshot.tombstones.contains(where: { TransactionKey($0) == key }) ||
            snapshot.entitlements.contains(where: {
                $0.contextGeneration == contextGeneration && $0.transaction.transactionID == transactionID
            }) else {
            return .applied
        }

        var next = try incremented(snapshot)
        next.entitlements.removeAll {
            $0.contextGeneration == contextGeneration && $0.transaction.transactionID == transactionID
        }
        unconfirmedTransactionKeys.remove(key)
        if !next.tombstones.contains(where: { TransactionKey($0) == key }) {
            next.tombstones.append(RevocationTombstone(
                contextGeneration: contextGeneration,
                transactionID: transactionID
            ))
        }
        try commit(next)
        return .applied
    }

    /// Adds a verified transaction update unless that exact transaction was already retired.
    @discardableResult
    func applyVerifiedUpdate(
        _ entitlement: VerifiedEntitlement,
        contextGeneration: UInt64,
        observedAt _: Date
    ) throws -> ApplyDisposition {
        guard contextGeneration == snapshot.contextGeneration else {
            return .ignoredRetiredContext
        }
        guard entitlement.isWellFormed else {
            throw LedgerError.malformedEntitlement
        }

        let key = TransactionKey(contextGeneration: contextGeneration, transactionID: entitlement.transactionID)
        guard !snapshot.tombstones.contains(where: { TransactionKey($0) == key }) else {
            return .applied
        }

        var next = try incremented(snapshot)
        next.entitlements.removeAll {
            $0.contextGeneration == contextGeneration && $0.transaction.transactionID == entitlement.transactionID
        }
        next.entitlements.append(StoredEntitlement(
            contextGeneration: contextGeneration,
            transaction: entitlement,
            mutationRevision: next.revision,
            readAttemptGeneration: nil
        ))
        try commit(next)
        return .applied
    }

    /// Prevents reads from a prior account context from changing current access.
    func advanceAccountContext() throws -> UInt64 {
        guard snapshot.contextGeneration < UInt64.max else {
            throw LedgerError.contextGenerationExhausted
        }

        var next = try incremented(snapshot)
        next.contextGeneration += 1
        next.latestCompletedAttemptGeneration = attemptGeneration
        next.lastReadWasComplete = false
        try commit(next)
        unconfirmedTransactionKeys.removeAll()
        return next.contextGeneration
    }

    /// Resolves the current context without extending a stored transaction boundary.
    func state(at date: Date) -> AccessState {
        guard !storageIsUncertain else {
            return AccessState(
                status: .unknown,
                activeTransactionIDs: [],
                familySharedTransactionIDs: [],
                activeRoutes: [],
                boundary: nil
            )
        }

        let blocked = Set(snapshot.tombstones.map(TransactionKey.init))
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

    private func commit(_ next: PersistedLedgerSnapshot) throws {
        do {
            try store.saveAtomically(next)
        } catch {
            storageIsUncertain = true
            throw error
        }
        snapshot = next
    }
}

struct TransactionKey: Hashable {
    let contextGeneration: UInt64
    let transactionID: String

    init(contextGeneration: UInt64, transactionID: String) {
        self.contextGeneration = contextGeneration
        self.transactionID = transactionID
    }

    init(_ tombstone: RevocationTombstone) {
        self.init(contextGeneration: tombstone.contextGeneration, transactionID: tombstone.transactionID)
    }
}
