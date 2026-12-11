import Foundation
import PreferenceStore
import SQLite3
import XCTest

/// A separate SQLite client creates historical files and holds locks just as an older process could.
final class HistoricalDatabase {
    let handle: OpaquePointer

    init(_ url: URL) throws {
        var connection: OpaquePointer?
        let status = sqlite3_open(url.path, &connection)
        guard status == SQLITE_OK, let connection else {
            sqlite3_close(connection)
            throw NSError(domain: "SQLiteFixture", code: Int(status))
        }

        handle = connection
    }

    deinit { sqlite3_close(handle) }

    func execute(_ sql: String) throws {
        let status = sqlite3_exec(handle, sql, nil, nil, nil)
        if status != SQLITE_OK {
            throw NSError(domain: "SQLiteFixture", code: Int(status), userInfo: [
                NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(handle)),
            ])
        }
    }

    func integer(_ sql: String) throws -> Int {
        var statement: OpaquePointer?
        let status = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
        defer { sqlite3_finalize(statement) }
        guard status == SQLITE_OK, sqlite3_step(statement) == SQLITE_ROW else {
            throw NSError(domain: "SQLiteFixture", code: Int(sqlite3_errcode(handle)))
        }

        return Int(sqlite3_column_int64(statement, 0))
    }

    func text(_ sql: String) throws -> String {
        var statement: OpaquePointer?
        let status = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
        defer { sqlite3_finalize(statement) }
        guard status == SQLITE_OK, sqlite3_step(statement) == SQLITE_ROW,
              let value = sqlite3_column_text(statement, 0) else {
            throw NSError(domain: "SQLiteFixture", code: Int(sqlite3_errcode(handle)))
        }

        return String(cString: value)
    }

    func installVersionOne() throws {
        try execute("""
        CREATE TABLE store_revision (id INTEGER PRIMARY KEY, revision INTEGER NOT NULL);
        INSERT INTO store_revision VALUES (1, 4);
        CREATE TABLE preferences (scope TEXT PRIMARY KEY, incarnation TEXT, guard_revision INTEGER NOT NULL,
                                  fields TEXT NOT NULL);
        INSERT INTO preferences VALUES ('{"kind":"global"}', 'global', 4, '{"link":"green"}');
        PRAGMA user_version = 1;
        """)
    }
}

