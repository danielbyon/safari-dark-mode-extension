import CryptoKit
import Foundation
import SQLite3

/// One connection to the feasibility store. Give each independent reader or writer its own connection.
public final class PreferenceStore {
    private let db: SQLiteDatabase
    private let verifiedDomains: Set<PreferenceScope>

    private init(_ db: SQLiteDatabase, verifiedDomains: Set<PreferenceScope>) {
        self.db = db
        self.verifiedDomains = verifiedDomains
    }

    /// The writer fixture installs SQLite trace and busy callbacks on its own connection.
    package var sqliteHandle: OpaquePointer {
        db.handle
    }

    /// Opens a database file, or creates an empty store at revision zero. A newer schema is left alone.
    /// Supply domain keys from successful evaluations by the trusted resolver. A decoded request alone
    /// cannot establish registrability. Each verdict applies only to the exact key it returned.
    public static func open(at url: URL, verifiedDomains: Set<PreferenceScope> = []) throws -> PreferenceStore {
        guard url.isFileURL else {
            throw PreferenceStoreError.invalidOperation
        }

        if FileManager.default.fileExists(atPath: url.path) {
            do {
                let inspection = try SQLiteDatabase(at: url, flags: SQLITE_OPEN_READONLY)
                _ = try inspection.transaction(writing: false) { try recognizedVersion(in: inspection) }
            } catch let PreferenceStoreError.database(code, _) where code & 0xff == SQLITE_READONLY {
                // SQLite needs a writable connection to recover a hot rollback journal after a crash.
            }
        }
        let connection = try SQLiteDatabase(at: url, flags: SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE)
        if try connection.integer("PRAGMA user_version") != 2 {
            try connection.transaction(writing: true) {
                let version = try recognizedVersion(in: connection)
                if version == 2 {
                    return
                } // Another opener finished the migration while this one waited.
                if version == 1 {
                    try VersionOnePreferences.validate(in: connection)
                }
                if version == 0 {
                    try connection
                        .execute(
                            "CREATE TABLE store_revision (id INTEGER PRIMARY KEY CHECK(id=1), revision INTEGER NOT NULL)"
                        )
                    try connection.execute("INSERT INTO store_revision VALUES (1, 0)")
                    try connection.execute("""
                    CREATE TABLE preferences (scope TEXT COLLATE BINARY PRIMARY KEY NOT NULL, incarnation TEXT,
                                              guard_revision INTEGER NOT NULL, fields TEXT NOT NULL)
                    """)
                }
                // Version one tracked the whole record. Its last revision remains the conservative
                // lower bound for any edit. New edits also track each touched field, including removals.
                try connection.execute("ALTER TABLE preferences ADD COLUMN field_revisions TEXT NOT NULL DEFAULT '{}'")
                try connection.execute("""
                CREATE TABLE receipts (operation_id TEXT PRIMARY KEY NOT NULL, request TEXT NOT NULL,
                                       outcome TEXT NOT NULL)
                """)
                try connection.execute("PRAGMA user_version=2")
            }
        }
        return PreferenceStore(connection, verifiedDomains: verifiedDomains)
    }

    /// Reads the explicit values and incarnation at one scope together with the current store revision.
    public func read(_ scope: PreferenceScope) throws -> PreferenceSnapshot {
        try read(scopes: [scope]).rows[0]
    }

    /// Reads every requested scope at one revision, in input order. An empty request still reads the revision.
    package func read(scopes: [PreferenceScope]) throws -> (revision: Int, rows: [PreferenceSnapshot]) {
        try db.transaction(writing: false) {
            try requireCurrentSchema()
            for scope in scopes {
                try requireDomainVerdict(for: scope)
            }
            let snapshotRevision = try revision()
            let rows = try scopes.map { scope in
                let record = try record(for: scope, key: canonicalJSON(scope))
                return record.snapshot(scope: scope, revision: snapshotRevision, operationID: nil)
            }
            return (snapshotRevision, rows)
        }
    }

