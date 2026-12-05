import Foundation
import PreferenceStore
import SQLite3
import XCTest

/// Records transaction boundaries and lets a second connection commit after SQLite produces its first SELECT row.
private final class ReadTrace {
    var afterFirstRow: (() -> Void)?
    private(set) var boundaries: [String] = []

    func observe<T>(on store: PreferenceStore, _ read: () throws -> T) rethrows -> T {
        let status = sqlite3_trace_v2(
            store.sqliteHandle,
            UInt32(SQLITE_TRACE_STMT | SQLITE_TRACE_ROW),
            { event, context, statement, _ in
                guard let context, let statement, let text = sqlite3_sql(OpaquePointer(statement)) else {
                    return 0
                }

                let trace = Unmanaged<ReadTrace>.fromOpaque(context).takeUnretainedValue()
                trace.record(event, sql: String(cString: text))
                return 0
            },
            Unmanaged.passUnretained(self).toOpaque()
        )
        XCTAssertEqual(status, SQLITE_OK)
        defer { sqlite3_trace_v2(store.sqliteHandle, 0, nil, nil) }
        return try withExtendedLifetime(self, read)
    }

    private func record(_ event: UInt32, sql: String) {
        let verb = sql.prefix { !$0.isWhitespace }
        if event == SQLITE_TRACE_STMT, ["BEGIN", "COMMIT", "ROLLBACK"].contains(verb) {
            boundaries.append(String(verb))
        }
        if event == SQLITE_TRACE_ROW, verb == "SELECT", let action = afterFirstRow {
            afterFirstRow = nil
            action()
        }
    }
}

final class PreferenceBatchReadTests: XCTestCase {
    func testOrderedScopesShareOneSnapshotWhileAnotherConnectionCommits() throws {
        let fixture = try StoreFixture()
        let reader = try PreferenceStore.open(at: fixture.url)
        let writer = try PreferenceStore.open(at: fixture.url)
        // WAL permits the independent writer to finish while the reader still holds its snapshot.
        try HistoricalDatabase(fixture.url).execute("PRAGMA journal_mode=WAL")
        _ = try writer.apply(operation(["link": .string("blue")]))
        _ = try writer.apply(operation(["paused": .bool(false)], at: .device, expected: "device"))
        let update = operation(["paused": .bool(true)], at: .device, expected: "device", base: 2)
        var interleaved: Result<PreferenceSnapshot, Error>?
        let trace = ReadTrace()
        trace.afterFirstRow = { interleaved = Result { try writer.apply(update) } }

        let absent = try PreferenceScope(kind: .page, host: "example.com", path: "/docs")
        let scopes: [PreferenceScope] = [.global, .device, absent, .global]
        let batch = try trace.observe(on: reader) { try reader.read(scopes: scopes) }
        XCTAssertEqual(try XCTUnwrap(interleaved).get().revision, 3)
        XCTAssertEqual(trace.boundaries, ["BEGIN", "COMMIT"])
        XCTAssertEqual(batch.revision, 2)
        XCTAssertEqual(batch.rows.map(\.scope), scopes)
        XCTAssertEqual(batch.rows.map(\.revision), [2, 2, 2, 2])
        XCTAssertEqual(
            batch.rows.map(\.fields),
            [["link": .string("blue")], ["paused": .bool(false)], [:], ["link": .string("blue")]]
        )
        XCTAssertEqual(batch.rows.map(\.incarnation), ["global", "device", nil, "global"])
        XCTAssertTrue(batch.rows.allSatisfy { $0.operationID == nil })
        let latest = try reader.read(.device)
        XCTAssertEqual(latest.revision, 3)
        XCTAssertEqual(latest.fields, ["paused": .bool(true)])
    }

    func testEmptyScopeListReadsTheCurrentRevisionAndChecksTheSchema() throws {
        let fixture = try StoreFixture()
        let store = try PreferenceStore.open(at: fixture.url)
        _ = try store.apply(operation(["link": .string("green")]))
        let trace = ReadTrace()
        let empty = try trace.observe(on: store) { try store.read(scopes: []) }
        XCTAssertEqual(empty.revision, 1)
        XCTAssertTrue(empty.rows.isEmpty)
        XCTAssertEqual(trace.boundaries, ["BEGIN", "COMMIT"])
        try HistoricalDatabase(fixture.url).execute("PRAGMA user_version=99")
        try assertStoreError(.unsupportedSchema(99), store.read(scopes: []))
    }

    func testUnverifiedLastScopeRollsBackTheReadAndPublishesNoRows() throws {
        let fixture = try StoreFixture()
        let plain = try PreferenceScope(kind: .domain, host: "palette-ledger.org", psl: "tldts-7.6.4")
        let rooted = try PreferenceScope(kind: .domain, host: "palette-ledger.org.", psl: "tldts-7.6.4")
        let store = try PreferenceStore.open(at: fixture.url, verifiedDomains: [plain])
        let trace = ReadTrace()
        var rows: [PreferenceSnapshot]?
        XCTAssertThrowsError(rows = try trace
            .observe(on: store) { try store.read(scopes: [.global, plain, rooted]).rows }) {
                XCTAssertEqual($0 as? PreferenceStoreError, .unverifiedDomain)
            }
        XCTAssertNil(rows)
        XCTAssertEqual(trace.boundaries, ["BEGIN", "ROLLBACK"])
        XCTAssertEqual(try store.read(scopes: [plain]).rows.map(\.scope), [plain])
    }
}
