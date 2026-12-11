import Foundation
import PreferenceStore
import XCTest
@testable import PreferenceSyncStudy

final class SyncDocumentTests: XCTestCase {
    func testOfflineCatalogNameCollisionsConvergeAcrossMergeOrders() throws {
        let longA = String(repeating: "A", count: 64)
        let reservedCopy = String(repeating: "a", count: 59) + " Copy"
        let first = catalogMutation(
            operationID: "10000000-0000-4000-8000-000000000101",
            themeID: "a-winner",
            name: longA
        )
        let second = catalogMutation(
            operationID: "10000000-0000-4000-8000-000000000102",
            themeID: "b-loser",
            name: String(repeating: "a", count: 64)
        )
        let reserved = catalogMutation(
            operationID: "10000000-0000-4000-8000-000000000103",
            themeID: "c-reserved",
            name: reservedCopy
        )
        var phone = SyncDocument(configurationID: "cloud-main")
        var tablet = SyncDocument(configurationID: "cloud-main")
        try phone.applyCatalogMutation(first)
        try phone.applyCatalogMutation(reserved)
        try tablet.applyCatalogMutation(second)

        let phoneFirst = try tablet.merged(into: phone, configurationID: "cloud-main")
        let tabletFirst = try phone.merged(into: tablet, configurationID: "cloud-main")
        XCTAssertEqual(phoneFirst.effectiveCatalogEntries(), tabletFirst.effectiveCatalogEntries())
        XCTAssertEqual(phoneFirst.effectiveCatalogEntries().map(\.themeID), ["a-winner", "b-loser", "c-reserved"])
        XCTAssertEqual(
            phoneFirst.effectiveCatalogEntries().map(\.requestedName),
            [longA, String(repeating: "a", count: 64), reservedCopy]
        )
        XCTAssertEqual(phoneFirst.effectiveCatalogEntries().map(\.displayName), [
            longA,
            String(repeating: "a", count: 57) + " Copy 2",
            reservedCopy,
        ])
    }

    func testCatalogLifecycleOrderingUsesLogicalVersionAcrossLocalRevisionSpaces() throws {
        let create = catalogMutation(
            operationID: "10000000-0000-4000-8000-000000000121",
            themeID: "revision-independent",
            name: "Forest",
            baseRevision: 100,
            catalogVersion: 1
        )
        let rename = catalogMutation(
            operationID: "10000000-0000-4000-8000-000000000122",
            themeID: "revision-independent",
            name: "Pine",
            baseRevision: 1,
            catalogVersion: 2
        )
        var createFirst = SyncDocument(configurationID: "cloud-main")
        try createFirst.applyCatalogMutation(create)
        try createFirst.applyCatalogMutation(rename)
        var renameFirst = SyncDocument(configurationID: "cloud-main")
        try renameFirst.applyCatalogMutation(rename)
        try renameFirst.applyCatalogMutation(create)

        XCTAssertEqual(createFirst.effectiveCatalogEntries(), renameFirst.effectiveCatalogEntries())
        XCTAssertEqual(createFirst.effectiveCatalogEntries().first?.requestedName, "Pine")
        XCTAssertEqual(rename.baseRevision, 1)
        XCTAssertEqual(rename.catalogVersion, 2)
    }

    func testLegacyCatalogReplayAdoptsMigratedVersionAndKeepsIDReuseChecks() throws {
        let original = catalogMutation(
            operationID: "10000000-0000-4000-8000-000000000123",
            themeID: "legacy-version-replay",
            name: "Forest",
            baseRevision: 100,
            catalogVersion: 101
        )
        let legacy = try legacyCatalogMutation(original)
        let migrated = catalogMutation(
            operationID: original.operationID,
            themeID: original.themeID,
            name: "Forest",
            baseRevision: original.baseRevision,
            catalogVersion: 102
        )
        var document = SyncDocument(configurationID: "cloud-main")
        try document.applyCatalogMutation(legacy)
        try document.applyCatalogMutation(migrated)
        XCTAssertEqual(document.effectiveCatalogEntries().first?.requestedName, "Forest")

        let reused = catalogMutation(
            operationID: original.operationID,
            themeID: original.themeID,
            name: "Forest",
            baseRevision: original.baseRevision,
            catalogVersion: 103
        )
        XCTAssertThrowsError(try document.applyCatalogMutation(reused)) { error in
            XCTAssertEqual(error as? PreferenceSyncStudyError, .operationIDReused)
        }
    }

    func testDistinctOfflineCollisionGroupsWithTruncatedCopyNamesConvergeAcrossDeliveryOrders() throws {
        let firstName = String(repeating: "A", count: 64)
        let secondName = String(repeating: "a", count: 59) + "b" + String(repeating: "c", count: 4)
        let firstWinner = catalogMutation(
            operationID: "10000000-0000-4000-8000-000000000111",
            themeID: "a-first",
            name: firstName
        )
        let firstLoser = catalogMutation(
            operationID: "10000000-0000-4000-8000-000000000112",
            themeID: "a-second",
            name: String(repeating: "a", count: 64)
        )
        let secondWinner = catalogMutation(
            operationID: "10000000-0000-4000-8000-000000000113",
            themeID: "b-first",
            name: secondName
        )
        let secondLoser = catalogMutation(
            operationID: "10000000-0000-4000-8000-000000000114",
            themeID: "b-second",
            name: secondName
        )

        var phone = SyncDocument(configurationID: "cloud-main")
        try phone.applyCatalogMutation(secondWinner)
        try phone.applyCatalogMutation(firstWinner)
        var tablet = SyncDocument(configurationID: "cloud-main")
        try tablet.applyCatalogMutation(secondLoser)
        try tablet.applyCatalogMutation(firstLoser)

        let phoneFirst = try tablet.merged(into: phone, configurationID: "cloud-main")
        let tabletFirst = try phone.merged(into: tablet, configurationID: "cloud-main")
        let entries = phoneFirst.effectiveCatalogEntries()
        XCTAssertEqual(entries, tabletFirst.effectiveCatalogEntries())
        XCTAssertEqual(entries.map(\.themeID), ["a-first", "a-second", "b-first", "b-second"])
        XCTAssertEqual(entries.map(\.requestedName), [
            firstName,
            String(repeating: "a", count: 64),
            secondName,
            secondName,
        ])
        XCTAssertEqual(entries.map(\.displayName), [
            firstName,
            String(repeating: "a", count: 59) + " Copy",
            secondName,
            String(repeating: "a", count: 57) + " Copy 2",
        ])
        XCTAssertEqual(Set(entries.map(\.displayName)).count, 4)
    }

