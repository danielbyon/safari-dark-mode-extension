import Foundation
import PreferenceStore
import SQLite3
import XCTest

/// An unreadable saved value is a database error even when the caller's request is valid.
func assertCorruptStore<T>(
    _ value: @autoclosure () throws -> T,
    file: StaticString = #filePath,
    line: UInt = #line
) {
    XCTAssertThrowsError(try value(), file: file, line: line) { error in
        guard let storage = error as? PreferenceStoreError, case let .database(status, _) = storage else {
            XCTFail("Expected a corrupt preference store, received \(error)", file: file, line: line)
            return
        }

        XCTAssertEqual(status, SQLITE_CORRUPT, file: file, line: line)
        XCTAssertEqual(storage.code, "database", file: file, line: line)
    }
}

final class StoredPreferenceValidationTests: XCTestCase {
    func testSavedOffWithAnInvalidColorBlocksReadsAndWritesOnlyAtItsHost() throws {
        let fixture = try StoreFixture()
        _ = try PreferenceStore.open(at: fixture.url)
        let db = try HistoricalDatabase(fixture.url)
        let fields = #"{"activation":"off","link":""# + "\u{FEFF}" + #""}"#
        try db.execute("""
        INSERT INTO preferences VALUES ('{"host":"blocked.example","kind":"host"}','old-host',3,
            '\(fields)','{"activation":3,"link":3}');
        INSERT INTO preferences VALUES ('{"host":"neighbor.example","kind":"host"}','neighbor',2,
            '{"activation":"on"}','{"activation":2}');
        UPDATE store_revision SET revision=3 WHERE id=1;
        """)
        let store = try PreferenceStore.open(at: fixture.url)
        let blocked = try PreferenceScope(kind: .host, host: "blocked.example")
        let neighbor = try PreferenceScope(kind: .host, host: "neighbor.example")
        let bytes = try Data(contentsOf: fixture.url)
        assertCorruptStore(try store.read(blocked))
        assertCorruptStore(try store.read(scopes: [neighbor, blocked]))
        assertCorruptStore(try store.apply(operation(
            ["brightness": .number(80)],
            at: blocked,
            expected: "old-host",
            base: 3
        )))
        assertCorruptStore(try store.apply(operation(["link": .null], at: blocked, expected: "old-host", base: 3)))
        assertCorruptStore(try store.apply(operation([:], at: blocked, expected: "old-host", base: 3, action: .delete)))
        XCTAssertEqual(try store.read(scopes: [neighbor]).rows.first?.fields, ["activation": .string("on")])
        XCTAssertEqual(try db.integer("SELECT revision FROM store_revision"), 3)
        XCTAssertEqual(try db.integer("PRAGMA user_version"), 3)
        XCTAssertEqual(try db.integer("SELECT count(*) FROM receipts"), 0)
        XCTAssertEqual(try Data(contentsOf: fixture.url), bytes)

        let valid = try store.apply(operation(["link": .string("blue")], at: neighbor, expected: "neighbor", base: 3))
        XCTAssertEqual(valid.revision, 4)
        XCTAssertEqual(valid.fields, ["activation": .string("on"), "link": .string("blue")])
        XCTAssertEqual(try db.integer("""
        SELECT count(*) FROM preferences WHERE incarnation='old-host' AND guard_revision=3
            AND fields='\(fields)' AND field_revisions='{"activation":3,"link":3}'
        """), 1)
    }

    func testLegacyAppliedReceiptWithInvalidSavedOffFieldsCannotEscapeOnIdenticalRetry() throws {
        let fixture = try StoreFixture()
        let store = try PreferenceStore.open(at: fixture.url)
        let db = try HistoricalDatabase(fixture.url)
        let host = try PreferenceScope(kind: .host, host: "blocked.example")
        let legacy = operation(["activation": .string("off"), "link": .string("\u{FEFF}")], at: host, expected: nil)
        let valid = operation(
            ["activation": .string("off"), "link": .string("blue")],
            at: host,
            expected: nil,
            id: legacy.operationID
        )
        let saved = try store.apply(valid)
        let later = operation(["link": .string("green")], at: host, expected: saved.incarnation, base: 1)
        let laterReceipt = try store.apply(later)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let request = try encoder.encode(legacy).map { String(format: "%02x", $0) }.joined()
        try db.execute("""
        UPDATE receipts SET request=CAST(X'\(request)' AS TEXT), outcome=json_set(outcome,'$.applied._0.fields.link','\u{FEFF}')
        WHERE operation_id='\(legacy.operationID)'
        """)
        let bytes = try Data(contentsOf: fixture.url)
        let reopened = try PreferenceStore.open(at: fixture.url)
        assertCorruptStore(try reopened.apply(legacy))
        try assertStoreError(.operationIDReused, reopened.apply(valid))
        XCTAssertEqual(try reopened.apply(later), laterReceipt)
        try assertLatestRead(reopened.read(host), matches: laterReceipt)
        XCTAssertEqual(try db.integer("SELECT revision FROM store_revision"), 2)
        XCTAssertEqual(try db.integer("SELECT count(*) FROM receipts"), 2)
        XCTAssertEqual(try Data(contentsOf: fixture.url), bytes)
    }

    func testAppliedReceiptMustIdentifyTheAcknowledgedOperationAndItsScope() throws {
        let fixture = try StoreFixture()
        let store = try PreferenceStore.open(at: fixture.url)
        let db = try HistoricalDatabase(fixture.url)
        let request = operation(["link": .string("blue")])
        _ = try store.apply(request)
        try db.execute("CREATE TEMP TABLE original AS SELECT outcome FROM receipts")
        for change in [
            "'$.applied._0.operationID','other'",
            "'$.applied._0.scope',json('{\"kind\":\"device\"}')",
            "'$.applied._0.revision',0",
            "'$.applied._0.version',2",
            "'$.applied._0.incarnation',NULL",
            "'$.applied._0.fields',json('[]')",
        ] {
            try db.execute("UPDATE receipts SET outcome=json_set((SELECT outcome FROM original),\(change))")
            let bytes = try Data(contentsOf: fixture.url)
            assertCorruptStore(try store.apply(request))
            XCTAssertEqual(try Data(contentsOf: fixture.url), bytes)
        }
    }
}
