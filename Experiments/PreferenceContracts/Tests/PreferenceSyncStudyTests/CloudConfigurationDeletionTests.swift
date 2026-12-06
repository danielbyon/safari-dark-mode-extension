import PreferenceStore
import XCTest
@testable import PreferenceSyncStudy

final class CloudConfigurationDeletionTests: XCTestCase {
    func testUncertainDeletionRetryCannotTargetARecreatedConfiguration() throws {
        let old = CloudConfigurationIdentity(accountID: "account-a", id: "configuration-a", generation: 1)
        let new = CloudConfigurationIdentity(accountID: "account-a", id: "configuration-b", generation: 1)
        var study = CloudConfigurationDeletionStudy(
            configuration: old,
            localPreferences: ["theme": .string("midnight")]
        )

        let first = try study.requestDeletion(operationID: "delete-a", zoneIDs: ["preferences", "metadata"])
        XCTAssertTrue(study.recordDeletionOutcome(.uncertain, for: first))
        XCTAssertEqual(study.status(for: old), .uncertain(first))
        XCTAssertNil(study.currentConfiguration)
        XCTAssertEqual(study.localPreferences["theme"], .string("midnight"))

        try study.createConfiguration(new)
        let retry = try XCTUnwrap(study.retryDeletion(for: old))

        XCTAssertEqual(retry.target, old)
        XCTAssertEqual(retry.operationID, "delete-a")
        XCTAssertEqual(retry.attempt, 2)
        XCTAssertEqual(retry.zoneIDs, ["preferences", "metadata"])
        XCTAssertEqual(study.currentConfiguration, new)
        XCTAssertFalse(study.recordDeletionOutcome(.confirmed, for: first))
        XCTAssertEqual(study.status(for: old), .pending(retry))
        XCTAssertTrue(study.recordDeletionOutcome(.confirmed, for: retry))
        XCTAssertEqual(study.status(for: old), .confirmed(retry))
        XCTAssertEqual(study.currentConfiguration, new)
        XCTAssertFalse(study.recordDeletionOutcome(.confirmed, for: retry))
    }

    func testPartialDeletionFailureRemainsUnconfirmedAndRetriesOnlyFailedZones() throws {
        let identity = CloudConfigurationIdentity(accountID: "account-a", id: "configuration-a", generation: 1)
        var study = CloudConfigurationDeletionStudy(configuration: identity, localPreferences: [:])
        let request = try study.requestDeletion(
            operationID: "delete-a",
            zoneIDs: ["preferences", "metadata"]
        )

        XCTAssertTrue(study.recordDeletionOutcome(
            .partialFailure(successfulZoneIDs: ["preferences"], failedZoneIDs: ["metadata"]),
            for: request
        ))
        XCTAssertEqual(study.status(for: identity), .partialFailure(request, failedZoneIDs: ["metadata"]))
        XCTAssertNil(study.currentConfiguration)

        let retry = try XCTUnwrap(study.retryDeletion(for: identity))
        XCTAssertEqual(retry.target, identity)
        XCTAssertEqual(retry.operationID, request.operationID)
        XCTAssertEqual(retry.attempt, 2)
        XCTAssertEqual(retry.zoneIDs, ["metadata"])
    }

    func testIncompletePerZoneResultsCannotConfirmWholeConfigurationDeletion() throws {
        let identity = CloudConfigurationIdentity(accountID: "account-a", id: "configuration-a", generation: 1)
        var study = CloudConfigurationDeletionStudy(configuration: identity, localPreferences: [:])
        let request = try study.requestDeletion(
            operationID: "delete-a",
            zoneIDs: ["preferences", "metadata"]
        )

        XCTAssertFalse(study.recordDeletionOutcome(
            .partialFailure(successfulZoneIDs: ["preferences"], failedZoneIDs: []),
            for: request
        ))
        XCTAssertEqual(study.status(for: identity), .pending(request))
        XCTAssertNil(study.currentConfiguration)
    }

    func testDefinitiveFailureRemainsVisibleUntilAnExplicitRetry() throws {
        let identity = CloudConfigurationIdentity(accountID: "account-a", id: "configuration-a", generation: 1)
        var study = CloudConfigurationDeletionStudy(configuration: identity, localPreferences: [:])
        let request = try study.requestDeletion(operationID: "delete-a", zoneIDs: ["preferences"])

        XCTAssertTrue(study.recordDeletionOutcome(.failed("service unavailable"), for: request))
        XCTAssertEqual(study.status(for: identity), .failed(request, reason: "service unavailable"))
        XCTAssertNil(study.currentConfiguration)

        let retry = try XCTUnwrap(study.retryDeletion(for: identity))
        XCTAssertEqual(retry.target, identity)
        XCTAssertEqual(retry.operationID, request.operationID)
        XCTAssertEqual(retry.attempt, 2)
        XCTAssertEqual(study.status(for: identity), .pending(retry))
    }

