import PreferenceStore
import XCTest
@testable import PreferenceSyncStudy

final class SyncDocumentTests: XCTestCase {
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

        let leftFirst = try left.merged(with: right, configurationID: "cloud-main")
        let rightFirst = try right.merged(with: left, configurationID: "cloud-main")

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

        let merged = try deletedCopy.merged(with: offlineCopy, configurationID: "cloud-main")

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

        let merged = try local.merged(with: cloud, configurationID: "cloud-main")

        XCTAssertEqual(merged.value(for: globalReference), .string("theme:current"))
        XCTAssertEqual(merged.value(for: siteReference), .string("theme:current"))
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

        let merged = try local.merged(with: cloud, configurationID: "cloud-main")

        XCTAssertEqual(merged.value(for: globalReference), .string("graphite"))
        XCTAssertNil(merged.value(for: siteReference))
    }

    func testThemeReplacementChainUsesSavedChoiceAndFallsBackOnMissingOrCyclicTargets() {
        let chain = ThemeReferenceResolver(choices: [
            "theme:old": .replace(with: "theme:middle"),
            "theme:middle": .replace(with: "theme:current"),
        ])
        XCTAssertEqual(
            chain.resolve("theme:old", available: ["theme:current"], fallback: .inherit),
            .theme("theme:current")
        )

        let missing = ThemeReferenceResolver(choices: ["theme:old": .replace(with: "theme:missing")])
        XCTAssertEqual(missing.resolve("theme:old", available: [], fallback: .inherit), .inherit)

        let cycle = ThemeReferenceResolver(choices: [
            "theme:a": .replace(with: "theme:b"),
            "theme:b": .replace(with: "theme:a"),
        ])
        XCTAssertEqual(
            cycle.resolve("theme:a", available: [], fallback: .builtIn("theme:system")),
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

        let merged = try local.merged(with: cloud, configurationID: "cloud-main")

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
            XCTAssertTrue(SyncFieldPolicy.isSynchronizable(key))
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
            XCTAssertFalse(SyncFieldPolicy.isSynchronizable(key))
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

        XCTAssertFalse(SyncFieldPolicy.isSynchronizable(key))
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
            let scopeIdentity = "theme:\(identifier.utf8.count):\(identifier)"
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

    private func siteScope(_ host: String) -> String {
        let components = ["host", host, "", ""]
        return "site:" + components.map { "\($0.utf8.count):\($0)" }.joined()
    }

    private func themeScope(_ identifier: String) -> String {
        "theme:\(identifier.utf8.count):\(identifier)"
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
}