    func testVersionOneAndCatalogOperationIDsCannotBeReusedInEitherMergeOrder() throws {
        let sharedID = "40000000-0000-4000-8000-000000000002"
        let mutation = catalogMutation(operationID: sharedID, themeID: "shared-id-theme", name: "Shared")
        let edit = self.edit(
            sharedID,
            field("global", "global", "brightness"),
            .number(110),
            timestamp: 1,
            replica: "phone"
        )

        var appearanceFirst = SyncDocument(configurationID: "cloud-main")
        try appearanceFirst.apply(edit)
        XCTAssertThrowsError(try appearanceFirst.applyCatalogMutation(mutation)) {
            XCTAssertEqual($0 as? PreferenceSyncStudyError, .operationIDReused)
        }

        var catalogFirst = SyncDocument(configurationID: "cloud-main")
        try catalogFirst.applyCatalogMutation(mutation)
        XCTAssertThrowsError(try catalogFirst.apply(edit)) {
            XCTAssertEqual($0 as? PreferenceSyncStudyError, .operationIDReused)
        }
    }

    func testCatalogOperationReplayRequiresByteExactThemeAndReplacementIDs() throws {
        let themeOperationID = "40000000-0000-4000-8000-000000000021"
        let composed = catalogMutation(operationID: themeOperationID, themeID: "\u{00E9}", name: "Selected")
        let decomposed = catalogMutation(operationID: themeOperationID, themeID: "e\u{0301}", name: "Selected")
        var themeDocument = SyncDocument(configurationID: "cloud-main")
        try themeDocument.applyCatalogMutation(composed)
        XCTAssertThrowsError(try themeDocument.applyCatalogMutation(decomposed)) {
            XCTAssertEqual($0 as? PreferenceSyncStudyError, .operationIDReused)
        }

        let replacementOperationID = "40000000-0000-4000-8000-000000000022"
        let composedReplacement = PreferenceSyncStudyCatalogMutation(
            operationID: replacementOperationID,
            baseRevision: 1,
            themeID: "retired-theme",
            incarnation: "retired-incarnation",
            requestedName: "Retired theme",
            appearance: [:],
            isDeleted: true,
            replacement: .replace(with: "\u{00E9}")
        )
        let decomposedReplacement = PreferenceSyncStudyCatalogMutation(
            operationID: replacementOperationID,
            baseRevision: 1,
            themeID: "retired-theme",
            incarnation: "retired-incarnation",
            requestedName: "Retired theme",
            appearance: [:],
            isDeleted: true,
            replacement: .replace(with: "e\u{0301}")
        )
        var replacementDocument = SyncDocument(configurationID: "cloud-main")
        try replacementDocument.applyCatalogMutation(composedReplacement)
        XCTAssertThrowsError(try replacementDocument.applyCatalogMutation(decomposedReplacement)) {
            XCTAssertEqual($0 as? PreferenceSyncStudyError, .operationIDReused)
        }
    }

    func testLateAppearanceEditForRetiredThemeIsConsumedWithoutResurrection() throws {
        let themeID = "late-edit-theme"
        let incarnation = "inc-\(themeID)"
        let created = catalogMutation(
            operationID: "40000000-0000-4000-8000-000000000006",
            themeID: themeID,
            name: "Late Edit"
        )
        let deleted = PreferenceSyncStudyCatalogMutation(
            operationID: "40000000-0000-4000-8000-000000000007",
            baseRevision: 1,
            themeID: themeID,
            incarnation: incarnation,
            requestedName: "Late Edit",
            appearance: [:],
            isDeleted: true,
            replacement: .inherit
        )
        let key = field(themeScope(themeID), incarnation, "link")
        let lateEdit = edit(
            "40000000-0000-4000-8000-000000000008",
            key,
            .string("green"),
            timestamp: 2,
            replica: "phone"
        )
        var document = SyncDocument(configurationID: "cloud-main")
        try document.applyCatalogMutation(created)
        try document.applyCatalogMutation(deleted)

        XCTAssertNoThrow(try document.apply(lateEdit))
        XCTAssertNoThrow(try document.apply(lateEdit))
        XCTAssertNil(document.value(for: key))
        XCTAssertTrue(document.isDeleted(SyncRecordIdentity(scope: themeScope(themeID), incarnation: incarnation)))
    }

    func testCatalogDeletionCannotReplaceThemeWithItself() throws {
        let mutation = PreferenceSyncStudyCatalogMutation(
            operationID: "40000000-0000-4000-8000-000000000019",
            baseRevision: 0,
            themeID: "self-replacement",
            incarnation: "inc-self-replacement",
            requestedName: "Self replacement",
            appearance: [:],
            isDeleted: true,
            replacement: .replace(with: "self-replacement")
        )
        var document = SyncDocument(configurationID: "cloud-main")

        XCTAssertThrowsError(try document.applyCatalogMutation(mutation)) {
            XCTAssertEqual($0 as? PreferenceSyncStudyError, .invalidOperation)
        }
        XCTAssertTrue(document.effectiveCatalogEntries().isEmpty)
    }

