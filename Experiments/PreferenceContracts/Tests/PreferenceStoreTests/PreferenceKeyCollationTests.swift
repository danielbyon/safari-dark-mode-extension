import Foundation
import PreferenceStore
import XCTest

final class PreferenceKeyCollationTests: XCTestCase {
    /// Column comparisons and uniqueness constraints can specify different collations in the same table.
    private func install(
        in fixture: StoreFixture,
        column: String,
        primaryKey: String,
        extraUnique: String? = nil,
        alreadyVersionTwo: Bool = false
    ) throws -> HistoricalDatabase {
        let database = try HistoricalDatabase(fixture.url)
        if alreadyVersionTwo {
            _ = try PreferenceStore.open(at: fixture.url)
        } else {
            try database.installVersionOne()
        }
        let fieldRevisions = alreadyVersionTwo ? "field_revisions TEXT NOT NULL DEFAULT '{}'," : ""
        try database.execute("""
        DROP TABLE preferences;
        CREATE TABLE preferences (scope TEXT COLLATE \(column), incarnation TEXT, guard_revision INTEGER NOT NULL,
                                  fields TEXT NOT NULL, \(fieldRevisions) PRIMARY KEY(scope COLLATE \(primaryKey)));
        UPDATE store_revision SET revision=4 WHERE id=1;
        INSERT INTO preferences (scope, incarnation, guard_revision, fields) VALUES
            ('{"host":"example.com","kind":"page","path":"/Docs"}','upper',4,'{"link":"blue"}');
        """)
        if let extraUnique {
            try database
                .execute("CREATE UNIQUE INDEX additional_scope_key ON preferences(scope COLLATE \(extraUnique))")
        }
        return database
    }

    func testMigrationRejectsNonbinaryScopeColumnPrimaryKeyOrAdditionalUniqueKeyWithoutChangingTheFile() throws {
        for collation in ["NOCASE", "RTRIM"] {
            let layouts: [(String, String, String?)] = [
                (collation, "BINARY", nil),
                ("BINARY", collation, nil),
                ("BINARY", "BINARY", collation),
            ]
            for (column, primaryKey, extra) in layouts {
                let fixture = try StoreFixture()
                let db = try install(in: fixture, column: column, primaryKey: primaryKey, extraUnique: extra)
                let schema = try db.integer("PRAGMA schema_version")
                let bytes = try Data(contentsOf: fixture.url)
                let layout = "column \(column), primary key \(primaryKey), additional key \(extra ?? "none")"
                XCTAssertThrowsError(try PreferenceStore.open(at: fixture.url), layout)
                XCTAssertEqual(try db.integer("PRAGMA user_version"), 1, layout)
                XCTAssertEqual(try db.integer("PRAGMA schema_version"), schema, layout)
                XCTAssertEqual(try Data(contentsOf: fixture.url), bytes, layout)
            }
        }
    }

    func testBinaryPrimaryKeyKeepsExactPathsDistinctThroughLookupUpsertAndReopen() throws {
        let upper = try PreferenceScope(kind: .page, host: "example.com", path: "/Docs")
        let lower = try PreferenceScope(kind: .page, host: "example.com", path: "/docs")
        for (column, alreadyVersionTwo) in [("BINARY", false), ("NOCASE", true)] {
            let fixture = try StoreFixture()
            let db = try install(
                in: fixture,
                column: column,
                primaryKey: "BINARY",
                alreadyVersionTwo: alreadyVersionTwo
            )
            try db.execute("CREATE INDEX path_search ON preferences(lower(scope))")
            try db.execute("CREATE UNIQUE INDEX exact_key ON preferences(scope COLLATE BINARY)")
            let store = try PreferenceStore.open(at: fixture.url)
            XCTAssertNil(try store.read(lower).incarnation)
            let created = try store.apply(operation(["link": .string("green")], at: lower, expected: nil, base: 4))
            _ = try store.apply(operation(["link": .string("red")], at: upper, expected: "upper", base: 4))
            let rows = try PreferenceStore.open(at: fixture.url).read(scopes: [lower, upper]).rows
            XCTAssertEqual(rows.map(\.fields), [["link": .string("green")], ["link": .string("red")]])
            XCTAssertEqual(rows.map(\.incarnation), [created.incarnation, "upper"])
            XCTAssertNotEqual(created.incarnation, "upper")
            XCTAssertEqual(try db.integer("SELECT count(*) FROM preferences"), 2)
        }
    }

    func testMigrationRejectsUniqueExpressionsAndValueConstraintsBeforeChangingTheDatabase() throws {
        for terms in ["lower(scope)", "fields", "guard_revision, incarnation"] {
            let fixture = try StoreFixture()
            let db = try install(in: fixture, column: "BINARY", primaryKey: "BINARY")
            try db.execute("CREATE UNIQUE INDEX extra_constraint ON preferences(\(terms))")
            if terms == "lower(scope)" {
                XCTAssertEqual(try db.integer("""
                SELECT count(*) FROM pragma_index_xinfo('extra_constraint') WHERE cid=-2 AND coll='BINARY'
                """), 1)
                XCTAssertEqual(
                    try db.integer("SELECT count(*) FROM preferences WHERE json_extract(scope,'$.path')='/Docs'"),
                    1
                )
            }
            let schema = try db.integer("PRAGMA schema_version")
            let bytes = try Data(contentsOf: fixture.url)
            try assertCorruptStore(PreferenceStore.open(at: fixture.url))
            XCTAssertEqual(try db.integer("PRAGMA user_version"), 1, terms)
            XCTAssertEqual(try db.integer("PRAGMA schema_version"), schema, terms)
            XCTAssertEqual(try Data(contentsOf: fixture.url), bytes, terms)
        }
    }

    func testUpsertCannotUpdateAnAliasedRowInAnAlreadyVersionTwoFile() throws {
        let fixture = try StoreFixture()
        let db = try install(in: fixture, column: "BINARY", primaryKey: "NOCASE", alreadyVersionTwo: true)
        let store = try PreferenceStore.open(at: fixture.url)
        let upper = try PreferenceScope(kind: .page, host: "example.com", path: "/Docs")
        let lower = try PreferenceScope(kind: .page, host: "example.com", path: "/docs")
        XCTAssertNil(try store.read(lower).incarnation)
        XCTAssertThrowsError(try store.apply(operation(["link": .string("green")], at: lower, expected: nil, base: 4)))
        let original = try store.read(upper)
        XCTAssertEqual(original.revision, 4)
        XCTAssertEqual(original.incarnation, "upper")
        XCTAssertEqual(original.fields, ["link": .string("blue")])
        XCTAssertEqual(try db.integer("SELECT count(*) FROM receipts"), 0)
    }
}