    /// Commits a whole field edit or deletion once. An identical retry returns its recorded decision.
    public func apply(_ operation: PreferenceOperation) throws -> PreferenceSnapshot {
        guard operation.operationID.utf8.count == 36, let id = UUID(uuidString: operation.operationID) else {
            throw PreferenceStoreError.invalidOperation
        }

        let request = try canonicalJSON(operation)
        let digest = "sha256:" + SHA256.hash(data: Data(request.utf8)).map { String(format: "%02x", $0) }.joined()
        let outcome = try db.transaction(writing: true) {
            try requireCurrentSchema()
            if let recorded = try db.first(
                "SELECT request, outcome FROM receipts WHERE operation_id=?",
                [.text(id.uuidString)],
                { row in
                    guard let prior = storedText(row, 0) else {
                        throw PreferenceStoreError.database(SQLITE_CORRUPT, "Malformed stored receipt request")
                    }

                    // Earlier experiment builds stored the canonical JSON itself. Both representations
                    // bind the complete request; new receipts keep only the digest of its input.
                    guard prior == digest || prior.utf8.elementsEqual(request.utf8)
                    else {
                        throw PreferenceStoreError.operationIDReused
                    }

                    return try decode(RecordedOutcome.self, row, 1).validated(for: operation)
                }
            ) {
                return recorded
            }

            let scope = operation.target.scope
            try requireDomainVerdict(for: scope)
            try operation.validatePayload()
            let key = try canonicalJSON(scope)
            var record = try record(for: scope, key: key)
            let current = try revision()
            let decision: RecordedOutcome
            do throws(PreferenceStoreError) {
                try record.apply(operation, currentRevision: current)
                decision = .applied(record.snapshot(
                    scope: scope,
                    revision: current + 1,
                    operationID: operation.operationID
                ))
            } catch {
                decision = .rejected(error)
            }
            if case .applied = decision {
                try db.execute("""
                INSERT INTO preferences (scope, incarnation, guard_revision, fields, field_revisions)
                VALUES (?, ?, ?, ?, ?)
                ON CONFLICT(scope COLLATE BINARY) DO UPDATE SET
                    incarnation=excluded.incarnation, guard_revision=excluded.guard_revision,
                    fields=excluded.fields, field_revisions=excluded.field_revisions
                """, [
                    .text(key),
                    record.incarnation.map(Binding.text) ?? .null,
                    .integer(record.guardRevision),
                    .text(canonicalJSON(record.fields)),
                    .text(canonicalJSON(record.fieldRevisions)),
                ])
                try db.execute("UPDATE store_revision SET revision=? WHERE id=1", [.integer(current + 1)])
            }
            try db.execute(
                "INSERT INTO receipts VALUES (?, ?, ?)",
                [.text(id.uuidString), .text(digest), .text(canonicalJSON(decision))]
            )
            return decision
        }
        switch outcome {
        case let .applied(receipt):
            return receipt
        case let .rejected(rejection):
            throw rejection
        }
    }

    private static func recognizedVersion(in db: SQLiteDatabase) throws -> Int {
        let version = try db.integer("PRAGMA user_version")
        guard (0 ... 2).contains(version) else {
            throw PreferenceStoreError.unsupportedSchema(version)
        }

        if version == 0, try db.integer("SELECT count(*) FROM sqlite_schema WHERE name NOT GLOB 'sqlite_*'") != 0 {
            throw PreferenceStoreError.unsupportedSchema(0)
        }
        return version
    }

    private func requireCurrentSchema() throws {
        let version = try db.integer("PRAGMA user_version")
        if version != 2 {
            throw PreferenceStoreError.unsupportedSchema(version)
        }
    }

    private func requireDomainVerdict(for scope: PreferenceScope) throws {
        if scope.kind == .domain, !verifiedDomains.contains(scope) {
            throw PreferenceStoreError.unverifiedDomain
        }
    }

    private func revision() throws -> Int {
        let revision = try db.integer("SELECT revision FROM store_revision WHERE id=1")
        guard (0 ..< 9_007_199_254_740_991).contains(revision) else {
            throw PreferenceStoreError.database(SQLITE_FULL, "Preference revision exceeds the wire integer range")
        }

        return revision
    }

    private func record(for scope: PreferenceScope, key: String) throws -> ScopeRecord {
        try db.first(
            "SELECT incarnation, guard_revision, fields, field_revisions FROM preferences WHERE scope COLLATE BINARY=?",
            [.text(key)]
        ) { row in
            let incarnation = storedText(row, 0)
            let fields = try decode([String: PreferenceValue].self, row, 2)
            guard incarnation != nil || sqlite3_column_type(row, 0) == SQLITE_NULL,
                  scope.acceptsStoredRecord(incarnation: incarnation, fields: fields) else {
                throw PreferenceStoreError.database(SQLITE_CORRUPT, "Malformed stored preference record")
            }

            return try ScopeRecord(
                incarnation: incarnation,
                guardRevision: Int(sqlite3_column_int64(row, 1)),
                fields: fields,
                fieldRevisions: decode([String: Int].self, row, 3)
            )
        } ?? ScopeRecord(incarnation: scope.kind == .global || scope.kind == .device ? scope.kind.rawValue : nil)
    }
}

private enum RecordedOutcome: Codable {
    case applied(PreferenceSnapshot)
    case rejected(PreferenceStoreError)

