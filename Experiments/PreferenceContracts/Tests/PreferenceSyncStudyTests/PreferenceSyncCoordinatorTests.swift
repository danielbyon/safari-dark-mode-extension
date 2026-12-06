import Foundation
import PreferenceStore
import XCTest
@testable import PreferenceSyncStudy

final class PreferenceSyncCoordinatorTests: XCTestCase {
    func testInitialOptInMergesConflictingAndIndependentFields() throws {
        let brightness = SyncFieldKey(
            record: SyncRecordIdentity(scope: "global", incarnation: "global"),
            field: "brightness"
        )
        let localAccent = SyncFieldKey(
            record: SyncRecordIdentity(scope: themeScope("local"), incarnation: "theme-local-v1"),
            field: "link"
        )
        let cloudContrast = SyncFieldKey(
            record: SyncRecordIdentity(scope: themeScope("cloud"), incarnation: "theme-cloud-v1"),
            field: "contrast"
        )

        var local = SyncDocument(configurationID: "local-device")
        try local.apply(SyncEdit(
            operationID: "phone-brightness",
            key: brightness,
            value: .set(.number(0.72)),
            version: EditVersion(timestamp: 20, replicaID: "phone", operationID: "phone-brightness")
        ))
        try local.apply(SyncEdit(
            operationID: "phone-accent",
            key: localAccent,
            value: .set(.string("teal")),
            version: EditVersion(timestamp: 10, replicaID: "phone", operationID: "phone-accent")
        ))

        var cloud = SyncDocument(configurationID: "cloud-main")
        try cloud.apply(SyncEdit(
            operationID: "mac-brightness",
            key: brightness,
            value: .set(.number(0.35)),
            version: EditVersion(timestamp: 30, replicaID: "mac", operationID: "mac-brightness")
        ))
        try cloud.apply(SyncEdit(
            operationID: "mac-contrast",
            key: cloudContrast,
            value: .set(.number(1.2)),
            version: EditVersion(timestamp: 12, replicaID: "mac", operationID: "mac-contrast")
        ))

        var study = PreferenceSyncStudy(local: local)
        try study.optIn(accountID: "account-a", configurationID: "cloud-main", remote: cloud)

        XCTAssertEqual(study.local.configurationID, "cloud-main")
        XCTAssertEqual(study.remote?.configurationID, "cloud-main")
        XCTAssertEqual(study.local.value(for: brightness), .number(0.35))
        XCTAssertEqual(study.local.value(for: localAccent), .string("teal"))
        XCTAssertEqual(study.local.value(for: cloudContrast), .number(1.2))
        XCTAssertEqual(study.remote?.value(for: brightness), .number(0.35))
        XCTAssertEqual(study.remote?.value(for: localAccent), .string("teal"))
        XCTAssertEqual(study.remote?.value(for: cloudContrast), .number(1.2))
    }

    func testOptInAndReenableKeepResolverVerdictsReplicaLocal() throws {
        let domain = try PreferenceScope(kind: .domain, host: "example.com", psl: "tldts-7.6.4")
        let domainIdentity = try XCTUnwrap(PreferenceSyncFieldPolicy.synchronizationIdentity(for: domain))
        let activation = key(domainIdentity, "rule-v1", "activation")
        let local = SyncDocument(configurationID: "local-device", verifiedDomains: [domain])
        let remote = SyncDocument(configurationID: "cloud-main")
        var study = PreferenceSyncStudy(local: local)

        try study.optIn(accountID: "account-a", configurationID: "cloud-main", remote: remote)

        XCTAssertThrowsError(try study.editRemote(edit(
            "remote-domain-before-disable",
            activation,
            .string("off"),
            1,
            "mac"
        ))) { error in
            XCTAssertEqual(error as? PreferenceSyncStudyError, .nonSynchronizableRecord)
        }

        study.disableSync()
        try study.reenableSync()

        XCTAssertThrowsError(try study.editRemote(edit(
            "remote-domain-after-reenable",
            activation,
            .string("off"),
            2,
            "mac"
        ))) { error in
            XCTAssertEqual(error as? PreferenceSyncStudyError, .nonSynchronizableRecord)
        }
        try study.editLocal(edit("local-domain-edit", activation, .string("follow-system"), 3, "phone"))
        XCTAssertEqual(study.local.value(for: activation), .string("follow-system"))
    }

