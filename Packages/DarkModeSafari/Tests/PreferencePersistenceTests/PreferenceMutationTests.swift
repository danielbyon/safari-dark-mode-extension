import Foundation
import SQLiteData
import XCTest
@testable import PreferencePersistence

struct DatabaseFixture {
    let directory: URL
    let databaseURL: URL

    init() throws {
        directory = FileManager.default
            .temporaryDirectory
            .appendingPathComponent("PreferencePersistence-\(UUID().uuidString)", isDirectory: true)
        databaseURL = directory.appendingPathComponent("preferences.sqlite")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    }

    func openStore() throws -> PreferenceStore {
        try PreferenceStore.open(at: databaseURL)
    }

    func remove() throws {
        try FileManager.default.removeItem(at: directory)
    }
}

final class PreferenceMutationTests: XCTestCase {
    func testCanonicalScopeAndThemeIDBytesStayDistinct() throws {
        let fixture = try DatabaseFixture()
        defer { try? fixture.remove() }
        let store = try fixture.openStore()
        let uppercasePath = try PreferenceScope(kind: .page, host: "example.com", path: "/Docs/%2F")
        let lowercasePath = try PreferenceScope(kind: .page, host: "example.com", path: "/Docs/%2f")
        XCTAssertNotEqual(uppercasePath, lowercasePath)
        XCTAssertThrowsError(try PreferenceScope(kind: .domain, host: "example.com", psl: "tldts-6.1.86"))
        XCTAssertThrowsError(try PreferenceScope(kind: .host, host: "EXAMPLE.com"))

        let composedID = "\u{00E9}"
        let decomposedID = "e\u{0301}"
        let composedScope = try PreferenceScope(kind: .theme, themeID: composedID)
        let decomposedScope = try PreferenceScope(kind: .theme, themeID: decomposedID)
        XCTAssertNotEqual(composedScope, decomposedScope)
        for (offset, scope) in [composedScope, decomposedScope].enumerated() {
            let themeID = try XCTUnwrap(scope.themeID)
            _ = try store.apply(ThemeCatalogOperation(
                operationID: "70000000-0000-4000-8000-00000000000\(offset + 1)",
                baseRevision: offset,
                themeID: themeID,
                expectedIncarnation: nil,
                action: .create(name: offset == 0 ? "Composed" : "Decomposed", appearance: [:])
            ))
        }
        XCTAssertNotEqual(try store.read(composedScope).incarnation, try store.read(decomposedScope).incarnation)
        XCTAssertEqual(try store.readThemeCatalog().themes.count, 2)
    }

    func testObservedAbsenceCreatesPreferenceAtTheExactCanonicalScope() throws {
        let fixture = try DatabaseFixture()
        defer { try? fixture.remove() }
        let store = try fixture.openStore()
        let page = try PreferenceScope(kind: .page, host: "example.com", path: "/docs/%2F")

        let observed = try store.read(page)
        XCTAssertNil(observed.incarnation)
        XCTAssertEqual(observed.revision, 0)

        let create = PreferenceOperation(
            operationID: "00000000-0000-4000-8000-000000000001",
            baseRevision: observed.revision,
            target: PreferenceTarget(scope: page, expected: observed.incarnation),
            action: .edit,
            edits: ["link": .string("blue")]
        )
        let saved = try store.apply(create)

        XCTAssertEqual(saved.scope, page)
        XCTAssertEqual(saved.fields, ["link": .string("blue")])
        XCTAssertEqual(saved.revision, 1)
        XCTAssertEqual(saved.incarnation, create.operationID)
        XCTAssertEqual(try store.read(page), saved.asReadSnapshot)
    }

    func testStaleDisjointFieldEditCommitsButOverlappingEditIsRejected() throws {
        let fixture = try DatabaseFixture()
        defer { try? fixture.remove() }
        let app = try fixture.openStore()
        let popup = try fixture.openStore()
        let observed = try popup.read(.global)

        let first = PreferenceOperation(
            operationID: "00000000-0000-4000-8000-000000000002",
            baseRevision: observed.revision,
            target: PreferenceTarget(scope: .global, expected: observed.incarnation),
            action: .edit,
            edits: ["link": .string("blue")]
        )
        _ = try app.apply(first)

        let disjoint = PreferenceOperation(
            operationID: "00000000-0000-4000-8000-000000000003",
            baseRevision: observed.revision,
            target: PreferenceTarget(scope: .global, expected: observed.incarnation),
            action: .edit,
            edits: ["brightness": .number(85)]
        )
        let saved = try popup.apply(disjoint)
        XCTAssertEqual(saved.revision, 2)
        XCTAssertEqual(saved.fields, ["brightness": .number(85), "link": .string("blue")])

        let overlap = PreferenceOperation(
            operationID: "00000000-0000-4000-8000-000000000004",
            baseRevision: observed.revision,
            target: PreferenceTarget(scope: .global, expected: observed.incarnation),
            action: .edit,
            edits: ["link": .string("red")]
        )
        XCTAssertThrowsError(try app.apply(overlap)) { error in
            XCTAssertEqual(error as? PreferenceStoreError, .staleFields(["link"]))
        }
        XCTAssertEqual(try popup.read(.global).fields, saved.fields)
    }

