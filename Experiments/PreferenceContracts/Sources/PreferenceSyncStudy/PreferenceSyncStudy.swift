import Foundation
import PreferenceStore

/// Identifies one version of a preference record within a configuration.
struct SyncRecordIdentity: Equatable, Hashable, Codable, Sendable {
    let scope: String
    let incarnation: String
}

/// Identifies one explicit preference field in a record incarnation.
struct SyncFieldKey: Equatable, Hashable, Codable, Sendable {
    let record: SyncRecordIdentity
    let field: String
}

/// Limits study documents to saved shared preferences; unknown and device-only state stays local.
enum SyncFieldPolicy {
    struct ValidatedRecord: Sendable {
        let scope: PreferenceScope
    }

    static func validatedRecord(_ record: SyncRecordIdentity) -> ValidatedRecord? {
        guard let scope = PreferenceSyncFieldPolicy.scope(fromSynchronizationIdentity: record.scope),
              PreferenceSyncFieldPolicy.isValidRecordIdentity(scope: scope, incarnation: record.incarnation),
              PreferenceSyncFieldPolicy.isSynchronizableRecord(scope: scope) else {
            return nil
        }

        return ValidatedRecord(scope: scope)
    }

    static func isSynchronizable(_ key: SyncFieldKey) -> Bool {
        guard let record = validatedRecord(key.record) else {
            return false
        }

        return isSynchronizable(key, in: record)
    }

    static func isSynchronizableRecord(_ record: SyncRecordIdentity) -> Bool {
        validatedRecord(record) != nil
    }

    static func isSynchronizable(_ key: SyncFieldKey, in record: ValidatedRecord) -> Bool {
        PreferenceSyncFieldPolicy.isSynchronizable(scope: record.scope, field: key.field)
    }

    static func accepts(_ edit: SyncEdit, in record: ValidatedRecord) -> Bool {
        switch edit.value {
        case .inherit:
            PreferenceOperation.accepts(edit.key.field, value: .null, at: record.scope.kind)
        case let .set(value):
            value != .null && PreferenceOperation.accepts(edit.key.field, value: value, at: record.scope.kind)
        }
    }
}

/// Orders edits by their wall-clock timestamp, then by stable replica and operation identifiers.
struct EditVersion: Equatable, Hashable, Codable, Comparable, Sendable {
    let timestamp: Int64
    let replicaID: String
    let operationID: String

    static func < (lhs: Self, rhs: Self) -> Bool {
        if lhs.timestamp != rhs.timestamp {
            return lhs.timestamp < rhs.timestamp
        }
        if lhs.replicaID != rhs.replicaID {
            return lhs.replicaID < rhs.replicaID
        }
        return lhs.operationID < rhs.operationID
    }
}

/// A value edit or a durable reset to inherited behavior.
enum SyncEditValue: Equatable, Codable, Sendable {
    case set(PreferenceValue)
    case inherit
}

/// One immutable, idempotent edit to a preference field.
struct SyncEdit: Equatable, Codable, Sendable {
    let operationID: String
    let key: SyncFieldKey
    let value: SyncEditValue
    let version: EditVersion
}

enum ThemeDeletionChoice: Equatable, Codable, Sendable {
    case replace(with: String)
    case inherit
}

enum ThemeReferenceFallback: Equatable, Sendable {
    case inherit
    case builtIn(String)
}

enum ThemeReferenceResolution: Equatable, Sendable {
    case theme(String)
    case inherit
    case builtIn(String)
}

struct ThemeReferenceResolver: Sendable {
    let choices: [String: ThemeDeletionChoice]

    func resolve(
        _ requestedTheme: String,
        available: Set<String>,
        fallback: ThemeReferenceFallback
    ) -> ThemeReferenceResolution {
        var currentTheme = requestedTheme
        var visited: Set<String> = []
        while !available.contains(currentTheme) {
            guard visited.insert(currentTheme).inserted,
                  let choice = choices[currentTheme] else {
                return fallbackResolution(fallback)
            }

            switch choice {
            case let .replace(with: replacement):
                currentTheme = replacement
            case .inherit:
                return fallbackResolution(fallback)
            }
        }
        return .theme(currentTheme)
    }

    private func fallbackResolution(_ fallback: ThemeReferenceFallback) -> ThemeReferenceResolution {
        switch fallback {
        case .inherit:
            .inherit
        case let .builtIn(themeID):
            .builtIn(themeID)
        }
    }
}

struct SyncRecordTombstone: Equatable, Codable, Sendable {
    let record: SyncRecordIdentity
    let operationID: String
    let version: EditVersion
    let themeChoice: ThemeDeletionChoice?
}

/// A local or cloud copy of the synchronized preference fields.
struct SyncDocument: Equatable, Codable, Sendable {
    let configurationID: String
    private(set) var editsByField: [SyncFieldKey: SyncEdit] = [:]
    private(set) var operationsByID: [String: SyncEdit] = [:]
    private(set) var tombstones: [SyncRecordIdentity: SyncRecordTombstone] = [:]
    private(set) var tombstoneOperationsByID: [String: SyncRecordTombstone] = [:]

