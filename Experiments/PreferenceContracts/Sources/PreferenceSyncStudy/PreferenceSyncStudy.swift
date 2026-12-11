import Foundation
import PreferenceStore

/// A record identity uses exact UTF-8 equality for its scope and incarnation keys.
struct SyncRecordIdentity: Equatable, Hashable, Codable, Sendable {
    let scope: String
    let incarnation: String

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.scope.utf8.elementsEqual(rhs.scope.utf8) &&
            lhs.incarnation.utf8.elementsEqual(rhs.incarnation.utf8)
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(Array(scope.utf8))
        hasher.combine(Array(incarnation.utf8))
    }
}

/// A field key identifies one explicit preference field within a record incarnation.
struct SyncFieldKey: Equatable, Hashable, Codable, Sendable {
    let record: SyncRecordIdentity
    let field: String
}

/// This policy admits saved shared preferences and keeps unknown or device-only state local.
enum SyncFieldPolicy {
    enum DomainAdmission: Sendable {
        case receiverVerified(Set<PreferenceScope>)
        case preservedLocalState
        case prevalidatedRemote

        func permits(_ scope: PreferenceScope) -> Bool {
            guard scope.kind == .domain else {
                return true
            }

            return switch self {
            case let .receiverVerified(verifiedDomains):
                verifiedDomains.contains(scope)
            case .preservedLocalState,
                 .prevalidatedRemote:
                true
            }
        }

        func permits(_ record: SyncRecordIdentity) -> Bool {
            guard let scope = PreferenceSyncFieldPolicy.scope(
                fromSynchronizationIdentity: record.scope
            ) else {
                return true
            }

            return permits(scope)
        }
    }

    struct ValidatedRecord: Sendable {
        let scope: PreferenceScope
    }

    static func validatedRecord(
        _ record: SyncRecordIdentity,
        domainAdmission: DomainAdmission
    ) -> ValidatedRecord? {
        guard let scope = PreferenceSyncFieldPolicy.scope(fromSynchronizationIdentity: record.scope),
              PreferenceSyncFieldPolicy.isValidRecordIdentity(scope: scope, incarnation: record.incarnation),
              PreferenceSyncFieldPolicy.isSynchronizableRecord(scope: scope),
              domainAdmission.permits(scope) else {
            return nil
        }

        return ValidatedRecord(scope: scope)
    }

