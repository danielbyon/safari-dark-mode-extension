import Foundation
import XCTest
@testable import PreferenceStore

/// Each test opens an ordinary database in the build directory. A second open gets its own SQLite connection.
final class StoreFixture {
    let directory: URL
    let url: URL

    init() throws {
        let products = Bundle(for: PreferenceMutationTests.self).bundleURL.deletingLastPathComponent()
        directory = products.appendingPathComponent("preference-test-" + UUID().uuidString)
        url = directory.appendingPathComponent("preferences.sqlite")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    }

    deinit { try? FileManager.default.removeItem(at: directory) }
}

func decodeScope(_ json: String) throws -> PreferenceScope {
    try JSONDecoder().decode(PreferenceScope.self, from: Data(json.utf8))
}

func operation(
    _ edits: [String: PreferenceValue],
    at scope: PreferenceScope = .global,
    expected: String? = "global",
    base: Int = 0,
    id: String = UUID().uuidString,
    action: PreferenceAction = .edit,
    version: Int = 1
) -> PreferenceOperation {
    PreferenceOperation(
        version: version,
        operationID: id,
        baseRevision: base,
        target: PreferenceTarget(scope: scope, expected: expected),
        action: action,
        edits: edits
    )
}

func assertStoreError<T>(
    _ expected: PreferenceStoreError,
    _ body: @autoclosure () throws -> T,
    file: StaticString = #filePath,
    line: UInt = #line
) {
    XCTAssertThrowsError(try body(), file: file, line: line) {
        XCTAssertEqual($0 as? PreferenceStoreError, expected, file: file, line: line)
    }
}

func assertLatestRead(
    _ read: PreferenceSnapshot,
    matches receipt: PreferenceSnapshot,
    file: StaticString = #filePath,
    line: UInt = #line
) {
    XCTAssertNil(read.operationID, file: file, line: line)
    XCTAssertEqual(read.version, receipt.version, file: file, line: line)
    XCTAssertEqual(read.revision, receipt.revision, file: file, line: line)
    XCTAssertEqual(read.scope, receipt.scope, file: file, line: line)
    XCTAssertEqual(read.incarnation, receipt.incarnation, file: file, line: line)
    XCTAssertEqual(read.fields, receipt.fields, file: file, line: line)
}

final class PreferenceMutationTests: XCTestCase {
    func testVersionOneThemeCreationProvisioningDoesNotRepeatOnReceiptReplay() throws {
        let fixture = try StoreFixture()
        let store = try PreferenceStore.open(at: fixture.url)
        let legacy = try HistoricalDatabase(fixture.url)
        let theme = try PreferenceScope(kind: .theme, themeID: "legacy-forest")
        let create = operation(["link": .string("green")], at: theme, expected: nil)

        let receipt = try store.apply(create)
        XCTAssertEqual(try legacy.integer("SELECT count(*) FROM theme_catalog"), 1)
        XCTAssertEqual(try legacy.text("SELECT requested_name FROM theme_catalog"), "legacy-forest")

        XCTAssertEqual(try store.apply(create), receipt)
        XCTAssertEqual(try legacy.integer("SELECT count(*) FROM theme_catalog"), 1)
        XCTAssertEqual(try legacy.integer("SELECT revision FROM store_revision WHERE id=1"), receipt.revision)
    }

    func testThemeDeletionRequiresAnAtomicReplacementDecision() throws {
        let fixture = try StoreFixture()
        let store = try PreferenceStore.open(at: fixture.url)
        let theme = try PreferenceScope(kind: .theme, themeID: "forest")
        let created = try store.apply(operation(["link": .string("green")], at: theme, expected: nil))
        let delete = operation([:], at: theme, expected: created.incarnation, base: 1, action: .delete)
        try assertStoreError(.invalidOperation, store.apply(delete))
        let global = try store.apply(operation(["theme": .string("forest"), "brightness": .number(85)]))
        let deleteReferenced = operation(
            [:],
            at: theme,
            expected: created.incarnation,
            base: global.revision,
            action: .delete
        )
        try assertStoreError(.invalidOperation, store.apply(deleteReferenced))
        let read = try store.read(theme)
        XCTAssertEqual(read.incarnation, created.incarnation)
        XCTAssertEqual(read.fields, ["link": .string("green")])
        XCTAssertEqual(read.revision, 2)
        try assertLatestRead(store.read(.global), matches: global)
        XCTAssertEqual(try HistoricalDatabase(fixture.url).integer("SELECT count(*) FROM receipts"), 2)
    }

    func testIndependentConnectionsRebaseDisjointFieldsAndRejectAnEntireOverlappingEdit() throws {
        let fixture = try StoreFixture()
        let app = try PreferenceStore.open(at: fixture.url)
        let popup = try PreferenceStore.open(at: fixture.url)
        let baseline = try popup.read(.global)
        XCTAssertEqual(baseline.revision, 0)
        XCTAssertEqual(baseline.incarnation, "global")
        let saved = try app.apply(operation(["theme": .string("Ocean"), "link": .string("blue")]))
        XCTAssertEqual(saved.revision, 1)
        let rebased = try popup.apply(operation(["brightness": .number(85)], base: baseline.revision))
        XCTAssertEqual(rebased.version, 1)
        XCTAssertEqual(rebased.scope, .global)
        XCTAssertEqual(rebased.fields, ["theme": .string("Ocean"), "link": .string("blue"), "brightness": .number(85)])
        XCTAssertEqual(rebased.revision, 2)
        assertStoreError(.staleFields(["brightness", "link"]), try app.apply(operation([
            "brightness": .number(72),
            "link": .string("red"),
        ])))
        try assertLatestRead(popup.read(.global), matches: rebased)
    }