    /// Records a new edit once and keeps the highest ordered edit for its field.
    mutating func apply(_ edit: SyncEdit) throws {
        guard let record = SyncFieldPolicy.validatedRecord(edit.key.record) else {
            throw PreferenceSyncStudyError.nonSynchronizableRecord
        }
        guard SyncFieldPolicy.isSynchronizable(edit.key, in: record) else {
            throw PreferenceSyncStudyError.nonSynchronizableField
        }
        guard SyncFieldPolicy.accepts(edit, in: record) else {
            throw PreferenceSyncStudyError.invalidOperation
        }
        guard !edit.operationID.isEmpty, edit.version.operationID == edit.operationID else {
            throw PreferenceSyncStudyError.invalidOperation
        }
        guard tombstoneOperationsByID[edit.operationID] == nil else {
            throw PreferenceSyncStudyError.operationIDReused
        }
        guard tombstones[edit.key.record] == nil else {
            throw PreferenceSyncStudyError.deletedRecord
        }

        if let prior = operationsByID[edit.operationID] {
            guard prior == edit else {
                throw PreferenceSyncStudyError.operationIDReused
            }

            return
        }
        operationsByID[edit.operationID] = edit

        if let current = editsByField[edit.key], !(current.version < edit.version) {
            return
        }
        editsByField[edit.key] = edit
    }

    /// Merges two independently populated configurations into the selected cloud identity.
    func merged(with other: Self, configurationID: String) throws -> Self {
        guard !configurationID.isEmpty else {
            throw PreferenceSyncStudyError.invalidIdentity
        }

        var result = Self(configurationID: configurationID)
        for tombstone in tombstones.values {
            try result.deleteRecord(
                tombstone.record,
                operationID: tombstone.operationID,
                version: tombstone.version,
                themeChoice: tombstone.themeChoice
            )
        }
        for tombstone in other.tombstones.values {
            try result.deleteRecord(
                tombstone.record,
                operationID: tombstone.operationID,
                version: tombstone.version,
                themeChoice: tombstone.themeChoice
            )
        }
        for edit in operationsByID.values where !result.isDeleted(edit.key.record) {
            try result.apply(edit)
        }
        for edit in other.operationsByID.values where !result.isDeleted(edit.key.record) {
            try result.apply(edit)
        }
        return result
    }

    /// Returns a winning field value, or nil for deletion or restored inheritance.
    /// Theme references follow saved replacement choices and scope-specific fallbacks.
    func value(for key: SyncFieldKey) -> PreferenceValue? {
        guard tombstones[key.record] == nil, let edit = editsByField[key] else {
            return nil
        }
        guard case let .set(value) = edit.value else {
            return nil
        }
        guard key.field == "theme", case let .string(requestedTheme) = value else {
            return value
        }

        let availableCustomThemes = Set(editsByField.keys.compactMap { fieldKey -> String? in
            guard !isDeleted(fieldKey.record),
                  let themeReference = PreferenceSyncFieldPolicy.themeReference(
                      forScopeIdentity: fieldKey.record.scope
                  ) else {
                return nil
            }

            return themeReference
        })
        let availableThemes = availableCustomThemes.union(["graphite", "ocean"])
        var deletionChoices: [String: ThemeDeletionChoice] = [:]
        for tombstone in tombstones.values.sorted(by: { $0.version < $1.version }) {
            guard let themeReference = PreferenceSyncFieldPolicy.themeReference(
                forScopeIdentity: tombstone.record.scope
            ), let choice = tombstone.themeChoice else {
                continue
            }

            deletionChoices[themeReference] = choice
        }
        let fallback: ThemeReferenceFallback = key.record.scope == "global" ? .builtIn("graphite") : .inherit
        let resolution = ThemeReferenceResolver(choices: deletionChoices).resolve(
            requestedTheme,
            available: availableThemes,
            fallback: fallback
        )

        switch resolution {
        case let .theme(themeID),
             let .builtIn(themeID):
            return .string(themeID)
        case .inherit:
            return nil
        }
    }

    mutating func deleteRecord(
        _ record: SyncRecordIdentity,
        operationID: String,
        version: EditVersion,
        themeChoice: ThemeDeletionChoice? = nil
    ) throws {
        guard SyncFieldPolicy.isSynchronizableRecord(record) else {
            throw PreferenceSyncStudyError.nonSynchronizableRecord
        }
        guard !operationID.isEmpty, version.operationID == operationID else {
            throw PreferenceSyncStudyError.invalidOperation
        }

        if operationsByID[operationID] != nil {
            throw PreferenceSyncStudyError.operationIDReused
        }

        let tombstone = SyncRecordTombstone(
            record: record,
            operationID: operationID,
            version: version,
            themeChoice: themeChoice
        )
        if let prior = tombstoneOperationsByID[operationID] {
            guard prior == tombstone else {
                throw PreferenceSyncStudyError.operationIDReused
            }

            return
        }
        tombstoneOperationsByID[operationID] = tombstone
        if let prior = tombstones[record], !(prior.version < version) {
            return
        }
        tombstones[record] = tombstone
    }

