import Foundation
import SQLiteData
import StructuredQueries

let maximumJSONInteger = 9_007_199_254_740_991

/// Writes only the fields exposed by the popup. The background worker binds the
/// host to the selected document before it sends a command to the handler.
public struct PopupPreferenceWritePort: PreferenceMessagePort {
    private let store: PreferenceStore

    init(writer: any DatabaseWriter) {
        store = PreferenceStore(existingPopupWriter: writer)
    }

    static func admits(_ operation: PreferenceOperation) -> Bool {
        let target = operation.target
        guard operation.version == 1, operation.action == .edit, !operation.edits.isEmpty,
              UUID(uuidString: operation.operationID) != nil,
              (0 ... maximumJSONInteger).contains(operation.baseRevision)
        else {
            return false
        }

        switch target.scope.kind {
        case .global:
            guard target.expected == "global" else {
                return false
            }

        case .host:
            if let expected = target.expected, UUID(uuidString: expected) == nil {
                return false
            }
        default:
            return false
        }
        return operation.edits.allSatisfy { field, value in
            switch (field, value) {
            case ("brightness", .null):
                true
            case let ("brightness", .number(level)):
                (0 ... 200).contains(level)
            case ("activation", _):
                PreferenceStore.validField(field, value: value, kind: target.scope.kind)
            default:
                false
            }
        }
    }

    static func requireReady(_ db: Database) throws {
        let migrator = PreferenceSchema.migrator()
        guard try migrator.appliedIdentifiers(db) == Set(migrator.migrations),
              try PreferenceStore.read(.global, in: db).incarnation == "global",
              try PreferenceStore.read(.device, in: db).incarnation == "device"
        else {
            throw AppGroupPreferenceStoreError.storeNotReady
        }
    }

    /// Reads use the separate, scoped projection port.
    public func read(_: PreferenceScope) throws -> PreferenceSnapshot {
        throw PreferenceStoreError.invalidOperation
    }

    /// Validate the schema in the same transaction as replay, conflict checks and writes.
    public func apply(_ operation: PreferenceOperation) throws -> PreferenceSnapshot {
        guard Self.admits(operation) else {
            throw PreferenceStoreError.invalidOperation
        }

        return try store.apply(operation, validatingStore: Self.requireReady)
    }
}

/// Applies versioned preference and theme catalog operations to one SQLite database.
///
/// Each mutation writes its data, revision, and retry receipt in one transaction. The store does
/// not start synchronization or choose a database location for an application.
public final class PreferenceStore: @unchecked Sendable {
    let database: any DatabaseWriter
    private let recoveryPartitionID: String?

    /// Opens the supplied writer and applies only this package's local schema migrations.
    public convenience init(writer: any DatabaseWriter) throws {
        try self.init(writer: writer, recoveryPartitionID: nil)
    }

    /// The app owns migrations. A popup writer only uses the existing schema.
    fileprivate init(existingPopupWriter writer: any DatabaseWriter) {
        database = writer
        recoveryPartitionID = nil
    }

    private init(writer: any DatabaseWriter, recoveryPartitionID: String?) throws {
        database = writer
        self.recoveryPartitionID = recoveryPartitionID
        try PreferenceSchema.migrator(enableRecoveryJournal: recoveryPartitionID != nil).migrate(writer)
    }

    /// Opens the journal only for isolated synthetic recovery tests.
    static func forRecoveryTesting(
        writer: any DatabaseWriter,
        partitionID: String
    ) throws -> PreferenceStore {
        guard !partitionID.isEmpty else {
            throw PreferenceStoreError.invalidOperation
        }

        return try PreferenceStore(writer: writer, recoveryPartitionID: partitionID)
    }

    /// Opens a database at a caller-selected path. The containing app supplies its App Group path.
    public static func open(at url: URL) throws -> PreferenceStore {
        try PreferenceStore(writer: DatabasePool(path: url.path, configuration: Configuration()))
    }

    /// Reads the latest committed revision and explicit overrides for an exact scope.
    public func read(_ scope: PreferenceScope) throws -> PreferenceSnapshot {
        try database.read { db in
            try Self.read(scope, in: db)
        }
    }

