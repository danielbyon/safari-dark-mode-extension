import Darwin
import Foundation
import PreferenceStore
import XCTest
@testable import PreferenceSyncStudy

final class PreferenceSyncPersistenceTests: XCTestCase {
    func testParticipationAndPendingOutboxSurviveReopenAndRemainAccountScoped() throws {
        let fixture = try SyncStoreFixture()
        let oldIdentity = identity("account-a", "cloud-a", 1)
        let store = try PreferenceStore.open(at: fixture.url)
        let adapter = PreferenceSyncPersistenceAdapter(store: store)
        try adapter.setParticipation(participation(.enabled, oldIdentity))
        let firstEdit = operation("00000000-0000-0000-0000-000000000101", base: 0, ["brightness": .number(0.7)])

        _ = try adapter.applyLocal(firstEdit)
        let persisted = try PreferenceSyncPersistenceAdapter(
            store: PreferenceStore.open(at: fixture.url)
        ).load()

        XCTAssertEqual(persisted.metadata.participation, participation(.enabled, oldIdentity))
        XCTAssertEqual(persisted.pendingOutbox(for: oldIdentity).map(\.operation), [firstEdit])

        let oldEntry = try XCTUnwrap(persisted.pendingOutbox(for: oldIdentity).first)
        try adapter.setParticipation(PreferenceSyncStudyParticipation(
            status: .awaitingConsent,
            identity: nil,
            pendingAccountID: "account-b",
            generation: 2
        ))

        try adapter.setParticipation(participation(.enabled, identity("account-b", "cloud-b", 3)))
        XCTAssertTrue(try adapter.load().pendingOutbox(for: identity("account-b", "cloud-b", 3)).isEmpty)

        let explicitNewAccountEdit = operation(
            "00000000-0000-0000-0000-000000000102",
            base: 1,
            ["brightness": .number(0.8)]
        )
        try adapter.enqueueReconciliation([explicitNewAccountEdit], for: identity("account-b", "cloud-b", 3))
        let afterConsent = try adapter.load()

        XCTAssertEqual(afterConsent.pendingOutbox(for: oldIdentity).map(\.operation), [firstEdit])
        XCTAssertEqual(
            afterConsent.pendingOutbox(for: identity("account-b", "cloud-b", 3)).map(\.operation),
            [explicitNewAccountEdit]
        )
        XCTAssertFalse(try adapter.acknowledge(oldEntry))

        let reopenedAfterSwitch = try PreferenceSyncPersistenceAdapter(
            store: PreferenceStore.open(at: fixture.url)
        ).load()
        XCTAssertEqual(
            reopenedAfterSwitch.metadata.participation,
            participation(.enabled, identity("account-b", "cloud-b", 3))
        )
        XCTAssertEqual(
            reopenedAfterSwitch.pendingOutbox(for: identity("account-b", "cloud-b", 3)).map(\.operation),
            [explicitNewAccountEdit]
        )
    }

    func testDisabledLocalEditPersistsWithoutCreatingOutgoingOperation() throws {
        let fixture = try SyncStoreFixture()
        let identity = identity("account-a", "cloud-a", 1)
        let store = try PreferenceStore.open(at: fixture.url)
        let adapter = PreferenceSyncPersistenceAdapter(store: store)
        try adapter.setParticipation(participation(.disabled, identity))
        let edit = operation("00000000-0000-0000-0000-000000000201", base: 0, ["brightness": .number(0.25)])

        let receipt = try adapter.applyLocal(edit)
        let reopened = try PreferenceSyncPersistenceAdapter(
            store: PreferenceStore.open(at: fixture.url)
        )
        let snapshot = try reopened.load()

        XCTAssertEqual(receipt.revision, 1)
        XCTAssertEqual(try reopened.read(.global).fields["brightness"], .number(0.25))
        XCTAssertEqual(snapshot.metadata.participation, participation(.disabled, identity))
        XCTAssertTrue(snapshot.outbox.isEmpty)
    }