    func isDeleted(_ record: SyncRecordIdentity) -> Bool {
        tombstones[record] != nil
    }

    func themeDeletionChoice(for themeID: String) -> ThemeDeletionChoice? {
        tombstones.values.first { $0.record.scope == themeID }?.themeChoice
    }
}

/// Errors that make a simulated synchronization transition unsafe to apply.
enum PreferenceSyncStudyError: Error, Equatable {
    case invalidIdentity
    case invalidOperation
    case operationIDReused
    case configurationMismatch
    case deletedRecord
    case staleCompletion
    case nonSynchronizableField
    case nonSynchronizableRecord
}

/// Identifies the account and cloud configuration authorized by one consent decision.
struct SyncIdentity: Equatable, Hashable, Sendable {
    let accountID: String
    let configurationID: String
    let generation: UInt64
}

/// Records whether synchronization is active, disabled, or waiting for the account service.
enum SyncParticipationState: Equatable, Sendable {
    case localOnly
    case enabled(SyncIdentity)
    case disabled(SyncIdentity)
    case temporarilyUnavailable(SyncIdentity)
    case awaitingConsent(String?)
}

struct SyncAttempt: Equatable, Hashable, Sendable {
    let identity: SyncIdentity
    let serial: UInt64
}

/// State used to study deterministic merge and participation transitions.
struct PreferenceSyncStudy: Sendable {
    private(set) var local: SyncDocument
    private(set) var remote: SyncDocument?
    private(set) var identity: SyncIdentity?
    private(set) var generation: UInt64 = 0
    private(set) var state: SyncParticipationState = .localOnly
    private var nextAttemptSerial: UInt64 = 0
    private var inFlightAttempts: Set<SyncAttempt> = []

    init(local: SyncDocument) {
        self.local = local
    }

    /// Opts in by reconciling the local copy with the selected account's cloud configuration.
    mutating func optIn(accountID: String, configurationID: String, remote: SyncDocument) throws {
        guard !accountID.isEmpty, remote.configurationID == configurationID else {
            throw PreferenceSyncStudyError.invalidIdentity
        }

        let merged = try local.merged(with: remote, configurationID: configurationID)
        generation += 1
        let newIdentity = SyncIdentity(accountID: accountID, configurationID: configurationID, generation: generation)
        identity = newIdentity
        local = merged
        self.remote = merged
        state = .enabled(newIdentity)
    }

    mutating func disableSync() {
        guard let identity else {
            return
        }

        state = .disabled(identity)
    }

    mutating func editLocal(_ edit: SyncEdit) throws {
        try local.apply(edit)
    }

    mutating func editRemote(_ edit: SyncEdit) throws {
        guard var remote else {
            throw PreferenceSyncStudyError.invalidIdentity
        }

        try remote.apply(edit)
        self.remote = remote
    }

    mutating func markServiceUnavailable() {
        guard case let .enabled(identity) = state else {
            return
        }

        state = .temporarilyUnavailable(identity)
    }

    mutating func markServiceAvailable() {
        guard case let .temporarilyUnavailable(identity) = state else {
            return
        }

        state = .enabled(identity)
    }

    mutating func switchAccount(to accountID: String?) {
        generation += 1
        identity = nil
        state = .awaitingConsent(accountID)
        inFlightAttempts.removeAll()
    }

    mutating func beginSync() -> SyncAttempt? {
        guard case let .enabled(identity) = state, self.identity == identity else {
            return nil
        }

        nextAttemptSerial += 1
        let attempt = SyncAttempt(identity: identity, serial: nextAttemptSerial)
        inFlightAttempts.insert(attempt)
        return attempt
    }

    mutating func completeSync(_ attempt: SyncAttempt, remoteEdits: [SyncEdit]) throws -> Bool {
        guard inFlightAttempts.remove(attempt) != nil,
              case .enabled(attempt.identity) = state,
              identity == attempt.identity,
              var remote else {
            return false
        }

        var local = self.local
        for edit in remoteEdits {
            try remote.apply(edit)
            try local.apply(edit)
        }
        self.local = local
        self.remote = remote
        return true
    }

    mutating func reenableSync() throws {
        guard case let .disabled(previousIdentity) = state, let remote else {
            throw PreferenceSyncStudyError.invalidIdentity
        }

        let merged = try local.merged(with: remote, configurationID: previousIdentity.configurationID)
        generation += 1
        let newIdentity = SyncIdentity(
            accountID: previousIdentity.accountID,
            configurationID: previousIdentity.configurationID,
            generation: generation
        )
        identity = newIdentity
        local = merged
        self.remote = merged
        state = .enabled(newIdentity)
    }
}