    static func read(_ scope: PreferenceScope, in db: Database) throws -> PreferenceSnapshot {
        let identity = try scopeStorageID(scope)
        let revision = try Self.currentRevision(in: db)
        let foundRecord = try PreferenceScopeRecord.where { $0.id.eq(identity.id) }.fetchOne(db)
        guard let record = foundRecord else {
            return PreferenceSnapshot(revision: revision, scope: scope, incarnation: nil, fields: [:])
        }

        if record.isDeleted {
            return PreferenceSnapshot(revision: revision, scope: scope, incarnation: nil, fields: [:])
        }
        guard let storedIdentity = record.scopeJSON,
              storedIdentity.utf8.elementsEqual(identity.json.utf8)
        else {
            throw PreferenceStoreError.invalidScope
        }
        guard let incarnation = record.incarnation else {
            return PreferenceSnapshot(revision: revision, scope: scope, incarnation: nil, fields: [:])
        }

        let fields = try Self.readFields(scopeID: identity.id, incarnation: incarnation, in: db)
        return PreferenceSnapshot(
            revision: revision,
            scope: scope,
            incarnation: incarnation,
            fields: fields
        )
    }

    /// Reads each durable intent with its current value from one database snapshot.
    func pendingRecoveryChanges() throws -> [PreferenceRecoveryChange] {
        guard let recoveryPartitionID else {
            return []
        }

        return try database.read { db in
            try PreferenceSyncRecoveryJournal.pendingChanges(partitionID: recoveryPartitionID, in: db)
        }
    }

    /// Removes an intent only when its scope, incarnation, field, and revision still match.
    @discardableResult
    func acknowledgeRecoveryChange(_ change: PreferenceRecoveryChange) throws -> Bool {
        guard let recoveryPartitionID else {
            return false
        }

        return try database.write { db in
            try PreferenceSyncRecoveryJournal.acknowledge(
                change,
                partitionID: recoveryPartitionID,
                in: db
            )
        }
    }

    /// Commits the mutation, new revision, field history, and replay receipt together.
    public func apply(_ operation: PreferenceOperation) throws -> PreferenceSnapshot {
        try apply(operation, validatingStore: { _ in })
    }

    fileprivate func apply(
        _ operation: PreferenceOperation,
        validatingStore: @Sendable (Database) throws -> Void
    ) throws -> PreferenceSnapshot {
        try validate(operation)
        let requestData = try canonicalJSON(operation)
        let digest = sha256(requestData)
        let identity = try scopeStorageID(operation.target.scope)
        let result = try database.write { db in
            try validatingStore(db)
            return try applyWithinTransaction(operation, digest: digest, identity: identity, in: db)
        }
        return try result.get()
    }

    private func applyWithinTransaction(
        _ operation: PreferenceOperation,
        digest: String,
        identity: (id: String, json: String),
        in db: Database
    ) throws -> Result<PreferenceSnapshot, PreferenceStoreError> {
        if let replay = try replayPreferenceOperation(operation, digest: digest, in: db) {
            return replay
        }

        let revision = try Self.currentRevision(in: db)
        guard operation.baseRevision <= revision else {
            return try recordFailure(.futureRevision, operationID: operation.operationID, digest: digest, in: db)
        }

        let current = try PreferenceScopeRecord.where { $0.id.eq(identity.id) }.fetchOne(db)
        if let error = scopeError(for: current, identity: identity) {
            return try recordFailure(error, operationID: operation.operationID, digest: digest, in: db)
        }

        let liveIncarnation = current.flatMap { $0.isDeleted ? nil : $0.incarnation }
        if let error = targetError(for: current, liveIncarnation: liveIncarnation, operation: operation) {
            return try recordFailure(error, operationID: operation.operationID, digest: digest, in: db)
        }

        let staleNames = try staleFieldNames(
            for: operation,
            scopeID: identity.id,
            incarnation: liveIncarnation,
            in: db
        )
        guard staleNames.isEmpty else {
            return try recordFailure(
                .staleFields(staleNames),
                operationID: operation.operationID,
                digest: digest,
                in: db
            )
        }
        guard revision < maximumJSONInteger else {
            return try recordFailure(.invalidOperation, operationID: operation.operationID, digest: digest, in: db)
        }

        return try commitPreferenceOperation(
            operation,
            digest: digest,
            identity: identity,
            currentIncarnation: liveIncarnation,
            revision: revision,
            in: db
        )
    }

    private func replayPreferenceOperation(
        _ operation: PreferenceOperation,
        digest: String,
        in db: Database
    ) throws -> Result<PreferenceSnapshot, PreferenceStoreError>? {
        guard let receipt = try PreferenceMutationReceiptRecord.where({ $0.id.eq(operation.operationID) })
            .fetchOne(db)
        else {
            return nil
        }
        guard receipt.operationKind == "preference",
              receipt.requestDigest.utf8.elementsEqual(digest.utf8)
        else {
            throw PreferenceStoreError.operationIDReused
        }

        if let resultJSON = receipt.resultJSON,
           let snapshot = try? JSONDecoder().decode(PreferenceSnapshot.self, from: Data(resultJSON.utf8)) {
            return .success(snapshot)
        }
        if let errorJSON = receipt.errorJSON,
           let failure = try? JSONDecoder().decode(StoredPreferenceFailure.self, from: Data(errorJSON.utf8)) {
            return .failure(failure.error)
        }
        throw PreferenceStoreError.invalidOperation
    }

