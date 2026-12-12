import CryptoKit
import Foundation
import SQLite3

/// One connection to the feasibility store. Give each independent reader or writer its own connection.
public final class PreferenceStore {
    private let db: SQLiteDatabase
    private let verifiedDomains: Set<PreferenceScope>

    /// Coordinates study outbox work without taking ownership of the store transaction.
    private struct SyncStudyMutationCoordinator {
        enum SchemaMode {
            case existingOnly
            case ensure
        }

        let store: PreferenceStore

        func outboxIdentity(
            for operation: PreferenceOperation,
            schemaMode: SchemaMode
        ) throws -> PreferenceSyncStudyIdentity? {
            let isSynchronizable = PreferenceSyncFieldPolicy.isSynchronizable(operation)
            let metadata: PreferenceSyncStudyMetadata?
            switch schemaMode {
            case .ensure:
                try store.ensureSyncStudySchema()
                metadata = isSynchronizable ? try store.syncStudyMetadata() : nil
            case .existingOnly:
                if isSynchronizable, try store.hasSyncStudySchema() {
                    metadata = try store.syncStudyMetadata()
                } else {
                    metadata = nil
                }
            }

            switch metadata?.participation.status {
            case .enabled,
                 .temporarilyUnavailable:
                guard let identity = metadata?.participation.identity else {
                    throw PreferenceStoreError.invalidOperation
                }

                return identity
            default:
                return nil
            }
        }