    func testDeletionFencesPendingAndInFlightUploadsWithoutRemovingLocalPreferences() throws {
        let identity = CloudConfigurationIdentity(accountID: "account-a", id: "configuration-a", generation: 1)
        var study = CloudConfigurationDeletionStudy(
            configuration: identity,
            localPreferences: ["site:example.com": .string("dark")]
        )
        let operation = CloudSyncOperation(
            operationID: "upload-a",
            configuration: identity,
            payload: "theme=midnight"
        )
        XCTAssertTrue(study.queueUpload(operation))
        let inFlight = try XCTUnwrap(study.beginUpload(operationID: operation.operationID))

        _ = try study.requestDeletion(operationID: "delete-a", zoneIDs: ["preferences"])

        XCTAssertNil(study.beginUpload(operationID: operation.operationID))
        XCTAssertFalse(study.completeUpload(inFlight))
        XCTAssertEqual(study.localPreferences["site:example.com"], .string("dark"))
        XCTAssertEqual(study.status(for: identity), try .pending(XCTUnwrap(study.deletionRequest(for: identity))))
    }

    func testOfflineReplicaKeepsLocalEditsAndRejectsDeletedConfigurationOperations() throws {
        let old = CloudConfigurationIdentity(accountID: "account-a", id: "configuration-a", generation: 1)
        let new = CloudConfigurationIdentity(accountID: "account-a", id: "configuration-b", generation: 1)
        var owner = CloudConfigurationDeletionStudy(
            configuration: old,
            localPreferences: ["site:offline.example": .string("sepia")]
        )
        var offlineReplica = CloudConfigurationDeletionStudy(
            configuration: old,
            localPreferences: ["site:offline.example": .string("sepia")]
        )
        let delete = try owner.requestDeletion(operationID: "delete-a", zoneIDs: ["preferences"])
        XCTAssertTrue(owner.recordDeletionOutcome(.confirmed, for: delete))

        offlineReplica.editLocalPreference("site:offline.example", value: .string("night"))
        let stale = CloudSyncOperation(
            operationID: "offline-edit",
            configuration: old,
            payload: "site=offline.example"
        )

        XCTAssertTrue(offlineReplica.queueUpload(stale))
        XCTAssertTrue(offlineReplica.observeRemoteDeletion(old, operationID: "delete-a"))
        XCTAssertNil(offlineReplica.currentConfiguration)
        XCTAssertEqual(offlineReplica.localPreferences["site:offline.example"], .string("night"))
        XCTAssertFalse(offlineReplica.beginUpload(operationID: stale.operationID) != nil)
        XCTAssertFalse(offlineReplica.queueUpload(stale))

        try offlineReplica.createConfiguration(new)
        XCTAssertEqual(offlineReplica.currentConfiguration, new)
        XCTAssertFalse(offlineReplica.queueUpload(stale))
        XCTAssertTrue(offlineReplica.queueUpload(CloudSyncOperation(
            operationID: "new-edit",
            configuration: new,
            payload: "new-configuration-edit"
        )))
    }

    func testEarlierGenerationDeletionFencesActiveGenerationAndAllowsExplicitRecreation() throws {
        let active = CloudConfigurationIdentity(accountID: "account-a", id: "configuration-a", generation: 2)
        let older = CloudConfigurationIdentity(accountID: "account-a", id: "configuration-a", generation: 1)
        let recreated = CloudConfigurationIdentity(accountID: "account-a", id: "configuration-b", generation: 1)
        var replica = CloudConfigurationDeletionStudy(
            configuration: active,
            localPreferences: ["site:example.com": .string("dark")]
        )
        let activeUpload = CloudSyncOperation(
            operationID: "active-generation-upload",
            configuration: active,
            payload: "brightness=0.8"
        )
        XCTAssertTrue(replica.queueUpload(activeUpload))
        let inFlight = try XCTUnwrap(replica.beginUpload(operationID: activeUpload.operationID))

        XCTAssertTrue(replica.observeRemoteDeletion(older, operationID: "delete-older-generation"))

        XCTAssertNil(replica.currentConfiguration)
        XCTAssertEqual(replica.localPreferences["site:example.com"], .string("dark"))
        XCTAssertFalse(replica.queueUpload(activeUpload))
        XCTAssertFalse(replica.completeUpload(inFlight))
        XCTAssertFalse(replica.queueUpload(CloudSyncOperation(
            operationID: "old-generation-upload",
            configuration: older,
            payload: "stale=true"
        )))

        try replica.createConfiguration(recreated)
        XCTAssertFalse(replica.queueUpload(activeUpload))
        XCTAssertTrue(replica.queueUpload(CloudSyncOperation(
            operationID: "recreated-upload",
            configuration: recreated,
            payload: "brightness=0.8"
        )))
    }