    private func scopeError(
        for current: PreferenceScopeRecord?,
        identity: (id: String, json: String)
    ) -> PreferenceStoreError? {
        guard let current, !current.isDeleted else {
            return nil
        }
        guard current.scopeJSON?.utf8.elementsEqual(identity.json.utf8) ?? false else {
            return .invalidScope
        }

        return nil
    }

    private func targetError(
        for current: PreferenceScopeRecord?,
        liveIncarnation: String?,
        operation: PreferenceOperation
    ) -> PreferenceStoreError? {
        if let current, current.isDeleted {
            if operation.target.expected == nil, operation.baseRevision < current.revision {
                return .targetChanged
            }
            if operation.target.expected != nil {
                return .targetChanged
            }
            if operation.target.scope.kind == .theme {
                return .themeRetired
            }
        }
        if current == nil {
            if operation.target.expected != nil {
                return .targetChanged
            }
            if operation.target.scope.kind == .theme {
                return .invalidOperation
            }
        }
        guard sameUTF8(liveIncarnation, operation.target.expected) else {
            return .targetChanged
        }

        return nil
    }

    private func staleFieldNames(
        for operation: PreferenceOperation,
        scopeID: String,
        incarnation: String?,
        in db: Database
    ) throws -> [String] {
        let fieldRows = try incarnation.map { try Self.readFieldRows(scopeID: scopeID, incarnation: $0, in: db) } ?? []
        if operation.action == .delete {
            return fieldRows.filter { $0.revision > operation.baseRevision }.map(\.name).sorted()
        }
        let editedNames = Set(operation.edits.keys)
        return fieldRows
            .filter { editedNames.contains($0.name) && $0.revision > operation.baseRevision }
            .map(\.name)
            .sorted()
    }

    private func commitPreferenceOperation(
        _ operation: PreferenceOperation,
        digest: String,
        identity: (id: String, json: String),
        currentIncarnation: String?,
        revision: Int,
        in db: Database
    ) throws -> Result<PreferenceSnapshot, PreferenceStoreError> {
        let nextRevision = revision + 1
        let incarnation = currentIncarnation ?? operation.operationID
        let isDeleted = operation.action == .delete
        if let recoveryPartitionID, currentIncarnation == nil || isDeleted {
            try PreferenceSyncRecoveryJournal.removeEntries(
                partitionID: recoveryPartitionID,
                scopeID: identity.id,
                in: db
            )
        }
        try upsertScope(
            id: identity.id,
            scopeJSON: isDeleted ? nil : identity.json,
            kind: operation.target.scope.kind.rawValue,
            incarnation: incarnation,
            revision: nextRevision,
            isDeleted: isDeleted,
            in: db
        )
        if isDeleted {
            try clearFieldValues(scopeID: identity.id, incarnation: incarnation, in: db)
        }

        if operation.action == .edit {
            for (name, value) in operation.edits {
                let fieldID = fieldStorageID(scopeID: identity.id, incarnation: incarnation, name: name)
                let previousField: PreferenceFieldRevisionRecord? =
                    if recoveryPartitionID != nil,
                    currentIncarnation != nil {
                        try PreferenceFieldRevisionRecord.where { $0.id.eq(fieldID) }.fetchOne(db)
                    } else {
                        nil
                    }
                let encodedValue = try value == .null ? nil : String(decoding: canonicalJSON(value), as: UTF8.self)
                try upsertField(
                    id: fieldID,
                    scopeID: identity.id,
                    incarnation: incarnation,
                    name: name,
                    valueJSON: encodedValue,
                    revision: nextRevision,
                    in: db
                )
                if let recoveryPartitionID, let currentIncarnation {
                    try PreferenceSyncRecoveryJournal.record(
                        partitionID: recoveryPartitionID,
                        scope: operation.target.scope,
                        scopeID: identity.id,
                        incarnation: currentIncarnation,
                        fieldName: name,
                        revision: nextRevision,
                        previousValueJSON: previousField?.valueJSON,
                        valueJSON: encodedValue,
                        in: db
                    )
                }
            }
        }
        try setRevision(nextRevision, in: db)

        let fields = isDeleted ? [:] : try Self.readFields(scopeID: identity.id, incarnation: incarnation, in: db)
        let snapshot = PreferenceSnapshot(
            revision: nextRevision,
            scope: operation.target.scope,
            incarnation: isDeleted ? nil : incarnation,
            fields: fields,
            operationID: operation.operationID
        )
        try recordSuccess(snapshot, operationID: operation.operationID, digest: digest, in: db)
        return .success(snapshot)
    }