    func testTemporaryServiceLossKeepsLocalEditInOutboxAcrossReopen() throws {
        let fixture = try SyncStoreFixture()
        let identity = identity("account-a", "cloud-a", 1)
        let adapter = try PreferenceSyncPersistenceAdapter(store: PreferenceStore.open(at: fixture.url))
        try adapter.setParticipation(participation(.temporarilyUnavailable, identity))
        let edit = operation("00000000-0000-0000-0000-000000000901", base: 0, ["brightness": .number(0.55)])

        _ = try adapter.applyLocal(edit)
        let reopened = try PreferenceSyncPersistenceAdapter(store: PreferenceStore.open(at: fixture.url))
        let snapshot = try reopened.load()

        XCTAssertEqual(snapshot.metadata.participation, participation(.temporarilyUnavailable, identity))
        XCTAssertEqual(snapshot.pendingOutbox(for: identity).map(\.operation), [edit])
        XCTAssertEqual(try reopened.read(.global).fields["brightness"], .number(0.55))
    }

    func testTemporarilyUnavailableParticipationRequiresIdentityAndFailsClosedForLocalEdits() throws {
        let fixture = try SyncStoreFixture()
        let adapter = try PreferenceSyncPersistenceAdapter(store: PreferenceStore.open(at: fixture.url))
        let invalidParticipation = PreferenceSyncStudyParticipation(
            status: .temporarilyUnavailable,
            identity: nil,
            pendingAccountID: nil,
            generation: 1
        )

        XCTAssertThrowsError(try adapter.setParticipation(invalidParticipation))

        let edit = operation("00000000-0000-0000-0000-000000000902", base: 0, ["brightness": .number(0.45)])
        _ = try adapter.applyLocal(edit)
        let snapshot = try adapter.load()

        XCTAssertEqual(snapshot.metadata.participation.status, .localOnly)
        XCTAssertEqual(try adapter.read(.global).fields["brightness"], .number(0.45))
        XCTAssertTrue(snapshot.outbox.isEmpty)
    }

    func testDeletionForEarlierGenerationFencesActiveGenerationForSameConfiguration() throws {
        let fixture = try SyncStoreFixture()
        let olderIdentity = identity("account-a", "cloud-a", 1)
        let activeIdentity = identity("account-a", "cloud-a", 2)
        let adapter = try PreferenceSyncPersistenceAdapter(store: PreferenceStore.open(at: fixture.url))
        try adapter.setParticipation(participation(.enabled, activeIdentity))
        let existingEdit = operation("00000000-0000-0000-0000-000000000903", base: 0, ["brightness": .number(0.6)])
        _ = try adapter.applyLocal(existingEdit)
        let existingEntry = try XCTUnwrap(try adapter.load().pendingOutbox(for: activeIdentity).first)
        let deletion = PreferenceSyncStudyDeletionRecord(
            identity: olderIdentity,
            operationID: "delete-old-generation",
            attempt: 1,
            phase: .pending,
            zoneIDs: ["preferences"],
            failedZoneIDs: []
        )

        try adapter.recordDeletion(deletion)

        let fenced = try adapter.load()
        XCTAssertEqual(fenced.metadata.participation, participation(.deletionPending, olderIdentity))
        XCTAssertEqual(fenced.pendingOutbox(for: activeIdentity).map(\.operation), [existingEdit])

        let afterDeletionEdit = operation(
            "00000000-0000-0000-0000-000000000904",
            base: 1,
            ["contrast": .number(1.1)]
        )
        _ = try adapter.applyLocal(afterDeletionEdit)

        let afterLocalEdit = try adapter.load()
        XCTAssertEqual(try adapter.read(.global).fields["contrast"], .number(1.1))
        XCTAssertEqual(afterLocalEdit.pendingOutbox(for: activeIdentity).map(\.operation), [existingEdit])
        XCTAssertFalse(try adapter.acknowledge(existingEntry))
    }

    func testRemoteChangesAndEngineCheckpointPersistTogetherWithoutEcho() throws {
        let fixture = try SyncStoreFixture()
        let identity = identity("account-a", "cloud-a", 1)
        let store = try PreferenceStore.open(at: fixture.url)
        let adapter = PreferenceSyncPersistenceAdapter(store: store)
        try adapter.setParticipation(participation(.enabled, identity))
        let remoteEdit = operation("00000000-0000-0000-0000-000000000301", base: 0, ["contrast": .number(1.2)])
        let checkpoint = PreferenceSyncStudyCheckpoint(
            identity: identity,
            engineState: Data("engine-state-1".utf8),
            changeToken: Data("server-token-1".utf8)
        )

        _ = try adapter.applyRemote([remoteEdit], checkpoint: checkpoint)
        let reopened = try PreferenceSyncPersistenceAdapter(
            store: PreferenceStore.open(at: fixture.url)
        )
        let snapshot = try reopened.load()

        XCTAssertEqual(try reopened.read(.global).fields["contrast"], .number(1.2))
        XCTAssertEqual(snapshot.metadata.checkpoint, checkpoint)
        XCTAssertTrue(snapshot.outbox.isEmpty)
    }