        func enqueue(
            _ operation: PreferenceOperation,
            snapshot: PreferenceSnapshot,
            for identity: PreferenceSyncStudyIdentity
        ) throws {
            try store.insertSyncOutbox(PreferenceSyncStudyOutboxEntry(
                identity: identity,
                operation: operation,
                themeIncarnation: snapshot.scope.kind == .theme ? snapshot.incarnation : nil
            ))
        }
    }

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
        if try connection.integer("PRAGMA user_version") != 4 {
            try connection.transaction(writing: true) {
                var version = try recognizedVersion(in: connection)
                if version == 4 {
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
                    version = 1
                }
                if version == 1 {
                    // Version one tracked whole records. Field revisions preserve independent edits and receipt rows preserve retries.
                    try connection
                        .execute("ALTER TABLE preferences ADD COLUMN field_revisions TEXT NOT NULL DEFAULT '{}'")
                    try connection.execute("""
                    CREATE TABLE receipts (operation_id TEXT PRIMARY KEY NOT NULL, request TEXT NOT NULL,
                                           outcome TEXT NOT NULL)
                    """)
                    try connection.execute("PRAGMA user_version=2")
                    version = 2
                }
                if version == 2 {
                    try Self.migrateThemeCatalog(in: connection)
                    try connection.execute("PRAGMA user_version=3")
                    version = 3
                }
                if version == 3 {
                    try Self.migrateCatalogOrdering(in: connection)
                    try connection.execute("PRAGMA user_version=4")
                }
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
                let record = try record(for: scope, key: canonicalJSON(scope), includeCatalogIncarnation: true)
                return record.snapshot(scope: scope, revision: snapshotRevision, operationID: nil)
            }
            return (snapshotRevision, rows)
        }
    }

    /// Commits a whole field edit or deletion once. An identical retry returns its recorded decision.
    public func apply(_ operation: PreferenceOperation) throws -> PreferenceSnapshot {
        let prepared = try PreparedPreferenceOperation(operation)
        let outcome = try db.transaction(writing: true) {
            try applyLocalMutationWithinTransaction(prepared, schemaMode: .existingOnly)
        }
        switch outcome {
        case let .applied(receipt):
            return receipt
        case let .rejected(rejection):
            throw rejection
        }
    }

    /// Applies every local writer through the same receipt and optional outbox transaction.
    private func applyLocalMutationWithinTransaction(
        _ prepared: PreparedPreferenceOperation,
        schemaMode: SyncStudyMutationCoordinator.SchemaMode
    ) throws -> RecordedOutcome {
        let syncCoordinator = SyncStudyMutationCoordinator(store: self)
        let outboxIdentity = try syncCoordinator.outboxIdentity(
            for: prepared.operation,
            schemaMode: schemaMode
        )
        let application = try applyWithinTransaction(prepared)
        if application.isNew,
           case let .applied(snapshot) = application.outcome,
           let outboxIdentity {
            try syncCoordinator.enqueue(prepared.operation, snapshot: snapshot, for: outboxIdentity)
        }
        return application.outcome
    }

    /// Applies an operation inside its caller's transaction and reports whether it created a receipt.
    private func applyWithinTransaction(
        _ operation: PreferenceOperation,
        themeIncarnation: String? = nil,
        allowsFutureBaseRevision: Bool = false
    ) throws -> (outcome: RecordedOutcome, isNew: Bool) {
        try applyWithinTransaction(
            PreparedPreferenceOperation(operation),
            themeIncarnation: themeIncarnation,
            allowsFutureBaseRevision: allowsFutureBaseRevision
        )
    }

    private func recordedPreferenceOutcome(
        operation: PreferenceOperation,
        operationID: UUID,
        request: String,
        digest: String
    ) throws -> RecordedOutcome? {
        try db.first(
            "SELECT request, outcome FROM receipts WHERE operation_id=?",
            [.text(operationID.uuidString)],
            { row in
                guard let prior = storedText(row, 0) else {
                    throw PreferenceStoreError.database(SQLITE_CORRUPT, "Malformed stored receipt request")
                }

                // Earlier experiment builds stored canonical JSON; newer receipts keep its digest.
                guard prior == digest || prior.utf8.elementsEqual(request.utf8) else {
                    throw PreferenceStoreError.operationIDReused
                }

                return try decode(RecordedOutcome.self, row, 1).validated(for: operation)
            }
        )
    }

    private func applyWithinTransaction(
        _ prepared: PreparedPreferenceOperation,
        themeIncarnation: String? = nil,
        allowsFutureBaseRevision: Bool = false
    ) throws -> (outcome: RecordedOutcome, isNew: Bool) {
        try requireCurrentSchema()
        let operation = prepared.operation
        let operationID = prepared.id
        let request = prepared.request
        let digest = prepared.digest

        if let recorded = try recordedPreferenceOutcome(
            operation: operation,
            operationID: operationID,
            request: request,
            digest: digest
        ) {
            return (recorded, false)
        }

        if try db.first(
            """
            SELECT 1 FROM theme_catalog_receipts WHERE operation_id=?
            UNION ALL
            SELECT 1 FROM theme_catalog_sync_receipts WHERE operation_id=?
            LIMIT 1
            """,
            [.text(operationID.uuidString), .text(operationID.uuidString)],
            { _ in true }
        ) != nil {
            return (.rejected(.operationIDReused), false)
        }

        let scope = operation.target.scope
        try requireDomainVerdict(for: scope)
        try operation.validatePayload()
        let key = try canonicalJSON(scope)
        var record = try record(for: scope, key: key)
        let previousIncarnation = record.incarnation
        let hasStoredRecord = try preferenceRecordExists(key: key)
        if !hasStoredRecord,
           scope.kind == .theme,
           let themeID = scope.themeID {
            if let themeIncarnation, !themeIncarnation.isEmpty {
                record = ScopeRecord(incarnation: themeIncarnation)
            } else if let catalog = try themeCatalogRow(themeID),
                      catalog.lifecycle == "active",
                      let incarnation = catalog.appearanceIncarnation {
                record = ScopeRecord(incarnation: incarnation)
            }
        }
        let current = try revision()
        let decision: RecordedOutcome
        if scope.kind == .theme,
           let themeID = scope.themeID,
           try isRetiredTheme(themeID) {
            decision = .rejected(.themeRetired)
        } else {
            let effectiveOperation: PreferenceOperation
            let remoteIncarnationMatches = themeIncarnation.map {
                record.incarnation?.utf8.elementsEqual($0.utf8) == true
            } ?? false
            if !hasStoredRecord || remoteIncarnationMatches,
               operation.target.expected == nil,
               record.incarnation != nil {
                effectiveOperation = PreferenceOperation(
                    version: operation.version,
                    operationID: operation.operationID,
                    baseRevision: operation.baseRevision,
                    target: PreferenceTarget(scope: scope, expected: record.incarnation),
                    action: operation.action,
                    edits: operation.edits
                )
            } else {
                effectiveOperation = operation
            }
            do throws(PreferenceStoreError) {
                try record.apply(
                    effectiveOperation,
                    currentRevision: current,
                    allowsFutureBaseRevision: allowsFutureBaseRevision
                )
                decision = .applied(record.snapshot(
                    scope: scope,
                    revision: current + 1,
                    operationID: operation.operationID
                ))
            } catch {
                decision = .rejected(error)
            }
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
            if previousIncarnation == nil,
               record.incarnation != nil,
               scope.kind == .theme,
               let themeID = scope.themeID,
               let incarnation = record.incarnation {
                try provisionThemeCatalogEntryFromVersionOne(
                    themeID: themeID,
                    incarnation: incarnation,
                    revision: current + 1
                )
            }
        }
        try db.execute(
            "INSERT INTO receipts VALUES (?, ?, ?)",
            [.text(operationID.uuidString), .text(digest), .text(canonicalJSON(decision))]
        )
        return (decision, true)
    }

    private static func recognizedVersion(in db: SQLiteDatabase) throws -> Int {
        let version = try db.integer("PRAGMA user_version")
        guard (0 ... 4).contains(version) else {
            throw PreferenceStoreError.unsupportedSchema(version)
        }

        if version == 0, try db.integer("SELECT count(*) FROM sqlite_schema WHERE name NOT GLOB 'sqlite_*'") != 0 {
            throw PreferenceStoreError.unsupportedSchema(0)
        }
        return version
    }

    /// Separates synchronized catalog ordering from each device's local store revision.
    /// Advances queued version-three catalog mutations beyond the versions already stored for each theme.
    private static func migrateCatalogOrdering(in db: SQLiteDatabase) throws {
        try db.execute("ALTER TABLE theme_catalog ADD COLUMN catalog_version INTEGER NOT NULL DEFAULT 0")
        try db.execute("UPDATE theme_catalog SET catalog_version=MAX(name_version, lifecycle_version)")

        var catalogVersions = [Data: (themeID: String, version: Int)]()
        try db.forEachRow("SELECT theme_id, catalog_version FROM theme_catalog") { row in
            guard let themeID = storedText(row, 0) else {
                throw PreferenceStoreError.database(
                    SQLITE_CORRUPT,
                    "Malformed theme ID during catalog ordering migration"
                )
            }

            catalogVersions[Data(themeID.utf8)] = (themeID, Int(sqlite3_column_int64(row, 1)))
        }

        var pending: [(sequence: Int, operationID: String, entry: PreferenceSyncStudyCatalogOutboxEntry)] = []
        try db.forEachRow("""
        SELECT sequence, operation_id, payload FROM study_sync_catalog_outbox ORDER BY sequence
        """) { row in
            guard let operationID = storedText(row, 1), let payload = storedText(row, 2) else {
                throw PreferenceStoreError.database(SQLITE_CORRUPT, "Malformed catalog outbox row during migration")
            }

            let entry: PreferenceSyncStudyCatalogOutboxEntry
            do {
                entry = try JSONDecoder().decode(PreferenceSyncStudyCatalogOutboxEntry.self, from: Data(payload.utf8))
            } catch {
                throw PreferenceStoreError.database(SQLITE_CORRUPT, "Malformed catalog outbox payload during migration")
            }
            guard operationID.utf8.elementsEqual(entry.mutation.operationID.utf8) else {
                throw PreferenceStoreError.database(
                    SQLITE_CORRUPT,
                    "Catalog outbox operation ID does not match its payload"
                )
            }

            pending.append((Int(sqlite3_column_int64(row, 0)), operationID, entry))
        }

        try migratePendingCatalogOrdering(pending, in: db, catalogVersions: &catalogVersions)

        let orderedCatalogVersions = catalogVersions.values.sorted {
            Array($0.themeID.utf8).lexicographicallyPrecedes(Array($1.themeID.utf8))
        }
        for value in orderedCatalogVersions {
            try db.execute("""
            UPDATE theme_catalog SET catalog_version=MAX(catalog_version, ?) WHERE theme_id COLLATE BINARY=?
            """, [.integer(value.version), .text(value.themeID)])
        }
    }

    /// Keeps pending versions in order and records any migration reassignments.
    private static func migratePendingCatalogOrdering(
        _ pending: [(sequence: Int, operationID: String, entry: PreferenceSyncStudyCatalogOutboxEntry)],
        in db: SQLiteDatabase,
        catalogVersions: inout [Data: (themeID: String, version: Int)]
    ) throws {
        for queued in pending {
            let mutation = queued.entry.mutation
            let key = Data(mutation.themeID.utf8)
            guard let current = catalogVersions[key] else {
                throw PreferenceStoreError.database(SQLITE_CORRUPT, "Catalog outbox references a missing theme")
            }
            guard current.version < 9_007_199_254_740_991 else {
                throw PreferenceStoreError.database(SQLITE_CORRUPT, "Catalog ordering version cannot advance")
            }

            let nextVersion = current.version + 1
            let catalogVersion = mutation.catalogVersionWasPresent
                ? max(mutation.catalogVersion, nextVersion)
                : nextVersion
            let versionChanged = !mutation.catalogVersionWasPresent || catalogVersion != mutation.catalogVersion
            if versionChanged {
                let originalVersion = mutation.catalogVersionWasMigrated
                    ? mutation.catalogVersionBeforeMigration
                    : mutation.catalogVersionWasPresent ? mutation.catalogVersion : nil
                let upgradedMutation = PreferenceSyncStudyCatalogMutation(
                    operationID: mutation.operationID,
                    baseRevision: mutation.baseRevision,
                    themeID: mutation.themeID,
                    incarnation: mutation.incarnation,
                    requestedName: mutation.requestedName,
                    appearance: mutation.appearance,
                    isDeleted: mutation.isDeleted,
                    replacement: mutation.replacement,
                    catalogVersion: catalogVersion,
                    isCreation: mutation.isCreation,
                    isCreationWasPresent: mutation.isCreationWasPresent,
                    catalogVersionWasMigrated: true,
                    catalogVersionBeforeMigration: originalVersion
                )
                let payload = try canonicalJSON(PreferenceSyncStudyCatalogOutboxEntry(
                    identity: queued.entry.identity,
                    mutation: upgradedMutation
                ))
                try db.execute("""
                UPDATE study_sync_catalog_outbox SET payload=? WHERE sequence=? AND operation_id=?
                """, [.text(payload), .integer(queued.sequence), .text(queued.operationID)])
                try db.execute("""
                UPDATE theme_catalog_receipts SET sync_payload=? WHERE operation_id=?
                """, [.text(canonicalJSON(upgradedMutation)), .text(queued.operationID)])
            }
            catalogVersions[key] = (current.themeID, catalogVersion)
        }
    }

    /// Adds catalog metadata for live custom themes without rewriting their preference records.
    private static func migrateThemeCatalog(in db: SQLiteDatabase) throws {
        try db.execute("""
        CREATE TABLE theme_catalog (
            theme_id TEXT COLLATE BINARY PRIMARY KEY NOT NULL,
            requested_name TEXT NOT NULL,
            appearance_incarnation TEXT,
            name_revision INTEGER NOT NULL,
            name_version INTEGER NOT NULL,
            name_operation_id TEXT NOT NULL,
            lifecycle TEXT NOT NULL CHECK(lifecycle IN ('active', 'deleted')),
            lifecycle_revision INTEGER NOT NULL,
            lifecycle_version INTEGER NOT NULL,
            lifecycle_operation_id TEXT NOT NULL,
            replacement_theme_id TEXT
        )
        """)
        try db.execute("""
        CREATE TABLE theme_catalog_receipts (
            operation_id TEXT PRIMARY KEY NOT NULL,
            request TEXT NOT NULL,
            outcome TEXT NOT NULL,
            sync_payload TEXT
        )
        """)
        try db.execute("""
        CREATE TABLE theme_catalog_sync_receipts (
            operation_id TEXT PRIMARY KEY NOT NULL,
            payload TEXT NOT NULL
        )
        """)
        try db.execute("""
        CREATE TABLE study_sync_catalog_outbox (
            sequence INTEGER PRIMARY KEY AUTOINCREMENT,
            operation_id TEXT NOT NULL UNIQUE,
            account_id TEXT NOT NULL,
            configuration_id TEXT NOT NULL,
            generation INTEGER NOT NULL,
            payload TEXT NOT NULL
        )
        """)

        try db.forEachRow("SELECT scope, incarnation, fields FROM preferences ORDER BY scope COLLATE BINARY") { row in
            guard let encodedScope = storedText(row, 0),
                  let object = (try? JSONSerialization.jsonObject(with: Data(encodedScope.utf8))) as? [String: Any],
                  object["kind"] as? String == PreferenceScope.Kind.theme.rawValue else {
                return
            }

            let scope: PreferenceScope
            do {
                scope = try JSONDecoder().decode(PreferenceScope.self, from: Data(encodedScope.utf8))
            } catch {
                throw PreferenceStoreError.database(SQLITE_CORRUPT, "Malformed custom-theme scope during migration")
            }
            guard let themeID = scope.themeID,
                  sqlite3_column_type(row, 1) != SQLITE_NULL,
                  let incarnation = storedText(row, 1) else {
                return
            }

            let fields = try decode([String: PreferenceValue].self, row, 2)
            guard scope.acceptsStoredRecord(incarnation: incarnation, fields: fields) else {
                throw PreferenceStoreError.database(SQLITE_CORRUPT, "Malformed custom-theme record during migration")
            }

            try db.execute("""
            INSERT INTO theme_catalog (
                theme_id, requested_name, appearance_incarnation, name_revision, name_version, name_operation_id,
                lifecycle, lifecycle_revision, lifecycle_version, lifecycle_operation_id, replacement_theme_id
            ) VALUES (?, ?, ?, 0, 0, '', 'active', 0, 0, '', NULL)
            """, [.text(themeID), .text(ThemeName.legacyDisplayName(for: themeID)), .text(incarnation)])
        }
    }

    private func requireCurrentSchema() throws {
        let version = try db.integer("PRAGMA user_version")
        if version != 4 {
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

    private func record(
        for scope: PreferenceScope,
        key: String,
        includeCatalogIncarnation: Bool = false
    ) throws -> ScopeRecord {
        if let stored = try db.first(
            "SELECT incarnation, guard_revision, fields, field_revisions FROM preferences WHERE scope COLLATE BINARY=?",
            [.text(key)],
            { row in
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
            }
        ) {
            return stored
        }
        if includeCatalogIncarnation,
           scope.kind == .theme,
           let themeID = scope.themeID,
           let catalog = try themeCatalogRow(themeID),
           catalog.lifecycle == "active",
           let incarnation = catalog.appearanceIncarnation {
            return ScopeRecord(incarnation: incarnation)
        }
        return ScopeRecord(incarnation: scope.kind == .global || scope.kind == .device ? scope.kind.rawValue : nil)
    }
}

extension PreferenceStore {
    /// Loads metadata and operations whose scopes this store can verify.
    /// Unverified domain entries stay in SQLite and return after reopening with a matching resolver verdict.
    package func loadSyncStudySnapshot() throws -> PreferenceSyncPersistenceSnapshot {
        try db.transaction(writing: true) {
            try ensureSyncStudySchema()
            let metadata = try syncStudyMetadata()
            var outbox: [PreferenceSyncStudyOutboxEntry] = []
            var catalogOutbox: [PreferenceSyncStudyCatalogOutboxEntry] = []
            try db.forEachRow("""
            SELECT operation_id, account_id, configuration_id, generation, payload
            FROM study_sync_outbox ORDER BY sequence
            """) { row in
                guard let operationID = storedText(row, 0),
                      let accountID = storedText(row, 1),
                      let configurationID = storedText(row, 2) else {
                    throw PreferenceStoreError.database(SQLITE_CORRUPT, "Malformed sync outbox identity")
                }

                var entry = try decode(PreferenceSyncStudyOutboxEntry.self, row, 4)
                guard entry.operation.operationID == operationID,
                      entry.identity.accountID == accountID,
                      entry.identity.configurationID == configurationID,
                      entry.identity.generation == sqlite3_column_int64(row, 3) else {
                    throw PreferenceStoreError.database(
                        SQLITE_CORRUPT,
                        "Sync outbox identity does not match its payload"
                    )
                }
                guard PreferenceSyncFieldPolicy.isSynchronizable(entry.operation) else {
                    throw PreferenceStoreError.database(
                        SQLITE_CORRUPT,
                        "Sync outbox contains a local-only preference operation"
                    )
                }

                let scope = entry.operation.target.scope
                entry = try validatedSyncOutboxEntry(entry)
                guard scope.kind != .domain || verifiedDomains.contains(scope) else {
                    return
                }

                outbox.append(entry)
            }
            try db.forEachRow("""
            SELECT operation_id, account_id, configuration_id, generation, payload
            FROM study_sync_catalog_outbox ORDER BY sequence
            """) { row in
                guard let operationID = storedText(row, 0),
                      let accountID = storedText(row, 1),
                      let configurationID = storedText(row, 2) else {
                    throw PreferenceStoreError.database(SQLITE_CORRUPT, "Malformed catalog outbox identity")
                }

                let entry = try decode(PreferenceSyncStudyCatalogOutboxEntry.self, row, 4)
                guard entry.mutation.operationID == operationID,
                      entry.identity.accountID == accountID,
                      entry.identity.configurationID == configurationID,
                      entry.identity.generation == sqlite3_column_int64(row, 3) else {
                    throw PreferenceStoreError.database(
                        SQLITE_CORRUPT,
                        "Catalog outbox identity does not match its payload"
                    )
                }

                catalogOutbox.append(entry)
            }
            return PreferenceSyncPersistenceSnapshot(metadata: metadata, outbox: outbox, catalogOutbox: catalogOutbox)
        }
    }

    private func validatedSyncOutboxEntry(
        _ entry: PreferenceSyncStudyOutboxEntry
    ) throws -> PreferenceSyncStudyOutboxEntry {
        let scope = entry.operation.target.scope
        guard scope.kind == .theme else {
            guard entry.themeIncarnation == nil else {
                throw PreferenceStoreError.database(
                    SQLITE_CORRUPT,
                    "Non-theme outbox entry carries a theme incarnation"
                )
            }

            return entry
        }

        if let incarnation = entry.themeIncarnation {
            guard !incarnation.isEmpty else {
                throw PreferenceStoreError.database(
                    SQLITE_CORRUPT,
                    "Theme outbox entry has an empty incarnation"
                )
            }

            return entry
        }

        guard let receipt = try db.first(
            "SELECT outcome FROM receipts WHERE operation_id=?",
            [.text(entry.operation.operationID.uppercased())],
            { try decode(RecordedOutcome.self, $0, 0) }
        ), case let .applied(snapshot) = receipt, let incarnation = snapshot.incarnation else {
            throw PreferenceStoreError.database(
                SQLITE_CORRUPT,
                "Theme outbox entry is missing its saved incarnation"
            )
        }

        return PreferenceSyncStudyOutboxEntry(
            identity: entry.identity,
            operation: entry.operation,
            themeIncarnation: incarnation
        )
    }

    /// Persists participation, fences deleted configurations for their account, and clears stale checkpoints.
    package func setSyncStudyParticipation(_ participation: PreferenceSyncStudyParticipation) throws {
        try db.transaction(writing: true) {
            try ensureSyncStudySchema()
            try validate(participation)
            var metadata = try syncStudyMetadata()
            if participation.status == .enabled || participation.status == .temporarilyUnavailable,
               let identity = participation.identity,
               metadata.deletions.contains(where: {
                   $0.identity.accountID == identity.accountID
                       && $0.identity.configurationID == identity.configurationID
               }) {
                throw PreferenceStoreError.invalidOperation
            }
            if metadata.participation.identity != participation.identity {
                metadata.checkpoint = nil
            }
            metadata.participation = participation
            try saveSyncStudyMetadata(metadata)
        }
    }

    /// Commits an accepted local edit and its eligible outbox entry as one unit.
    package func applyLocalSyncStudyOperation(_ operation: PreferenceOperation) throws -> PreferenceSnapshot {
        let prepared = try PreparedPreferenceOperation(operation)
        let result = try db.transaction(writing: true) {
            try applyLocalMutationWithinTransaction(prepared, schemaMode: .ensure)
        }
        switch result {
        case let .applied(snapshot):
            return snapshot
        case let .rejected(error):
            throw error
        }
    }

    /// Applies explicit reconciliation edits only for the enabled identity supplied by the caller.
    package func enqueueSyncStudyReconciliation(
        _ operations: [PreferenceOperation],
        for identity: PreferenceSyncStudyIdentity
    ) throws {
        try db.transaction(writing: true) {
            try ensureSyncStudySchema()
            try validate(identity)
            let metadata = try syncStudyMetadata()
            guard metadata.participation.status == .enabled,
                  metadata.participation.identity == identity else {
                throw PreferenceStoreError.invalidOperation
            }
            guard operations.allSatisfy(PreferenceSyncFieldPolicy.isSynchronizable) else {
                throw PreferenceStoreError.invalidOperation
            }

            for operation in operations {
                let application = try applyWithinTransaction(operation)
                guard case let .applied(snapshot) = application.outcome else {
                    if case let .rejected(error) = application.outcome {
                        throw error
                    }
                    continue
                }

                if application.isNew {
                    try insertSyncOutbox(PreferenceSyncStudyOutboxEntry(
                        identity: identity,
                        operation: operation,
                        themeIncarnation: snapshot.scope.kind == .theme ? snapshot.incarnation : nil
                    ))
                }
            }
        }
    }

    /// Commits remote changes and their engine checkpoint atomically, without echoing them to the outbox.
    package func applyRemoteSyncStudyOperations(
        _ operations: [PreferenceOperation],
        checkpoint: PreferenceSyncStudyCheckpoint
    ) throws -> [PreferenceSnapshot] {
        try db.transaction(writing: true) {
            try ensureSyncStudySchema()
            try validate(checkpoint.identity)
            let metadata = try syncStudyMetadata()
            guard metadata.participation.status == .enabled,
                  metadata.participation.identity == checkpoint.identity else {
                throw PreferenceStoreError.invalidOperation
            }
            guard operations.allSatisfy(PreferenceSyncFieldPolicy.isSynchronizable) else {
                throw PreferenceStoreError.invalidOperation
            }

            var snapshots: [PreferenceSnapshot] = []
            for operation in operations {
                let application = try applyWithinTransaction(operation)
                switch application.outcome {
                case let .applied(snapshot):
                    snapshots.append(snapshot)
                case let .rejected(error):
                    throw error
                }
            }
            var updated = metadata
            updated.checkpoint = checkpoint
            try saveSyncStudyMetadata(updated)
            return snapshots
        }
    }

    /// Commits preference edits, catalog lifecycle changes, and their checkpoint without creating local outbox work.
    package func applyRemoteSyncStudyChanges(
        _ edits: [PreferenceSyncStudyRemotePreferenceEdit],
        catalogMutations: [PreferenceSyncStudyCatalogMutation],
        checkpoint: PreferenceSyncStudyCheckpoint
    ) throws -> [PreferenceSnapshot] {
        try db.transaction(writing: true) {
            try ensureSyncStudySchema()
            try validate(checkpoint.identity)
            let metadata = try syncStudyMetadata()
            guard metadata.participation.status == .enabled,
                  metadata.participation.identity == checkpoint.identity else {
                throw PreferenceStoreError.invalidOperation
            }
            guard edits.allSatisfy({ PreferenceSyncFieldPolicy.isSynchronizable($0.operation) }) else {
                throw PreferenceStoreError.invalidOperation
            }

            for mutation in catalogMutations where !mutation.isDeleted {
                try applyRemoteThemeCatalogMutation(mutation)
            }
            var snapshots: [PreferenceSnapshot] = []
            for edit in edits {
                let application = try applyWithinTransaction(
                    edit.operation,
                    themeIncarnation: edit.themeIncarnation,
                    allowsFutureBaseRevision: true
                )
                switch application.outcome {
                case let .applied(snapshot):
                    snapshots.append(snapshot)
                case .rejected(.themeRetired):
                    continue
                case let .rejected(error):
                    throw error
                }
            }
            for mutation in catalogMutations where mutation.isDeleted {
                try applyRemoteThemeCatalogMutation(mutation)
            }
            var updated = metadata
            updated.checkpoint = checkpoint
            try saveSyncStudyMetadata(updated)
            return snapshots
        }
    }

    /// Acknowledges one queued operation only while its owning identity is enabled.
    package func acknowledgeSyncStudyOutbox(_ entry: PreferenceSyncStudyOutboxEntry) throws -> Bool {
        try db.transaction(writing: true) {
            try ensureSyncStudySchema()
            let metadata = try syncStudyMetadata()
            guard metadata.participation.status == .enabled,
                  metadata.participation.identity == entry.identity else {
                return false
            }

            try db.execute("""
            DELETE FROM study_sync_outbox
            WHERE operation_id=? AND account_id=? AND configuration_id=? AND generation=?
            """, [
                .text(entry.operation.operationID),
                .text(entry.identity.accountID),
                .text(entry.identity.configurationID),
                .integer(Int(entry.identity.generation)),
            ])
            return try db.integer("SELECT changes()") == 1
        }
    }

    /// Acknowledges one catalog update only while its owning identity is enabled.
    package func acknowledgeSyncStudyCatalogOutbox(_ entry: PreferenceSyncStudyCatalogOutboxEntry) throws -> Bool {
        try db.transaction(writing: true) {
            try ensureSyncStudySchema()
            let metadata = try syncStudyMetadata()
            guard metadata.participation.status == .enabled,
                  metadata.participation.identity == entry.identity else {
                return false
            }

            try db.execute("""
            DELETE FROM study_sync_catalog_outbox
            WHERE operation_id=? AND account_id=? AND configuration_id=? AND generation=?
            """, [
                .text(entry.mutation.operationID),
                .text(entry.identity.accountID),
                .text(entry.identity.configurationID),
                .integer(Int(entry.identity.generation)),
            ])
            return try db.integer("SELECT changes()") == 1
        }
    }

    /// Persists deletion attempts, admits outcome-bound retries, and keeps confirmed configuration deletion terminal across generations.
    package func recordSyncStudyDeletion(_ deletion: PreferenceSyncStudyDeletionRecord) throws {
        try db.transaction(writing: true) {
            try ensureSyncStudySchema()
            try validate(deletion)
            var metadata = try syncStudyMetadata()
            var latestDeletionGeneration: Int64?
            var hasConfirmedDeletion = false
            for existing in metadata.deletions where
                existing.identity.accountID == deletion.identity.accountID
                && existing.identity.configurationID == deletion.identity.configurationID {
                latestDeletionGeneration = max(
                    latestDeletionGeneration ?? existing.identity.generation,
                    existing.identity.generation
                )
                hasConfirmedDeletion = hasConfirmedDeletion || existing.phase == .confirmed
            }
            if let index = metadata.deletions.firstIndex(where: { $0.identity == deletion.identity }) {
                let previous = metadata.deletions[index]
                guard previous.operationID == deletion.operationID,
                      previous.phase != .confirmed,
                      deletion.attempt >= previous.attempt else {
                    return
                }

                if deletion.attempt == previous.attempt {
                    guard deletion.zoneIDs == previous.zoneIDs,
                          previous.phase == .pending || previous.phase == .uncertain,
                          !(previous.phase == .uncertain && deletion.phase == .pending),
                          previous != deletion else {
                        return
                    }
                } else {
                    let retryZoneIDs: Set<String>
                    switch previous.phase {
                    case .uncertain,
                         .failed:
                        retryZoneIDs = previous.zoneIDs
                    case .partialFailure:
                        retryZoneIDs = previous.failedZoneIDs
                    case .pending,
                         .confirmed:
                        return
                    }
                    guard !hasConfirmedDeletion,
                          previous.attempt < Int.max,
                          deletion.attempt == previous.attempt + 1,
                          deletion.phase == .pending,
                          deletion.zoneIDs == retryZoneIDs else {
                        return
                    }
                }
                metadata.deletions[index] = deletion
            } else {
                let isAtOrAfterLatest = latestDeletionGeneration.map {
                    $0 <= deletion.identity.generation
                } ?? true
                guard deletion.phase == .confirmed
                    || (!hasConfirmedDeletion && isAtOrAfterLatest) else {
                    return
                }

                metadata.deletions.append(deletion)
            }
            let resultingLatestGeneration = max(
                latestDeletionGeneration ?? deletion.identity.generation,
                deletion.identity.generation
            )
            metadata.deletions.sort {
                ($0.identity.accountID, $0.identity.configurationID, $0.identity.generation, $0.operationID)
                    < ($1.identity.accountID, $1.identity.configurationID, $1.identity.generation, $1.operationID)
            }
            if let activeIdentity = metadata.participation.identity,
               activeIdentity.accountID == deletion.identity.accountID,
               activeIdentity.configurationID == deletion.identity.configurationID {
                let configurationHasConfirmedDeletion = hasConfirmedDeletion || deletion.phase == .confirmed
                if configurationHasConfirmedDeletion
                    || resultingLatestGeneration == deletion.identity.generation {
                    metadata.participation = PreferenceSyncStudyParticipation(
                        status: configurationHasConfirmedDeletion
                            ? .deletionConfirmed
                            : participationStatus(for: deletion.phase),
                        identity: activeIdentity,
                        pendingAccountID: nil,
                        generation: activeIdentity.generation
                    )
                    metadata.checkpoint = nil
                }
            }
            try saveSyncStudyMetadata(metadata)
        }
    }

    private func hasSyncStudySchema() throws -> Bool {
        try db.first(
            "SELECT 1 FROM sqlite_schema WHERE type='table' AND name='study_sync_schema'",
            [],
            { _ in true }
        ) ?? false
    }

    /// Creates the versioned study namespace without changing SQLite's application schema marker.
    private func ensureSyncStudySchema() throws {
        try requireCurrentSchema()
        try db.execute("""
        CREATE TABLE IF NOT EXISTS study_sync_schema (
            id INTEGER PRIMARY KEY CHECK(id=1), version INTEGER NOT NULL
        )
        """)
        try db.execute("""
        CREATE TABLE IF NOT EXISTS study_sync_metadata (
            id INTEGER PRIMARY KEY CHECK(id=1), payload TEXT NOT NULL
        )
        """)
        try db.execute("""
        CREATE TABLE IF NOT EXISTS study_sync_outbox (
            sequence INTEGER PRIMARY KEY AUTOINCREMENT,
            operation_id TEXT NOT NULL UNIQUE,
            account_id TEXT NOT NULL,
            configuration_id TEXT NOT NULL,
            generation INTEGER NOT NULL,
            payload TEXT NOT NULL
        )
        """)
        let schemaVersion = try db.first("SELECT version FROM study_sync_schema WHERE id=1") {
            Int(sqlite3_column_int64($0, 0))
        }
        if let schemaVersion {
            guard schemaVersion == 1 else {
                throw PreferenceStoreError.unsupportedSchema(schemaVersion)
            }
        } else {
            try db.execute("INSERT INTO study_sync_schema VALUES (1, 1)")
        }
        if try db.first("SELECT id FROM study_sync_metadata WHERE id=1", [], { _ in true }) == nil {
            try db.execute(
                "INSERT INTO study_sync_metadata VALUES (1, ?)",
                [.text(canonicalJSON(PreferenceSyncStudyMetadata()))]
            )
        }
    }

    private func syncStudyMetadata() throws -> PreferenceSyncStudyMetadata {
        guard let metadata = try db.first(
            "SELECT payload FROM study_sync_metadata WHERE id=1",
            [],
            { try decode(PreferenceSyncStudyMetadata.self, $0, 0) }
        ) else {
            throw PreferenceStoreError.database(SQLITE_CORRUPT, "Missing sync study metadata")
        }

        return metadata
    }

    private func saveSyncStudyMetadata(_ metadata: PreferenceSyncStudyMetadata) throws {
        try db.execute(
            "UPDATE study_sync_metadata SET payload=? WHERE id=1",
            [.text(canonicalJSON(metadata))]
        )
    }

    private func insertSyncOutbox(_ entry: PreferenceSyncStudyOutboxEntry) throws {
        guard PreferenceSyncFieldPolicy.isSynchronizable(entry.operation) else {
            throw PreferenceStoreError.invalidOperation
        }

        try db.execute("""
        INSERT INTO study_sync_outbox (operation_id, account_id, configuration_id, generation, payload)
        VALUES (?, ?, ?, ?, ?)
        """, [
            .text(entry.operation.operationID),
            .text(entry.identity.accountID),
            .text(entry.identity.configurationID),
            .integer(Int(entry.identity.generation)),
            .text(canonicalJSON(entry)),
        ])
    }

    private func validate(_ identity: PreferenceSyncStudyIdentity) throws {
        guard !identity.accountID.isEmpty, !identity.configurationID.isEmpty, identity.generation >= 0 else {
            throw PreferenceStoreError.invalidOperation
        }
    }

    private func validate(_ participation: PreferenceSyncStudyParticipation) throws {
        guard participation.generation >= 0,
              participation.pendingAccountID?.isEmpty != true,
              participation.identity.map({ $0.generation == participation.generation }) ?? true else {
            throw PreferenceStoreError.invalidOperation
        }

        if let identity = participation.identity {
            try validate(identity)
        }
        if participation.status == .enabled || participation.status == .temporarilyUnavailable,
           participation.identity == nil {
            throw PreferenceStoreError.invalidOperation
        }
    }

    private func validate(_ deletion: PreferenceSyncStudyDeletionRecord) throws {
        try validate(deletion.identity)
        guard !deletion.operationID.isEmpty, deletion.attempt > 0,
              !deletion.zoneIDs.isEmpty, deletion.failedZoneIDs.isSubset(of: deletion.zoneIDs),
              (deletion.phase == .partialFailure) == !deletion.failedZoneIDs.isEmpty else {
            throw PreferenceStoreError.invalidOperation
        }
    }

    private func participationStatus(for phase: PreferenceSyncStudyDeletionPhase) -> PreferenceSyncStudyStatus {
        switch phase {
        case .pending:
            .deletionPending
        case .uncertain:
            .deletionUncertain
        case .failed,
             .partialFailure:
            .deletionFailed
        case .confirmed:
            .deletionConfirmed
        }
    }
}

private struct PreparedPreferenceOperation {
    let operation: PreferenceOperation
    let id: UUID
    let request: String
    let digest: String

    init(_ operation: PreferenceOperation) throws {
        guard operation.operationID.utf8.count == 36,
              let parsedID = UUID(uuidString: operation.operationID) else {
            throw PreferenceStoreError.invalidOperation
        }

        let canonicalRequest = try canonicalJSON(operation)
        self.operation = operation
        id = parsedID
        request = canonicalRequest
        digest = "sha256:" + SHA256.hash(data: Data(canonicalRequest.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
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

    mutating func apply(
        _ operation: PreferenceOperation,
        currentRevision: Int,
        allowsFutureBaseRevision: Bool = false
    ) throws(PreferenceStoreError) {
        guard allowsFutureBaseRevision || operation.baseRevision <= currentRevision else {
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

    package static func accepts(_ field: String, value: PreferenceValue, at kind: PreferenceScope.Kind) -> Bool {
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

private struct PreparedThemeCatalogOperation {
    let operation: ThemeCatalogOperation
    let id: UUID
    let request: String
    let normalizedName: String?

    init(_ operation: ThemeCatalogOperation) throws {
        guard operation.version == 1 else {
            throw PreferenceStoreError.unsupportedVersion(operation.version)
        }
        guard (0 ... 9_007_199_254_740_991).contains(operation.baseRevision),
              let operationUUID = UUID(uuidString: operation.operationID),
              (try? PreferenceScope(kind: .theme, themeID: operation.themeID)) != nil,
              operation.themeID != "graphite", operation.themeID != "ocean" else {
            throw PreferenceStoreError.invalidOperation
        }

        let name: String?
        switch operation.action {
        case let .create(value, appearance):
            guard appearance.allSatisfy({ PreferenceOperation.accepts($0.key, value: $0.value, at: .theme) }),
                  let normalized = ThemeName.normalized(value) else {
                throw PreferenceStoreError.invalidOperation
            }

            name = normalized
        case let .duplicate(sourceThemeID, value):
            guard (try? PreferenceScope(kind: .theme, themeID: sourceThemeID)) != nil,
                  sourceThemeID != "graphite", sourceThemeID != "ocean",
                  let normalized = ThemeName.normalized(value) else {
                throw PreferenceStoreError.invalidOperation
            }

            name = normalized
        case let .rename(value):
            guard let normalized = ThemeName.normalized(value) else {
                throw PreferenceStoreError.invalidOperation
            }

            name = normalized
        case let .delete(replacement):
            if case let .replace(themeID) = replacement,
               !PreferenceScope.isThemeID(themeID) || PreferenceScope.themeIDsMatch(themeID, operation.themeID) {
                throw PreferenceStoreError.invalidOperation
            }
            name = nil
        }
        self.operation = operation
        id = operationUUID
        request = try canonicalJSON(operation)
        normalizedName = name
    }
}

private enum RecordedThemeCatalogOutcome: Codable {
    case applied(ThemeCatalogReceipt)
    case rejected(PreferenceStoreError)
}

private struct ThemeCatalogStoredRow: Equatable {
    let themeID: String
    let requestedName: String
    let appearanceIncarnation: String?
    let nameRevision: Int
    let nameVersion: Int
    let nameOperationID: String
    let lifecycle: String
    let lifecycleRevision: Int
    let lifecycleVersion: Int
    let lifecycleOperationID: String
    let replacementThemeID: String?
    let catalogVersion: Int
}

private struct ThemeCatalogApplication {
    let outcome: RecordedThemeCatalogOutcome
    let mutation: PreferenceSyncStudyCatalogMutation?
}

extension PreferenceStore {
    /// Reads requested and effective names with their retained deletion outcomes.
    public func readThemeCatalog() throws -> ThemeCatalogSnapshot {
        try db.transaction(writing: false) {
            try requireCurrentSchema()
            let rows = try themeCatalogRows()
            let active = rows.filter { $0.lifecycle == "active" }
            let projected = ThemeName.effectiveDisplayNames(active.map { (
                id: $0.themeID,
                requestedName: $0.requestedName
            ) })
            var namesByID: [Data: String] = [:]
            for item in projected {
                namesByID[Data(item.themeID.utf8)] = item.value
            }
            let entries = rows.map { row in
                ThemeCatalogEntry(
                    themeID: row.themeID,
                    requestedName: row.requestedName,
                    displayName: namesByID[Data(row.themeID.utf8)] ?? row.requestedName,
                    isDeleted: row.lifecycle == "deleted",
                    replacement: row.lifecycle == "deleted"
                        ? row.replacementThemeID.map(ThemeCatalogReplacement.replace(with:)) ?? .inherit
                        : nil
                )
            }
            return try ThemeCatalogSnapshot(revision: revision(), themes: entries)
        }
    }

    /// Suggests the next available copy name using the same rules as the store validator.
    public func suggestedCopyName(for themeID: String) throws -> String {
        try db.transaction(writing: false) {
            try requireCurrentSchema()
            let sourceName: String
            if let row = try themeCatalogRow(themeID), row.lifecycle == "active" {
                sourceName = row.requestedName
            } else if PreferenceScope.themeIDsMatch(themeID, "graphite") {
                sourceName = "Graphite"
            } else if PreferenceScope.themeIDsMatch(themeID, "ocean") {
                sourceName = "Ocean"
            } else {
                if try isRetiredTheme(themeID) {
                    throw PreferenceStoreError.themeRetired
                }
                throw PreferenceStoreError.targetChanged
            }
            let names = try themeCatalogRows().filter { $0.lifecycle == "active" }.map(\.requestedName)
            return ThemeName.copyName(from: sourceName, occupiedNames: names)
        }
    }

    /// Applies one catalog decision with an idempotent receipt and an atomic optional outbox write.
    public func applyThemeCatalog(_ operation: ThemeCatalogOperation) throws -> ThemeCatalogReceipt {
        let prepared = try PreparedThemeCatalogOperation(operation)
        let result = try db.transaction(writing: true) {
            try requireCurrentSchema()
            if try db.first(
                "SELECT 1 FROM receipts WHERE operation_id=?",
                [.text(prepared.id.uuidString)],
                { _ in true }
            ) != nil {
                throw PreferenceStoreError.operationIDReused
            }
            if let prior = try db.first(
                "SELECT request, outcome FROM theme_catalog_receipts WHERE operation_id=?",
                [.text(prepared.id.uuidString)],
                { row in
                    guard let request = storedText(row, 0), request.utf8.elementsEqual(prepared.request.utf8) else {
                        throw PreferenceStoreError.operationIDReused
                    }

                    return try decode(RecordedThemeCatalogOutcome.self, row, 1)
                }
            ) {
                return prior
            }
            if try db.first(
                "SELECT 1 FROM theme_catalog_sync_receipts WHERE operation_id=?",
                [.text(prepared.id.uuidString)],
                { _ in true }
            ) != nil {
                throw PreferenceStoreError.operationIDReused
            }
            let identity = try themeCatalogOutboxIdentity()

            let application = try applyThemeCatalogWithinTransaction(prepared)
            if case .applied = application.outcome, let identity, let mutation = application.mutation {
                try insertThemeCatalogOutbox(PreferenceSyncStudyCatalogOutboxEntry(
                    identity: identity,
                    mutation: mutation
                ))
            }
            try db.execute(
                "INSERT INTO theme_catalog_receipts (operation_id, request, outcome, sync_payload) VALUES (?, ?, ?, ?)",
                [
                    .text(prepared.id.uuidString),
                    .text(prepared.request),
                    .text(canonicalJSON(application.outcome)),
                    application.mutation.map { try .text(canonicalJSON($0)) } ?? .null,
                ]
            )
            return application.outcome
        }
        switch result {
        case let .applied(receipt):
            return receipt
        case let .rejected(error):
            throw error
        }
    }

    private func applyThemeCatalogWithinTransaction(
        _ prepared: PreparedThemeCatalogOperation
    ) throws -> ThemeCatalogApplication {
        let operation = prepared.operation
        let current = try revision()
        guard operation.baseRevision <= current else {
            return rejectedThemeCatalog(.futureRevision)
        }

        let targetScope = try PreferenceScope(kind: .theme, themeID: operation.themeID)
        let targetRecord = try record(for: targetScope, key: canonicalJSON(targetScope))
        let targetRow = try themeCatalogRow(operation.themeID)
        switch operation.action {
        case let .create(_, appearance):
            return try applyThemeCreation(
                prepared,
                targetScope: targetScope,
                targetRecord: targetRecord,
                targetRow: targetRow,
                current: current,
                appearance: appearance
            )

        case let .duplicate(sourceThemeID, _):
            guard let normalizedName = prepared.normalizedName else {
                return rejectedThemeCatalog(.invalidOperation)
            }

            if targetRow?.lifecycle == "deleted" {
                return rejectedThemeCatalog(.themeRetired)
            }
            guard targetRow == nil, targetRecord.incarnation == nil,
                  targetRecord.guardRevision <= operation.baseRevision
            else {
                return rejectedThemeCatalog(.targetChanged)
            }
            guard let source = try themeCatalogRow(sourceThemeID), source.lifecycle == "active" else {
                return try rejectedThemeCatalog(isRetiredTheme(sourceThemeID) ? .themeRetired : .targetChanged)
            }

            let sourceScope = try PreferenceScope(kind: .theme, themeID: sourceThemeID)
            let sourceRecord = try record(for: sourceScope, key: canonicalJSON(sourceScope))
            guard sourceRecord.incarnation != nil else {
                return rejectedThemeCatalog(.targetChanged)
            }
            guard try !themeNameIsOccupied(normalizedName, excluding: nil) else {
                return rejectedThemeCatalog(.duplicateThemeName)
            }

            return try createThemeCatalogEntry(
                prepared,
                scope: targetScope,
                requestedName: normalizedName,
                appearance: sourceRecord.fields,
                sourceRevision: current
            )

        case .rename:
            return try applyThemeRename(
                prepared,
                targetRecord: targetRecord,
                targetRow: targetRow,
                current: current
            )

        case let .delete(replacement):
            guard let row = targetRow, row.lifecycle == "active", let incarnation = targetRecord.incarnation else {
                return rejectedThemeCatalog(targetRow?.lifecycle == "deleted" ? .themeRetired : .targetChanged)
            }

            if let failure = try themeReplacementFailure(replacement, replacing: operation.themeID) {
                return rejectedThemeCatalog(failure)
            }
            let next = current + 1
            let catalogVersion = try nextCatalogVersion(for: operation.themeID)
            try saveThemeRecord(
                scope: targetScope,
                incarnation: nil,
                guardRevision: next,
                fields: [:],
                fieldRevisions: [:]
            )
            try db.execute("""
            UPDATE theme_catalog SET lifecycle='deleted', lifecycle_revision=?, lifecycle_version=?,
                lifecycle_operation_id=?, replacement_theme_id=?, catalog_version=?
            WHERE theme_id COLLATE BINARY=?
            """, [
                .integer(next),
                .integer(catalogVersion),
                .text(prepared.id.uuidString),
                replacement.binding,
                .integer(catalogVersion),
                .text(operation.themeID),
            ])
            try updateStoreRevision(next)
            return ThemeCatalogApplication(
                outcome: .applied(ThemeCatalogReceipt(
                    operationID: prepared.id.uuidString,
                    revision: next,
                    themeID: operation.themeID
                )),
                mutation: PreferenceSyncStudyCatalogMutation(
                    operationID: prepared.id.uuidString,
                    baseRevision: operation.baseRevision,
                    themeID: operation.themeID,
                    incarnation: incarnation,
                    requestedName: row.requestedName,
                    appearance: [:],
                    isDeleted: true,
                    replacement: replacement,
                    catalogVersion: catalogVersion
                )
            )
        }
    }

    private func createThemeCatalogEntry(
        _ prepared: PreparedThemeCatalogOperation,
        scope: PreferenceScope,
        requestedName: String,
        appearance: [String: PreferenceValue],
        sourceRevision: Int
    ) throws -> ThemeCatalogApplication {
        let next = sourceRevision + 1
        let catalogVersion = try nextCatalogVersion(for: prepared.operation.themeID)
        let incarnation = UUID().uuidString
        let fields = appearance.filter { $0.value != .null }
        let fieldRevisions = Dictionary(uniqueKeysWithValues: fields.keys.map { ($0, next) })
        try saveThemeRecord(
            scope: scope,
            incarnation: incarnation,
            guardRevision: next,
            fields: fields,
            fieldRevisions: fieldRevisions
        )
        try db.execute("""
        INSERT INTO theme_catalog (
            theme_id, requested_name, appearance_incarnation, name_revision, name_version, name_operation_id,
            lifecycle, lifecycle_revision, lifecycle_version, lifecycle_operation_id, replacement_theme_id,
            catalog_version
        ) VALUES (?, ?, ?, ?, ?, ?, 'active', ?, ?, ?, NULL, ?)
        """, [
            .text(prepared.operation.themeID),
            .text(requestedName),
            .text(incarnation),
            .integer(next),
            .integer(catalogVersion),
            .text(prepared.id.uuidString),
            .integer(next),
            .integer(catalogVersion),
            .text(prepared.id.uuidString),
            .integer(catalogVersion),
        ])
        try updateStoreRevision(next)
        return ThemeCatalogApplication(
            outcome: .applied(ThemeCatalogReceipt(
                operationID: prepared.id.uuidString,
                revision: next,
                themeID: prepared.operation.themeID
            )),
            mutation: PreferenceSyncStudyCatalogMutation(
                operationID: prepared.id.uuidString,
                baseRevision: prepared.operation.baseRevision,
                themeID: prepared.operation.themeID,
                incarnation: incarnation,
                requestedName: requestedName,
                appearance: fields,
                isDeleted: false,
                replacement: nil,
                catalogVersion: catalogVersion,
                isCreation: true
            )
        )
    }

    private func themeCatalogOutboxIdentity() throws -> PreferenceSyncStudyIdentity? {
        guard try hasSyncStudySchema() else {
            return nil
        }

        let metadata = try syncStudyMetadata()
        switch metadata.participation.status {
        case .enabled,
             .temporarilyUnavailable:
            guard let identity = metadata.participation.identity else {
                throw PreferenceStoreError.invalidOperation
            }

            return identity
        default:
            return nil
        }
    }

    private func insertThemeCatalogOutbox(_ entry: PreferenceSyncStudyCatalogOutboxEntry) throws {
        try db.execute("""
        INSERT INTO study_sync_catalog_outbox (operation_id, account_id, configuration_id, generation, payload)
        VALUES (?, ?, ?, ?, ?)
        """, [
            .text(entry.mutation.operationID),
            .text(entry.identity.accountID),
            .text(entry.identity.configurationID),
            .integer(Int(entry.identity.generation)),
            .text(canonicalJSON(entry)),
        ])
    }

    private func themeCatalogRows() throws -> [ThemeCatalogStoredRow] {
        var rows: [ThemeCatalogStoredRow] = []
        try db.forEachRow("""
        SELECT theme_id, requested_name, appearance_incarnation, name_revision, name_version, name_operation_id,
               lifecycle, lifecycle_revision, lifecycle_version, lifecycle_operation_id, replacement_theme_id,
               catalog_version
        FROM theme_catalog ORDER BY theme_id COLLATE BINARY
        """) { row in
            guard let themeID = storedText(row, 0), let requestedName = storedText(row, 1),
                  let nameOperationID = storedText(row, 5), let lifecycle = storedText(row, 6),
                  let lifecycleOperationID = storedText(row, 9) else {
                throw PreferenceStoreError.database(SQLITE_CORRUPT, "Malformed theme catalog row")
            }

            rows.append(ThemeCatalogStoredRow(
                themeID: themeID,
                requestedName: requestedName,
                appearanceIncarnation: storedText(row, 2),
                nameRevision: Int(sqlite3_column_int64(row, 3)),
                nameVersion: Int(sqlite3_column_int64(row, 4)),
                nameOperationID: nameOperationID,
                lifecycle: lifecycle,
                lifecycleRevision: Int(sqlite3_column_int64(row, 7)),
                lifecycleVersion: Int(sqlite3_column_int64(
                    row,
                    8
                )),
                lifecycleOperationID: lifecycleOperationID,
                replacementThemeID: storedText(row, 10),
                catalogVersion: Int(sqlite3_column_int64(row, 11))
            ))
        }
        return rows
    }

    private func themeCatalogRow(_ themeID: String) throws -> ThemeCatalogStoredRow? {
        try themeCatalogRows().first { $0.themeID.utf8.elementsEqual(themeID.utf8) }
    }

    private func nextCatalogVersion(for themeID: String) throws -> Int {
        let current = try themeCatalogRow(themeID)?.catalogVersion ?? 0
        guard current < 9_007_199_254_740_991 else {
            throw PreferenceStoreError.invalidOperation
        }

        return current + 1
    }

    private func isRetiredTheme(_ themeID: String) throws -> Bool {
        try themeCatalogRow(themeID)?.lifecycle == "deleted"
    }

    private func themeNameIsOccupied(_ name: String, excluding themeID: String?) throws -> Bool {
        let key = ThemeName.comparisonKey(name)
        return try themeCatalogRows().contains { row in
            row.lifecycle == "active"
                && !(themeID.map { row.themeID.utf8.elementsEqual($0.utf8) } ?? false)
                && ThemeName.comparisonKey(row.requestedName) == key
        }
    }

    private func saveThemeRecord(
        scope: PreferenceScope,
        incarnation: String?,
        guardRevision: Int,
        fields: [String: PreferenceValue],
        fieldRevisions: [String: Int]
    ) throws {
        try db.execute("""
        INSERT INTO preferences (scope, incarnation, guard_revision, fields, field_revisions)
        VALUES (?, ?, ?, ?, ?)
        ON CONFLICT(scope COLLATE BINARY) DO UPDATE SET incarnation=excluded.incarnation,
            guard_revision=excluded.guard_revision, fields=excluded.fields, field_revisions=excluded.field_revisions
        """, [
            .text(canonicalJSON(scope)),
            incarnation.map(Binding.text) ?? .null,
            .integer(guardRevision),
            .text(canonicalJSON(fields)),
            .text(canonicalJSON(fieldRevisions)),
        ])
    }

    private func updateStoreRevision(_ value: Int) throws {
        try db.execute("UPDATE store_revision SET revision=? WHERE id=1", [.integer(value)])
    }

    private func provisionThemeCatalogEntryFromVersionOne(themeID: String, incarnation: String, revision: Int) throws {
        if let existing = try themeCatalogRow(themeID) {
            if existing.lifecycle == "active", existing.appearanceIncarnation == nil {
                try db.execute(
                    "UPDATE theme_catalog SET appearance_incarnation=? WHERE theme_id COLLATE BINARY=?",
                    [.text(incarnation), .text(themeID)]
                )
            }
            return
        }
        try db.execute("""
        INSERT INTO theme_catalog (
            theme_id, requested_name, appearance_incarnation, name_revision, name_version, name_operation_id,
            lifecycle, lifecycle_revision, lifecycle_version, lifecycle_operation_id, replacement_theme_id
        ) VALUES (?, ?, ?, ?, 0, '', 'active', ?, 0, '', NULL)
        """, [
            .text(themeID),
            .text(ThemeName.legacyDisplayName(for: themeID)),
            .text(incarnation),
            .integer(revision),
            .integer(revision),
        ])
    }
}

private func rejectedThemeCatalog(_ error: PreferenceStoreError) -> ThemeCatalogApplication {
    ThemeCatalogApplication(outcome: .rejected(error), mutation: nil)
}

extension ThemeCatalogReplacement {
    fileprivate var binding: Binding {
        switch self {
        case let .replace(themeID):
            .text(themeID)
        case .inherit:
            .null
        }
    }
}

extension PreferenceStore {
    private func applyRemoteThemeCatalogMutation(_ mutation: PreferenceSyncStudyCatalogMutation) throws {
        try validate(mutation)
        let payload = try canonicalJSON(mutation)
        if try db.first(
            "SELECT 1 FROM receipts WHERE operation_id=?",
            [.text(mutation.operationID)],
            { _ in true }
        ) != nil {
            throw PreferenceStoreError.operationIDReused
        }
        if let prior = try db.first(
            "SELECT payload FROM theme_catalog_sync_receipts WHERE operation_id=?",
            [.text(mutation.operationID)],
            { row in
                guard let value = storedText(row, 0) else {
                    throw PreferenceStoreError.database(SQLITE_CORRUPT, "Malformed catalog sync receipt")
                }

                return value
            }
        ) {
            guard let priorMutation = try? JSONDecoder().decode(
                PreferenceSyncStudyCatalogMutation.self,
                from: Data(prior.utf8)
            ), priorMutation.matchesForRetry(mutation) else {
                throw PreferenceStoreError.operationIDReused
            }

            return
        }
        if let localPayload = try db.first(
            "SELECT sync_payload FROM theme_catalog_receipts WHERE operation_id=?",
            [.text(mutation.operationID)],
            { row in
                guard let value = storedText(row, 0) else {
                    throw PreferenceStoreError.operationIDReused
                }

                return value
            }
        ) {
            guard let priorMutation = try? JSONDecoder().decode(
                PreferenceSyncStudyCatalogMutation.self,
                from: Data(localPayload.utf8)
            ), priorMutation.matchesForRetry(mutation) else {
                throw PreferenceStoreError.operationIDReused
            }

            let receiptPayload = priorMutation.catalogVersionWasMigrated ? try canonicalJSON(priorMutation) : payload
            try db.execute(
                "INSERT INTO theme_catalog_sync_receipts (operation_id, payload) VALUES (?, ?)",
                [.text(mutation.operationID), .text(receiptPayload)]
            )
            return
        }

        let current = try revision()
        let next = current + 1
        let scope = try PreferenceScope(kind: .theme, themeID: mutation.themeID)
        let row = try themeCatalogRow(mutation.themeID)
        if mutation.isDeleted {
            try applyRemoteThemeRetirement(mutation, row: row, scope: scope, current: current, next: next)
        } else if row?.lifecycle != "deleted" {
            try applyRemoteThemeActivation(mutation, row: row, scope: scope, current: current, next: next)
        }
        try db.execute(
            "INSERT INTO theme_catalog_sync_receipts (operation_id, payload) VALUES (?, ?)",
            [.text(mutation.operationID), .text(payload)]
        )
    }

    private func validate(_ mutation: PreferenceSyncStudyCatalogMutation) throws {
        guard UUID(uuidString: mutation.operationID) != nil,
              (0 ... 9_007_199_254_740_991).contains(mutation.baseRevision),
              (0 ... 9_007_199_254_740_991).contains(mutation.catalogVersion),
              (try? PreferenceScope(kind: .theme, themeID: mutation.themeID)) != nil,
              mutation.themeID != "graphite", mutation.themeID != "ocean",
              let name = mutation.requestedName,
              let normalized = ThemeName.normalized(name), normalized.utf8.elementsEqual(name.utf8),
              let incarnation = mutation.incarnation, !incarnation.isEmpty,
              mutation.appearance.allSatisfy({ PreferenceOperation.accepts($0.key, value: $0.value, at: .theme) })
        else {
            throw PreferenceStoreError.invalidOperation
        }

        if mutation.isDeleted {
            guard let replacement = mutation.replacement, mutation.appearance.isEmpty, !mutation.isCreation else {
                throw PreferenceStoreError.invalidOperation
            }

            if case let .replace(themeID) = replacement,
               !PreferenceScope.isThemeID(themeID) || PreferenceScope.themeIDsMatch(themeID, mutation.themeID) {
                throw PreferenceStoreError.invalidOperation
            }
        } else if mutation.replacement != nil {
            throw PreferenceStoreError.invalidOperation
        }
    }

    private func applyThemeCreation(
        _ prepared: PreparedThemeCatalogOperation,
        targetScope: PreferenceScope,
        targetRecord: ScopeRecord,
        targetRow: ThemeCatalogStoredRow?,
        current: Int,
        appearance: [String: PreferenceValue]
    ) throws -> ThemeCatalogApplication {
        let operation = prepared.operation
        guard let normalizedName = prepared.normalizedName else {
            return rejectedThemeCatalog(.invalidOperation)
        }

        if targetRow?.lifecycle == "deleted" {
            return rejectedThemeCatalog(.themeRetired)
        }
        guard targetRow == nil, targetRecord.incarnation == nil,
              targetRecord.guardRevision <= operation.baseRevision
        else {
            return rejectedThemeCatalog(.targetChanged)
        }
        guard try !themeNameIsOccupied(normalizedName, excluding: nil) else {
            return rejectedThemeCatalog(.duplicateThemeName)
        }

        return try createThemeCatalogEntry(
            prepared,
            scope: targetScope,
            requestedName: normalizedName,
            appearance: appearance,
            sourceRevision: current
        )
    }

    private func applyThemeRename(
        _ prepared: PreparedThemeCatalogOperation,
        targetRecord: ScopeRecord,
        targetRow: ThemeCatalogStoredRow?,
        current: Int
    ) throws -> ThemeCatalogApplication {
        let operation = prepared.operation
        guard let normalizedName = prepared.normalizedName else {
            return rejectedThemeCatalog(.invalidOperation)
        }
        guard let row = targetRow, row.lifecycle == "active", targetRecord.incarnation != nil else {
            return rejectedThemeCatalog(targetRow?.lifecycle == "deleted" ? .themeRetired : .targetChanged)
        }
        guard row.nameRevision <= operation.baseRevision
        else {
            return rejectedThemeCatalog(.staleFields(["name"]))
        }
        guard try !themeNameIsOccupied(normalizedName, excluding: operation.themeID) else {
            return rejectedThemeCatalog(.duplicateThemeName)
        }

        let next = current + 1
        let catalogVersion = try nextCatalogVersion(for: operation.themeID)
        try db.execute("""
        UPDATE theme_catalog SET requested_name=?, name_revision=?, name_version=?, name_operation_id=?,
            catalog_version=?
        WHERE theme_id COLLATE BINARY=?
        """, [
            .text(normalizedName),
            .integer(next),
            .integer(catalogVersion),
            .text(prepared.id.uuidString),
            .integer(catalogVersion),
            .text(operation.themeID),
        ])
        try updateStoreRevision(next)
        return ThemeCatalogApplication(
            outcome: .applied(ThemeCatalogReceipt(
                operationID: prepared.id.uuidString,
                revision: next,
                themeID: operation.themeID
            )),
            mutation: PreferenceSyncStudyCatalogMutation(
                operationID: prepared.id.uuidString,
                baseRevision: operation.baseRevision,
                themeID: operation.themeID,
                incarnation: targetRecord.incarnation,
                requestedName: prepared.normalizedName,
                appearance: [:],
                isDeleted: false,
                replacement: nil,
                catalogVersion: catalogVersion
            )
        )
    }

    private func themeReplacementFailure(
        _ replacement: ThemeCatalogReplacement,
        replacing themeID: String
    ) throws -> PreferenceStoreError? {
        guard case let .replace(replacementID) = replacement else {
            return nil
        }
        guard !PreferenceScope.themeIDsMatch(replacementID, themeID) else {
            return .invalidOperation
        }
        guard replacementID != "graphite", replacementID != "ocean" else {
            return nil
        }
        guard let replacementRow = try themeCatalogRow(replacementID), replacementRow.lifecycle == "active" else {
            return .targetChanged
        }

        return nil
    }

    private func applyRemoteThemeActivation(
        _ mutation: PreferenceSyncStudyCatalogMutation,
        row: ThemeCatalogStoredRow?,
        scope: PreferenceScope,
        current: Int,
        next: Int
    ) throws {
        guard let incarnation = mutation.incarnation else {
            throw PreferenceStoreError.invalidOperation
        }

        let nameWins = mutation.requestedName != nil && (row.map {
            catalogVersionWins(
                revision: mutation.catalogVersion,
                operationID: mutation.operationID,
                overRevision: $0.nameVersion,
                operationID: $0.nameOperationID
            )
        } ?? true)
        if let existingIncarnation = row?.appearanceIncarnation,
           !existingIncarnation.utf8.elementsEqual(incarnation.utf8) {
            throw PreferenceStoreError.invalidOperation
        }

        let appearanceReconciliation = try reconcileRemoteThemeAppearance(
            mutation,
            incarnation: incarnation,
            scope: scope,
            isCreation: mutation.isCreation || row == nil
        )
        let catalogNeedsWrite = row == nil || nameWins || row?.appearanceIncarnation == nil
            || (row.map { mutation.catalogVersion > $0.catalogVersion } ?? false)
        guard catalogNeedsWrite || appearanceReconciliation.needsWrite else {
            return
        }

        try persistRemoteThemeCatalogActivation(
            mutation,
            row: row,
            incarnation: incarnation,
            nameWins: nameWins,
            next: next
        )

        if appearanceReconciliation.needsWrite {
            try saveThemeRecord(
                scope: scope,
                incarnation: incarnation,
                guardRevision: appearanceReconciliation.record.guardRevision,
                fields: appearanceReconciliation.record.fields,
                fieldRevisions: appearanceReconciliation.record.fieldRevisions
            )
        }
        try updateStoreRevision(next)
        _ = current
    }

    private func reconcileRemoteThemeAppearance(
        _ mutation: PreferenceSyncStudyCatalogMutation,
        incarnation: String,
        scope: PreferenceScope,
        isCreation: Bool
    ) throws -> (record: ScopeRecord, needsWrite: Bool) {
        let scopeKey = try canonicalJSON(scope)
        let hasStoredRecord = try preferenceRecordExists(key: scopeKey)
        var record = try record(for: scope, key: scopeKey, includeCatalogIncarnation: true)
        if let existingIncarnation = record.incarnation,
           !existingIncarnation.utf8.elementsEqual(incarnation.utf8) {
            throw PreferenceStoreError.invalidOperation
        }

        let recordNeedsWrite = (isCreation && !hasStoredRecord)
            || (hasStoredRecord && record.incarnation == nil)
        if record.incarnation == nil {
            record.incarnation = incarnation
        }
        var fieldsChanged = false
        for (field, value) in mutation.appearance where value != .null {
            guard record.fieldRevisions[field] == nil else {
                continue
            }

            record.fields[field] = value
            record.fieldRevisions[field] = 0
            fieldsChanged = true
        }

        return (record, recordNeedsWrite || fieldsChanged)
    }

    private func persistRemoteThemeCatalogActivation(
        _ mutation: PreferenceSyncStudyCatalogMutation,
        row: ThemeCatalogStoredRow?,
        incarnation: String,
        nameWins: Bool,
        next: Int
    ) throws {
        if let row {
            if nameWins, let requestedName = mutation.requestedName {
                try db.execute("""
                UPDATE theme_catalog SET requested_name=?, name_revision=?, name_version=?, name_operation_id=?,
                    appearance_incarnation=COALESCE(appearance_incarnation, ?),
                    catalog_version=MAX(catalog_version, ?)
                WHERE theme_id COLLATE BINARY=?
                """, [
                    .text(requestedName),
                    .integer(next),
                    .integer(mutation.catalogVersion),
                    .text(mutation.operationID),
                    .text(incarnation),
                    .integer(mutation.catalogVersion),
                    .text(row.themeID),
                ])
            } else {
                try db.execute("""
                UPDATE theme_catalog SET appearance_incarnation=COALESCE(appearance_incarnation, ?),
                    catalog_version=MAX(catalog_version, ?)
                WHERE theme_id COLLATE BINARY=?
                """, [
                    .text(incarnation),
                    .integer(mutation.catalogVersion),
                    .text(row.themeID),
                ])
            }
            return
        }

        guard let requestedName = mutation.requestedName else {
            throw PreferenceStoreError.invalidOperation
        }

        try db.execute("""
        INSERT INTO theme_catalog (
            theme_id, requested_name, appearance_incarnation, name_revision, name_version, name_operation_id,
            lifecycle, lifecycle_revision, lifecycle_version, lifecycle_operation_id, replacement_theme_id,
            catalog_version
        ) VALUES (?, ?, ?, ?, ?, ?, 'active', ?, ?, ?, NULL, ?)
        """, [
            .text(mutation.themeID),
            .text(requestedName),
            .text(incarnation),
            .integer(next),
            .integer(mutation.catalogVersion),
            .text(mutation.operationID),
            .integer(next),
            .integer(mutation.catalogVersion),
            .text(mutation.operationID),
            .integer(mutation.catalogVersion),
        ])
    }

    private func applyRemoteThemeRetirement(
        _ mutation: PreferenceSyncStudyCatalogMutation,
        row: ThemeCatalogStoredRow?,
        scope: PreferenceScope,
        current: Int,
        next: Int
    ) throws {
        guard let replacement = mutation.replacement else {
            throw PreferenceStoreError.invalidOperation
        }

        if let row, row.lifecycle == "deleted" {
            let wins = catalogVersionWins(
                revision: mutation.catalogVersion,
                operationID: mutation.operationID,
                overRevision: row.lifecycleVersion,
                operationID: row.lifecycleOperationID
            )
            guard wins else {
                return
            }

            try db.execute("""
            UPDATE theme_catalog SET lifecycle_revision=?, lifecycle_version=?, lifecycle_operation_id=?,
                replacement_theme_id=?, catalog_version=MAX(catalog_version, ?)
            WHERE theme_id COLLATE BINARY=?
            """, [
                .integer(next),
                .integer(mutation.catalogVersion),
                .text(mutation.operationID),
                replacement.binding,
                .integer(mutation.catalogVersion),
                .text(row.themeID),
            ])
        } else if let row {
            try db.execute("""
            UPDATE theme_catalog SET lifecycle='deleted', lifecycle_revision=?, lifecycle_version=?,
                lifecycle_operation_id=?, replacement_theme_id=?,
                appearance_incarnation=COALESCE(appearance_incarnation, ?),
                catalog_version=MAX(catalog_version, ?)
            WHERE theme_id COLLATE BINARY=?
            """, [
                .integer(next),
                .integer(mutation.catalogVersion),
                .text(mutation.operationID),
                replacement.binding,
                mutation.incarnation.map { .text($0) } ?? .null,
                .integer(mutation.catalogVersion),
                .text(row.themeID),
            ])
            try saveThemeRecord(scope: scope, incarnation: nil, guardRevision: next, fields: [:], fieldRevisions: [:])
        } else {
            guard let requestedName = mutation.requestedName else {
                throw PreferenceStoreError.invalidOperation
            }

            try db.execute("""
            INSERT INTO theme_catalog (
                theme_id, requested_name, appearance_incarnation, name_revision, name_version, name_operation_id,
                lifecycle, lifecycle_revision, lifecycle_version, lifecycle_operation_id, replacement_theme_id,
                catalog_version
            ) VALUES (?, ?, ?, ?, ?, ?, 'deleted', ?, ?, ?, ?, ?)
            """, [
                .text(mutation.themeID),
                .text(requestedName),
                mutation.incarnation.map { .text($0) } ?? .null,
                .integer(next),
                .integer(mutation.baseRevision),
                .text(mutation.operationID),
                .integer(next),
                .integer(mutation.catalogVersion),
                .text(mutation.operationID),
                replacement.binding,
                .integer(mutation.catalogVersion),
            ])
            try saveThemeRecord(scope: scope, incarnation: nil, guardRevision: next, fields: [:], fieldRevisions: [:])
        }
        try updateStoreRevision(next)
        _ = current
    }

    private func preferenceRecordExists(key: String) throws -> Bool {
        try db.first("SELECT 1 FROM preferences WHERE scope COLLATE BINARY=?", [.text(key)]) { _ in true } ?? false
    }
}

private func catalogVersionWins(
    revision: Int,
    operationID: String,
    overRevision: Int,
    operationID currentID: String
) -> Bool {
    if revision != overRevision {
        return revision > overRevision
    }
    return Array(operationID.utf8).lexicographicallyPrecedes(Array(currentID.utf8)) == false
}