    private func validate(_ operation: PreferenceOperation) throws {
        guard operation.version == 1 else {
            throw PreferenceStoreError.unsupportedVersion(operation.version)
        }
        guard (0 ... maximumJSONInteger).contains(operation.baseRevision),
              UUID(uuidString: operation.operationID) != nil
        else {
            throw PreferenceStoreError.invalidOperation
        }

        let kind = operation.target.scope.kind
        if kind == .global || kind == .device {
            guard operation.target.expected == kind.rawValue else {
                throw PreferenceStoreError.invalidOperation
            }
        } else if let expected = operation.target.expected {
            guard UUID(uuidString: expected) != nil else {
                throw PreferenceStoreError.invalidOperation
            }
        }

        switch operation.action {
        case .edit:
            guard !operation.edits.isEmpty,
                  operation.edits.allSatisfy({ accepts($0.key, value: $0.value, kind: kind) })
            else {
                throw PreferenceStoreError.invalidOperation
            }

        case .delete:
            guard operation.edits.isEmpty, operation.target.expected != nil,
                  kind != .global, kind != .device, kind != .theme
            else {
                throw PreferenceStoreError.invalidOperation
            }
        }
    }

    func accepts(_ field: String, value: PreferenceValue, kind: PreferenceScope.Kind) -> Bool {
        Self.validField(field, value: value, kind: kind)
    }

    static func validField(_ field: String, value: PreferenceValue, kind: PreferenceScope.Kind) -> Bool {
        let site = kind == .domain || kind == .host || kind == .section || kind == .page
        let owned: Bool
        switch field {
        case "paused":
            owned = kind == .device
        case "activation":
            owned = kind == .device || site
        case "useMyTheme":
            owned = site
        case "theme":
            owned = kind == .global || site
        case "mode",
             "text",
             "link",
             "background",
             "brightness",
             "contrast",
             "saturation",
             "warmth",
             "imageDimming":
            owned = kind != .device
        default:
            return false
        }
        guard owned, value != .null else {
            return owned
        }

        return switch (field, value) {
        case ("paused", .bool),
             ("useMyTheme", .bool):
            true
        case let ("activation", .string(mode)):
            ["on", "off", "follow-system"].contains(mode) || (kind == .device && mode == "schedule")
        case let ("mode", .string(mode)):
            mode == "adaptive" || mode == "palette"
        case let ("theme", .string(identifier)):
            PreferenceScope.isThemeID(identifier)
        case let ("text", .string(text)),
             let ("link", .string(text)),
             let ("background", .string(text)):
            hasContentAfterECMAScriptTrim(text)
        case let ("brightness", .number(number)),
             let ("contrast", .number(number)),
             let ("saturation", .number(number)),
             let ("warmth", .number(number)),
             let ("imageDimming", .number(number)):
            number.isFinite
        default:
            false
        }
    }

    static func currentRevision(in db: Database) throws -> Int {
        guard let row = try PreferenceStoreRevisionRecord.find(1).fetchOne(db), row.revision >= 0 else {
            throw PreferenceStoreError.invalidOperation
        }

        return row.revision
    }

    static func readFieldRows(
        scopeID: String,
        incarnation: String,
        in db: Database
    ) throws -> [PreferenceFieldRevisionRecord] {
        try PreferenceFieldRevisionRecord.where { $0.scopeID.eq(scopeID) && $0.incarnation.eq(incarnation) }
            .fetchAll(db)
    }

    static func readFields(scopeID: String, incarnation: String, in db: Database) throws -> [String: PreferenceValue] {
        try readFieldRows(scopeID: scopeID, incarnation: incarnation, in: db).reduce(into: [:]) { fields, row in
            guard let valueJSON = row.valueJSON else {
                return
            }
            guard let value = try? JSONDecoder().decode(PreferenceValue.self, from: Data(valueJSON.utf8)),
                  value != .null
            else {
                throw PreferenceStoreError.invalidOperation
            }

            fields[row.name] = value
        }
    }