    func testRemoteBatchFailureRollsBackEarlierEditsAndCheckpoint() throws {
        let fixture = try SyncStoreFixture()
        let identity = identity("account-a", "cloud-a", 1)
        let adapter = try PreferenceSyncPersistenceAdapter(store: PreferenceStore.open(at: fixture.url))
        try adapter.setParticipation(participation(.enabled, identity))
        let valid = operation("00000000-0000-0000-0000-000000000302", base: 0, ["contrast": .number(1.1)])
        let rejected = operation(
            "00000000-0000-0000-0000-000000000303",
            base: 0,
            ["brightness": .number(0.8)],
            expected: "different-incarnation"
        )
        let checkpoint = PreferenceSyncStudyCheckpoint(
            identity: identity,
            engineState: Data("engine-state-2".utf8),
            changeToken: Data("server-token-2".utf8)
        )

        XCTAssertThrowsError(try adapter.applyRemote([valid, rejected], checkpoint: checkpoint))

        let unchanged = try PreferenceSyncPersistenceAdapter(store: PreferenceStore.open(at: fixture.url))
        XCTAssertEqual(try unchanged.read(.global).revision, 0)
        XCTAssertNil(try unchanged.read(.global).fields["contrast"])
        XCTAssertNil(try unchanged.load().metadata.checkpoint)
        XCTAssertTrue(try unchanged.load().outbox.isEmpty)

        _ = try unchanged.applyRemote([valid], checkpoint: checkpoint)
        XCTAssertEqual(try unchanged.read(.global).revision, 1)
        XCTAssertEqual(try unchanged.load().metadata.checkpoint, checkpoint)
    }

    func testUncertainDeletionStateSurvivesReopenAndKeepsLocalPreferences() throws {
        let fixture = try SyncStoreFixture()
        let identity = identity("account-a", "cloud-a", 1)
        let store = try PreferenceStore.open(at: fixture.url)
        let adapter = PreferenceSyncPersistenceAdapter(store: store)
        try adapter.setParticipation(participation(.enabled, identity))
        _ = try adapter.applyLocal(operation(
            "00000000-0000-0000-0000-000000000401",
            base: 0,
            ["brightness": .number(0.55)]
        ))
        let deletion = PreferenceSyncStudyDeletionRecord(
            identity: identity,
            operationID: "delete-cloud-a",
            attempt: 1,
            phase: .uncertain,
            zoneIDs: ["preferences"],
            failedZoneIDs: []
        )
        try adapter.recordDeletion(deletion)

        let reopened = try PreferenceSyncPersistenceAdapter(
            store: PreferenceStore.open(at: fixture.url)
        )
        let snapshot = try reopened.load()

        XCTAssertEqual(try reopened.read(.global).fields["brightness"], .number(0.55))
        XCTAssertEqual(snapshot.metadata.deletions, [deletion])
        XCTAssertEqual(snapshot.metadata.participation, participation(.deletionUncertain, identity))
    }