final class SchemaEvolutionTests: XCTestCase {
    func testCatalogMigrationBackfillsExistingThemeWithoutChangingAppearanceOrOutbox() throws {
        let fixture = try StoreFixture()
        let legacy = try HistoricalDatabase(fixture.url)
        try legacy.execute(#"""
        CREATE TABLE store_revision (id INTEGER PRIMARY KEY CHECK(id=1), revision INTEGER NOT NULL);
        INSERT INTO store_revision VALUES (1, 8);
        CREATE TABLE preferences (scope TEXT COLLATE BINARY PRIMARY KEY NOT NULL, incarnation TEXT,
                                  guard_revision INTEGER NOT NULL, fields TEXT NOT NULL,
                                  field_revisions TEXT NOT NULL DEFAULT '{}');
        INSERT INTO preferences VALUES ('{"kind":"global"}', 'global', 0,
                                       '{"theme":"legacy-forest"}', '{"theme":7}');
        INSERT INTO preferences VALUES ('{"kind":"theme","themeID":"legacy-forest"}',
                                       'theme-incarnation', 5,
                                       '{"background":"#123456","link":"blue"}',
                                       '{"background":5,"link":5}');
        CREATE TABLE receipts (operation_id TEXT PRIMARY KEY NOT NULL, request TEXT NOT NULL,
                               outcome TEXT NOT NULL);
        INSERT INTO receipts VALUES ('existing-operation', 'existing-request', 'existing-outcome');
        CREATE TABLE study_sync_schema (id INTEGER PRIMARY KEY CHECK(id=1), version INTEGER NOT NULL);
        INSERT INTO study_sync_schema VALUES (1, 1);
        CREATE TABLE study_sync_metadata (id INTEGER PRIMARY KEY CHECK(id=1), payload TEXT NOT NULL);
        INSERT INTO study_sync_metadata VALUES (1, '{}');
        CREATE TABLE study_sync_outbox (
            sequence INTEGER PRIMARY KEY AUTOINCREMENT, operation_id TEXT NOT NULL UNIQUE,
            account_id TEXT NOT NULL, configuration_id TEXT NOT NULL, generation INTEGER NOT NULL,
            payload TEXT NOT NULL
        );
        INSERT INTO study_sync_outbox VALUES (4, 'queued-operation', 'account', 'configuration', 2,
                                             '{"preserve":"payload"}');
        PRAGMA user_version = 2;
        """#)

        let store = try PreferenceStore.open(at: fixture.url)
        let theme = try PreferenceScope(kind: .theme, themeID: "legacy-forest")

        XCTAssertEqual(try store.read(theme).incarnation, "theme-incarnation")
        XCTAssertEqual(try store.read(theme).fields, ["background": .string("#123456"), "link": .string("blue")])
        XCTAssertEqual(try store.read(.global).fields, ["theme": .string("legacy-forest")])
        XCTAssertEqual(try legacy.integer("PRAGMA user_version"), 4)
        XCTAssertEqual(try legacy.integer("SELECT revision FROM store_revision WHERE id=1"), 8)
        XCTAssertEqual(try legacy.integer("SELECT count(*) FROM theme_catalog"), 1)
        XCTAssertEqual(try legacy.text("SELECT theme_id FROM theme_catalog"), "legacy-forest")
        XCTAssertEqual(try legacy.text("SELECT requested_name FROM theme_catalog"), "legacy-forest")
        XCTAssertEqual(try legacy.integer("SELECT count(*) FROM receipts"), 1)
        XCTAssertEqual(try legacy.integer("SELECT sequence FROM study_sync_outbox"), 4)
        XCTAssertEqual(try legacy.text("SELECT payload FROM study_sync_outbox"), "{\"preserve\":\"payload\"}")
    }

    func testCatalogOrderingMigrationBackfillsTheHighestStoredCatalogVersion() throws {
        let fixture = try StoreFixture()
        let store = try PreferenceStore.open(at: fixture.url)
        let themeID = "catalog-ordering-migration"
        _ = try store.applyThemeCatalog(ThemeCatalogOperation(
            operationID: "50000000-0000-4000-8000-000000000001",
            baseRevision: 0,
            themeID: themeID,
            action: .create(name: "Migration", appearance: ["link": .string("blue")])
        ))
        _ = try store.applyThemeCatalog(ThemeCatalogOperation(
            operationID: "50000000-0000-4000-8000-000000000002",
            baseRevision: 1,
            themeID: themeID,
            action: .rename(name: "Renamed")
        ))
        let legacy = try HistoricalDatabase(fixture.url)
        try legacy.execute("ALTER TABLE theme_catalog DROP COLUMN catalog_version; PRAGMA user_version = 3;")

        let migrated = try PreferenceStore.open(at: fixture.url)
        let scope = try PreferenceScope(kind: .theme, themeID: themeID)
        XCTAssertEqual(try migrated.read(scope).fields, ["link": .string("blue")])
        XCTAssertEqual(try migrated.readThemeCatalog().themes.first?.requestedName, "Renamed")
        XCTAssertEqual(try legacy.integer("PRAGMA user_version"), 4)
        XCTAssertEqual(try legacy.integer("SELECT catalog_version FROM theme_catalog"), 2)
        XCTAssertEqual(try legacy.integer("SELECT name_version FROM theme_catalog"), 2)
        XCTAssertEqual(try legacy.integer("SELECT lifecycle_version FROM theme_catalog"), 1)
    }

    func testMalformedVersionOneStorePreservesOriginalSchemaAndBytes() throws {
        for damage in [
            "DROP TABLE store_revision",
            "DELETE FROM store_revision",
            "INSERT INTO store_revision VALUES (2, 4)",
            "UPDATE store_revision SET revision='unknown'",
            "ALTER TABLE store_revision RENAME COLUMN revision TO old_value",
            "ALTER TABLE preferences RENAME COLUMN fields TO old_fields",
            "ALTER TABLE preferences RENAME TO old; CREATE TABLE preferences AS SELECT * FROM old; DROP TABLE old",
            "UPDATE preferences SET guard_revision=5",
            "UPDATE preferences SET fields='broken JSON'",
            #"UPDATE preferences SET fields='{"brightness":"unknown"}'"#,
            #"UPDATE preferences SET scope='{"kind":"global","path":"/"}'"#,
            "UPDATE preferences SET incarnation=NULL",
        ] {
            let fixture = try StoreFixture()
            let legacy = try HistoricalDatabase(fixture.url)
            try legacy.installVersionOne()
            try legacy.execute(damage)
            let before = try Data(contentsOf: fixture.url)
            let schema = try legacy.integer("PRAGMA schema_version")
            XCTAssertThrowsError(try PreferenceStore.open(at: fixture.url), damage)
            XCTAssertEqual(try legacy.integer("PRAGMA user_version"), 1, damage)
            XCTAssertEqual(try legacy.integer("PRAGMA schema_version"), schema, damage)
            XCTAssertEqual(try legacy.integer("SELECT count(*) FROM sqlite_schema WHERE name='receipts'"), 0, damage)
            XCTAssertEqual(try Data(contentsOf: fixture.url), before, damage)
        }
    }

    func testMigrationRetainsALiveSiteAndItsNeighborsDeletionPrecondition() throws {
        let fixture = try StoreFixture()
        let legacy = try HistoricalDatabase(fixture.url)
        try legacy.installVersionOne()
        try legacy.execute("""
        INSERT INTO preferences VALUES ('{"host":"example.com","kind":"host"}','old-site',2,'{"link":"blue"}');
        INSERT INTO preferences VALUES ('{"host":"example.org","kind":"host"}',NULL,3,'{}');
        """)
        let store = try PreferenceStore.open(at: fixture.url)
        let live = try PreferenceScope(kind: .host, host: "example.com")
        let deleted = try PreferenceScope(kind: .host, host: "example.org")
        XCTAssertEqual(try store.read(live).incarnation, "old-site")
        XCTAssertEqual(try store.read(live).fields, ["link": .string("blue")])
        try assertStoreError(
            .targetChanged,
            store.apply(operation(["link": .null], at: deleted, expected: nil, base: 2))
        )
        XCTAssertNil(try store.read(deleted).incarnation)
        XCTAssertEqual(try store.read(deleted).revision, 4)
    }

    func testMigrationPreservesSavedValuesAndReceiptsSurviveAnotherOpen() throws {
        let fixture = try StoreFixture()
        let legacy = try HistoricalDatabase(fixture.url)
        try legacy.installVersionOne()
        let store = try PreferenceStore.open(at: fixture.url)
        let old = try store.read(.global)
        XCTAssertEqual(old.revision, 4)
        XCTAssertEqual(old.fields, ["link": .string("green")])
        XCTAssertEqual(old.incarnation, "global")
        let edit = operation(["brightness": .number(85)], base: 4)
        let receipt = try store.apply(edit)
        XCTAssertEqual(receipt.fields, ["link": .string("green"), "brightness": .number(85)])
        XCTAssertEqual(try legacy.integer("PRAGMA user_version"), 4)
        let reopened = try PreferenceStore.open(at: fixture.url)
        XCTAssertEqual(try reopened.apply(edit), receipt)
        try assertLatestRead(reopened.read(.global), matches: receipt)
    }

    func testFailedMigrationRollsBackColumnAndVersionAndCanReopenAfterRepair() throws {
        let fixture = try StoreFixture()
        let legacy = try HistoricalDatabase(fixture.url)
        try legacy.installVersionOne()
        try legacy.execute("CREATE TABLE receipts (unrelated INTEGER)")
        XCTAssertThrowsError(try PreferenceStore.open(at: fixture.url))
        XCTAssertEqual(try legacy.integer("PRAGMA user_version"), 1)
        XCTAssertEqual(
            try legacy.integer("SELECT count(*) FROM pragma_table_info('preferences') WHERE name='field_revisions'"),
            0
        )
        XCTAssertEqual(try legacy.integer("SELECT revision FROM store_revision"), 4)
        try legacy.execute("DROP TABLE receipts")
        let reopened = try PreferenceStore.open(at: fixture.url)
        XCTAssertEqual(try reopened.read(.global).fields, ["link": .string("green")])
    }

    func testMigrationAndWritesReportLockContentionAndCanRetryAfterRelease() throws {
        let fixture = try StoreFixture()
        let blocker = try HistoricalDatabase(fixture.url)
        try blocker.installVersionOne()
        try blocker.execute("BEGIN IMMEDIATE")
        try assertStoreError(.databaseLocked, PreferenceStore.open(at: fixture.url))
        try blocker.execute("ROLLBACK")
        let reopened = try PreferenceStore.open(at: fixture.url)
        let pending = operation(["brightness": .number(80)], base: 4)
        try blocker.execute("BEGIN IMMEDIATE")
        try assertStoreError(.databaseLocked, reopened.apply(pending))
        XCTAssertEqual(try reopened.read(.global).revision, 4)
        try blocker.execute("ROLLBACK")
        XCTAssertEqual(try reopened.apply(pending).revision, 5)
    }

    func testUnknownSchemaIsRejectedOnReadOnlyMediaWithoutChangingItsContents() throws {
        let fixture = try StoreFixture()
        do {
            let future = try HistoricalDatabase(fixture.url)
            try future
                .execute(
                    "CREATE TABLE future_rules (x TEXT); INSERT INTO future_rules VALUES ('keep'); PRAGMA user_version=77"
                )
        }
        let before = try Data(contentsOf: fixture.url)
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: fixture.url.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: fixture.directory.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fixture.directory.path)
        }
        try assertStoreError(.unsupportedSchema(77), PreferenceStore.open(at: fixture.url))
        XCTAssertEqual(try Data(contentsOf: fixture.url), before)
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: fixture.directory.path),
            [fixture.url.lastPathComponent]
        )
    }

    func testAlreadyOpenConnectionRejectsASchemaChangedByAnotherProcess() throws {
        let fixture = try StoreFixture()
        let old = try PreferenceStore.open(at: fixture.url)
        let newer = try HistoricalDatabase(fixture.url)
        try newer.execute("PRAGMA user_version=99")
        try assertStoreError(.unsupportedSchema(99), old.read(.global))
        try assertStoreError(.unsupportedSchema(99), old.apply(operation(["link": .null])))
        XCTAssertEqual(try newer.integer("SELECT revision FROM store_revision"), 0)
        XCTAssertEqual(try newer.integer("SELECT count(*) FROM receipts"), 0)
    }

    func testUnversionedDatabaseWithExistingObjectsIsPreserved() throws {
        let fixture = try StoreFixture()
        let existing = try HistoricalDatabase(fixture.url)
        try existing.execute("CREATE TABLE unrelated (id INTEGER)")
        try assertStoreError(.unsupportedSchema(0), PreferenceStore.open(at: fixture.url))
        XCTAssertEqual(try existing.integer("SELECT count(*) FROM sqlite_schema WHERE type='table'"), 1)
    }
}