    func testDisableRetainsBothCopiesAndReenableReconcilesOfflineEdits() throws {
        let brightness = key("global", "global", "brightness")
        let localAccent = key(themeScope("local"), "theme-local-v1", "link")
        let cloudContrast = key(themeScope("cloud"), "theme-cloud-v1", "contrast")
        let localRule = key(siteScope("example.com"), "rule-v1", "activation")

        var local = SyncDocument(configurationID: "local-device")
        try local.apply(edit("phone-brightness", brightness, .number(0.72), 20, "phone"))
        try local.apply(edit("phone-accent", localAccent, .string("teal"), 10, "phone"))

        var cloud = SyncDocument(configurationID: "cloud-main")
        try cloud.apply(edit("mac-brightness", brightness, .number(0.35), 30, "mac"))
        try cloud.apply(edit("mac-contrast", cloudContrast, .number(1.2), 12, "mac"))

        var study = PreferenceSyncStudy(local: local)
        try study.optIn(accountID: "account-a", configurationID: "cloud-main", remote: cloud)
        let originalIdentity = try XCTUnwrap(study.identity)

        study.disableSync()

        XCTAssertEqual(study.state, .disabled(originalIdentity))
        XCTAssertEqual(study.local.value(for: localAccent), .string("teal"))
        XCTAssertEqual(study.remote?.value(for: cloudContrast), .number(1.2))

        try study.editLocal(edit("phone-offline-brightness", brightness, .number(0.8), 40, "phone"))
        try study.editLocal(edit("phone-offline-rule", localRule, .string("off"), 41, "phone"))
        try study.editRemote(edit("mac-offline-contrast", cloudContrast, .number(0.9), 42, "mac"))

        XCTAssertEqual(study.local.value(for: brightness), .number(0.8))
        XCTAssertEqual(study.local.value(for: cloudContrast), .number(1.2))
        XCTAssertNil(study.remote?.value(for: localRule))
        XCTAssertEqual(study.remote?.value(for: cloudContrast), .number(0.9))

        try study.reenableSync()

        XCTAssertEqual(study.state, try .enabled(XCTUnwrap(study.identity)))
        XCTAssertEqual(study.identity?.accountID, "account-a")
        XCTAssertEqual(study.identity?.configurationID, "cloud-main")
        for copy in try [study.local, XCTUnwrap(study.remote)] {
            XCTAssertEqual(copy.value(for: brightness), .number(0.8))
            XCTAssertEqual(copy.value(for: localAccent), .string("teal"))
            XCTAssertEqual(copy.value(for: cloudContrast), .number(0.9))
            XCTAssertEqual(copy.value(for: localRule), .string("off"))
        }
    }

    func testTemporaryUnavailabilityKeepsConfigurationAndBlocksSyncAttempts() throws {
        let savedTheme = key(themeScope("night"), "night-v1", "link")
        let unavailableAppearanceEdit = key("global", "global", "brightness")
        var local = SyncDocument(configurationID: "local-device")
        try local.apply(edit("phone-accent", savedTheme, .string("teal"), 20, "phone"))
        var cloud = SyncDocument(configurationID: "cloud-main")
        try cloud.apply(edit("mac-accent", savedTheme, .string("indigo"), 30, "mac"))

        var study = PreferenceSyncStudy(local: local)
        try study.optIn(accountID: "account-a", configurationID: "cloud-main", remote: cloud)
        let identity = try XCTUnwrap(study.identity)
        study.markServiceUnavailable()

        XCTAssertEqual(study.state, .temporarilyUnavailable(identity))
        XCTAssertEqual(study.identity, identity)
        XCTAssertNotNil(study.remote)
        XCTAssertEqual(study.local.value(for: savedTheme), .string("indigo"))

        try study.editLocal(edit("phone-offline-brightness", unavailableAppearanceEdit, .number(0.5), 40, "phone"))
        XCTAssertEqual(study.local.value(for: unavailableAppearanceEdit), .number(0.5))
        XCTAssertNil(study.remote?.value(for: unavailableAppearanceEdit))
        XCTAssertNil(study.beginSync())
        study.markServiceAvailable()

        XCTAssertEqual(study.state, .enabled(identity))
        XCTAssertNotNil(study.beginSync())
    }