    func testRecordIdentityUsesExactBytesForCanonicalEquivalentScopeStrings() throws {
        let firstTheme = "\u{1E0A}\u{0323}"
        let secondTheme = "D\u{0323}\u{0307}"
        let firstScope = "theme:\(firstTheme.utf8.count):\(firstTheme)"
        let secondScope = "theme:\(secondTheme.utf8.count):\(secondTheme)"
        let first = SyncRecordIdentity(scope: firstScope, incarnation: "theme-v1")
        let second = SyncRecordIdentity(scope: secondScope, incarnation: "theme-v1")

        XCTAssertEqual(firstScope, secondScope)
        XCTAssertNotEqual(Array(firstScope.utf8), Array(secondScope.utf8))
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(Set([first, second]).count, 2)

        var document = SyncDocument(configurationID: "cloud-main")
        try document.deleteRecord(
            first,
            operationID: "first-theme-delete",
            version: EditVersion(timestamp: 1, replicaID: "phone", operationID: "first-theme-delete"),
            themeChoice: .replace(with: "theme:first-target")
        )
        try document.deleteRecord(
            second,
            operationID: "second-theme-delete",
            version: EditVersion(timestamp: 2, replicaID: "phone", operationID: "second-theme-delete"),
            themeChoice: .replace(with: "theme:second-target")
        )

        XCTAssertEqual(document.themeDeletionChoice(for: first.scope), .replace(with: "theme:first-target"))
        XCTAssertEqual(document.themeDeletionChoice(for: second.scope), .replace(with: "theme:second-target"))
    }

    private func catalogMutation(
        operationID: String,
        themeID: String,
        name: String,
        baseRevision: Int = 0,
        catalogVersion: Int? = nil
    ) -> PreferenceSyncStudyCatalogMutation {
        PreferenceSyncStudyCatalogMutation(
            operationID: operationID,
            baseRevision: baseRevision,
            themeID: themeID,
            incarnation: "inc-\(themeID)",
            requestedName: name,
            appearance: [:],
            isDeleted: false,
            replacement: nil,
            catalogVersion: catalogVersion
        )
    }

    func testOutOfOrderAndDuplicateEditsUseFieldVersionRatherThanDeliveryOrder() throws {
        let key = field("global", "global", "brightness")
        let older = edit("operation-old", key, .number(0.2), timestamp: 10, replica: "phone")
        let newer = edit("operation-new", key, .number(0.8), timestamp: 20, replica: "mac")
        var document = SyncDocument(configurationID: "cloud-main")

        try document.apply(newer)
        try document.apply(older)
        try document.apply(newer)

        XCTAssertEqual(document.value(for: key), .number(0.8))
        XCTAssertThrowsError(try document.apply(edit(
            "operation-new",
            key,
            .number(0.9),
            timestamp: 21,
            replica: "mac"
        ))) { error in
            XCTAssertEqual(error as? PreferenceSyncStudyError, .operationIDReused)
        }
    }

    func testClockBehindEditDoesNotWinAfterHigherTimestampEdit() throws {
        let brightness = field("global", "global", "brightness")
        var document = SyncDocument(configurationID: "cloud-main")
        try document.apply(edit("clock-a-edit", brightness, .number(0.8), timestamp: 100, replica: "clock-a"))
        try document.apply(edit("clock-b-edit", brightness, .number(0.3), timestamp: 90, replica: "clock-b"))

        XCTAssertEqual(document.value(for: brightness), .number(0.8))
    }

    func testTiedVersionsHaveStableOrderingAndInheritanceLeavesOtherFieldsUntouched() throws {
        let brightness = field("global", "global", "brightness")
        let contrast = field("global", "global", "contrast")
        var left = SyncDocument(configurationID: "cloud-main")
        var right = SyncDocument(configurationID: "cloud-main")
        try left.apply(edit("phone-edit", brightness, .number(0.3), timestamp: 40, replica: "phone"))
        try right.apply(edit("mac-edit", brightness, .number(0.7), timestamp: 40, replica: "mac"))
        try left.apply(edit("contrast-value", contrast, .number(1.2), timestamp: 41, replica: "phone"))
        try right.apply(SyncEdit(
            operationID: "contrast-inherit",
            key: contrast,
            value: .inherit,
            version: EditVersion(timestamp: 42, replicaID: "mac", operationID: "contrast-inherit")
        ))

        let leftFirst = try right.merged(into: left, configurationID: "cloud-main")
        let rightFirst = try left.merged(into: right, configurationID: "cloud-main")

        XCTAssertEqual(leftFirst.value(for: brightness), .number(0.3))
        XCTAssertEqual(rightFirst.value(for: brightness), .number(0.3))
        XCTAssertNil(leftFirst.value(for: contrast))
        XCTAssertNil(rightFirst.value(for: contrast))
    }

    func testDeletedIncarnationRejectsLateEditsButAllowsExplicitRecreation() throws {
        let oldRecord = SyncRecordIdentity(scope: siteScope("example.com"), incarnation: "rule-v1")
        let oldField = SyncFieldKey(record: oldRecord, field: "activation")
        var document = SyncDocument(configurationID: "cloud-main")
        try document.apply(edit("rule-edit", oldField, .string("off"), timestamp: 10, replica: "phone"))
        try document.deleteRecord(
            oldRecord,
            operationID: "rule-delete",
            version: EditVersion(timestamp: 11, replicaID: "phone", operationID: "rule-delete")
        )

        XCTAssertTrue(document.isDeleted(oldRecord))
        let unrelatedField = field("global", "global", "brightness")
        XCTAssertThrowsError(try document.apply(edit(
            "rule-delete",
            unrelatedField,
            .number(0.2),
            timestamp: 12,
            replica: "phone"
        ))) { error in
            XCTAssertEqual(error as? PreferenceSyncStudyError, .operationIDReused)
        }
        XCTAssertNil(document.value(for: oldField))
        XCTAssertThrowsError(try document.apply(edit(
            "late-rule-edit",
            oldField,
            .string("on"),
            timestamp: 99,
            replica: "mac"
        ))) { error in
            XCTAssertEqual(error as? PreferenceSyncStudyError, .deletedRecord)
        }

        let recreatedRecord = SyncRecordIdentity(scope: oldRecord.scope, incarnation: "rule-v2")
        let recreatedField = SyncFieldKey(record: recreatedRecord, field: "activation")
        try document.apply(edit("recreated-rule-edit", recreatedField, .string("on"), timestamp: 12, replica: "phone"))
        XCTAssertFalse(document.isDeleted(recreatedRecord))
        XCTAssertEqual(document.value(for: recreatedField), .string("on"))
    }