    func testIdenticalRetryReturnsOriginalReceiptAfterTargetDeletion() throws {
        let fixture = try DatabaseFixture()
        defer { try? fixture.remove() }
        let store = try fixture.openStore()
        let page = try PreferenceScope(kind: .page, host: "example.com", path: "/docs/")
        let create = PreferenceOperation(
            operationID: "00000000-0000-4000-8000-000000000005",
            baseRevision: 0,
            target: PreferenceTarget(scope: page, expected: nil),
            action: .edit,
            edits: ["link": .string("blue")]
        )

        let original = try store.apply(create)
        let originalIncarnation = try XCTUnwrap(original.incarnation)
        let delete = PreferenceOperation(
            operationID: "00000000-0000-4000-8000-000000000006",
            baseRevision: original.revision,
            target: PreferenceTarget(scope: page, expected: original.incarnation),
            action: .delete,
            edits: [:]
        )
        _ = try store.apply(delete)

        let identity = try scopeStorageID(page)
        let retainedPayload = try store.database.read { db in
            try (
                #sql(
                    "SELECT count(*) FROM preference_scopes WHERE id = \(bind: identity.id) AND scope_json IS NOT NULL",
                    as: Int.self
                ).fetchOne(db),
                #sql(
                    "SELECT count(*) FROM preference_field_revisions WHERE scope_id = \(bind: identity.id) " +
                        "AND incarnation = \(bind: originalIncarnation) AND value_json IS NOT NULL",
                    as: Int.self
                ).fetchOne(db)
            )
        }
        XCTAssertEqual(retainedPayload.0, 0)
        XCTAssertEqual(retainedPayload.1, 0)

        XCTAssertEqual(try store.apply(create), original)
        XCTAssertNil(try store.read(page).incarnation)
        let changedPayload = PreferenceOperation(
            operationID: create.operationID,
            baseRevision: create.baseRevision,
            target: create.target,
            action: create.action,
            edits: ["link": .string("red")]
        )
        XCTAssertThrowsError(try store.apply(changedPayload)) { error in
            XCTAssertEqual(error as? PreferenceStoreError, .operationIDReused)
        }

        let recreated = try store.apply(PreferenceOperation(
            operationID: "00000000-0000-4000-8000-000000000008",
            baseRevision: 2,
            target: PreferenceTarget(scope: page, expected: nil),
            action: .edit,
            edits: ["link": .string("red")]
        ))
        XCTAssertNotEqual(recreated.incarnation, originalIncarnation)
        let staleOldIncarnation = PreferenceOperation(
            operationID: "00000000-0000-4000-8000-000000000009",
            baseRevision: 1,
            target: PreferenceTarget(scope: page, expected: originalIncarnation),
            action: .edit,
            edits: ["link": .null]
        )
        XCTAssertThrowsError(try store.apply(staleOldIncarnation)) { error in
            XCTAssertEqual(error as? PreferenceStoreError, .targetChanged)
        }
    }

    func testStaleAbsenceCreateRequiresFreshTombstoneObservation() throws {
        let fixture = try DatabaseFixture()
        defer { try? fixture.remove() }
        let store = try fixture.openStore()
        let page = try PreferenceScope(kind: .page, host: "example.com", path: "/docs/")
        let absenceObservation = try store.read(page)
        XCTAssertNil(absenceObservation.incarnation)

        let create = PreferenceOperation(
            operationID: "00000000-0000-4000-8000-000000000013",
            baseRevision: absenceObservation.revision,
            target: PreferenceTarget(scope: page, expected: absenceObservation.incarnation),
            action: .edit,
            edits: ["link": .string("blue")]
        )
        let created = try store.apply(create)
        let createdIncarnation = try XCTUnwrap(created.incarnation)
        let delete = PreferenceOperation(
            operationID: "00000000-0000-4000-8000-000000000014",
            baseRevision: created.revision,
            target: PreferenceTarget(scope: page, expected: createdIncarnation),
            action: .delete,
            edits: [:]
        )
        _ = try store.apply(delete)

        let tombstoneObservation = try store.read(page)
        XCTAssertNil(tombstoneObservation.incarnation)
        XCTAssertEqual(tombstoneObservation.revision, created.revision + 1)

        let staleAbsenceCreate = PreferenceOperation(
            operationID: "00000000-0000-4000-8000-000000000015",
            baseRevision: absenceObservation.revision,
            target: PreferenceTarget(scope: page, expected: absenceObservation.incarnation),
            action: .edit,
            edits: ["link": .string("red")]
        )
        XCTAssertThrowsError(try store.apply(staleAbsenceCreate)) { error in
            XCTAssertEqual(error as? PreferenceStoreError, .targetChanged)
        }

        let unchangedTombstone = try store.read(page)
        XCTAssertEqual(unchangedTombstone.revision, tombstoneObservation.revision)
        XCTAssertNil(unchangedTombstone.incarnation)
        XCTAssertEqual(unchangedTombstone.fields, [:])

        let freshCreate = PreferenceOperation(
            operationID: "00000000-0000-4000-8000-000000000016",
            baseRevision: tombstoneObservation.revision,
            target: PreferenceTarget(scope: page, expected: tombstoneObservation.incarnation),
            action: .edit,
            edits: ["link": .string("red")]
        )
        let recreated = try store.apply(freshCreate)
        XCTAssertEqual(recreated.revision, tombstoneObservation.revision + 1)
        XCTAssertNotEqual(recreated.incarnation, created.incarnation)
        XCTAssertEqual(recreated.fields, ["link": .string("red")])
    }

    func testOmittedFieldsKeepOverridesAndExplicitNullRemovesOnlyTheNamedOverride() throws {
        let fixture = try DatabaseFixture()
        defer { try? fixture.remove() }
        let store = try fixture.openStore()
        let first = PreferenceOperation(
            operationID: "00000000-0000-4000-8000-000000000010",
            baseRevision: 0,
            target: PreferenceTarget(scope: .global, expected: "global"),
            action: .edit,
            edits: ["link": .string("blue"), "brightness": .number(80)]
        )
        _ = try store.apply(first)
        let removeLink = PreferenceOperation(
            operationID: "00000000-0000-4000-8000-000000000011",
            baseRevision: 1,
            target: PreferenceTarget(scope: .global, expected: "global"),
            action: .edit,
            edits: ["link": .null]
        )

        let result = try store.apply(removeLink)

        XCTAssertEqual(result.fields, ["brightness": .number(80)])
        let staleLink = PreferenceOperation(
            operationID: "00000000-0000-4000-8000-000000000012",
            baseRevision: 1,
            target: PreferenceTarget(scope: .global, expected: "global"),
            action: .edit,
            edits: ["link": .string("red")]
        )
        XCTAssertThrowsError(try store.apply(staleLink)) { error in
            XCTAssertEqual(error as? PreferenceStoreError, .staleFields(["link"]))
        }
        XCTAssertEqual(try store.read(.global).fields, result.fields)
    }

    func testMutationRevisionAndReceiptRollbackTogetherAndDigestCoversTheCompleteRequest() throws {
        let fixture = try DatabaseFixture()
        defer { try? fixture.remove() }
        let store = try fixture.openStore()
        let page = try PreferenceScope(kind: .page, host: "example.com", path: "/docs/")
        let operation = PreferenceOperation(
            operationID: "00000000-0000-4000-8000-000000000007",
            baseRevision: 0,
            target: PreferenceTarget(scope: page, expected: nil),
            action: .edit,
            edits: ["theme": .string("forest"), "link": .string("blue")]
        )

        try store.database.write { db in
            try #sql(
                """
                CREATE TRIGGER reject_test_receipt
                BEFORE INSERT ON preference_mutation_receipts
                BEGIN
                    SELECT RAISE(ABORT, 'forced receipt failure');
                END
                """
            ).execute(db)
        }

        XCTAssertThrowsError(try store.apply(operation))
        XCTAssertNil(try store.read(page).incarnation)
        XCTAssertEqual(try store.read(page).revision, 0)
        let (revision, receiptCount, scopeCount) = try store.database.read { db in
            try (
                #sql("SELECT revision FROM preference_store_revisions WHERE id = 1", as: Int.self)
                    .fetchOne(db),
                #sql("SELECT count(*) FROM preference_mutation_receipts", as: Int.self)
                    .fetchOne(db),
                #sql(
                    "SELECT count(*) FROM preference_scopes WHERE scope_json LIKE '%example.com%'",
                    as: Int.self
                ).fetchOne(db)
            )
        }
        XCTAssertEqual(revision, 0)
        XCTAssertEqual(receiptCount, 0)
        XCTAssertEqual(scopeCount, 0)

        try store.database.write { db in
            try #sql("DROP TRIGGER reject_test_receipt").execute(db)
        }
        _ = try store.apply(operation)
        let digest = try store.database.read { db in
            try #sql(
                "SELECT request_digest FROM preference_mutation_receipts WHERE id = '00000000-0000-4000-8000-000000000007'",
                as: String.self
            ).fetchOne(db)
        }
        XCTAssertEqual(digest, "sha256:aab1e40ff81a6beae3375ccfcf984bae89fd2512e3d870759c0af6eb2601b69d")
    }
}

extension PreferenceSnapshot {
    fileprivate var asReadSnapshot: PreferenceSnapshot {
        PreferenceSnapshot(
            revision: revision,
            scope: scope,
            incarnation: incarnation,
            fields: fields,
            version: version,
            operationID: nil
        )
    }
}
