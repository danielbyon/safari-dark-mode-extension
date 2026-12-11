import Foundation

/// Participation and checkpoint state used only by the preference sync feasibility study.
package enum PreferenceSyncStudyStatus: String, Codable, Sendable {
    case localOnly
    case enabled
    case disabled
    case temporarilyUnavailable
    case awaitingConsent
    case deletionPending
    case deletionUncertain
    case deletionFailed
    case deletionConfirmed
}

/// Binds queued work and engine state to one signed-in account and configuration generation.
package struct PreferenceSyncStudyIdentity: Equatable, Hashable, Codable, Sendable {
    package let accountID: String
    package let configurationID: String
    package let generation: Int64

    package init(accountID: String, configurationID: String, generation: Int64) {
        self.accountID = accountID
        self.configurationID = configurationID
        self.generation = generation
    }
}

/// Records the local choice and the identity currently allowed to synchronize.
package struct PreferenceSyncStudyParticipation: Equatable, Codable, Sendable {
    package let status: PreferenceSyncStudyStatus
    package let identity: PreferenceSyncStudyIdentity?
    package let pendingAccountID: String?
    package let generation: Int64

    package init(
        status: PreferenceSyncStudyStatus,
        identity: PreferenceSyncStudyIdentity?,
        pendingAccountID: String?,
        generation: Int64
    ) {
        self.status = status
        self.identity = identity
        self.pendingAccountID = pendingAccountID
        self.generation = generation
    }
}

/// Stores the sync engine state and remote change token beside the identity they belong to.
package struct PreferenceSyncStudyCheckpoint: Equatable, Codable, Sendable {
    package let identity: PreferenceSyncStudyIdentity
    package let engineState: Data
    package let changeToken: Data?

    package init(identity: PreferenceSyncStudyIdentity, engineState: Data, changeToken: Data?) {
        self.identity = identity
        self.engineState = engineState
        self.changeToken = changeToken
    }
}

/// Distinguishes an incomplete deletion from one confirmed by the remote API.
package enum PreferenceSyncStudyDeletionPhase: String, Codable, Sendable {
    case pending
    case uncertain
    case failed
    case partialFailure
    case confirmed
}

/// Retains one deletion attempt and the zones that still need an explicit retry.
package struct PreferenceSyncStudyDeletionRecord: Equatable, Codable, Sendable {
    package let identity: PreferenceSyncStudyIdentity
    package let operationID: String
    package let attempt: Int
    package let phase: PreferenceSyncStudyDeletionPhase
    package let zoneIDs: Set<String>
    package let failedZoneIDs: Set<String>

    package init(
        identity: PreferenceSyncStudyIdentity,
        operationID: String,
        attempt: Int,
        phase: PreferenceSyncStudyDeletionPhase,
        zoneIDs: Set<String>,
        failedZoneIDs: Set<String>
    ) {
        self.identity = identity
        self.operationID = operationID
        self.attempt = attempt
        self.phase = phase
        self.zoneIDs = zoneIDs
        self.failedZoneIDs = failedZoneIDs
    }
}

/// Groups durable participation, checkpoint, and deletion state for one local study store.
package struct PreferenceSyncStudyMetadata: Equatable, Codable, Sendable {
    package var participation: PreferenceSyncStudyParticipation
    package var checkpoint: PreferenceSyncStudyCheckpoint?
    package var deletions: [PreferenceSyncStudyDeletionRecord]

    package init(
        participation: PreferenceSyncStudyParticipation = PreferenceSyncStudyParticipation(
            status: .localOnly,
            identity: nil,
            pendingAccountID: nil,
            generation: 0
        ),
        checkpoint: PreferenceSyncStudyCheckpoint? = nil,
        deletions: [PreferenceSyncStudyDeletionRecord] = []
    ) {
        self.participation = participation
        self.checkpoint = checkpoint
        self.deletions = deletions
    }
}

/// Keeps a local operation attached to the account and configuration that created it.
package struct PreferenceSyncStudyOutboxEntry: Equatable, Codable, Sendable {
    package let identity: PreferenceSyncStudyIdentity
    package let operation: PreferenceOperation
    package let themeIncarnation: String?

    package init(
        identity: PreferenceSyncStudyIdentity,
        operation: PreferenceOperation,
        themeIncarnation: String? = nil
    ) {
        self.identity = identity
        self.operation = operation
        self.themeIncarnation = themeIncarnation
    }

    private enum CodingKeys: String, CodingKey { case identity, operation, themeIncarnation }

    package init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        identity = try values.decode(PreferenceSyncStudyIdentity.self, forKey: .identity)
        operation = try values.decode(PreferenceOperation.self, forKey: .operation)
        themeIncarnation = try values.decodeIfPresent(String.self, forKey: .themeIncarnation)
    }

    package func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(identity, forKey: .identity)
        try values.encode(operation, forKey: .operation)
        try values.encodeIfPresent(themeIncarnation, forKey: .themeIncarnation)
    }

    package var remoteEdit: PreferenceSyncStudyRemotePreferenceEdit {
        PreferenceSyncStudyRemotePreferenceEdit(operation: operation, themeIncarnation: themeIncarnation)
    }
}