    func testDeletionTombstoneWinsOnReconnectAndRetainsReplacementChoice() throws {
        let oldTheme = SyncRecordIdentity(scope: themeScope("night"), incarnation: "night-v1")
        let oldAccent = SyncFieldKey(record: oldTheme, field: "link")
        let unrelated = field("global", "global", "brightness")
        var deletedCopy = SyncDocument(configurationID: "cloud-main")
        try deletedCopy.deleteRecord(
            oldTheme,
            operationID: "theme-delete",
            version: EditVersion(timestamp: 11, replicaID: "phone", operationID: "theme-delete"),
            themeChoice: .replace(with: "theme:day")
        )
        var offlineCopy = SyncDocument(configurationID: "device-local")
        try offlineCopy.apply(edit(
            "offline-theme-edit",
            oldAccent,
            .string("purple"),
            timestamp: 999,
            replica: "offline-mac"
        ))
        try offlineCopy.apply(edit(
            "offline-brightness",
            unrelated,
            .number(0.65),
            timestamp: 12,
            replica: "offline-mac"
        ))

        let merged = try offlineCopy.merged(into: deletedCopy, configurationID: "cloud-main")

        XCTAssertTrue(merged.isDeleted(oldTheme))
        XCTAssertNil(merged.value(for: oldAccent))
        XCTAssertEqual(merged.value(for: unrelated), .number(0.65))
        XCTAssertEqual(merged.themeDeletionChoice(for: oldTheme.scope), .replace(with: "theme:day"))
    }

    func testMergedThemeReferencesResolveDeletedThemeForGlobalAndSiteRules() throws {
        let deletedTheme = SyncRecordIdentity(scope: themeScope("old"), incarnation: "old-v1")
        let replacementTheme = SyncRecordIdentity(scope: themeScope("current"), incarnation: "current-v1")
        let globalReference = field("global", "global", "theme")
        let siteReference = field(siteScope("example.com"), "rule-v1", "theme")
        var local = SyncDocument(configurationID: "device-local")
        try local.apply(edit(
            "global-old-theme",
            globalReference,
            .string("theme:old"),
            timestamp: 10,
            replica: "phone"
        ))
        try local.apply(edit("site-old-theme", siteReference, .string("theme:old"), timestamp: 11, replica: "phone"))

        var cloud = SyncDocument(configurationID: "cloud-main")
        try cloud.apply(edit(
            "replacement-background",
            SyncFieldKey(record: replacementTheme, field: "background"),
            .string("#102030"),
            timestamp: 12,
            replica: "mac"
        ))
        try cloud.deleteRecord(
            deletedTheme,
            operationID: "delete-old-theme",
            version: EditVersion(timestamp: 13, replicaID: "mac", operationID: "delete-old-theme"),
            themeChoice: .replace(with: "theme:current")
        )

        let merged = try cloud.merged(into: local, configurationID: "cloud-main")

        XCTAssertEqual(merged.value(for: globalReference), .string("theme:current"))
        XCTAssertEqual(merged.value(for: siteReference), .string("theme:current"))
    }

    func testThemeReferenceResolutionUsesExactUnicodeIdentifiers() throws {
        let firstThemeID = "\u{1E0A}\u{0323}"
        let secondThemeID = "D\u{0323}\u{0307}"
        let deletedTheme = SyncRecordIdentity(scope: themeScope(firstThemeID), incarnation: "first-v1")
        let availableTheme = SyncRecordIdentity(scope: themeScope(secondThemeID), incarnation: "second-v1")
        let globalReference = field("global", "global", "theme")
        var local = SyncDocument(configurationID: "phone")
        try local.apply(edit(
            "global-unicode-theme",
            globalReference,
            .string("theme:\(firstThemeID)"),
            timestamp: 1,
            replica: "phone"
        ))

        var cloud = SyncDocument(configurationID: "cloud-main")
        try cloud.apply(edit(
            "second-unicode-theme-background",
            SyncFieldKey(record: availableTheme, field: "background"),
            .string("#102030"),
            timestamp: 2,
            replica: "mac"
        ))
        try cloud.deleteRecord(
            deletedTheme,
            operationID: "delete-first-unicode-theme",
            version: EditVersion(timestamp: 3, replicaID: "mac", operationID: "delete-first-unicode-theme"),
            themeChoice: .replace(with: "theme:\(secondThemeID)")
        )

        let merged = try cloud.merged(into: local, configurationID: "cloud-main")
        guard case let .string(resolvedValue)? = merged.value(for: globalReference) else {
            XCTFail("Expected the replacement theme identifier")
            return
        }

        XCTAssertEqual(Array(resolvedValue.utf8), Array("theme:\(secondThemeID)".utf8))
    }

    func testMergedThemeReferencesUseGlobalAndSiteFallbacksWhenReplacementIsMissing() throws {
        let deletedTheme = SyncRecordIdentity(scope: themeScope("old"), incarnation: "old-v1")
        let globalReference = field("global", "global", "theme")
        let siteReference = field(siteScope("example.com"), "rule-v1", "theme")
        var local = SyncDocument(configurationID: "device-local")
        try local.apply(edit(
            "global-old-theme",
            globalReference,
            .string("theme:old"),
            timestamp: 10,
            replica: "phone"
        ))
        try local.apply(edit("site-old-theme", siteReference, .string("theme:old"), timestamp: 11, replica: "phone"))

        var cloud = SyncDocument(configurationID: "cloud-main")
        try cloud.deleteRecord(
            deletedTheme,
            operationID: "delete-old-theme",
            version: EditVersion(timestamp: 12, replicaID: "mac", operationID: "delete-old-theme"),
            themeChoice: .replace(with: "theme:missing")
        )

        let merged = try cloud.merged(into: local, configurationID: "cloud-main")

        XCTAssertEqual(merged.value(for: globalReference), .string("graphite"))
        XCTAssertNil(merged.value(for: siteReference))
    }

