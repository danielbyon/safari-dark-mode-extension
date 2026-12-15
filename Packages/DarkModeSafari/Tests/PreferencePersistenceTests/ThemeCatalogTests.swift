import SQLiteData
import XCTest
@testable import PreferencePersistence

final class ThemeCatalogTests: XCTestCase {
    func testDuplicatingBuiltInThemeCopiesItsAppearanceValues() throws {
        let fixture = try DatabaseFixture()
        defer { try? fixture.remove() }
        let store = try fixture.openStore()
        _ = try store.apply(ThemeCatalogOperation(
            operationID: "80000000-0000-4000-8000-000000000001",
            baseRevision: 0,
            themeID: "ocean-copy",
            expectedIncarnation: nil,
            action: .duplicate(sourceThemeID: "ocean", name: "Ocean Copy")
        ))

        XCTAssertEqual(
            try store.read(PreferenceScope(kind: .theme, themeID: "ocean-copy")).fields,
            [
                "mode": .string("palette"),
                "background": .string("#102030"),
                "text": .string("#e0f4ff"),
                "link": .string("#62d2ed"),
            ]
        )
    }

    func testCatalogReceiptReplaysTheOriginalResultAndRejectsChangedPayload() throws {
        let fixture = try DatabaseFixture()
        defer { try? fixture.remove() }
        let store = try fixture.openStore()
        let create = ThemeCatalogOperation(
            operationID: "81000000-0000-4000-8000-000000000001",
            baseRevision: 0,
            themeID: "forest",
            expectedIncarnation: nil,
            action: .create(name: "Forest", appearance: ["link": .string("green")])
        )
        let original = try store.apply(create)

        XCTAssertEqual(try store.apply(create), original)
        let changedPayload = ThemeCatalogOperation(
            operationID: create.operationID,
            baseRevision: create.baseRevision,
            themeID: create.themeID,
            expectedIncarnation: nil,
            action: .create(name: "Forest", appearance: ["link": .string("red")])
        )
        XCTAssertThrowsError(try store.apply(changedPayload)) { error in
            XCTAssertEqual(error as? PreferenceStoreError, .operationIDReused)
        }
        XCTAssertEqual(try store.read(.global).revision, original.revision)
        XCTAssertEqual(try store.read(PreferenceScope(kind: .theme, themeID: "forest")).fields, ["link": .string("green")])
    }