/// Carries the stable appearance-record identity alongside an unchanged version-one edit.
package struct PreferenceSyncStudyRemotePreferenceEdit: Equatable, Sendable {
    package let operation: PreferenceOperation
    package let themeIncarnation: String?

    package init(operation: PreferenceOperation, themeIncarnation: String? = nil) {
        self.operation = operation
        self.themeIncarnation = themeIncarnation
    }
}

/// Keeps catalog lifecycle and name updates attached to their originating sync identity.
package struct PreferenceSyncStudyCatalogOutboxEntry: Equatable, Codable, Sendable {
    package let identity: PreferenceSyncStudyIdentity
    package let mutation: PreferenceSyncStudyCatalogMutation

    package init(identity: PreferenceSyncStudyIdentity, mutation: PreferenceSyncStudyCatalogMutation) {
        self.identity = identity
        self.mutation = mutation
    }
}

/// Read-only view of durable sync state, including operations not yet acknowledged.
package struct PreferenceSyncPersistenceSnapshot: Equatable, Sendable {
    package let metadata: PreferenceSyncStudyMetadata
    package let outbox: [PreferenceSyncStudyOutboxEntry]
    package let catalogOutbox: [PreferenceSyncStudyCatalogOutboxEntry]

    package init(
        metadata: PreferenceSyncStudyMetadata,
        outbox: [PreferenceSyncStudyOutboxEntry],
        catalogOutbox: [PreferenceSyncStudyCatalogOutboxEntry] = []
    ) {
        self.metadata = metadata
        self.outbox = outbox
        self.catalogOutbox = catalogOutbox
    }

    package func pendingOutbox(for identity: PreferenceSyncStudyIdentity) -> [PreferenceSyncStudyOutboxEntry] {
        outbox.filter { $0.identity == identity }
    }

    package func pendingCatalogOutbox(for identity: PreferenceSyncStudyIdentity)
        -> [PreferenceSyncStudyCatalogOutboxEntry] {
        catalogOutbox.filter { $0.identity == identity }
    }
}

/// Typed access to sync study state stored in the existing experimental preference database.
package final class PreferenceSyncPersistenceAdapter {
    private let store: PreferenceStore

    package init(store: PreferenceStore) {
        self.store = store
    }

    /// Loads participation, checkpoint, deletion records, and the ordered outgoing queue.
    package func load() throws -> PreferenceSyncPersistenceSnapshot {
        try store.loadSyncStudySnapshot()
    }

    /// Persists a participation change and clears a checkpoint when its identity changes.
    package func setParticipation(_ participation: PreferenceSyncStudyParticipation) throws {
        try store.setSyncStudyParticipation(participation)
    }

    /// Saves a local edit and, when enabled, its outgoing entry in the same transaction.
    package func applyLocal(_ operation: PreferenceOperation) throws -> PreferenceSnapshot {
        try store.applyLocalSyncStudyOperation(operation)
    }

    /// Saves a catalog decision and queues lifecycle metadata under the active identity.
    package func applyLocalCatalog(_ operation: ThemeCatalogOperation) throws -> ThemeCatalogReceipt {
        try store.applyThemeCatalog(operation)
    }

    /// Applies explicit reconciliation edits for the currently enabled identity.
    package func enqueueReconciliation(
        _ operations: [PreferenceOperation],
        for identity: PreferenceSyncStudyIdentity
    ) throws {
        try store.enqueueSyncStudyReconciliation(operations, for: identity)
    }

    /// Commits a remote batch and its checkpoint together without adding outbox entries.
    package func applyRemote(
        _ operations: [PreferenceOperation],
        checkpoint: PreferenceSyncStudyCheckpoint
    ) throws -> [PreferenceSnapshot] {
        try store.applyRemoteSyncStudyOperations(operations, checkpoint: checkpoint)
    }

    /// Commits preference and catalog changes with one checkpoint and no remote echo.
    package func applyRemoteChanges(
        _ edits: [PreferenceSyncStudyRemotePreferenceEdit],
        catalogMutations: [PreferenceSyncStudyCatalogMutation],
        checkpoint: PreferenceSyncStudyCheckpoint
    ) throws -> [PreferenceSnapshot] {
        try store.applyRemoteSyncStudyChanges(
            edits,
            catalogMutations: catalogMutations,
            checkpoint: checkpoint
        )
    }

    /// Removes an entry only while the same account and configuration remain active.
    package func acknowledge(_ entry: PreferenceSyncStudyOutboxEntry) throws -> Bool {
        try store.acknowledgeSyncStudyOutbox(entry)
    }

    /// Removes one catalog update only while its account and configuration remain active.
    package func acknowledgeCatalog(_ entry: PreferenceSyncStudyCatalogOutboxEntry) throws -> Bool {
        try store.acknowledgeSyncStudyCatalogOutbox(entry)
    }

    /// Persists deletion progress without deleting local preferences.
    package func recordDeletion(_ record: PreferenceSyncStudyDeletionRecord) throws {
        try store.recordSyncStudyDeletion(record)
    }

    /// Reads authoritative values through the normal preference store API.
    package func read(_ scope: PreferenceScope) throws -> PreferenceSnapshot {
        try store.read(scope)
    }
}