    func upsertScope(
        id: String,
        scopeJSON: String?,
        kind: String,
        incarnation: String,
        revision: Int,
        isDeleted: Bool,
        in db: Database
    ) throws {
        try db.execute(
            sql: """
            INSERT INTO preference_scopes (id, scope_json, kind, incarnation, revision, is_deleted)
            VALUES (?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                scope_json = excluded.scope_json,
                kind = excluded.kind,
                incarnation = excluded.incarnation,
                revision = excluded.revision,
                is_deleted = excluded.is_deleted
            """,
            arguments: [id, scopeJSON, kind, incarnation, revision, isDeleted]
        )
    }

    func upsertField(
        id: String,
        scopeID: String,
        incarnation: String,
        name: String,
        valueJSON: String?,
        revision: Int,
        in db: Database
    ) throws {
        try db.execute(
            sql: """
            INSERT INTO preference_field_revisions (id, scope_id, incarnation, name, value_json, revision)
            VALUES (?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET value_json = excluded.value_json, revision = excluded.revision
            """,
            arguments: [id, scopeID, incarnation, name, valueJSON, revision]
        )
    }

    func setRevision(_ revision: Int, in db: Database) throws {
        try #sql("UPDATE preference_store_revisions SET revision = \(bind: revision) WHERE id = 1").execute(db)
    }

    func clearFieldValues(scopeID: String, incarnation: String, in db: Database) throws {
        try #sql(
            """
            UPDATE preference_field_revisions
            SET value_json = NULL
            WHERE scope_id = \(bind: scopeID) AND incarnation = \(bind: incarnation)
            """
        ).execute(db)
    }

    func recordFailure<Value>(
        _ error: PreferenceStoreError,
        operationID: String,
        digest: String,
        in db: Database,
        operationKind: String = "preference"
    ) throws -> Result<Value, PreferenceStoreError> {
        let failure = StoredPreferenceFailure(error)
        let errorJSON = try String(decoding: canonicalJSON(failure), as: UTF8.self)
        try #sql(
            """
            INSERT INTO preference_mutation_receipts (id, operation_kind, request_digest, result_json, error_json)
            VALUES (\(bind: operationID), \(bind: operationKind), \(bind: digest), NULL, \(bind: errorJSON))
            """
        ).execute(db)
        return .failure(error)
    }

    func recordSuccess<Value: Encodable>(
        _ receipt: Value,
        operationID: String,
        digest: String,
        in db: Database,
        operationKind: String = "preference"
    ) throws {
        let resultJSON = try String(decoding: canonicalJSON(receipt), as: UTF8.self)
        try #sql(
            """
            INSERT INTO preference_mutation_receipts (id, operation_kind, request_digest, result_json, error_json)
            VALUES (\(bind: operationID), \(bind: operationKind), \(bind: digest), \(bind: resultJSON), NULL)
            """
        ).execute(db)
    }
}

struct StoredPreferenceFailure: Codable {
    let code: String
    let fields: [String]

    init(_ error: PreferenceStoreError) {
        switch error {
        case .futureRevision:
            code = "futureRevision"
            fields = []
        case .targetChanged:
            code = "targetChanged"
            fields = []
        case let .staleFields(names):
            code = "staleFields"
            fields = names
        case .invalidScope:
            code = "invalidScope"
            fields = []
        case .invalidOperation:
            code = "invalidOperation"
            fields = []
        case let .unsupportedVersion(version):
            code = "unsupportedVersion:\(version)"
            fields = []
        case .operationIDReused:
            code = "operationIDReused"
            fields = []
        case .duplicateThemeName:
            code = "duplicateThemeName"
            fields = []
        case .themeNotFound:
            code = "themeNotFound"
            fields = []
        case .themeRetired:
            code = "themeRetired"
            fields = []
        case .themeChanged:
            code = "themeChanged"
            fields = []
        case .invalidThemeName:
            code = "invalidThemeName"
            fields = []
        case .invalidReplacement:
            code = "invalidReplacement"
            fields = []
        case .replacementCycle:
            code = "replacementCycle"
            fields = []
        }
    }

    var error: PreferenceStoreError {
        switch code {
        case "futureRevision":
            .futureRevision
        case "targetChanged":
            .targetChanged
        case "staleFields":
            .staleFields(fields)
        case "invalidScope":
            .invalidScope
        case "operationIDReused":
            .operationIDReused
        case "duplicateThemeName":
            .duplicateThemeName
        case "themeNotFound":
            .themeNotFound
        case "themeRetired":
            .themeRetired
        case "themeChanged":
            .themeChanged
        case "invalidThemeName":
            .invalidThemeName
        case "invalidReplacement":
            .invalidReplacement
        case "replacementCycle":
            .replacementCycle
        default:
            .invalidOperation
        }
    }
}