    func testConfirmedOlderGenerationDeletionFencesNewerPendingAndUncertainAttempts() throws {
        let older = CloudConfigurationIdentity(accountID: "account-a", id: "configuration-a", generation: 1)
        let newer = CloudConfigurationIdentity(accountID: "account-a", id: "configuration-a", generation: 2)
        let localPreferences = ["site:example.com": PreferenceValue.string("dark")]
        var pendingReplica = CloudConfigurationDeletionStudy(
            configuration: newer,
            localPreferences: localPreferences
        )
        let pending = try pendingReplica.requestDeletion(operationID: "delete-new-pending", zoneIDs: ["preferences"])

        XCTAssertTrue(pendingReplica.observeRemoteDeletion(older, operationID: "delete-old-pending"))
        let pendingDeletion = try XCTUnwrap(pendingReplica.deletionRequest(for: older))
        XCTAssertEqual(pendingReplica.status(for: older), .confirmed(pendingDeletion))
        XCTAssertEqual(pendingReplica.status(for: newer), .pending(pending))
        XCTAssertEqual(pendingReplica.deletionRequest(for: newer), pending)
        XCTAssertNil(pendingReplica.currentConfiguration)
        XCTAssertEqual(pendingReplica.localPreferences, localPreferences)

        var uncertainReplica = CloudConfigurationDeletionStudy(
            configuration: newer,
            localPreferences: localPreferences
        )
        let uncertain = try uncertainReplica.requestDeletion(
            operationID: "delete-new-uncertain",
            zoneIDs: ["preferences"]
        )
        XCTAssertTrue(uncertainReplica.recordDeletionOutcome(.uncertain, for: uncertain))

        XCTAssertTrue(uncertainReplica.observeRemoteDeletion(older, operationID: "delete-old-uncertain"))
        let uncertainDeletion = try XCTUnwrap(uncertainReplica.deletionRequest(for: older))
        XCTAssertEqual(uncertainReplica.status(for: older), .confirmed(uncertainDeletion))
        XCTAssertEqual(uncertainReplica.status(for: newer), .uncertain(uncertain))
        XCTAssertEqual(uncertainReplica.deletionRequest(for: newer), uncertain)
        XCTAssertNil(uncertainReplica.retryDeletion(for: newer))
        XCTAssertNil(uncertainReplica.currentConfiguration)
        XCTAssertEqual(uncertainReplica.localPreferences, localPreferences)
    }

    func testRemoteDeletionInAnotherAccountLeavesMatchingConfigurationActive() throws {
        let accountA = CloudConfigurationIdentity(accountID: "account-a", id: "shared-configuration", generation: 1)
        let accountB = CloudConfigurationIdentity(accountID: "account-b", id: "shared-configuration", generation: 1)
        var replica = CloudConfigurationDeletionStudy(
            configuration: accountA,
            localPreferences: ["site:example.com": .string("dark")]
        )
        let upload = CloudSyncOperation(
            operationID: "account-a-upload",
            configuration: accountA,
            payload: "brightness=0.8"
        )
        XCTAssertTrue(replica.queueUpload(upload))
        let attempt = try XCTUnwrap(replica.beginUpload(operationID: upload.operationID))

        XCTAssertTrue(replica.observeRemoteDeletion(accountB, operationID: "delete-account-b"))

        XCTAssertEqual(replica.currentConfiguration, accountA)
        XCTAssertEqual(replica.status(for: accountA), .active)
        XCTAssertEqual(replica.localPreferences["site:example.com"], .string("dark"))
        XCTAssertTrue(replica.completeUpload(attempt))
        XCTAssertTrue(replica.observeRemoteDeletion(accountA, operationID: "delete-account-a"))
        XCTAssertNil(replica.currentConfiguration)
        XCTAssertThrowsError(try replica.createConfiguration(CloudConfigurationIdentity(
            accountID: "account-b",
            id: "shared-configuration",
            generation: 2
        )))
        let recreated = CloudConfigurationIdentity(accountID: "account-b", id: "new-configuration", generation: 1)
        try replica.createConfiguration(recreated)
        XCTAssertEqual(replica.currentConfiguration, recreated)
    }

    func testNewerGenerationDeletionCanFollowConfirmedOlderGeneration() throws {
        let older = CloudConfigurationIdentity(accountID: "account-a", id: "configuration-a", generation: 1)
        let newer = CloudConfigurationIdentity(accountID: "account-a", id: "configuration-a", generation: 2)
        let localPreferences = ["site:example.com": PreferenceValue.string("dark")]
        var replica = CloudConfigurationDeletionStudy(
            configuration: newer,
            localPreferences: localPreferences
        )

        XCTAssertTrue(replica.observeRemoteDeletion(older, operationID: "delete-generation-one"))
        let oldRequest = try XCTUnwrap(replica.deletionRequest(for: older))
        XCTAssertEqual(replica.status(for: older), .confirmed(oldRequest))

        XCTAssertTrue(replica.observeRemoteDeletion(newer, operationID: "delete-generation-two"))
        let newRequest = try XCTUnwrap(replica.deletionRequest(for: newer))
        XCTAssertEqual(replica.status(for: newer), .confirmed(newRequest))
        XCTAssertEqual(replica.status(for: older), .confirmed(oldRequest))
        XCTAssertEqual(replica.localPreferences, localPreferences)
        XCTAssertFalse(replica.observeRemoteDeletion(older, operationID: "late-old-deletion"))
        XCTAssertEqual(replica.status(for: newer), .confirmed(newRequest))
    }
}