    static func isSynchronizableRecord(_ record: SyncRecordIdentity, domainAdmission: DomainAdmission) -> Bool {
        validatedRecord(record, domainAdmission: domainAdmission) != nil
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

/// The study orders edits by wall-clock timestamp, then by stable replica and operation identifiers.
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

/// A sync edit either sets a value or records a durable reset to inherited behavior.
enum SyncEditValue: Equatable, Codable, Sendable {
    case set(PreferenceValue)
    case inherit
}

/// Each sync edit is an immutable, idempotent operation on one preference field.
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

struct ThemeReferenceID: Equatable, Hashable, Sendable {
    let rawValue: String
    private let utf8: [UInt8]

    init(_ rawValue: String) {
        self.rawValue = rawValue
        utf8 = Array(rawValue.utf8)
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.utf8 == rhs.utf8
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(utf8)
    }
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
    let choices: [ThemeReferenceID: ThemeDeletionChoice]

    func resolve(
        _ requestedTheme: ThemeReferenceID,
        available: Set<ThemeReferenceID>,
        fallback: ThemeReferenceFallback
    ) -> ThemeReferenceResolution {
        var currentTheme = requestedTheme
        var visited: Set<ThemeReferenceID> = []
        while !available.contains(currentTheme) {
            guard visited.insert(currentTheme).inserted,
                  let choice = choices[currentTheme] else {
                return fallbackResolution(fallback)
            }

            switch choice {
            case let .replace(with: replacement):
                currentTheme = ThemeReferenceID(replacement)
            case .inherit:
                return fallbackResolution(fallback)
            }
        }
        return .theme(currentTheme.rawValue)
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

/// A sync document holds an in-memory replica of synchronized preferences; the persistence adapter encodes outgoing payloads.
struct SyncDocument: Equatable, Sendable {
    let configurationID: String
    private let verifiedDomains: Set<PreferenceScope>
    private(set) var editsByField: [SyncFieldKey: SyncEdit] = [:]
    private(set) var operationsByID: [String: SyncEdit] = [:]
    private(set) var tombstones: [SyncRecordIdentity: SyncRecordTombstone] = [:]
    private(set) var tombstoneOperationsByID: [String: SyncRecordTombstone] = [:]
    private(set) var catalogByThemeID: [ThemeReferenceID: PreferenceSyncStudyCatalogMutation] = [:]
    private(set) var catalogOperationsByID: [String: PreferenceSyncStudyCatalogMutation] = [:]

    init(configurationID: String, verifiedDomains: Set<PreferenceScope> = []) {
        self.configurationID = configurationID
        self.verifiedDomains = verifiedDomains
    }

    /// Returns active themes with the deterministic display names used by both peers.
    func effectiveCatalogEntries() -> [ThemeCatalogEntry] {
        let active = catalogByThemeID.values.filter { !$0.isDeleted }
        let projected = ThemeName.effectiveDisplayNames(active.compactMap { mutation in
            mutation.requestedName.map { (id: mutation.themeID, requestedName: $0) }
        })
        var namesByID: [Data: String] = [:]
        for item in projected {
            namesByID[Data(item.themeID.utf8)] = item.value
        }
        return active.compactMap { mutation in
            guard let requestedName = mutation.requestedName else {
                return nil
            }

            return ThemeCatalogEntry(
                themeID: mutation.themeID,
                requestedName: requestedName,
                displayName: namesByID[Data(mutation.themeID.utf8)] ?? requestedName,
                isDeleted: false,
                replacement: nil
            )
        }
        .sorted { Array($0.themeID.utf8).lexicographicallyPrecedes(Array($1.themeID.utf8)) }
    }

    /// A local edit is recorded after this replica's resolver context admits it.
    mutating func apply(_ edit: SyncEdit) throws {
        try apply(edit, domainAdmission: .receiverVerified(verifiedDomains))
    }

    /// A validated remote edit is stored here; merge checks it against the receiving replica's resolver verdict.
    mutating func applyAdmittedRemoteEdit(_ edit: SyncEdit) throws {
        try apply(edit, domainAdmission: .prevalidatedRemote)
    }

    /// Merges catalog names and lifecycle outcomes by stable theme ID.
    mutating func applyCatalogMutation(_ mutation: PreferenceSyncStudyCatalogMutation) throws {
        try applyCatalogMutation(mutation, domainAdmission: .receiverVerified(verifiedDomains))
    }

    /// Stores a catalog update that has already passed the transport and account checks.
    mutating func applyAdmittedRemoteCatalogMutation(_ mutation: PreferenceSyncStudyCatalogMutation) throws {
        try applyCatalogMutation(mutation, domainAdmission: .prevalidatedRemote)
    }

    private mutating func applyCatalogMutation(
        _ mutation: PreferenceSyncStudyCatalogMutation,
        domainAdmission: SyncFieldPolicy.DomainAdmission
    ) throws {
        let validated = try validateCatalogMutation(mutation, domainAdmission: domainAdmission)
        let scope = validated.scope
        let incarnation = validated.incarnation

        if operationsByID[mutation.operationID] != nil || tombstoneOperationsByID[mutation.operationID] != nil {
            throw PreferenceSyncStudyError.operationIDReused
        }
        if let prior = catalogOperationsByID[mutation.operationID] {
            guard prior.matchesForRetry(mutation) else {
                throw PreferenceSyncStudyError.operationIDReused
            }

            if !prior.catalogVersionWasPresent, mutation.catalogVersionWasPresent {
                catalogOperationsByID[mutation.operationID] = mutation
                let identifier = ThemeReferenceID(mutation.themeID)
                if let current = catalogByThemeID[identifier], current.operationID == mutation.operationID {
                    catalogByThemeID[identifier] = mutation
                }
            }

            return
        }
        catalogOperationsByID[mutation.operationID] = mutation

        let identifier = ThemeReferenceID(mutation.themeID)
        if let current = catalogByThemeID[identifier] {
            if current.isDeleted, !mutation.isDeleted {
                return
            }
            if current.isDeleted == mutation.isDeleted,
               !catalogMutationWins(mutation, over: current) {
                return
            }
        }
        catalogByThemeID[identifier] = mutation

        guard mutation.isDeleted,
              let scopeIdentity = PreferenceSyncFieldPolicy.synchronizationIdentity(for: scope) else {
            return
        }

        let choice = try themeDeletionChoice(for: mutation.replacement)
        try deleteRecord(
            SyncRecordIdentity(scope: scopeIdentity, incarnation: incarnation),
            operationID: mutation.operationID,
            version: EditVersion(
                timestamp: Int64(mutation.catalogVersion),
                replicaID: mutation.operationID,
                operationID: mutation.operationID
            ),
            themeChoice: choice,
            domainAdmission: domainAdmission
        )
    }

    private func validateCatalogMutation(
        _ mutation: PreferenceSyncStudyCatalogMutation,
        domainAdmission: SyncFieldPolicy.DomainAdmission
    ) throws -> (scope: PreferenceScope, incarnation: String) {
        guard UUID(uuidString: mutation.operationID) != nil,
              (0 ... 9_007_199_254_740_991).contains(mutation.baseRevision),
              (0 ... 9_007_199_254_740_991).contains(mutation.catalogVersion),
              let scope = try? PreferenceScope(kind: .theme, themeID: mutation.themeID),
              mutation.themeID != "graphite", mutation.themeID != "ocean",
              let requestedName = mutation.requestedName,
              let normalizedName = ThemeName.normalized(requestedName),
              normalizedName.utf8.elementsEqual(requestedName.utf8),
              let incarnation = mutation.incarnation, !incarnation.isEmpty,
              domainAdmission.permits(scope),
              mutation.appearance.allSatisfy({ PreferenceOperation.accepts($0.key, value: $0.value, at: .theme) })
        else {
            throw PreferenceSyncStudyError.invalidOperation
        }

        if mutation.isDeleted {
            guard let replacement = mutation.replacement, mutation.appearance.isEmpty, !mutation.isCreation else {
                throw PreferenceSyncStudyError.invalidOperation
            }

            if case let .replace(themeID) = replacement,
               !PreferenceScope.isThemeID(themeID) || PreferenceScope.themeIDsMatch(themeID, mutation.themeID) {
                throw PreferenceSyncStudyError.invalidOperation
            }
        } else if mutation.replacement != nil {
            throw PreferenceSyncStudyError.invalidOperation
        }

        return (scope, incarnation)
    }

    private func themeDeletionChoice(for replacement: ThemeCatalogReplacement?) throws -> ThemeDeletionChoice {
        guard let replacement else {
            throw PreferenceSyncStudyError.invalidOperation
        }

        switch replacement {
        case let .replace(themeID):
            let reference = themeID == "graphite" || themeID == "ocean" ? themeID : "theme:" + themeID
            return .replace(with: reference)
        case .inherit:
            return .inherit
        }
    }

    private mutating func apply(_ edit: SyncEdit, domainAdmission: SyncFieldPolicy.DomainAdmission) throws {
        let scope = try validatedSyncEditScope(edit, domainAdmission: domainAdmission)
        guard catalogOperationsByID[edit.operationID] == nil else {
            throw PreferenceSyncStudyError.operationIDReused
        }
        guard tombstoneOperationsByID[edit.operationID] == nil else {
            throw PreferenceSyncStudyError.operationIDReused
        }

        if let prior = operationsByID[edit.operationID] {
            guard prior == edit else {
                throw PreferenceSyncStudyError.operationIDReused
            }

            return
        }
        let retiredTheme: Bool
        if scope.kind == .theme, let themeID = scope.themeID {
            retiredTheme = catalogByThemeID[ThemeReferenceID(themeID)]?.isDeleted == true
        } else {
            retiredTheme = false
        }
        if retiredTheme {
            operationsByID[edit.operationID] = edit
            return
        }
        if tombstones[edit.key.record] != nil {
            throw PreferenceSyncStudyError.deletedRecord
        }
        operationsByID[edit.operationID] = edit

        if let current = editsByField[edit.key], !(current.version < edit.version) {
            return
        }
        editsByField[edit.key] = edit
    }

    private func validatedSyncEditScope(
        _ edit: SyncEdit,
        domainAdmission: SyncFieldPolicy.DomainAdmission
    ) throws -> PreferenceScope {
        guard let record = SyncFieldPolicy.validatedRecord(
            edit.key.record,
            domainAdmission: domainAdmission
        ) else {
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

        return record.scope
    }

    private func catalogMutationWins(
        _ candidate: PreferenceSyncStudyCatalogMutation,
        over current: PreferenceSyncStudyCatalogMutation
    ) -> Bool {
        if candidate.catalogVersion != current.catalogVersion {
            return candidate.catalogVersion > current.catalogVersion
        }
        return Array(candidate.operationID.utf8).lexicographicallyPrecedes(Array(current.operationID.utf8)) == false
    }

    /// A merge preserves receiver-local state and adds source operations admitted by the receiver's resolver verdict.
    func merged(into receiver: Self, configurationID: String) throws -> Self {
        return try reconciled(
            into: receiver,
            configurationID: configurationID,
            receiverAdmission: .preservedLocalState,
            sourceAdmission: .receiverVerified(receiver.verifiedDomains)
        )
    }

    /// A cloud merge adds locally admitted operations while preserving the cloud copy's resolver context.
    func mergedForCloud(into cloud: Self, configurationID: String) throws -> Self {
        try reconciled(
            into: cloud,
            configurationID: configurationID,
            receiverAdmission: .prevalidatedRemote,
            sourceAdmission: .receiverVerified(verifiedDomains)
        )
    }

    private func reconciled(
        into receiver: Self,
        configurationID: String,
        receiverAdmission: SyncFieldPolicy.DomainAdmission,
        sourceAdmission: SyncFieldPolicy.DomainAdmission
    ) throws -> Self {
        guard !configurationID.isEmpty else {
            throw PreferenceSyncStudyError.invalidIdentity
        }

        var result = Self(configurationID: configurationID, verifiedDomains: receiver.verifiedDomains)
        let catalogOperations = Array(receiver.catalogOperationsByID.values) + Array(catalogOperationsByID.values)
        for mutation in catalogOperations.sorted(by: {
            if $0.catalogVersion != $1.catalogVersion {
                return $0.catalogVersion < $1.catalogVersion
            }
            return Array($0.operationID.utf8).lexicographicallyPrecedes(Array($1.operationID.utf8))
        }) {
            try result.applyCatalogMutation(mutation, domainAdmission: .prevalidatedRemote)
        }
        for tombstone in receiver.tombstones.values where receiverAdmission.permits(tombstone.record) {
            try result.deleteRecord(
                tombstone.record,
                operationID: tombstone.operationID,
                version: tombstone.version,
                themeChoice: tombstone.themeChoice,
                domainAdmission: receiverAdmission
            )
        }
        for tombstone in tombstones.values where sourceAdmission.permits(tombstone.record) {
            try result.deleteRecord(
                tombstone.record,
                operationID: tombstone.operationID,
                version: tombstone.version,
                themeChoice: tombstone.themeChoice,
                domainAdmission: sourceAdmission
            )
        }
        for edit in receiver.operationsByID.values
            where !result.isDeleted(edit.key.record) && receiverAdmission.permits(edit.key.record) {
            try result.apply(edit, domainAdmission: receiverAdmission)
        }
        for edit in operationsByID.values
            where !result.isDeleted(edit.key.record) && sourceAdmission.permits(edit.key.record) {
            try result.apply(edit, domainAdmission: sourceAdmission)
        }
        return result
    }

    /// This method returns the winning field value, or nil when the record is deleted or the field inherits.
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

        var availableCustomThemes = Set(catalogByThemeID.compactMap { id, mutation in
            mutation.isDeleted ? nil : id
        })
        availableCustomThemes.formUnion(editsByField.keys.compactMap { fieldKey -> ThemeReferenceID? in
            guard !isDeleted(fieldKey.record),
                  let themeReference = PreferenceSyncFieldPolicy.themeReference(
                      forScopeIdentity: fieldKey.record.scope
                  ) else {
                return nil
            }

            return ThemeReferenceID(themeReference)
        })
        let availableThemes = availableCustomThemes.union([ThemeReferenceID("graphite"), ThemeReferenceID("ocean")])
        var deletionChoices: [ThemeReferenceID: ThemeDeletionChoice] = [:]
        for tombstone in tombstones.values.sorted(by: { $0.version < $1.version }) {
            guard let themeReference = PreferenceSyncFieldPolicy.themeReference(
                forScopeIdentity: tombstone.record.scope
            ), let choice = tombstone.themeChoice else {
                continue
            }

            deletionChoices[ThemeReferenceID(themeReference)] = choice
        }
        let fallback: ThemeReferenceFallback = key.record.scope == "global" ? .builtIn("graphite") : .inherit
        let resolution = ThemeReferenceResolver(choices: deletionChoices).resolve(
            ThemeReferenceID(requestedTheme),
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
        try deleteRecord(
            record,
            operationID: operationID,
            version: version,
            themeChoice: themeChoice,
            domainAdmission: .receiverVerified(verifiedDomains)
        )
    }

    /// A remote tombstone is stored after its synchronization scope has been validated.
    mutating func applyAdmittedRemoteDeletion(_ tombstone: SyncRecordTombstone) throws {
        try deleteRecord(
            tombstone.record,
            operationID: tombstone.operationID,
            version: tombstone.version,
            themeChoice: tombstone.themeChoice,
            domainAdmission: .prevalidatedRemote
        )
    }

    private mutating func deleteRecord(
        _ record: SyncRecordIdentity,
        operationID: String,
        version: EditVersion,
        themeChoice: ThemeDeletionChoice?,
        domainAdmission: SyncFieldPolicy.DomainAdmission
    ) throws {
        guard SyncFieldPolicy.isSynchronizableRecord(
            record,
            domainAdmission: domainAdmission
        ) else {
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

    func themeDeletionChoice(for scopeIdentity: String) -> ThemeDeletionChoice? {
        let requestedBytes = Array(scopeIdentity.utf8)
        return tombstones.values
            .first {
                Array($0.record.scope.utf8).elementsEqual(requestedBytes)
            }?.themeChoice
    }
}

/// These errors indicate that a simulated synchronization transition is unsafe to apply.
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

/// A sync identity binds one consent decision to an account, cloud configuration, and participation generation.
struct SyncIdentity: Equatable, Hashable, Sendable {
    let accountID: String
    let configurationID: String
    let generation: UInt64
}

/// This state records whether synchronization is active, disabled, or waiting for the account service.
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

/// This study models deterministic merge behavior and synchronization participation transitions.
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

    /// Opting in merges both copies, with each replica admitting the other copy under its own resolver context.
    mutating func optIn(accountID: String, configurationID: String, remote: SyncDocument) throws {
        guard !accountID.isEmpty, remote.configurationID == configurationID else {
            throw PreferenceSyncStudyError.invalidIdentity
        }

        let mergedLocal = try remote.merged(into: local, configurationID: configurationID)
        let mergedRemote = try local.mergedForCloud(into: remote, configurationID: configurationID)
        generation += 1
        let newIdentity = SyncIdentity(accountID: accountID, configurationID: configurationID, generation: generation)
        identity = newIdentity
        local = mergedLocal
        self.remote = mergedRemote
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

    /// A sync completion validates remote edits in the cloud copy, then admits them locally under this replica's resolver verdict.
    mutating func completeSync(
        _ attempt: SyncAttempt,
        remoteEdits: [SyncEdit],
        remoteTombstones: [SyncRecordTombstone] = []
    ) throws -> Bool {
        guard inFlightAttempts.contains(attempt) else {
            return false
        }
        guard case .enabled(attempt.identity) = state,
              identity == attempt.identity,
              var remote else {
            inFlightAttempts.remove(attempt)
            return false
        }

        for tombstone in remoteTombstones {
            try remote.applyAdmittedRemoteDeletion(tombstone)
        }
        for edit in remoteEdits where !remote.isDeleted(edit.key.record) {
            try remote.applyAdmittedRemoteEdit(edit)
        }
        let mergedLocal = try remote.merged(
            into: local,
            configurationID: attempt.identity.configurationID
        )
        inFlightAttempts.remove(attempt)
        local = mergedLocal
        self.remote = remote
        return true
    }

    mutating func reenableSync() throws {
        guard case let .disabled(previousIdentity) = state, let remote else {
            throw PreferenceSyncStudyError.invalidIdentity
        }

        let mergedLocal = try remote.merged(into: local, configurationID: previousIdentity.configurationID)
        let mergedRemote = try local.mergedForCloud(into: remote, configurationID: previousIdentity.configurationID)
        generation += 1
        let newIdentity = SyncIdentity(
            accountID: previousIdentity.accountID,
            configurationID: previousIdentity.configurationID,
            generation: generation
        )
        identity = newIdentity
        local = mergedLocal
        self.remote = mergedRemote
        state = .enabled(newIdentity)
    }
}