    func testDeletionCompletionIsAttemptScopedAndCannotDowngradeConfirmation() throws {
        let fixture = try SyncStoreFixture()
        let identity = identity("account-a", "cloud-a", 1)
        let adapter = try PreferenceSyncPersistenceAdapter(store: PreferenceStore.open(at: fixture.url))
        try adapter.setParticipation(participation(.enabled, identity))
        let pendingAttempt = PreferenceSyncStudyDeletionRecord(
            identity: identity,
            operationID: "delete-cloud-a",
            attempt: 2,
            phase: .pending,
            zoneIDs: ["preferences"],
            failedZoneIDs: []
        )
        try adapter.recordDeletion(pendingAttempt)

        let delayedPriorAttempt = PreferenceSyncStudyDeletionRecord(
            identity: identity,
            operationID: "delete-cloud-a",
            attempt: 1,
            phase: .confirmed,
            zoneIDs: ["preferences"],
            failedZoneIDs: []
        )
        try adapter.recordDeletion(delayedPriorAttempt)
        XCTAssertEqual(try adapter.load().metadata.deletions, [pendingAttempt])

        let confirmed = PreferenceSyncStudyDeletionRecord(
            identity: identity,
            operationID: "delete-cloud-a",
            attempt: 2,
            phase: .confirmed,
            zoneIDs: ["preferences"],
            failedZoneIDs: []
        )
        try adapter.recordDeletion(confirmed)
        try adapter.recordDeletion(pendingAttempt)
        try adapter.recordDeletion(confirmed)

        let reopened = try PreferenceSyncPersistenceAdapter(store: PreferenceStore.open(at: fixture.url)).load()
        XCTAssertEqual(reopened.metadata.deletions, [confirmed])
        XCTAssertEqual(reopened.metadata.participation, participation(.deletionConfirmed, identity))
    }

    func testDelayedPendingStateCannotRegressAnUncertainDeletionAttempt() throws {
        let fixture = try SyncStoreFixture()
        let identity = identity("account-a", "cloud-a", 1)
        let adapter = try PreferenceSyncPersistenceAdapter(store: PreferenceStore.open(at: fixture.url))
        try adapter.setParticipation(participation(.enabled, identity))
        let uncertain = PreferenceSyncStudyDeletionRecord(
            identity: identity,
            operationID: "delete-cloud-a",
            attempt: 1,
            phase: .uncertain,
            zoneIDs: ["preferences"],
            failedZoneIDs: []
        )
        let pending = PreferenceSyncStudyDeletionRecord(
            identity: identity,
            operationID: "delete-cloud-a",
            attempt: 1,
            phase: .pending,
            zoneIDs: ["preferences"],
            failedZoneIDs: []
        )
        try adapter.recordDeletion(uncertain)
        try adapter.recordDeletion(pending)

        let confirmed = PreferenceSyncStudyDeletionRecord(
            identity: identity,
            operationID: "delete-cloud-a",
            attempt: 1,
            phase: .confirmed,
            zoneIDs: ["preferences"],
            failedZoneIDs: []
        )
        try adapter.recordDeletion(confirmed)
        try adapter.recordDeletion(pending)

        let snapshot = try adapter.load()
        XCTAssertEqual(snapshot.metadata.deletions, [confirmed])
        XCTAssertEqual(snapshot.metadata.participation, participation(.deletionConfirmed, identity))
    }

    func testDeletionStopsNewUploadsButRetainsLocalPreferencesAndExistingOutbox() throws {
        let fixture = try SyncStoreFixture()
        let identity = identity("account-a", "cloud-a", 1)
        let adapter = try PreferenceSyncPersistenceAdapter(store: PreferenceStore.open(at: fixture.url))
        try adapter.setParticipation(participation(.enabled, identity))
        let queued = operation("00000000-0000-0000-0000-000000000402", base: 0, ["brightness": .number(0.4)])
        _ = try adapter.applyLocal(queued)
        let deletion = PreferenceSyncStudyDeletionRecord(
            identity: identity,
            operationID: "delete-cloud-a",
            attempt: 1,
            phase: .pending,
            zoneIDs: ["preferences"],
            failedZoneIDs: []
        )
        try adapter.recordDeletion(deletion)
        let offlineEdit = operation("00000000-0000-0000-0000-000000000403", base: 1, ["link": .string("teal")])

        _ = try adapter.applyLocal(offlineEdit)

        let reopened = try PreferenceSyncPersistenceAdapter(store: PreferenceStore.open(at: fixture.url))
        let snapshot = try reopened.load()
        XCTAssertEqual(try reopened.read(.global).fields, ["brightness": .number(0.4), "link": .string("teal")])
        XCTAssertEqual(snapshot.metadata.participation, participation(.deletionPending, identity))
        XCTAssertEqual(snapshot.pendingOutbox(for: identity).map(\.operation), [queued])
    }