    func testFailedSyncBatchLeavesBothDocumentsUnchanged() throws {
        let brightness = key("global", "global", "brightness")
        let globalPause = key("global", "global", "paused")
        var study = PreferenceSyncStudy(local: SyncDocument(configurationID: "local-device"))
        try study.optIn(
            accountID: "account-a",
            configurationID: "cloud-main",
            remote: SyncDocument(configurationID: "cloud-main")
        )
        let attempt = try XCTUnwrap(study.beginSync())
        let remoteEdits = [
            edit("remote-brightness", brightness, .number(0.8), 40, "mac"),
            edit("remote-pause", globalPause, .bool(true), 41, "mac"),
        ]

        XCTAssertThrowsError(try study.completeSync(attempt, remoteEdits: remoteEdits)) { error in
            XCTAssertEqual(error as? PreferenceSyncStudyError, .nonSynchronizableField)
        }
        XCTAssertNil(study.local.value(for: brightness))
        XCTAssertNil(study.remote?.value(for: brightness))

        XCTAssertTrue(try study.completeSync(attempt, remoteEdits: [remoteEdits[0]]))
        XCTAssertEqual(study.local.value(for: brightness), .number(0.8))
        XCTAssertEqual(study.remote?.value(for: brightness), .number(0.8))
        XCTAssertFalse(try study.completeSync(attempt, remoteEdits: []))
    }

    func testCompletedSyncDefersUnverifiedDomainEditsAndAppliesOtherFields() throws {
        let domain = try PreferenceScope(kind: .domain, host: "example.com", psl: "tldts-7.6.4")
        let domainIdentity = try XCTUnwrap(PreferenceSyncFieldPolicy.synchronizationIdentity(for: domain))
        let domainActivation = key(domainIdentity, "rule-v1", "activation")
        let globalBrightness = key("global", "global", "brightness")
        let local = SyncDocument(configurationID: "local-device")
        let remote = SyncDocument(configurationID: "cloud-main")
        var study = PreferenceSyncStudy(local: local)
        try study.optIn(accountID: "account-a", configurationID: "cloud-main", remote: remote)
        let attempt = try XCTUnwrap(study.beginSync())

        let remoteEdits = [
            edit("remote-domain-activation", domainActivation, .string("off"), 1, "mac"),
            edit("remote-global-brightness", globalBrightness, .number(0.7), 2, "mac"),
        ]
        XCTAssertTrue(try study.completeSync(attempt, remoteEdits: remoteEdits))

        XCTAssertNil(study.local.value(for: domainActivation))
        XCTAssertEqual(study.remote?.value(for: domainActivation), .string("off"))
        XCTAssertEqual(study.local.value(for: globalBrightness), .number(0.7))
        XCTAssertEqual(study.remote?.value(for: globalBrightness), .number(0.7))
    }

    func testCompletedSyncAppliesDomainEditWhenLocalResolverVerifiesScope() throws {
        let domain = try PreferenceScope(kind: .domain, host: "example.com", psl: "tldts-7.6.4")
        let domainIdentity = try XCTUnwrap(PreferenceSyncFieldPolicy.synchronizationIdentity(for: domain))
        let domainActivation = key(domainIdentity, "rule-v1", "activation")
        let local = SyncDocument(configurationID: "local-device", verifiedDomains: [domain])
        let remote = SyncDocument(configurationID: "cloud-main")
        var study = PreferenceSyncStudy(local: local)
        try study.optIn(accountID: "account-a", configurationID: "cloud-main", remote: remote)
        let attempt = try XCTUnwrap(study.beginSync())
        let remoteEdit = edit("remote-domain-activation", domainActivation, .string("off"), 1, "mac")

        XCTAssertTrue(try study.completeSync(attempt, remoteEdits: [remoteEdit]))
        XCTAssertEqual(study.local.value(for: domainActivation), .string("off"))
        XCTAssertEqual(study.remote?.value(for: domainActivation), .string("off"))
    }

    func testCompletedSyncDefersUnverifiedDomainTombstoneAndAppliesOtherFields() throws {
        let domain = try PreferenceScope(kind: .domain, host: "example.com", psl: "tldts-7.6.4")
        let domainIdentity = try XCTUnwrap(PreferenceSyncFieldPolicy.synchronizationIdentity(for: domain))
        let domainRecord = SyncRecordIdentity(scope: domainIdentity, incarnation: "rule-v1")
        let globalBrightness = key("global", "global", "brightness")
        var study = PreferenceSyncStudy(local: SyncDocument(configurationID: "local-device"))
        try study.optIn(
            accountID: "account-a",
            configurationID: "cloud-main",
            remote: SyncDocument(configurationID: "cloud-main")
        )
        let attempt = try XCTUnwrap(study.beginSync())
        let remoteDeletion = SyncRecordTombstone(
            record: domainRecord,
            operationID: "remote-domain-delete",
            version: EditVersion(timestamp: 1, replicaID: "mac", operationID: "remote-domain-delete"),
            themeChoice: nil
        )
        let globalEdit = edit("remote-global-brightness", globalBrightness, .number(0.7), 2, "mac")

        XCTAssertTrue(try study.completeSync(
            attempt,
            remoteEdits: [globalEdit],
            remoteTombstones: [remoteDeletion]
        ))
        XCTAssertTrue(study.remote?.isDeleted(domainRecord) == true)
        XCTAssertFalse(study.local.isDeleted(domainRecord))
        XCTAssertEqual(study.local.value(for: globalBrightness), .number(0.7))

        study.disableSync()
        try study.reenableSync()

        XCTAssertTrue(study.remote?.isDeleted(domainRecord) == true)
        XCTAssertFalse(study.local.isDeleted(domainRecord))
        XCTAssertEqual(study.local.value(for: globalBrightness), .number(0.7))
    }

