import XCTest
@testable import PreferenceStore

final class ThemeCatalogTests: XCTestCase {
    func testCreateDuplicateAndDeleteWithReplacementKeepAppearanceAndStaleReferencesAtomic() throws {
        let fixture = try StoreFixture()
        let store = try PreferenceStore.open(at: fixture.url)
        let forest = try PreferenceScope(kind: .theme, themeID: "forest")
        let copy = try PreferenceScope(kind: .theme, themeID: "forest-copy")
        let created = try store.applyThemeCatalog(ThemeCatalogOperation(
            operationID: "10000000-0000-4000-8000-000000000001",
            baseRevision: 0,
            themeID: "forest",
            action: .create(name: "Forest", appearance: ["link": .string("green"), "brightness": .number(85)])
        ))
        XCTAssertEqual(created.revision, 1)

        let duplicate = try store.applyThemeCatalog(ThemeCatalogOperation(
            operationID: "10000000-0000-4000-8000-000000000002",
            baseRevision: 1,
            themeID: "forest-copy",
            action: .duplicate(sourceThemeID: "forest", name: "Forest Copy")
        ))
        XCTAssertEqual(duplicate.revision, 2)
        XCTAssertEqual(try store.read(copy).fields, ["link": .string("green"), "brightness": .number(85)])

        _ = try store.apply(operation(["theme": .string("forest")], base: 2))
        let deletion = ThemeCatalogOperation(
            operationID: "10000000-0000-4000-8000-000000000003",
            baseRevision: 3,
            themeID: "forest",
            action: .delete(replacement: .replace(with: "forest-copy"))
        )
        let deleted = try store.applyThemeCatalog(deletion)
        XCTAssertEqual(deleted.revision, 4)
        XCTAssertNil(try store.read(forest).incarnation)
        XCTAssertEqual(try store.read(.global).fields["theme"], .string("forest"))

        let catalog = try store.readThemeCatalog()
        let retired = try XCTUnwrap(catalog.themes.first { $0.themeID.utf8.elementsEqual("forest".utf8) })
        XCTAssertTrue(retired.isDeleted)
        XCTAssertEqual(retired.replacement, .replace(with: "forest-copy"))
        XCTAssertEqual(try store.applyThemeCatalog(deletion), deleted)
        XCTAssertEqual(try store.read(.global).revision, 4)

        assertStoreError(.themeRetired, try store.applyThemeCatalog(ThemeCatalogOperation(
            operationID: "10000000-0000-4000-8000-000000000004",
            baseRevision: 4,
            themeID: "forest",
            action: .create(name: "Forest again", appearance: [:])
        )))
        assertStoreError(.themeRetired, try store.apply(operation(
            ["link": .string("red")],
            at: forest,
            expected: nil,
            base: 4
        )))

        _ = try store.applyThemeCatalog(ThemeCatalogOperation(
            operationID: "10000000-0000-4000-8000-000000000005",
            baseRevision: 4,
            themeID: "forest-new",
            action: .create(name: "Forest again", appearance: [:])
        ))
        XCTAssertNotNil(try store.read(PreferenceScope(kind: .theme, themeID: "forest-new")).incarnation)
    }

    func testBuiltInThemesReceiveCopySuggestionsFromTheSharedNamePool() throws {
        let fixture = try StoreFixture()
        let store = try PreferenceStore.open(at: fixture.url)

        XCTAssertEqual(try store.suggestedCopyName(for: "graphite"), "Graphite Copy")
        _ = try store.applyThemeCatalog(ThemeCatalogOperation(
            operationID: "10000000-0000-4000-8000-000000000021",
            baseRevision: 0,
            themeID: "reserved-ocean-copy",
            action: .create(name: "Ocean Copy", appearance: [:])
        ))
        XCTAssertEqual(try store.suggestedCopyName(for: "ocean"), "Ocean Copy 2")
    }

    func testCanonicallyEquivalentThemeIDsRemainDistinctForReplacement() throws {
        let fixture = try StoreFixture()
        let store = try PreferenceStore.open(at: fixture.url)
        let originalID = "\u{00E9}"
        let replacementID = "e\u{0301}"
        let originalScope = try PreferenceScope(kind: .theme, themeID: originalID)
        let replacementScope = try PreferenceScope(kind: .theme, themeID: replacementID)
        XCTAssertNotEqual(originalScope, replacementScope)
        XCTAssertFalse(PreferenceScope.themeIDsMatch(originalID, replacementID))

        _ = try store.applyThemeCatalog(ThemeCatalogOperation(
            operationID: "10000000-0000-4000-8000-000000000011",
            baseRevision: 0,
            themeID: originalID,
            action: .create(name: "Original", appearance: [:])
        ))
        _ = try store.applyThemeCatalog(ThemeCatalogOperation(
            operationID: "10000000-0000-4000-8000-000000000012",
            baseRevision: 1,
            themeID: replacementID,
            action: .create(name: "Replacement", appearance: [:])
        ))

        let deletion = try store.applyThemeCatalog(ThemeCatalogOperation(
            operationID: "10000000-0000-4000-8000-000000000013",
            baseRevision: 2,
            themeID: originalID,
            action: .delete(replacement: .replace(with: replacementID))
        ))

        XCTAssertEqual(deletion.revision, 3)
        let catalog = try store.readThemeCatalog()
        let retired = try XCTUnwrap(catalog.themes.first { $0.themeID.utf8.elementsEqual(originalID.utf8) })
        XCTAssertEqual(retired.replacement, .replace(with: replacementID))
        XCTAssertNotNil(try store.read(replacementScope).incarnation)
    }