    func testDeletedConfigurationCannotResumeOrAcceptLateUploadAcknowledgement() throws {
        let phases: [PreferenceSyncStudyDeletionPhase] = [
            .pending,
            .uncertain,
            .failed,
            .partialFailure,
            .confirmed,
        ]

        for (index, phase) in phases.enumerated() {
            let fixture = try SyncStoreFixture()
            let oldIdentity = identity("account-a", "cloud-\(index)", Int64(index + 1))
            let adapter = try PreferenceSyncPersistenceAdapter(store: PreferenceStore.open(at: fixture.url))
            try adapter.setParticipation(participation(.enabled, oldIdentity))
            let oldEdit = operation(
                "00000000-0000-0000-0000-\(String(format: "%012d", 700 + index))",
                base: 0,
                ["brightness": .number(0.5)]
            )
            _ = try adapter.applyLocal(oldEdit)
            let oldEntry = try XCTUnwrap(try adapter.load().pendingOutbox(for: oldIdentity).first)
            let deletion = PreferenceSyncStudyDeletionRecord(
                identity: oldIdentity,
                operationID: "delete-cloud-\(index)",
                attempt: 1,
                phase: phase,
                zoneIDs: ["preferences", "metadata"],
                failedZoneIDs: phase == .partialFailure ? ["metadata"] : []
            )
            try adapter.recordDeletion(deletion)

            XCTAssertThrowsError(try adapter.setParticipation(participation(.enabled, oldIdentity)))
            let sameCloudNewGeneration = identity("account-a", "cloud-\(index)", Int64(index + 20))
            XCTAssertThrowsError(try adapter.setParticipation(participation(.enabled, sameCloudNewGeneration)))
            XCTAssertThrowsError(
                try adapter.setParticipation(participation(.temporarilyUnavailable, sameCloudNewGeneration))
            )
            XCTAssertFalse(try adapter.acknowledge(oldEntry))

            let newIdentity = identity("account-a", "cloud-\(index)-recreated", Int64(index + 10))
            try adapter.setParticipation(participation(.enabled, newIdentity))
            let newEdit = operation(
                "00000000-0000-0000-0000-\(String(format: "%012d", 800 + index))",
                base: 1,
                ["link": .string("teal")]
            )
            _ = try adapter.applyLocal(newEdit)

            let snapshot = try adapter.load()
            XCTAssertEqual(snapshot.pendingOutbox(for: oldIdentity).map(\.operation), [oldEdit])
            XCTAssertEqual(snapshot.pendingOutbox(for: newIdentity).map(\.operation), [newEdit])
        }
    }

    func testRejectedLocalEditDoesNotCreateOutgoingOperation() throws {
        let fixture = try SyncStoreFixture()
        let identity = identity("account-a", "cloud-a", 1)
        let adapter = try PreferenceSyncPersistenceAdapter(store: PreferenceStore.open(at: fixture.url))
        try adapter.setParticipation(participation(.enabled, identity))
        let stale = operation(
            "00000000-0000-0000-0000-000000000501",
            base: 0,
            ["brightness": .number(0.9)],
            expected: "wrong-incarnation"
        )

        XCTAssertThrowsError(try adapter.applyLocal(stale))
        XCTAssertTrue(try adapter.load().outbox.isEmpty)
        XCTAssertNil(try adapter.read(.global).fields["brightness"])
    }

    private func identity(
        _ account: String,
        _ configuration: String,
        _ generation: Int64
    ) -> PreferenceSyncStudyIdentity {
        PreferenceSyncStudyIdentity(accountID: account, configurationID: configuration, generation: generation)
    }

    private func participation(
        _ status: PreferenceSyncStudyStatus,
        _ identity: PreferenceSyncStudyIdentity
    ) -> PreferenceSyncStudyParticipation {
        PreferenceSyncStudyParticipation(
            status: status,
            identity: identity,
            pendingAccountID: nil,
            generation: identity.generation
        )
    }

    private func operation(
        _ id: String,
        base: Int,
        _ edits: [String: PreferenceValue],
        expected: String? = "global"
    ) -> PreferenceOperation {
        PreferenceOperation(
            operationID: id,
            baseRevision: base,
            target: PreferenceTarget(scope: .global, expected: expected),
            action: .edit,
            edits: edits
        )
    }
}

private final class SyncStoreFixture {
    let directory: URL
    let url: URL

    init() throws {
        let products = Bundle(for: PreferenceSyncPersistenceTests.self).bundleURL.deletingLastPathComponent()
        directory = products.appendingPathComponent("preference-sync-study-" + UUID().uuidString)
        url = directory.appendingPathComponent("preferences.sqlite")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }
}