    func testThemeReplacementChainUsesSavedChoiceAndFallsBackOnMissingOrCyclicTargets() {
        let chain = ThemeReferenceResolver(choices: [
            ThemeReferenceID("theme:old"): .replace(with: "theme:middle"),
            ThemeReferenceID("theme:middle"): .replace(with: "theme:current"),
        ])
        XCTAssertEqual(
            chain.resolve(
                ThemeReferenceID("theme:old"),
                available: [ThemeReferenceID("theme:current")],
                fallback: .inherit
            ),
            .theme("theme:current")
        )

        let missing = ThemeReferenceResolver(choices: [
            ThemeReferenceID("theme:old"): .replace(with: "theme:missing"),
        ])
        XCTAssertEqual(missing.resolve(ThemeReferenceID("theme:old"), available: [], fallback: .inherit), .inherit)

        let cycle = ThemeReferenceResolver(choices: [
            ThemeReferenceID("theme:a"): .replace(with: "theme:b"),
            ThemeReferenceID("theme:b"): .replace(with: "theme:a"),
        ])
        XCTAssertEqual(
            cycle.resolve(ThemeReferenceID("theme:a"), available: [], fallback: .builtIn("theme:system")),
            .builtIn("theme:system")
        )
    }

    func testThemeReplacementChainEndingInInheritanceUsesScopeFallbackAndKeepsOverrides() throws {
        let oldTheme = SyncRecordIdentity(scope: themeScope("old"), incarnation: "old-v1")
        let middleTheme = SyncRecordIdentity(scope: themeScope("middle"), incarnation: "middle-v1")
        let globalReference = field("global", "global", "theme")
        let siteReference = field(siteScope("example.com"), "rule-v1", "theme")
        let siteBrightness = field(siteScope("example.com"), "rule-v1", "brightness")
        var local = SyncDocument(configurationID: "device-local")
        try local.apply(edit("global-old-theme", globalReference, .string("theme:old"), timestamp: 1, replica: "phone"))
        try local.apply(edit("site-old-theme", siteReference, .string("theme:old"), timestamp: 2, replica: "phone"))
        try local.apply(edit("site-brightness", siteBrightness, .number(0.65), timestamp: 3, replica: "phone"))

        var cloud = SyncDocument(configurationID: "cloud-main")
        try cloud.deleteRecord(
            oldTheme,
            operationID: "delete-old-theme",
            version: EditVersion(timestamp: 4, replicaID: "mac", operationID: "delete-old-theme"),
            themeChoice: .replace(with: "theme:middle")
        )
        try cloud.deleteRecord(
            middleTheme,
            operationID: "delete-middle-theme",
            version: EditVersion(timestamp: 5, replicaID: "mac", operationID: "delete-middle-theme"),
            themeChoice: .inherit
        )

        let merged = try cloud.merged(into: local, configurationID: "cloud-main")

        XCTAssertTrue(merged.isDeleted(oldTheme))
        XCTAssertTrue(merged.isDeleted(middleTheme))
        XCTAssertEqual(merged.value(for: globalReference), .string("graphite"))
        XCTAssertNil(merged.value(for: siteReference))
        XCTAssertEqual(merged.value(for: siteBrightness), .number(0.65))
    }

    func testSyncBoundaryIncludesSharedPreferencesAndRejectsDeviceOrTransientState() throws {
        let globalBrightness = field("global", "global", "brightness")
        let themeBackground = field(themeScope("night"), "night-v1", "background")
        let siteActivation = field(siteScope("example.com"), "rule-v1", "activation")
        let shared: [(SyncFieldKey, PreferenceValue)] = [
            (globalBrightness, .number(0.8)),
            (themeBackground, .string("#111111")),
            (siteActivation, .string("follow-system")),
        ]
        var document = SyncDocument(configurationID: "cloud-main")
        for (index, pair) in shared.enumerated() {
            let (key, value) = pair
            XCTAssertTrue(isSynchronizable(key))
            try document.apply(edit("shared-\(index)", key, value, timestamp: Int64(index + 1), replica: "phone"))
            XCTAssertEqual(document.value(for: key), value)
        }

        let deviceActivation = field("device:mac", "device-v1", "activation")
        let devicePause = field("device:mac", "device-v1", "paused")
        let preview = field("preview:unsaved", "preview-v1", "brightness")
        let tabOverride = field("tab:active", "tab-v1", "theme")
        let browsingHistory = field("history", "history-v1", "address")
        let localOnly: [(SyncFieldKey, PreferenceValue)] = [
            (deviceActivation, .string("schedule")),
            (devicePause, .bool(true)),
            (preview, .number(0.5)),
            (tabOverride, .string("theme:night")),
            (browsingHistory, .string("example.com")),
        ]
        for (index, pair) in localOnly.enumerated() {
            let (key, value) = pair
            XCTAssertFalse(isSynchronizable(key))
            XCTAssertThrowsError(try document.apply(
                edit("local-only-\(index)", key, value, timestamp: 20, replica: "phone")
            )) { error in
                XCTAssertEqual(error as? PreferenceSyncStudyError, .nonSynchronizableRecord)
            }
            XCTAssertNil(document.value(for: key))
        }

        XCTAssertThrowsError(try document.deleteRecord(
            deviceActivation.record,
            operationID: "device-delete",
            version: EditVersion(timestamp: 30, replicaID: "phone", operationID: "device-delete")
        )) { error in
            XCTAssertEqual(error as? PreferenceSyncStudyError, .nonSynchronizableRecord)
        }
    }

    func testSyncBoundaryRejectsRecordsWithoutIncarnations() throws {
        let emptyIncarnation = SyncRecordIdentity(scope: siteScope("example.com"), incarnation: "")
        let key = SyncFieldKey(record: emptyIncarnation, field: "activation")
        var document = SyncDocument(configurationID: "cloud-main")

        XCTAssertFalse(isSynchronizable(key))
        XCTAssertThrowsError(try document.apply(edit(
            "missing-incarnation-edit",
            key,
            .string("off"),
            timestamp: 1,
            replica: "phone"
        ))) { error in
            XCTAssertEqual(error as? PreferenceSyncStudyError, .nonSynchronizableRecord)
        }
        XCTAssertThrowsError(try document.deleteRecord(
            emptyIncarnation,
            operationID: "missing-incarnation-delete",
            version: EditVersion(timestamp: 2, replicaID: "phone", operationID: "missing-incarnation-delete")
        )) { error in
            XCTAssertEqual(error as? PreferenceSyncStudyError, .nonSynchronizableRecord)
        }
    }