    /// A retry returns the original commit's snapshot, even after later edits to the same record.
    func validated(for operation: PreferenceOperation) throws -> Self {
        if case let .applied(receipt) = self {
            guard receipt.version == 1, receipt.operationID == operation.operationID,
                  receipt.scope == operation.target.scope,
                  (1 ... 9_007_199_254_740_991).contains(receipt.revision), receipt.revision > operation.baseRevision,
                  (receipt.incarnation == nil) == (operation.action == .delete),
                  receipt.scope.acceptsStoredRecord(incarnation: receipt.incarnation, fields: receipt.fields) else {
                throw PreferenceStoreError.database(SQLITE_CORRUPT, "Malformed applied preference receipt")
            }
        }
        return self
    }
}

/// The store uses sorted JSON for scope keys and for comparing the full logical request.
func canonicalJSON(_ value: some Encodable) throws -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return try String(decoding: encoder.encode(value), as: UTF8.self)
}

private func decode<T: Decodable>(_ type: T.Type, _ row: OpaquePointer, _ column: Int32) throws -> T {
    guard sqlite3_column_type(row, column) == SQLITE_TEXT, let bytes = sqlite3_column_text(row, column),
          let value = try? JSONDecoder().decode(
              type,
              from: Data(bytes: bytes, count: Int(sqlite3_column_bytes(row, column)))
          )
    else {
        throw PreferenceStoreError.database(SQLITE_CORRUPT, "Malformed stored preference payload")
    }

    return value
}

/// A creation or deletion moves the guard revision. Removing a single field keeps its last edit
/// revision so a stale editor cannot silently restore the removed override.
private struct ScopeRecord {
    var incarnation: String?
    var guardRevision = 0
    var fields: [String: PreferenceValue] = [:]
    var fieldRevisions: [String: Int] = [:]

    func snapshot(scope: PreferenceScope, revision: Int, operationID: String?) -> PreferenceSnapshot {
        PreferenceSnapshot(
            version: 1,
            operationID: operationID,
            revision: revision,
            scope: scope,
            incarnation: incarnation,
            fields: fields
        )
    }

    mutating func apply(_ operation: PreferenceOperation, currentRevision: Int) throws(PreferenceStoreError) {
        guard operation.baseRevision <= currentRevision else {
            throw .futureRevision
        }
        guard operation.target.expected == incarnation, operation.baseRevision >= guardRevision else {
            throw .targetChanged
        }

        let overlap = fieldRevisions.keys
            .filter {
                fieldRevisions[$0, default: 0] > operation
                    .baseRevision && (operation.action == .delete || operation.edits[$0] != nil)
            }
            .sorted()
        guard overlap.isEmpty else {
            throw .staleFields(overlap)
        }

        let next = currentRevision + 1
        if operation.action == .delete {
            self = ScopeRecord(incarnation: nil, guardRevision: next)
            return
        }
        if incarnation == nil {
            incarnation = UUID().uuidString
            guardRevision = next
        }
        for (field, value) in operation.edits {
            fields[field] = value == .null ? nil : value
            fieldRevisions[field] = next
        }
    }
}

extension PreferenceOperation {
    /// Only admitted payloads may enter the receipt table. State conflicts are decided after this check.
    fileprivate func validatePayload() throws(PreferenceStoreError) {
        guard version == 1 else {
            throw .unsupportedVersion(version)
        }
        guard baseRevision >= 0, baseRevision <= 9_007_199_254_740_991 else {
            throw .invalidOperation
        }

        let kind = target.scope.kind
        if kind == .theme, let id = target.scope.themeID, id == "graphite" || id == "ocean" {
            throw .invalidOperation
        }
        switch action {
        case .edit:
            guard !edits.isEmpty,
                  edits.allSatisfy({ Self.accepts($0.key, value: $0.value, at: kind) }) else {
                throw .invalidOperation
            }

        case .delete:
            // Deleting a named theme needs a chosen replacement in the same transaction.
            // The version-one operation can express deletions only for site rules.
            guard edits.isEmpty, target.expected != nil, kind != .global, kind != .device, kind != .theme else {
                throw .invalidOperation
            }
        }
    }

    static func accepts(_ field: String, value: PreferenceValue, at kind: PreferenceScope.Kind) -> Bool {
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

        switch (field, value) {
        case ("paused", .bool),
             ("useMyTheme", .bool):
            return true
        case let ("activation", .string(mode)):
            return ["on", "off", "follow-system"].contains(mode) || (kind == .device && mode == "schedule")
        case let ("mode", .string(mode)):
            return mode == "adaptive" || mode == "palette"
        case let ("theme", .string(identifier)):
            return PreferenceScope.isThemeID(identifier)
        case let ("text", .string(text)),
             let ("link", .string(text)),
             let ("background", .string(text)):
            return hasContentAfterECMAScriptTrim(text)
        case let ("brightness", .number(n)),
             let ("contrast", .number(n)),
             let ("saturation", .number(n)),
             let ("warmth", .number(n)),
             let ("imageDimming", .number(n)):
            return n.isFinite
        default:
            return false
        }
    }
}