    func testRetirementKeepsStableReferencesAndUnrelatedOverridesWhileResolverUsesReplacement() throws {
        let fixture = try DatabaseFixture()
        defer { try? fixture.remove() }
        let store = try fixture.openStore()
        let forest = try PreferenceScope(kind: .theme, themeID: "forest")
        let replacement = try PreferenceScope(kind: .theme, themeID: "replacement")

        _ = try store.apply(ThemeCatalogOperation(
            operationID: "10000000-0000-4000-8000-000000000001",
            baseRevision: 0,
            themeID: "forest",
            expectedIncarnation: nil,
            action: .create(name: "Forest", appearance: ["link": .string("green")])
        ))
        _ = try store.apply(ThemeCatalogOperation(
            operationID: "10000000-0000-4000-8000-000000000002",
            baseRevision: 1,
            themeID: "replacement",
            expectedIncarnation: nil,
            action: .create(name: "Harbor", appearance: ["background": .string("#123456")])
        ))
        let originalTheme = try store.read(forest)
        let originalIncarnation = try XCTUnwrap(originalTheme.incarnation)
        let savedReference = try store.apply(PreferenceOperation(
            operationID: "10000000-0000-4000-8000-000000000003",
            baseRevision: 2,
            target: PreferenceTarget(scope: .global, expected: "global"),
            action: .edit,
            edits: ["theme": .string("forest"), "brightness": .number(82)]
        ))
        let outstandingEdit = PreferenceOperation(
            operationID: "10000000-0000-4000-8000-000000000004",
            baseRevision: savedReference.revision,
            target: PreferenceTarget(scope: forest, expected: originalTheme.incarnation),
            action: .edit,
            edits: ["link": .string("red")]
        )

        let retirement = try store.apply(ThemeCatalogOperation(
            operationID: "10000000-0000-4000-8000-000000000005",
            baseRevision: savedReference.revision,
            themeID: "forest",
            expectedIncarnation: originalTheme.incarnation,
            action: .delete(replacement: .replace(with: "replacement"))
        ))

        XCTAssertEqual(retirement.revision, 4)
        XCTAssertNil(try store.read(forest).incarnation)
        XCTAssertEqual(try store.read(replacement).fields, ["background": .string("#123456")])
        XCTAssertEqual(try store.read(.global).fields, ["brightness": .number(82), "theme": .string("forest")])
        let retiredIdentity = try scopeStorageID(forest)
        let retiredValues = try store.database.read { db in
            try #sql(
                "SELECT count(*) FROM preference_field_revisions WHERE scope_id = \(bind: retiredIdentity.id) " +
                    "AND incarnation = \(bind: originalIncarnation) AND value_json IS NOT NULL",
                as: Int.self
            ).fetchOne(db)
        }
        XCTAssertEqual(retiredValues, 0)
        XCTAssertEqual(try store.resolveThemeReference("forest"), "replacement")
        let retired = try XCTUnwrap(try store.readThemeCatalog().themes.first { $0.themeID == "forest" })
        XCTAssertTrue(retired.isDeleted)
        XCTAssertEqual(retired.replacement, .replace(with: "replacement"))
        XCTAssertThrowsError(try store.apply(outstandingEdit)) { error in
            XCTAssertEqual(error as? PreferenceStoreError, .targetChanged)
        }
        XCTAssertEqual(try store.read(.global).fields, savedReference.fields)
        let attemptedResurrection = PreferenceOperation(
            operationID: "10000000-0000-4000-8000-000000000006",
            baseRevision: retirement.revision,
            target: PreferenceTarget(scope: forest, expected: nil),
            action: .edit,
            edits: ["link": .string("purple")]
        )
        XCTAssertThrowsError(try store.apply(attemptedResurrection)) { error in
            XCTAssertEqual(error as? PreferenceStoreError, .themeRetired)
        }
        XCTAssertNil(try store.read(forest).incarnation)
    }

    func testRetirementIsAtomicWhenTheCatalogWriteFails() throws {
        let fixture = try DatabaseFixture()
        defer { try? fixture.remove() }
        let store = try fixture.openStore()
        _ = try store.apply(ThemeCatalogOperation(
            operationID: "20000000-0000-4000-8000-000000000001",
            baseRevision: 0,
            themeID: "forest",
            expectedIncarnation: nil,
            action: .create(name: "Forest", appearance: [:])
        ))
        let theme = try PreferenceScope(kind: .theme, themeID: "forest")
        let before = try store.read(theme)
        let operation = ThemeCatalogOperation(
            operationID: "20000000-0000-4000-8000-000000000002",
            baseRevision: before.revision,
            themeID: "forest",
            expectedIncarnation: before.incarnation,
            action: .delete(replacement: .inherit)
        )
        try store.database.write { db in
            try #sql(
                """
                CREATE TRIGGER reject_theme_retirement
                BEFORE UPDATE ON preference_theme_catalog
                BEGIN
                    SELECT RAISE(ABORT, 'forced catalog failure');
                END
                """
            ).execute(db)
        }

        XCTAssertThrowsError(try store.apply(operation))
        XCTAssertEqual(try store.read(theme), before)
        XCTAssertEqual(try store.read(.global).revision, before.revision)
        let receiptCount = try store.database.read { db in
            try #sql(
                "SELECT count(*) FROM preference_mutation_receipts WHERE id = '20000000-0000-4000-8000-000000000002'",
                as: Int.self
            ).fetchOne(db)
        }
        XCTAssertEqual(receiptCount, 0)
    }

    func testSelfCycleAndRacingReplacementAreRejectedWithoutRetargeting() throws {
        let fixture = try DatabaseFixture()
        defer { try? fixture.remove() }
        let app = try fixture.openStore()
        let popup = try fixture.openStore()
        let createForest = try app.apply(ThemeCatalogOperation(
            operationID: "30000000-0000-4000-8000-000000000001",
            baseRevision: 0,
            themeID: "forest",
            expectedIncarnation: nil,
            action: .create(name: "Forest", appearance: [:])
        ))
        _ = try app.apply(ThemeCatalogOperation(
            operationID: "30000000-0000-4000-8000-000000000002",
            baseRevision: createForest.revision,
            themeID: "harbor",
            expectedIncarnation: nil,
            action: .create(name: "Harbor", appearance: [:])
        ))
        _ = try app.apply(ThemeCatalogOperation(
            operationID: "30000000-0000-4000-8000-000000000003",
            baseRevision: 2,
            themeID: "garden",
            expectedIncarnation: nil,
            action: .create(name: "Garden", appearance: [:])
        ))
        let forest = try app.read(PreferenceScope(kind: .theme, themeID: "forest"))
        let selfReplacement = ThemeCatalogOperation(
            operationID: "30000000-0000-4000-8000-000000000004",
            baseRevision: 3,
            themeID: "forest",
            expectedIncarnation: forest.incarnation,
            action: .delete(replacement: .replace(with: "forest"))
        )
        XCTAssertThrowsError(try app.apply(selfReplacement)) { error in
            XCTAssertEqual(error as? PreferenceStoreError, .invalidReplacement)
        }

        let forestRetirement = ThemeCatalogOperation(
            operationID: "30000000-0000-4000-8000-000000000005",
            baseRevision: 3,
            themeID: "forest",
            expectedIncarnation: forest.incarnation,
            action: .delete(replacement: .replace(with: "harbor"))
        )
        _ = try app.apply(forestRetirement)
        let harbor = try app.read(PreferenceScope(kind: .theme, themeID: "harbor"))
        let cycle = ThemeCatalogOperation(
            operationID: "30000000-0000-4000-8000-000000000006",
            baseRevision: 4,
            themeID: "harbor",
            expectedIncarnation: harbor.incarnation,
            action: .delete(replacement: .replace(with: "forest"))
        )
        XCTAssertThrowsError(try app.apply(cycle)) { error in
            XCTAssertEqual(error as? PreferenceStoreError, .invalidReplacement)
        }

        let staleGarden = try popup.read(PreferenceScope(kind: .theme, themeID: "garden"))
        let oldHarbor = try popup.read(PreferenceScope(kind: .theme, themeID: "harbor"))
        let harborRetirement = ThemeCatalogOperation(
            operationID: "30000000-0000-4000-8000-000000000007",
            baseRevision: staleGarden.revision,
            themeID: "harbor",
            expectedIncarnation: oldHarbor.incarnation,
            action: .delete(replacement: .inherit)
        )
        _ = try app.apply(harborRetirement)
        let racingGardenRetirement = ThemeCatalogOperation(
            operationID: "30000000-0000-4000-8000-000000000008",
            baseRevision: staleGarden.revision,
            themeID: "garden",
            expectedIncarnation: staleGarden.incarnation,
            action: .delete(replacement: .replace(with: "harbor"))
        )
        XCTAssertThrowsError(try popup.apply(racingGardenRetirement)) { error in
            XCTAssertEqual(error as? PreferenceStoreError, .invalidReplacement)
        }
        XCTAssertNotNil(try app.read(PreferenceScope(kind: .theme, themeID: "garden")).incarnation)
        XCTAssertNil(try app.resolveThemeReference("harbor"))
    }
}
