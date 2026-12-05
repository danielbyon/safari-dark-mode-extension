import PreferenceStore
import XCTest
@testable import PreferenceSyncStudy

final class CloudConfigurationDeletionTests: XCTestCase {
    func testUncertainDeletionRetryCannotTargetARecreatedConfiguration() throws {
        let old = CloudConfigurationIdentity(id: "configuration-a", generation: 1)
        let new = CloudConfigurationIdentity(id: "configuration-b", generation: 1)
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
        let identity = CloudConfigurationIdentity(id: "configuration-a", generation: 1)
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
        let identity = CloudConfigurationIdentity(id: "configuration-a", generation: 1)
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
        let identity = CloudConfigurationIdentity(id: "configuration-a", generation: 1)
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
        let identity = CloudConfigurationIdentity(id: "configuration-a", generation: 1)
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
        let old = CloudConfigurationIdentity(id: "configuration-a", generation: 1)
        let new = CloudConfigurationIdentity(id: "configuration-b", generation: 1)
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
}