    func testRemovingAnOverrideRetainsItsConflictHistoryAndUnrelatedTheme() throws {
        let fixture = try StoreFixture()
        let store = try PreferenceStore.open(at: fixture.url)
        _ = try store.apply(operation(["link": .string("green"), "theme": .string("Graphite")]))
        let removed = try store.apply(operation(["link": .null], base: 1))
        XCTAssertEqual(removed.fields, ["theme": .string("Graphite")])
        assertStoreError(.staleFields(["link"]), try store.apply(operation(["link": .string("blue")], base: 1)))
        try assertLatestRead(store.read(.global), matches: removed)
    }

    func testReceiptsReturnOriginalAbsoluteResultAfterDeleteAndRecreation() throws {
        let fixture = try StoreFixture()
        let store = try PreferenceStore.open(at: fixture.url)
        let page = try decodeScope(#"{"kind":"page","host":"example.com","path":"/docs/"}"#)
        let create = operation(["link": .string("blue")], at: page, expected: nil)
        let first = try store.apply(create)
        let incarnation = try XCTUnwrap(first.incarnation)
        let edit = operation(["brightness": .number(90)], at: page, expected: incarnation, base: 1)
        let second = try store.apply(edit)
        XCTAssertEqual(second.incarnation, incarnation)
        assertStoreError(.staleFields(["brightness"]), try store.apply(operation(
            [:],
            at: page,
            expected: incarnation,
            base: 1,
            action: .delete
        )))
        let delete = operation([:], at: page, expected: incarnation, base: 2, action: .delete)
        let deleted = try store.apply(delete)
        XCTAssertNil(deleted.incarnation)
        XCTAssertEqual(deleted.fields, [:])
        XCTAssertEqual(deleted.revision, 3)
        assertStoreError(.targetChanged, try store.apply(operation(["link": .string("red")], at: page, expected: nil)))
        let restored = try store.apply(operation(["link": .string("red")], at: page, expected: nil, base: 3))
        XCTAssertNotEqual(restored.incarnation, incarnation)
        assertStoreError(
            .targetChanged,
            try store.apply(operation(["link": .null], at: page, expected: incarnation, base: 4))
        )
        assertStoreError(
            .targetChanged,
            try store.apply(operation([:], at: page, expected: incarnation, base: 4, action: .delete))
        )
        let reopened = try PreferenceStore.open(at: fixture.url)
        XCTAssertEqual(try reopened.apply(create), first)
        XCTAssertEqual(try reopened.apply(edit), second)
        XCTAssertEqual(try reopened.apply(delete), deleted)
        try assertLatestRead(reopened.read(page), matches: restored)
        XCTAssertEqual(try reopened.read(.global).revision, 4)
    }

    func testEveryOperationComponentParticipatesInReceiptComparison() throws {
        let fixture = try StoreFixture()
        let store = try PreferenceStore.open(at: fixture.url)
        let id = UUID().uuidString
        let fields: [String: PreferenceValue] = ["link": .string("blue"), "brightness": .number(80)]
        let original = operation(fields, id: id)
        let saved = try store.apply(original)
        XCTAssertEqual(saved.operationID, id)
        let site = try decodeScope(#"{"kind":"host","host":"example.com"}"#)
        for changed in [
            operation(fields, id: id, version: 2),
            operation(fields, id: id, action: .delete),
            operation(fields, base: 1, id: id),
            operation(fields, at: site, id: id),
            operation(fields, expected: nil, id: id),
            operation([:], id: id),
            operation(["link": .null, "brightness": .number(80)], id: id),
            operation(["link": .string("blue"), "brightness": .string("80")], id: id),
        ] {
            assertStoreError(.operationIDReused, try store.apply(changed))
        }
        let reordered = operation(["brightness": .number(80), "link": .string("blue")], id: id)
        XCTAssertEqual(try store.apply(reordered), saved)
        try assertLatestRead(store.read(.global), matches: saved)
    }

    func testRejectedFutureEditKeepsItsOutcomeAfterTheRevisionCatchesUp() throws {
        let fixture = try StoreFixture()
        let store = try PreferenceStore.open(at: fixture.url)
        let future = operation(["link": .string("red")], base: 1)
        assertStoreError(.futureRevision, try store.apply(future))
        _ = try store.apply(operation(["theme": .string("Ocean")]))
        assertStoreError(.futureRevision, try store.apply(future))
        assertStoreError(
            .operationIDReused,
            try store.apply(operation(["link": .string("blue")], base: 1, id: future.operationID))
        )
        XCTAssertEqual(try store.read(.global).fields, ["theme": .string("Ocean")])
    }
}