    func testCompletedSyncAppliesRemoteDomainTombstoneWhenLocalResolverVerifiesScope() throws {
        let domain = try PreferenceScope(kind: .domain, host: "example.com", psl: "tldts-7.6.4")
        let domainIdentity = try XCTUnwrap(PreferenceSyncFieldPolicy.synchronizationIdentity(for: domain))
        let domainActivation = key(domainIdentity, "rule-v1", "activation")
        let globalBrightness = key("global", "global", "brightness")
        var local = SyncDocument(configurationID: "local-device", verifiedDomains: [domain])
        try local.apply(edit("phone-domain-activation", domainActivation, .string("off"), 1, "phone"))
        var study = PreferenceSyncStudy(local: local)
        try study.optIn(
            accountID: "account-a",
            configurationID: "cloud-main",
            remote: SyncDocument(configurationID: "cloud-main")
        )
        let attempt = try XCTUnwrap(study.beginSync())
        let domainRecord = SyncRecordIdentity(scope: domainIdentity, incarnation: "rule-v1")
        let remoteDeletion = SyncRecordTombstone(
            record: domainRecord,
            operationID: "remote-domain-delete",
            version: EditVersion(timestamp: 2, replicaID: "mac", operationID: "remote-domain-delete"),
            themeChoice: nil
        )
        let globalEdit = edit("remote-global-brightness", globalBrightness, .number(0.7), 3, "mac")

        XCTAssertTrue(try study.completeSync(
            attempt,
            remoteEdits: [globalEdit],
            remoteTombstones: [remoteDeletion]
        ))
        XCTAssertTrue(study.local.isDeleted(domainRecord))
        XCTAssertTrue(study.remote?.isDeleted(domainRecord) == true)
        XCTAssertNil(study.local.value(for: domainActivation))
        XCTAssertEqual(study.local.value(for: globalBrightness), .number(0.7))
    }

    func testAccountChangeRejectsStaleCompletionUntilNewConsent() throws {
        let brightness = key("global", "global", "brightness")
        let staleRuleActivation = key(siteScope("old.example"), "rule-v1", "activation")
        var local = SyncDocument(configurationID: "local-device")
        try local.apply(edit("phone-brightness", brightness, .number(0.7), 20, "phone"))
        let remoteA = SyncDocument(configurationID: "cloud-a")

        var study = PreferenceSyncStudy(local: local)
        try study.optIn(accountID: "account-a", configurationID: "cloud-a", remote: remoteA)
        let oldRequest = try XCTUnwrap(study.beginSync())
        let oldAccountResult = edit("remote-old-activation", staleRuleActivation, .string("off"), 50, "mac")

        study.switchAccount(to: "account-b")

        XCTAssertEqual(study.state, .awaitingConsent("account-b"))
        XCTAssertNil(study.identity)
        XCTAssertNil(study.beginSync())
        XCTAssertFalse(try study.completeSync(oldRequest, remoteEdits: [oldAccountResult]))
        XCTAssertNil(study.local.value(for: staleRuleActivation))
        XCTAssertEqual(study.local.value(for: brightness), .number(0.7))

        try study.optIn(
            accountID: "account-b",
            configurationID: "cloud-b",
            remote: SyncDocument(configurationID: "cloud-b")
        )

        XCTAssertEqual(study.identity?.accountID, "account-b")
        XCTAssertEqual(study.identity?.configurationID, "cloud-b")
        XCTAssertNil(study.local.value(for: staleRuleActivation))
    }

    private func key(_ scope: String, _ incarnation: String, _ field: String) -> SyncFieldKey {
        SyncFieldKey(record: SyncRecordIdentity(scope: scope, incarnation: incarnation), field: field)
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
        _ timestamp: Int64,
        _ replicaID: String
    ) -> SyncEdit {
        SyncEdit(
            operationID: operationID,
            key: key,
            value: .set(value),
            version: EditVersion(timestamp: timestamp, replicaID: replicaID, operationID: operationID)
        )
    }
}