    func testSyncBoundaryRejectsMalformedSiteIdentityAndInvalidFieldValue() throws {
        let invalidSite = field("site:example.com", "rule-v1", "activation")
        let canonicalSite = field(siteScope("example.com"), "rule-v1", "activation")
        let brightness = field("global", "global", "brightness")
        var document = SyncDocument(configurationID: "cloud-main")

        XCTAssertThrowsError(try document.apply(edit(
            "noncanonical-site-edit",
            invalidSite,
            .string("off"),
            timestamp: 1,
            replica: "phone"
        ))) { error in
            XCTAssertEqual(error as? PreferenceSyncStudyError, .nonSynchronizableRecord)
        }
        XCTAssertNil(document.value(for: invalidSite))

        XCTAssertThrowsError(try document.apply(edit(
            "invalid-brightness-edit",
            brightness,
            .string("0.8"),
            timestamp: 2,
            replica: "phone"
        ))) { error in
            XCTAssertEqual(error as? PreferenceSyncStudyError, .invalidOperation)
        }
        XCTAssertNil(document.value(for: brightness))

        try document.apply(edit(
            "canonical-site-edit",
            canonicalSite,
            .string("follow-system"),
            timestamp: 3,
            replica: "phone"
        ))
        XCTAssertEqual(document.value(for: canonicalSite), .string("follow-system"))
    }

    func testBuiltInThemeScopesCannotProduceSynchronizationRecords() throws {
        var document = SyncDocument(configurationID: "cloud-main")

        for identifier in ["graphite", "ocean"] {
            let scope = try PreferenceScope(kind: .theme, themeID: identifier)
            let scopeIdentity = themeScope(identifier)
            let key = field(scopeIdentity, "built-in-v1", "background")

            XCTAssertNil(PreferenceSyncFieldPolicy.synchronizationIdentity(for: scope))
            XCTAssertThrowsError(try document.apply(edit(
                "built-in-\(identifier)",
                key,
                .string("#111111"),
                timestamp: 1,
                replica: "phone"
            ))) { error in
                XCTAssertEqual(error as? PreferenceSyncStudyError, .nonSynchronizableRecord)
            }
            XCTAssertNil(document.value(for: key))
        }
    }

    func testUnicodeThemeIdentifiersRemainDistinctInSynchronizationRecords() throws {
        let composed = try PreferenceScope(kind: .theme, themeID: "\u{1E0A}\u{0323}")
        let decomposed = try PreferenceScope(kind: .theme, themeID: "D\u{0323}\u{0307}")
        let composedIdentity = try XCTUnwrap(
            PreferenceSyncFieldPolicy.synchronizationIdentity(for: composed)
        )
        let decomposedIdentity = try XCTUnwrap(
            PreferenceSyncFieldPolicy.synchronizationIdentity(for: decomposed)
        )
        let composedKey = field(composedIdentity, "theme-v1", "background")
        let decomposedKey = field(decomposedIdentity, "theme-v1", "background")
        var document = SyncDocument(configurationID: "cloud-main")

        XCTAssertEqual(composed.themeID?.utf8.count, decomposed.themeID?.utf8.count)
        XCTAssertEqual(composed.themeID, decomposed.themeID)
        XCTAssertNotEqual(Array(composedIdentity.utf8), Array(decomposedIdentity.utf8))
        XCTAssertNotEqual(composedKey.record, decomposedKey.record)

        try document.apply(edit(
            "composed-theme-background",
            composedKey,
            .string("#112233"),
            timestamp: 1,
            replica: "phone"
        ))
        try document.apply(edit(
            "decomposed-theme-background",
            decomposedKey,
            .string("#445566"),
            timestamp: 2,
            replica: "phone"
        ))

        XCTAssertEqual(document.value(for: composedKey), .string("#112233"))
        XCTAssertEqual(document.value(for: decomposedKey), .string("#445566"))
    }

    func testDomainSynchronizationRequiresAnExactResolverVerdict() throws {
        let publicSuffix = try PreferenceScope(kind: .domain, host: "co.uk", psl: "tldts-7.6.4")
        let verifiedDomain = try PreferenceScope(kind: .domain, host: "example.co.uk", psl: "tldts-7.6.4")
        let dottedDomain = try PreferenceScope(kind: .domain, host: "example.co.uk.", psl: "tldts-7.6.4")
        let publicSuffixIdentity = try XCTUnwrap(
            PreferenceSyncFieldPolicy.synchronizationIdentity(for: publicSuffix)
        )
        let verifiedIdentity = try XCTUnwrap(
            PreferenceSyncFieldPolicy.synchronizationIdentity(for: verifiedDomain)
        )
        let dottedIdentity = try XCTUnwrap(
            PreferenceSyncFieldPolicy.synchronizationIdentity(for: dottedDomain)
        )
        let publicSuffixKey = field(publicSuffixIdentity, "rule-v1", "activation")
        let verifiedKey = field(verifiedIdentity, "rule-v1", "activation")
        let dottedKey = field(dottedIdentity, "rule-v1", "activation")
        var document = SyncDocument(configurationID: "cloud-main", verifiedDomains: [verifiedDomain])

        XCTAssertThrowsError(try document.apply(edit(
            "public-suffix-edit",
            publicSuffixKey,
            .string("off"),
            timestamp: 1,
            replica: "phone"
        ))) { error in
            XCTAssertEqual(error as? PreferenceSyncStudyError, .nonSynchronizableRecord)
        }
        XCTAssertThrowsError(try document.deleteRecord(
            publicSuffixKey.record,
            operationID: "public-suffix-delete",
            version: EditVersion(timestamp: 2, replicaID: "phone", operationID: "public-suffix-delete")
        )) { error in
            XCTAssertEqual(error as? PreferenceSyncStudyError, .nonSynchronizableRecord)
        }

        try document.apply(edit(
            "verified-domain-edit",
            verifiedKey,
            .string("follow-system"),
            timestamp: 3,
            replica: "phone"
        ))
        XCTAssertEqual(document.value(for: verifiedKey), .string("follow-system"))

        var remote = SyncDocument(configurationID: "cloud-main", verifiedDomains: [verifiedDomain])
        try remote.apply(edit(
            "remote-verified-domain-edit",
            verifiedKey,
            .string("off"),
            timestamp: 5,
            replica: "mac"
        ))
        let globalBrightness = field("global", "global", "brightness")
        try remote.apply(edit(
            "remote-global-brightness",
            globalBrightness,
            .number(0.7),
            timestamp: 6,
            replica: "mac"
        ))
        let unverifiedReceiver = SyncDocument(configurationID: "phone")
        let unverifiedMerge = try remote.merged(
            into: unverifiedReceiver,
            configurationID: "cloud-main"
        )
        XCTAssertNil(unverifiedMerge.value(for: verifiedKey))
        XCTAssertEqual(unverifiedMerge.value(for: globalBrightness), .number(0.7))
        XCTAssertEqual(remote.value(for: verifiedKey), .string("off"))

        let verifiedReceiver = SyncDocument(configurationID: "phone", verifiedDomains: [verifiedDomain])
        let merged = try remote.merged(into: verifiedReceiver, configurationID: "cloud-main")
        XCTAssertEqual(merged.value(for: verifiedKey), .string("off"))

        XCTAssertThrowsError(try document.apply(edit(
            "unverified-dot-variant-edit",
            dottedKey,
            .string("off"),
            timestamp: 4,
            replica: "phone"
        ))) { error in
            XCTAssertEqual(error as? PreferenceSyncStudyError, .nonSynchronizableRecord)
        }
    }