    func testFailedCatalogInsertRollsBackThemeRecordRevisionAndReceipt() throws {
        let fixture = try StoreFixture()
        let store = try PreferenceStore.open(at: fixture.url)
        let legacy = try HistoricalDatabase(fixture.url)
        try legacy.execute("""
        CREATE TRIGGER reject_catalog_insert BEFORE INSERT ON theme_catalog
        BEGIN SELECT RAISE(ABORT, 'catalog insert rejected'); END;
        """)
        let theme = try PreferenceScope(kind: .theme, themeID: "rollback-theme")

        XCTAssertThrowsError(try store.applyThemeCatalog(ThemeCatalogOperation(
            operationID: "20000000-0000-4000-8000-000000000001",
            baseRevision: 0,
            themeID: "rollback-theme",
            action: .create(name: "Rollback", appearance: ["link": .string("green")])
        )))
        XCTAssertNil(try store.read(theme).incarnation)
        XCTAssertEqual(try store.read(.global).revision, 0)
        XCTAssertEqual(try legacy.integer("SELECT count(*) FROM theme_catalog"), 0)
        XCTAssertEqual(try legacy.integer("SELECT count(*) FROM theme_catalog_receipts"), 0)
    }

    func testDuplicateNamesAreCaseFoldedAndRejectedDecisionReplaysAfterRename() throws {
        let fixture = try StoreFixture()
        let store = try PreferenceStore.open(at: fixture.url)
        _ = try store.applyThemeCatalog(ThemeCatalogOperation(
            operationID: "30000000-0000-4000-8000-000000000001",
            baseRevision: 0,
            themeID: "first-theme",
            action: .create(name: "Straße", appearance: [:])
        ))
        let duplicate = ThemeCatalogOperation(
            operationID: "30000000-0000-4000-8000-000000000002",
            baseRevision: 1,
            themeID: "second-theme",
            action: .create(name: "STRASSE", appearance: [:])
        )
        assertStoreError(.duplicateThemeName, try store.applyThemeCatalog(duplicate))

        _ = try store.applyThemeCatalog(ThemeCatalogOperation(
            operationID: "30000000-0000-4000-8000-000000000003",
            baseRevision: 1,
            themeID: "first-theme",
            action: .rename(name: "Harbor")
        ))
        assertStoreError(.duplicateThemeName, try store.applyThemeCatalog(duplicate))
        XCTAssertNil(try store.read(PreferenceScope(kind: .theme, themeID: "second-theme")).incarnation)
        XCTAssertEqual(try store.read(.global).revision, 2)
    }

    func testVersionOneAndCatalogOperationIDsCannotBeReusedInEitherOrder() throws {
        let sharedID = "40000000-0000-4000-8000-000000000001"
        let catalogOperation = ThemeCatalogOperation(
            operationID: sharedID,
            baseRevision: 0,
            themeID: "catalog-id-theme",
            action: .create(name: "Catalog", appearance: [:])
        )

        let versionOneFixture = try StoreFixture()
        let versionOneStore = try PreferenceStore.open(at: versionOneFixture.url)
        let global = try versionOneStore.read(.global)
        _ = try versionOneStore.apply(PreferenceOperation(
            operationID: sharedID,
            baseRevision: global.revision,
            target: PreferenceTarget(scope: .global, expected: global.incarnation),
            action: .edit,
            edits: ["background": .string("#204060")]
        ))
        XCTAssertThrowsError(try versionOneStore.applyThemeCatalog(catalogOperation)) {
            XCTAssertEqual(($0 as? PreferenceStoreError)?.code, "operationIDReused")
        }
        XCTAssertTrue(try versionOneStore.readThemeCatalog().themes.isEmpty)
        XCTAssertEqual(try versionOneStore.read(.global).revision, 1)

        let catalogFixture = try StoreFixture()
        let catalogStore = try PreferenceStore.open(at: catalogFixture.url)
        _ = try catalogStore.applyThemeCatalog(catalogOperation)
        let catalogGlobal = try catalogStore.read(.global)
        XCTAssertThrowsError(try catalogStore.apply(PreferenceOperation(
            operationID: sharedID,
            baseRevision: catalogGlobal.revision,
            target: PreferenceTarget(scope: .global, expected: catalogGlobal.incarnation),
            action: .edit,
            edits: ["background": .string("#204060")]
        ))) {
            XCTAssertEqual(($0 as? PreferenceStoreError)?.code, "operationIDReused")
        }
        XCTAssertEqual(try catalogStore.readThemeCatalog().themes.count, 1)
        XCTAssertEqual(try catalogStore.read(.global).revision, 1)
    }
}