    func testUnverifiedDomainTombstoneDoesNotBlockOtherFields() throws {
        let domain = try PreferenceScope(kind: .domain, host: "example.com", psl: "tldts-7.6.4")
        let domainIdentity = try XCTUnwrap(PreferenceSyncFieldPolicy.synchronizationIdentity(for: domain))
        let domainKey = field(domainIdentity, "rule-v1", "activation")
        let globalBrightness = field("global", "global", "brightness")
        var source = SyncDocument(configurationID: "cloud-main", verifiedDomains: [domain])
        try source.apply(edit(
            "domain-activation",
            domainKey,
            .string("off"),
            timestamp: 1,
            replica: "mac"
        ))
        try source.apply(edit(
            "global-brightness",
            globalBrightness,
            .number(0.7),
            timestamp: 2,
            replica: "mac"
        ))
        try source.deleteRecord(
            domainKey.record,
            operationID: "domain-delete",
            version: EditVersion(timestamp: 3, replicaID: "mac", operationID: "domain-delete")
        )

        let unverifiedReceiver = SyncDocument(configurationID: "phone")
        let unverifiedMerge = try source.merged(into: unverifiedReceiver, configurationID: "cloud-main")

        XCTAssertFalse(unverifiedMerge.isDeleted(domainKey.record))
        XCTAssertNil(unverifiedMerge.value(for: domainKey))
        XCTAssertEqual(unverifiedMerge.value(for: globalBrightness), .number(0.7))
        XCTAssertTrue(source.isDeleted(domainKey.record))

        let verifiedReceiver = SyncDocument(configurationID: "phone", verifiedDomains: [domain])
        let verifiedMerge = try source.merged(into: verifiedReceiver, configurationID: "cloud-main")
        XCTAssertTrue(verifiedMerge.isDeleted(domainKey.record))
        XCTAssertEqual(verifiedMerge.value(for: globalBrightness), .number(0.7))
    }

    func testMergePreservesReceiverDomainTombstoneWithoutResolverVerdict() throws {
        let domain = try PreferenceScope(kind: .domain, host: "example.com", psl: "tldts-7.6.4")
        let domainIdentity = try XCTUnwrap(PreferenceSyncFieldPolicy.synchronizationIdentity(for: domain))
        let domainRecord = SyncRecordIdentity(scope: domainIdentity, incarnation: "rule-v1")
        let globalBrightness = field("global", "global", "brightness")
        var verifiedSource = SyncDocument(configurationID: "cloud-main", verifiedDomains: [domain])
        try verifiedSource.apply(edit(
            "global-brightness-before-delete",
            globalBrightness,
            .number(0.7),
            timestamp: 1,
            replica: "mac"
        ))
        try verifiedSource.deleteRecord(
            domainRecord,
            operationID: "domain-delete-before-cloud-merge",
            version: EditVersion(timestamp: 2, replicaID: "mac", operationID: "domain-delete-before-cloud-merge")
        )

        let cloudReplica = try verifiedSource.mergedForCloud(
            into: SyncDocument(configurationID: "cloud-main"),
            configurationID: "cloud-main"
        )
        XCTAssertTrue(cloudReplica.isDeleted(domainRecord))

        let cloudTombstoneReplay = try SyncDocument(configurationID: "empty-source").merged(
            into: cloudReplica,
            configurationID: "cloud-main"
        )
        XCTAssertTrue(cloudTombstoneReplay.isDeleted(domainRecord))
        XCTAssertEqual(cloudTombstoneReplay.value(for: globalBrightness), .number(0.7))

        let verifiedCloudReplica = try verifiedSource.mergedForCloud(
            into: SyncDocument(configurationID: "cloud-main", verifiedDomains: [domain]),
            configurationID: "cloud-main"
        )
        let verifiedMerge = try SyncDocument(configurationID: "empty-source").merged(
            into: verifiedCloudReplica,
            configurationID: "cloud-main"
        )
        XCTAssertTrue(verifiedMerge.isDeleted(domainRecord))
        XCTAssertEqual(verifiedMerge.value(for: globalBrightness), .number(0.7))
    }

    func testMergePreservesReceiverDomainStateAndDefersUnverifiedSourceState() throws {
        let domain = try PreferenceScope(kind: .domain, host: "example.com", psl: "tldts-7.6.4")
        let domainIdentity = try XCTUnwrap(PreferenceSyncFieldPolicy.synchronizationIdentity(for: domain))
        let receiverKey = field(domainIdentity, "receiver-rule-v1", "activation")
        let receiverDeletedRecord = SyncRecordIdentity(scope: domainIdentity, incarnation: "receiver-deleted-v1")
        let sourceKey = field(domainIdentity, "source-rule-v1", "activation")
        let globalBrightness = field("global", "global", "brightness")
        var receiver = SyncDocument(configurationID: "phone")
        try receiver.applyAdmittedRemoteEdit(edit(
            "retained-receiver-domain-edit",
            receiverKey,
            .string("off"),
            timestamp: 1,
            replica: "phone"
        ))
        try receiver.applyAdmittedRemoteDeletion(SyncRecordTombstone(
            record: receiverDeletedRecord,
            operationID: "retained-receiver-domain-delete",
            version: EditVersion(timestamp: 2, replicaID: "phone", operationID: "retained-receiver-domain-delete"),
            themeChoice: nil
        ))

        var source = SyncDocument(configurationID: "cloud-main")
        try source.applyAdmittedRemoteEdit(edit(
            "unverified-source-domain-edit",
            sourceKey,
            .string("on"),
            timestamp: 3,
            replica: "mac"
        ))
        try source.applyAdmittedRemoteEdit(edit(
            "source-global-brightness",
            globalBrightness,
            .number(0.7),
            timestamp: 4,
            replica: "mac"
        ))

        let merged = try source.merged(into: receiver, configurationID: "cloud-main")

        XCTAssertEqual(merged.value(for: receiverKey), .string("off"))
        XCTAssertTrue(merged.isDeleted(receiverDeletedRecord))
        XCTAssertNil(merged.value(for: sourceKey))
        XCTAssertEqual(merged.value(for: globalBrightness), .number(0.7))

        let cloud = try merged.mergedForCloud(
            into: SyncDocument(configurationID: "cloud-main"),
            configurationID: "cloud-main"
        )
        XCTAssertNil(cloud.value(for: receiverKey))
        XCTAssertFalse(cloud.isDeleted(receiverDeletedRecord))
        XCTAssertEqual(cloud.value(for: globalBrightness), .number(0.7))
    }

    func testCloudMergeRejectsUnverifiedLocalDomainOperations() throws {
        let domain = try PreferenceScope(kind: .domain, host: "example.com", psl: "tldts-7.6.4")
        let domainIdentity = try XCTUnwrap(PreferenceSyncFieldPolicy.synchronizationIdentity(for: domain))
        let domainEditKey = field(domainIdentity, "rule-edit-v1", "activation")
        let deletedDomainRecord = SyncRecordIdentity(scope: domainIdentity, incarnation: "rule-delete-v1")
        let globalBrightness = field("global", "global", "brightness")
        var local = SyncDocument(configurationID: "phone")
        try local.applyAdmittedRemoteEdit(edit(
            "unverified-domain-edit",
            domainEditKey,
            .string("off"),
            timestamp: 1,
            replica: "phone"
        ))
        try local.applyAdmittedRemoteDeletion(SyncRecordTombstone(
            record: deletedDomainRecord,
            operationID: "unverified-domain-delete",
            version: EditVersion(timestamp: 2, replicaID: "phone", operationID: "unverified-domain-delete"),
            themeChoice: nil
        ))
        try local.apply(edit(
            "verified-global-edit",
            globalBrightness,
            .number(0.65),
            timestamp: 3,
            replica: "phone"
        ))

        let cloud = try local.mergedForCloud(
            into: SyncDocument(configurationID: "cloud-main"),
            configurationID: "cloud-main"
        )

        XCTAssertNil(cloud.value(for: domainEditKey))
        XCTAssertFalse(cloud.isDeleted(deletedDomainRecord))
        XCTAssertEqual(cloud.value(for: globalBrightness), .number(0.65))
    }

    func testInheritedEditsRequireAFieldOwnedByTheValidatedScope() throws {
        let globalRecord = SyncFieldPolicy.ValidatedRecord(scope: .global)
        let globalActivation = SyncEdit(
            operationID: "global-inherit-activation",
            key: field("global", "global", "activation"),
            value: .inherit,
            version: EditVersion(
                timestamp: 1,
                replicaID: "phone",
                operationID: "global-inherit-activation"
            )
        )
        let savedSiteScope = try PreferenceScope(kind: .host, host: "example.com")
        let siteRecord = SyncFieldPolicy.ValidatedRecord(scope: savedSiteScope)
        let siteActivation = SyncEdit(
            operationID: "site-inherit-activation",
            key: field(siteScope("example.com"), "rule-v1", "activation"),
            value: .inherit,
            version: EditVersion(
                timestamp: 2,
                replicaID: "phone",
                operationID: "site-inherit-activation"
            )
        )

        XCTAssertFalse(SyncFieldPolicy.accepts(globalActivation, in: globalRecord))
        XCTAssertTrue(SyncFieldPolicy.accepts(siteActivation, in: siteRecord))
    }

    private func field(_ scope: String, _ incarnation: String, _ name: String) -> SyncFieldKey {
        SyncFieldKey(record: SyncRecordIdentity(scope: scope, incarnation: incarnation), field: name)
    }

    private func isSynchronizable(_ key: SyncFieldKey) -> Bool {
        guard let record = SyncFieldPolicy.validatedRecord(
            key.record,
            domainAdmission: .receiverVerified([])
        ) else {
            return false
        }

        return SyncFieldPolicy.isSynchronizable(key, in: record)
    }

    private func siteScope(_ host: String) -> String {
        let components = ["host", host, "", ""]
        return "site:" + components.map { "\($0.utf8.count):\($0)" }.joined()
    }

    private func themeScope(_ identifier: String) -> String {
        return "theme:\(identifier.utf8.count):\(identifier)"
    }

    private func edit(
        _ operationID: String,
        _ key: SyncFieldKey,
        _ value: PreferenceValue,
        timestamp: Int64,
        replica: String
    ) -> SyncEdit {
        SyncEdit(
            operationID: operationID,
            key: key,
            value: .set(value),
            version: EditVersion(timestamp: timestamp, replicaID: replica, operationID: operationID)
        )
    }

    private func legacyCatalogMutation(
        _ mutation: PreferenceSyncStudyCatalogMutation
    ) throws -> PreferenceSyncStudyCatalogMutation {
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(mutation)) as? [String: Any]
        )
        object.removeValue(forKey: "catalogVersion")
        object.removeValue(forKey: "isCreation")
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
        return try JSONDecoder().decode(PreferenceSyncStudyCatalogMutation.self, from: data)
    }
}
