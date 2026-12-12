import Darwin
import Foundation
import PreferenceStore
import SQLite3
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

    func testOrdinaryApplyFromIndependentConnectionRecordsOneReceiptAndOutboxOperation() throws {
        let fixture = try SyncStoreFixture()
        let syncIdentity = identity("account-a", "cloud-a", 1)
        let adapter = try PreferenceSyncPersistenceAdapter(store: PreferenceStore.open(at: fixture.url))
        try adapter.setParticipation(participation(.enabled, syncIdentity))
        let edit = operation(
            "00000000-0000-0000-0000-000000000650",
            base: 0,
            ["brightness": .number(0.65)]
        )

        let firstWriter = try PreferenceStore.open(at: fixture.url)
        let receipt = try firstWriter.apply(edit)
        let retryWriter = try PreferenceStore.open(at: fixture.url)
        let retryReceipt = try retryWriter.apply(edit)
        let recovered = try PreferenceSyncPersistenceAdapter(
            store: PreferenceStore.open(at: fixture.url)
        ).load()

        XCTAssertEqual(receipt.revision, 1)
        XCTAssertEqual(retryReceipt, receipt)
        XCTAssertEqual(try adapter.read(.global).fields["brightness"], .number(0.65))
        XCTAssertEqual(recovered.pendingOutbox(for: syncIdentity).map(\.operation), [edit])
    }

    func testOrdinaryApplyRetriesNeverJoinLaterParticipationIdentity() throws {
        let fixture = try SyncStoreFixture()
        let originalIdentity = identity("account-a", "cloud-a", 1)
        let newIdentity = identity("account-b", "cloud-b", 3)
        let store = try PreferenceStore.open(at: fixture.url)
        let adapter = PreferenceSyncPersistenceAdapter(store: store)
        try adapter.setParticipation(participation(.disabled, originalIdentity))
        let disabledEdit = operation(
            "00000000-0000-0000-0000-000000000658",
            base: 0,
            ["brightness": .number(0.55)]
        )
        let disabledReceipt = try store.apply(disabledEdit)

        try adapter.setParticipation(participation(.enabled, originalIdentity))
        let reenabledRetry = try PreferenceStore.open(at: fixture.url).apply(disabledEdit)
        XCTAssertEqual(reenabledRetry, disabledReceipt)
        XCTAssertTrue(try adapter.load().outbox.isEmpty)

        let enabledEdit = operation(
            "00000000-0000-0000-0000-000000000659",
            base: 1,
            ["contrast": .number(1.15)]
        )
        let enabledReceipt = try PreferenceStore.open(at: fixture.url).apply(enabledEdit)
        try adapter.setParticipation(participation(.enabled, newIdentity))
        let switchedAccountRetry = try PreferenceStore.open(at: fixture.url).apply(enabledEdit)
        let recovered = try adapter.load()

        XCTAssertEqual(switchedAccountRetry, enabledReceipt)
        XCTAssertEqual(recovered.pendingOutbox(for: originalIdentity).map(\.operation), [enabledEdit])
        XCTAssertTrue(recovered.pendingOutbox(for: newIdentity).isEmpty)
        XCTAssertEqual(recovered.metadata.participation, participation(.enabled, newIdentity))
        XCTAssertEqual(try adapter.read(.global).fields["brightness"], .number(0.55))
        XCTAssertEqual(try adapter.read(.global).fields["contrast"], .number(1.15))
    }

    func testOrdinaryApplyKeepsDeviceActivationAndPauseLocalWhilePersistingSiteActivation() throws {
        let fixture = try SyncStoreFixture()
        let syncIdentity = identity("account-a", "cloud-a", 1)
        let store = try PreferenceStore.open(at: fixture.url)
        let adapter = PreferenceSyncPersistenceAdapter(store: store)
        try adapter.setParticipation(participation(.enabled, syncIdentity))
        let deviceEdit = operation(
            "00000000-0000-0000-0000-000000000651",
            base: 0,
            ["activation": .string("schedule"), "paused": .bool(true)],
            expected: "device",
            scope: .device
        )

        let trace = SQLStatementTrace()
        let traceStatus = sqlite3_trace_v2(
            store.sqliteHandle,
            UInt32(SQLITE_TRACE_STMT),
            { _, context, statement, _ in
                guard let context,
                      let statement,
                      let sql = sqlite3_sql(OpaquePointer(statement))
                else {
                    return 0
                }

                Unmanaged<SQLStatementTrace>.fromOpaque(context)
                    .takeUnretainedValue()
                    .statements
                    .append(String(cString: sql))
                return 0
            },
            Unmanaged.passUnretained(trace).toOpaque()
        )
        XCTAssertEqual(traceStatus, SQLITE_OK)
        defer { sqlite3_trace_v2(store.sqliteHandle, 0, nil, nil) }
        _ = try store.apply(deviceEdit)
        XCTAssertFalse(trace.statements.contains { $0.contains("sqlite_schema") })
        XCTAssertFalse(trace.statements.contains { $0.contains("study_sync_participation") })

        let device = try adapter.read(.device)
        XCTAssertEqual(device.fields["activation"], .string("schedule"))
        XCTAssertEqual(device.fields["paused"], .bool(true))
        XCTAssertTrue(try adapter.load().outbox.isEmpty)

        let deviceDelete = operation(
            "00000000-0000-0000-0000-000000000655",
            base: 1,
            [:],
            expected: "device",
            scope: .device,
            action: .delete
        )
        XCTAssertFalse(PreferenceSyncFieldPolicy.isSynchronizable(deviceDelete))
        XCTAssertTrue(try adapter.load().outbox.isEmpty)

        let siteScope = try PreferenceScope(kind: .host, host: "example.com")
        let siteActivation = operation(
            "00000000-0000-0000-0000-000000000652",
            base: 1,
            ["activation": .string("follow-system")],
            expected: nil,
            scope: siteScope
        )
        _ = try store.apply(siteActivation)

        let persisted = try adapter.load().pendingOutbox(for: syncIdentity)
        XCTAssertEqual(persisted.map(\.operation), [siteActivation])
        XCTAssertEqual(persisted.first?.operation.target.scope, siteScope)
        XCTAssertEqual(try adapter.read(siteScope).fields["activation"], .string("follow-system"))

        let outgoingPayload = try JSONEncoder().encode(persisted)
        let serialized = String(decoding: outgoingPayload, as: UTF8.self)
        XCTAssertTrue(serialized.contains("follow-system"))
        XCTAssertFalse(serialized.contains("schedule"))
        XCTAssertFalse(serialized.contains("paused"))
        XCTAssertEqual(
            try JSONDecoder().decode([PreferenceSyncStudyOutboxEntry].self, from: outgoingPayload),
            persisted
        )
    }

    func testDomainDeletionMapsToDistinctCanonicalSiteIdentityAndSurvivesPayloadRoundTrip() throws {
        let fixture = try SyncStoreFixture()
        let syncIdentity = identity("account-a", "cloud-a", 1)
        let domainScope = try PreferenceScope(kind: .domain, host: "example.com", psl: "tldts-7.6.4")
        let hostScope = try PreferenceScope(kind: .host, host: "example.com")
        let sectionScope = try PreferenceScope(kind: .section, host: "example.com", path: "/docs/")
        let otherSectionScope = try PreferenceScope(kind: .section, host: "example.com", path: "/help/")
        let adapter = try PreferenceSyncPersistenceAdapter(
            store: PreferenceStore.open(at: fixture.url, verifiedDomains: [domainScope])
        )
        try adapter.setParticipation(participation(.enabled, syncIdentity))
        let domainIdentity = try XCTUnwrap(PreferenceSyncFieldPolicy.synchronizationIdentity(for: domainScope))
        let hostIdentity = try XCTUnwrap(PreferenceSyncFieldPolicy.synchronizationIdentity(for: hostScope))
        let sectionIdentity = try XCTUnwrap(PreferenceSyncFieldPolicy.synchronizationIdentity(for: sectionScope))
        let otherSectionIdentity = try XCTUnwrap(
            PreferenceSyncFieldPolicy.synchronizationIdentity(for: otherSectionScope)
        )

        XCTAssertTrue(domainIdentity.hasPrefix("site:"))
        XCTAssertTrue(PreferenceSyncFieldPolicy.isSynchronizableRecord(scopeIdentity: domainIdentity))
        XCTAssertFalse(PreferenceSyncFieldPolicy.isSynchronizableRecord(scopeIdentity: "domain:example.com"))
        XCTAssertNotEqual(domainIdentity, hostIdentity)
        XCTAssertNotEqual(sectionIdentity, otherSectionIdentity)
        XCTAssertNil(PreferenceSyncFieldPolicy.synchronizationIdentity(for: .device))

        let create = operation(
            "00000000-0000-0000-0000-000000000656",
            base: 0,
            ["activation": .string("follow-system")],
            expected: nil,
            scope: domainScope
        )
        let created = try adapter.applyLocal(create)
        let deletion = try operation(
            "00000000-0000-0000-0000-000000000657",
            base: created.revision,
            [:],
            expected: XCTUnwrap(created.incarnation),
            scope: domainScope,
            action: .delete
        )
        XCTAssertTrue(PreferenceSyncFieldPolicy.isSynchronizable(deletion))
        _ = try adapter.applyLocal(deletion)
        let globalBeforeUnrelatedEdit = try adapter.read(.global)
        let unrelatedGlobalEdit = operation(
            "00000000-0000-0000-0000-000000000658",
            base: globalBeforeUnrelatedEdit.revision,
            ["brightness": .number(0.8)],
            expected: globalBeforeUnrelatedEdit.incarnation,
            scope: .global
        )
        _ = try adapter.applyLocal(unrelatedGlobalEdit)

        let entry = try XCTUnwrap(
            try adapter.load().pendingOutbox(for: syncIdentity).first { $0.operation == deletion }
        )
        XCTAssertEqual(entry.operation, deletion)
        let payload = try JSONEncoder().encode(entry)
        let decoded = try JSONDecoder().decode(PreferenceSyncStudyOutboxEntry.self, from: payload)
        XCTAssertEqual(decoded, entry)
        XCTAssertEqual(decoded.operation.target.scope, domainScope)
        XCTAssertEqual(try adapter.read(domainScope).incarnation, nil)

        let reopenedWithoutResolverVerdict = try PreferenceSyncPersistenceAdapter(
            store: PreferenceStore.open(at: fixture.url)
        )
        let restrictedSnapshot = try reopenedWithoutResolverVerdict.load()
        XCTAssertEqual(restrictedSnapshot.metadata.participation.identity, syncIdentity)
        XCTAssertEqual(restrictedSnapshot.outbox.map(\.operation.operationID), [unrelatedGlobalEdit.operationID])

        let reopenedWithResolverVerdict = try PreferenceSyncPersistenceAdapter(
            store: PreferenceStore.open(at: fixture.url, verifiedDomains: [domainScope])
        )
        let restoredOutboxIDs = try reopenedWithResolverVerdict.load().outbox.map(\.operation.operationID)
        XCTAssertEqual(restoredOutboxIDs, [create.operationID, deletion.operationID, unrelatedGlobalEdit.operationID])
    }

    func testRemoteDomainAdmissionRequiresTheExactResolverVerdict() throws {
        let fixture = try SyncStoreFixture()
        let syncIdentity = identity("account-a", "cloud-a", 1)
        let verifiedDomain = try PreferenceScope(kind: .domain, host: "example.co.uk", psl: "tldts-7.6.4")
        let publicSuffix = try PreferenceScope(kind: .domain, host: "co.uk", psl: "tldts-7.6.4")
        let adapter = try PreferenceSyncPersistenceAdapter(
            store: PreferenceStore.open(at: fixture.url, verifiedDomains: [verifiedDomain])
        )
        try adapter.setParticipation(participation(.enabled, syncIdentity))
        let checkpoint = PreferenceSyncStudyCheckpoint(
            identity: syncIdentity,
            engineState: Data("engine-state".utf8),
            changeToken: Data("remote-token".utf8)
        )
        let unverifiedEdit = operation(
            "00000000-0000-0000-0000-000000000672",
            base: 0,
            ["activation": .string("off")],
            expected: nil,
            scope: publicSuffix
        )
        let verifiedEdit = operation(
            "00000000-0000-0000-0000-000000000673",
            base: 0,
            ["activation": .string("follow-system")],
            expected: nil,
            scope: verifiedDomain
        )
        let verifiedEditForUnverifiedReceiver = operation(
            "00000000-0000-0000-0000-000000000674",
            base: 0,
            ["activation": .string("off")],
            expected: nil,
            scope: verifiedDomain
        )

        XCTAssertThrowsError(try adapter.applyRemote([unverifiedEdit], checkpoint: checkpoint)) { error in
            XCTAssertEqual(error as? PreferenceStoreError, .unverifiedDomain)
        }
        XCTAssertNil(try adapter.load().metadata.checkpoint)
        XCTAssertTrue(try adapter.load().outbox.isEmpty)

        let beforeUnverifiedReceiver = try adapter.read(verifiedDomain)
        let unverifiedReceiver = try PreferenceSyncPersistenceAdapter(
            store: PreferenceStore.open(at: fixture.url)
        )
        XCTAssertThrowsError(
            try unverifiedReceiver.applyRemote([verifiedEditForUnverifiedReceiver], checkpoint: checkpoint)
        ) { error in
            XCTAssertEqual(error as? PreferenceStoreError, .unverifiedDomain)
        }
        XCTAssertEqual(try adapter.read(verifiedDomain), beforeUnverifiedReceiver)
        XCTAssertNil(try adapter.load().metadata.checkpoint)
        XCTAssertTrue(try adapter.load().outbox.isEmpty)

        XCTAssertEqual(try adapter.applyRemote([verifiedEdit], checkpoint: checkpoint).count, 1)
        XCTAssertEqual(try adapter.read(verifiedDomain).fields, ["activation": .string("follow-system")])
        XCTAssertTrue(try adapter.load().outbox.isEmpty)
    }

    func testRemoteAdmissionRejectsDevicePreferencesAtomicallyAndKeepsSiteActivationSyncable() throws {
        let fixture = try SyncStoreFixture()
        let syncIdentity = identity("account-a", "cloud-a", 1)
        let adapter = try PreferenceSyncPersistenceAdapter(store: PreferenceStore.open(at: fixture.url))
        try adapter.setParticipation(participation(.enabled, syncIdentity))
        let deviceScope = PreferenceScope.device
        let siteScope = try PreferenceScope(kind: .host, host: "example.com")
        let remoteSiteActivation = operation(
            "00000000-0000-0000-0000-000000000653",
            base: 0,
            ["activation": .string("on")],
            expected: nil,
            scope: siteScope
        )
        let remoteDeviceDelete = operation(
            "00000000-0000-0000-0000-000000000654",
            base: 0,
            [:],
            expected: "device",
            scope: deviceScope,
            action: .delete
        )
        let remoteDevicePreferences = operation(
            "00000000-0000-0000-0000-000000000661",
            base: 0,
            ["activation": .string("schedule"), "paused": .bool(true)],
            expected: "device",
            scope: deviceScope
        )
        let checkpoint = PreferenceSyncStudyCheckpoint(
            identity: syncIdentity,
            engineState: Data("engine-state".utf8),
            changeToken: Data("remote-token".utf8)
        )

        XCTAssertThrowsError(try adapter.applyRemote(
            [remoteSiteActivation, remoteDevicePreferences, remoteDeviceDelete],
            checkpoint: checkpoint
        ))

        XCTAssertEqual(try adapter.read(.global).revision, 0)
        XCTAssertTrue(try adapter.read(deviceScope).fields.isEmpty)
        XCTAssertTrue(try adapter.read(siteScope).fields.isEmpty)
        XCTAssertNil(try adapter.load().metadata.checkpoint)
        XCTAssertTrue(try adapter.load().outbox.isEmpty)

        _ = try adapter.applyRemote([remoteSiteActivation], checkpoint: checkpoint)
        let accepted = try adapter.read(siteScope)
        XCTAssertEqual(accepted.fields["activation"], .string("on"))
        XCTAssertEqual(try adapter.load().metadata.checkpoint, checkpoint)
        XCTAssertTrue(try adapter.load().outbox.isEmpty)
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
        XCTAssertEqual(fenced.metadata.participation, participation(.deletionPending, activeIdentity))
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

    func testLaterGenerationDeletionPersistsAfterEarlierConfirmation() throws {
        let fixture = try SyncStoreFixture()
        let olderIdentity = identity("account-a", "cloud-a", 1)
        let newerIdentity = identity("account-a", "cloud-a", 2)
        let adapter = try PreferenceSyncPersistenceAdapter(store: PreferenceStore.open(at: fixture.url))
        try adapter.setParticipation(participation(.enabled, newerIdentity))
        let olderDeletion = PreferenceSyncStudyDeletionRecord(
            identity: olderIdentity,
            operationID: "delete-generation-one",
            attempt: 1,
            phase: .confirmed,
            zoneIDs: ["preferences"],
            failedZoneIDs: []
        )
        let newerDeletion = PreferenceSyncStudyDeletionRecord(
            identity: newerIdentity,
            operationID: "delete-generation-two",
            attempt: 1,
            phase: .confirmed,
            zoneIDs: ["preferences"],
            failedZoneIDs: []
        )

        try adapter.recordDeletion(olderDeletion)
        try adapter.recordDeletion(newerDeletion)

        let snapshot = try adapter.load()
        XCTAssertEqual(snapshot.metadata.deletions, [olderDeletion, newerDeletion])
        XCTAssertEqual(snapshot.metadata.participation, participation(.deletionConfirmed, newerIdentity))
    }

    func testOlderDeletionCompletionCannotRegressNewerGenerationState() throws {
        let fixture = try SyncStoreFixture()
        let olderIdentity = identity("account-a", "cloud-a", 1)
        let newerIdentity = identity("account-a", "cloud-a", 2)
        let adapter = try PreferenceSyncPersistenceAdapter(store: PreferenceStore.open(at: fixture.url))
        try adapter.setParticipation(participation(.enabled, newerIdentity))
        let olderPending = PreferenceSyncStudyDeletionRecord(
            identity: olderIdentity,
            operationID: "delete-generation-one",
            attempt: 1,
            phase: .pending,
            zoneIDs: ["preferences"],
            failedZoneIDs: []
        )
        let newerConfirmed = PreferenceSyncStudyDeletionRecord(
            identity: newerIdentity,
            operationID: "delete-generation-two",
            attempt: 1,
            phase: .confirmed,
            zoneIDs: ["preferences"],
            failedZoneIDs: []
        )
        try adapter.recordDeletion(olderPending)
        try adapter.recordDeletion(newerConfirmed)
        let olderConfirmed = PreferenceSyncStudyDeletionRecord(
            identity: olderIdentity,
            operationID: olderPending.operationID,
            attempt: olderPending.attempt,
            phase: .confirmed,
            zoneIDs: olderPending.zoneIDs,
            failedZoneIDs: []
        )

        try adapter.recordDeletion(olderConfirmed)

        let snapshot = try adapter.load()
        XCTAssertEqual(snapshot.metadata.deletions, [olderConfirmed, newerConfirmed])
        XCTAssertEqual(snapshot.metadata.participation, participation(.deletionConfirmed, newerIdentity))
    }

    func testOlderConfirmedDeletionDominatesNewerFailedAttempt() throws {
        let fixture = try SyncStoreFixture()
        let olderIdentity = identity("account-a", "cloud-a", 1)
        let newerIdentity = identity("account-a", "cloud-a", 2)
        let postDeletionIdentity = identity("account-a", "cloud-a", 3)
        let adapter = try PreferenceSyncPersistenceAdapter(store: PreferenceStore.open(at: fixture.url))
        try adapter.setParticipation(participation(.enabled, newerIdentity))
        let olderPending = PreferenceSyncStudyDeletionRecord(
            identity: olderIdentity,
            operationID: "delete-generation-one",
            attempt: 1,
            phase: .pending,
            zoneIDs: ["preferences"],
            failedZoneIDs: []
        )
        let newerPending = PreferenceSyncStudyDeletionRecord(
            identity: newerIdentity,
            operationID: "delete-generation-two",
            attempt: 1,
            phase: .pending,
            zoneIDs: ["preferences"],
            failedZoneIDs: []
        )
        try adapter.recordDeletion(olderPending)
        try adapter.recordDeletion(newerPending)

        let olderConfirmed = PreferenceSyncStudyDeletionRecord(
            identity: olderIdentity,
            operationID: olderPending.operationID,
            attempt: olderPending.attempt,
            phase: .confirmed,
            zoneIDs: olderPending.zoneIDs,
            failedZoneIDs: []
        )
        try adapter.recordDeletion(olderConfirmed)
        let newerFailed = PreferenceSyncStudyDeletionRecord(
            identity: newerIdentity,
            operationID: newerPending.operationID,
            attempt: newerPending.attempt,
            phase: .failed,
            zoneIDs: newerPending.zoneIDs,
            failedZoneIDs: []
        )
        try adapter.recordDeletion(newerFailed)

        let snapshot = try adapter.load()
        XCTAssertEqual(snapshot.metadata.deletions, [olderConfirmed, newerFailed])
        XCTAssertEqual(snapshot.metadata.participation, participation(.deletionConfirmed, newerIdentity))
        XCTAssertThrowsError(try adapter.setParticipation(participation(.enabled, newerIdentity)))

        try adapter.recordDeletion(PreferenceSyncStudyDeletionRecord(
            identity: postDeletionIdentity,
            operationID: "new-operation-after-confirmation",
            attempt: 1,
            phase: .pending,
            zoneIDs: ["different-target"],
            failedZoneIDs: []
        ))
        let terminalSnapshot = try adapter.load()
        XCTAssertEqual(terminalSnapshot.metadata.deletions, [olderConfirmed, newerFailed])
        XCTAssertEqual(
            terminalSnapshot.metadata.participation,
            participation(.deletionConfirmed, newerIdentity)
        )
    }

    func testEarlierGenerationDeletionRejectsStaleCallbacksAndAllowsNewConfigurationIdentity() throws {
        let fixture = try SyncStoreFixture()
        let olderIdentity = identity("account-a", "cloud-a", 1)
        let activeIdentity = identity("account-a", "cloud-a", 2)
        let recreatedIdentity = identity("account-a", "cloud-b", 3)
        let adapter = try PreferenceSyncPersistenceAdapter(store: PreferenceStore.open(at: fixture.url))
        try adapter.setParticipation(participation(.enabled, activeIdentity))
        let existingEdit = operation("00000000-0000-0000-0000-000000000905", base: 0, ["brightness": .number(0.6)])
        _ = try adapter.applyLocal(existingEdit)
        let existingEntry = try XCTUnwrap(try adapter.load().pendingOutbox(for: activeIdentity).first)
        let deletion = PreferenceSyncStudyDeletionRecord(
            identity: olderIdentity,
            operationID: "delete-original-target",
            attempt: 1,
            phase: .pending,
            zoneIDs: ["preferences"],
            failedZoneIDs: []
        )
        try adapter.recordDeletion(deletion)

        try adapter.recordDeletion(PreferenceSyncStudyDeletionRecord(
            identity: olderIdentity,
            operationID: "stale-different-target",
            attempt: 9,
            phase: .confirmed,
            zoneIDs: ["preferences"],
            failedZoneIDs: []
        ))

        let fenced = try adapter.load()
        XCTAssertEqual(fenced.metadata.deletions, [deletion])
        XCTAssertEqual(fenced.metadata.participation, participation(.deletionPending, activeIdentity))
        XCTAssertEqual(try adapter.read(.global).fields["brightness"], .number(0.6))
        XCTAssertEqual(fenced.pendingOutbox(for: activeIdentity).map(\.operation), [existingEdit])
        XCTAssertFalse(try adapter.acknowledge(existingEntry))

        let staleRemoteEdit = operation(
            "00000000-0000-0000-0000-000000000906",
            base: 1,
            ["contrast": .number(1.2)]
        )
        XCTAssertThrowsError(try adapter.applyRemote(
            [staleRemoteEdit],
            checkpoint: PreferenceSyncStudyCheckpoint(
                identity: activeIdentity,
                engineState: Data(),
                changeToken: nil
            )
        ))

        XCTAssertThrowsError(try adapter.setParticipation(participation(
            .enabled,
            identity("account-a", "cloud-a", 3)
        )))
        try adapter.setParticipation(participation(.enabled, recreatedIdentity))
        let recreatedEdit = operation(
            "00000000-0000-0000-0000-000000000907",
            base: 1,
            ["contrast": .number(1.2)]
        )
        _ = try adapter.applyLocal(recreatedEdit)
        let recreated = try adapter.load()
        XCTAssertEqual(recreated.pendingOutbox(for: activeIdentity).map(\.operation), [existingEdit])
        XCTAssertEqual(recreated.pendingOutbox(for: recreatedIdentity).map(\.operation), [recreatedEdit])
    }

    func testConfigurationIDIsAccountScopedAndOutboxDoesNotCrossAccounts() throws {
        let fixture = try SyncStoreFixture()
        let deletedIdentity = identity("account-a", "cloud-a", 1)
        let replacementIdentity = identity("account-b", "cloud-a", 2)
        let adapter = try PreferenceSyncPersistenceAdapter(store: PreferenceStore.open(at: fixture.url))
        try adapter.setParticipation(participation(.enabled, deletedIdentity))
        let originalEdit = operation("00000000-0000-0000-0000-000000000908", base: 0, ["brightness": .number(0.6)])
        _ = try adapter.applyLocal(originalEdit)
        let originalEntry = try XCTUnwrap(try adapter.load().pendingOutbox(for: deletedIdentity).first)
        try adapter.recordDeletion(PreferenceSyncStudyDeletionRecord(
            identity: deletedIdentity,
            operationID: "delete-account-a-cloud-a",
            attempt: 1,
            phase: .confirmed,
            zoneIDs: ["preferences"],
            failedZoneIDs: []
        ))

        try adapter.setParticipation(participation(.enabled, replacementIdentity))
        let replacementEdit = operation(
            "00000000-0000-0000-0000-000000000909",
            base: 1,
            ["contrast": .number(1.2)]
        )
        _ = try adapter.applyLocal(replacementEdit)
        XCTAssertFalse(try adapter.acknowledge(originalEntry))

        let snapshot = try adapter.load()
        XCTAssertEqual(snapshot.pendingOutbox(for: deletedIdentity).map(\.operation), [originalEdit])
        XCTAssertEqual(snapshot.pendingOutbox(for: replacementIdentity).map(\.operation), [replacementEdit])
    }

    func testOrdinaryApplyRejectsMixedSharedAndDeviceOnlyFieldsWithoutWritingEither() throws {
        let fixture = try SyncStoreFixture()
        let identity = identity("account-a", "cloud-a", 1)
        let store = try PreferenceStore.open(at: fixture.url)
        let adapter = PreferenceSyncPersistenceAdapter(store: store)
        try adapter.setParticipation(participation(.enabled, identity))
        let mixedOperation = operation(
            "00000000-0000-0000-0000-000000000910",
            base: 0,
            ["link": .string("https://example.test"), "paused": .bool(true)]
        )

        XCTAssertThrowsError(try store.apply(mixedOperation))

        XCTAssertNil(try adapter.read(.global).fields["link"])
        XCTAssertNil(try adapter.read(.global).fields["paused"])
        XCTAssertTrue(try adapter.load().pendingOutbox(for: identity).isEmpty)
    }

    func testCatalogAndVersionOneThemeCreationConvergeInEitherDeliveryOrder() throws {
        let identity = identity("account-a", "cloud-a", 1)
        let theme = try PreferenceScope(kind: .theme, themeID: "sync-forest")
        let sourceFixture = try SyncStoreFixture()
        let sourceAdapter = try PreferenceSyncPersistenceAdapter(store: PreferenceStore.open(at: sourceFixture.url))
        try sourceAdapter.setParticipation(participation(.enabled, identity))
        let creation = operation(
            "00000000-0000-0000-0000-000000000311",
            base: 0,
            ["link": .string("#287a43")],
            expected: nil,
            scope: theme
        )
        _ = try sourceAdapter.applyLocal(creation)
        _ = try sourceAdapter.applyLocalCatalog(ThemeCatalogOperation(
            operationID: "00000000-0000-0000-0000-000000000312",
            baseRevision: 1,
            themeID: "sync-forest",
            action: .rename(name: "Forest")
        ))
        let sourceOutbox = try sourceAdapter.load()
        let appearanceEntry = try XCTUnwrap(sourceOutbox.pendingOutbox(for: identity).first)
        let catalogEntry = try XCTUnwrap(sourceOutbox.pendingCatalogOutbox(for: identity).first)
        XCTAssertEqual(appearanceEntry.themeIncarnation, catalogEntry.mutation.incarnation)

        let catalogFirstFixture = try SyncStoreFixture()
        let catalogFirst = try PreferenceSyncPersistenceAdapter(store: PreferenceStore
            .open(at: catalogFirstFixture.url))
        try catalogFirst.setParticipation(participation(.enabled, identity))
        _ = try catalogFirst.applyRemoteChanges(
            [],
            catalogMutations: [catalogEntry.mutation],
            checkpoint: PreferenceSyncStudyCheckpoint(
                identity: identity,
                engineState: Data([1]),
                changeToken: Data([1])
            )
        )
        _ = try catalogFirst.applyRemoteChanges(
            [appearanceEntry.remoteEdit],
            catalogMutations: [],
            checkpoint: PreferenceSyncStudyCheckpoint(
                identity: identity,
                engineState: Data([2]),
                changeToken: Data([2])
            )
        )

        let appearanceFirstFixture = try SyncStoreFixture()
        let appearanceFirst = try PreferenceSyncPersistenceAdapter(store: PreferenceStore
            .open(at: appearanceFirstFixture.url))
        try appearanceFirst.setParticipation(participation(.enabled, identity))
        _ = try appearanceFirst.applyRemoteChanges(
            [appearanceEntry.remoteEdit],
            catalogMutations: [],
            checkpoint: PreferenceSyncStudyCheckpoint(
                identity: identity,
                engineState: Data([1]),
                changeToken: Data([1])
            )
        )
        let catalogAfterAppearance = try PreferenceStore.open(at: appearanceFirstFixture.url).readThemeCatalog()
        XCTAssertEqual(catalogAfterAppearance.themes.map(\.themeID), ["sync-forest"])
        XCTAssertEqual(catalogAfterAppearance.themes.first?.isDeleted, false)
        XCTAssertTrue(try appearanceFirst.load().catalogOutbox.isEmpty)
        _ = try appearanceFirst.applyRemoteChanges(
            [],
            catalogMutations: [catalogEntry.mutation],
            checkpoint: PreferenceSyncStudyCheckpoint(
                identity: identity,
                engineState: Data([2]),
                changeToken: Data([2])
            )
        )

        let firstTheme = try catalogFirst.read(theme)
        let secondTheme = try appearanceFirst.read(theme)
        XCTAssertEqual(firstTheme.incarnation, appearanceEntry.themeIncarnation)
        XCTAssertEqual(secondTheme.incarnation, appearanceEntry.themeIncarnation)
        XCTAssertEqual(firstTheme.fields, ["link": .string("#287a43")])
        XCTAssertEqual(secondTheme.fields, firstTheme.fields)
        XCTAssertEqual(
            try PreferenceStore.open(at: catalogFirstFixture.url).readThemeCatalog().themes.first?.displayName,
            "Forest"
        )
        XCTAssertEqual(
            try PreferenceStore.open(at: appearanceFirstFixture.url).readThemeCatalog().themes.first?.displayName,
            "Forest"
        )
        XCTAssertTrue(try catalogFirst.load().outbox.isEmpty)
        XCTAssertTrue(try catalogFirst.load().catalogOutbox.isEmpty)
        XCTAssertTrue(try appearanceFirst.load().outbox.isEmpty)
        XCTAssertTrue(try appearanceFirst.load().catalogOutbox.isEmpty)
    }

    func testCatalogVersionOrdersRenameAcrossDifferentLocalRevisionCounts() throws {
        let syncIdentity = identity("account-a", "cloud-a", 1)
        let sourceFixture = try SyncStoreFixture()
        let sourceStore = try PreferenceStore.open(at: sourceFixture.url)
        for index in 0 ..< 100 {
            let snapshot = try sourceStore.read(.global)
            _ = try sourceStore.apply(PreferenceOperation(
                operationID: UUID().uuidString,
                baseRevision: snapshot.revision,
                target: PreferenceTarget(scope: .global, expected: snapshot.incarnation),
                action: .edit,
                edits: ["brightness": .number(Double(index))]
            ))
        }
        let sourceAdapter = PreferenceSyncPersistenceAdapter(store: sourceStore)
        try sourceAdapter.setParticipation(participation(.enabled, syncIdentity))
        let sourceRevision = try sourceStore.read(.global).revision
        _ = try sourceAdapter.applyLocalCatalog(ThemeCatalogOperation(
            operationID: "00000000-0000-0000-0000-000000000931",
            baseRevision: sourceRevision,
            themeID: "cross-device-rename",
            action: .create(name: "Forest", appearance: [:])
        ))
        let creation = try XCTUnwrap(try sourceAdapter.load().pendingCatalogOutbox(for: syncIdentity).first)

        let receiverFixture = try SyncStoreFixture()
        let receiverStore = try PreferenceStore.open(at: receiverFixture.url)
        let receiverAdapter = PreferenceSyncPersistenceAdapter(store: receiverStore)
        try receiverAdapter.setParticipation(participation(.enabled, syncIdentity))
        _ = try receiverAdapter.applyRemoteChanges(
            [],
            catalogMutations: [creation.mutation],
            checkpoint: PreferenceSyncStudyCheckpoint(
                identity: syncIdentity,
                engineState: Data([1]),
                changeToken: Data([1])
            )
        )
        let receiverRevision = try receiverStore.read(.global).revision
        _ = try receiverAdapter.applyLocalCatalog(ThemeCatalogOperation(
            operationID: "00000000-0000-0000-0000-000000000932",
            baseRevision: receiverRevision,
            themeID: "cross-device-rename",
            action: .rename(name: "Pine")
        ))
        let rename = try XCTUnwrap(try receiverAdapter.load().pendingCatalogOutbox(for: syncIdentity).first {
            $0.mutation.operationID == "00000000-0000-0000-0000-000000000932"
        })
        XCTAssertLessThan(rename.mutation.baseRevision, creation.mutation.baseRevision)
        XCTAssertEqual(rename.mutation.catalogVersion, creation.mutation.catalogVersion + 1)

        _ = try sourceAdapter.applyRemoteChanges(
            [],
            catalogMutations: [rename.mutation],
            checkpoint: PreferenceSyncStudyCheckpoint(
                identity: syncIdentity,
                engineState: Data([2]),
                changeToken: Data([2])
            )
        )
        XCTAssertEqual(try sourceStore.readThemeCatalog().themes.first?.requestedName, "Pine")
    }

    func testCatalogOrderingMigrationUpgradesPendingLegacyMutationsAndRetries() throws {
        let syncIdentity = identity("account-a", "cloud-a", 1)
        let fixture = try SyncStoreFixture()
        let store = try PreferenceStore.open(at: fixture.url)
        let adapter = PreferenceSyncPersistenceAdapter(store: store)
        try adapter.setParticipation(participation(.enabled, syncIdentity))
        let create = ThemeCatalogOperation(
            operationID: "00000000-0000-0000-0000-000000000939",
            baseRevision: 0,
            themeID: "legacy-outbox-theme",
            action: .create(name: "Forest", appearance: ["background": .string("#123456")])
        )
        let createReceipt = try adapter.applyLocalCatalog(create)
        let rename = ThemeCatalogOperation(
            operationID: "00000000-0000-0000-0000-000000000940",
            baseRevision: 1,
            themeID: "legacy-outbox-theme",
            action: .rename(name: "Pine")
        )
        let renameReceipt = try adapter.applyLocalCatalog(rename)
        let renameAgain = ThemeCatalogOperation(
            operationID: "00000000-0000-0000-0000-000000000944",
            baseRevision: 2,
            themeID: "legacy-outbox-theme",
            action: .rename(name: "Birch")
        )
        let renameAgainReceipt = try adapter.applyLocalCatalog(renameAgain)
        let oldOutbox = try adapter.load().pendingCatalogOutbox(for: syncIdentity)
        XCTAssertEqual(oldOutbox.map(\.mutation.catalogVersion), [1, 2, 3])

        let historical = try SyncHistoricalDatabase(fixture.url)
        for entry in oldOutbox {
            let historicalMutation: PreferenceSyncStudyCatalogMutation
            let oldOutboxPayload: String
            let oldReceiptPayload: String
            if entry.mutation.operationID == rename.operationID || entry.mutation.operationID == renameAgain
                .operationID {
                let historicalVersion = entry.mutation.operationID == rename.operationID ? 2 : 25
                historicalMutation = PreferenceSyncStudyCatalogMutation(
                    operationID: entry.mutation.operationID,
                    baseRevision: entry.mutation.baseRevision,
                    themeID: entry.mutation.themeID,
                    incarnation: entry.mutation.incarnation,
                    requestedName: entry.mutation.requestedName,
                    appearance: entry.mutation.appearance,
                    isDeleted: entry.mutation.isDeleted,
                    replacement: entry.mutation.replacement,
                    catalogVersion: historicalVersion,
                    isCreation: false
                )
                let outboxEntry = PreferenceSyncStudyCatalogOutboxEntry(
                    identity: entry.identity,
                    mutation: historicalMutation
                )
                oldOutboxPayload = try String(decoding: JSONEncoder().encode(outboxEntry), as: UTF8.self)
                oldReceiptPayload = try String(decoding: JSONEncoder().encode(historicalMutation), as: UTF8.self)
            } else {
                historicalMutation = try legacyCatalogMutation(entry.mutation)
                oldOutboxPayload = try legacyCatalogOutboxPayload(
                    identity: entry.identity,
                    mutation: historicalMutation
                )
                oldReceiptPayload = try legacyCatalogMutationJSON(historicalMutation)
            }
            try historical.execute("""
            UPDATE study_sync_catalog_outbox SET payload='\(sqlQuoted(oldOutboxPayload))'
            WHERE operation_id='\(entry.mutation.operationID)'
            """)
            try historical.execute("""
            UPDATE theme_catalog_receipts SET sync_payload='\(sqlQuoted(oldReceiptPayload))'
            WHERE operation_id='\(entry.mutation.operationID)'
            """)
        }
        try historical.execute("ALTER TABLE theme_catalog DROP COLUMN catalog_version; PRAGMA user_version=3;")

        let migratedStore = try PreferenceStore.open(at: fixture.url)
        let migratedAdapter = PreferenceSyncPersistenceAdapter(store: migratedStore)
        let migratedOutbox = try migratedAdapter.load().pendingCatalogOutbox(for: syncIdentity)
        XCTAssertEqual(migratedOutbox.map(\.mutation.operationID), oldOutbox.map(\.mutation.operationID))
        XCTAssertEqual(migratedOutbox.map(\.mutation.baseRevision), [0, 1, 2])
        XCTAssertEqual(migratedOutbox.map(\.mutation.catalogVersion), [4, 5, 25])
        XCTAssertTrue(migratedOutbox.allSatisfy(\.mutation.catalogVersionWasPresent))
        XCTAssertTrue(migratedOutbox.allSatisfy { !$0.mutation.isCreation })
        XCTAssertFalse(migratedOutbox[0].mutation.isCreationWasPresent)
        XCTAssertTrue(migratedOutbox[1].mutation.isCreationWasPresent)
        XCTAssertTrue(migratedOutbox[0].mutation.catalogVersionWasMigrated)
        XCTAssertNil(migratedOutbox[0].mutation.catalogVersionBeforeMigration)
        XCTAssertTrue(migratedOutbox[1].mutation.catalogVersionWasMigrated)
        XCTAssertEqual(migratedOutbox[1].mutation.catalogVersionBeforeMigration, 2)
        XCTAssertFalse(migratedOutbox[2].mutation.catalogVersionWasMigrated)

        let migratedCreate = migratedOutbox[0].mutation
        let currentFormatCreateRetry = PreferenceSyncStudyCatalogMutation(
            operationID: migratedCreate.operationID,
            baseRevision: migratedCreate.baseRevision,
            themeID: migratedCreate.themeID,
            incarnation: migratedCreate.incarnation,
            requestedName: migratedCreate.requestedName,
            appearance: migratedCreate.appearance,
            isDeleted: migratedCreate.isDeleted,
            replacement: migratedCreate.replacement,
            catalogVersion: migratedCreate.catalogVersion,
            isCreation: true
        )
        _ = try migratedAdapter.applyRemoteChanges(
            [],
            catalogMutations: [currentFormatCreateRetry],
            checkpoint: PreferenceSyncStudyCheckpoint(
                identity: syncIdentity,
                engineState: Data([0]),
                changeToken: Data([0])
            )
        )

        let migratedRename = migratedOutbox[1].mutation
        let originalVersionedRenameRetry = PreferenceSyncStudyCatalogMutation(
            operationID: migratedRename.operationID,
            baseRevision: migratedRename.baseRevision,
            themeID: migratedRename.themeID,
            incarnation: migratedRename.incarnation,
            requestedName: migratedRename.requestedName,
            appearance: migratedRename.appearance,
            isDeleted: migratedRename.isDeleted,
            replacement: migratedRename.replacement,
            catalogVersion: 2,
            isCreation: false
        )
        _ = try migratedAdapter.applyRemoteChanges(
            [],
            catalogMutations: [originalVersionedRenameRetry],
            checkpoint: PreferenceSyncStudyCheckpoint(
                identity: syncIdentity,
                engineState: Data([1]),
                changeToken: Data([1])
            )
        )
        _ = try migratedAdapter.applyRemoteChanges(
            [],
            catalogMutations: [migratedRename],
            checkpoint: PreferenceSyncStudyCheckpoint(
                identity: syncIdentity,
                engineState: Data([2]),
                changeToken: Data([2])
            )
        )
        let reusedRename = PreferenceSyncStudyCatalogMutation(
            operationID: migratedRename.operationID,
            baseRevision: migratedRename.baseRevision,
            themeID: migratedRename.themeID,
            incarnation: migratedRename.incarnation,
            requestedName: migratedRename.requestedName,
            appearance: migratedRename.appearance,
            isDeleted: migratedRename.isDeleted,
            replacement: migratedRename.replacement,
            catalogVersion: 6,
            isCreation: false
        )
        XCTAssertThrowsError(try migratedAdapter.applyRemoteChanges(
            [],
            catalogMutations: [reusedRename],
            checkpoint: PreferenceSyncStudyCheckpoint(
                identity: syncIdentity,
                engineState: Data([3]),
                changeToken: Data([3])
            )
        )) { error in
            XCTAssertEqual(error as? PreferenceStoreError, .operationIDReused)
        }

        XCTAssertEqual(try migratedAdapter.applyLocalCatalog(create), createReceipt)
        XCTAssertEqual(try migratedAdapter.applyLocalCatalog(rename), renameReceipt)
        XCTAssertEqual(try migratedAdapter.applyLocalCatalog(renameAgain), renameAgainReceipt)
        XCTAssertEqual(try migratedAdapter.load().pendingCatalogOutbox(for: syncIdentity), migratedOutbox)

        let nextRename = ThemeCatalogOperation(
            operationID: "00000000-0000-0000-0000-000000000941",
            baseRevision: 3,
            themeID: "legacy-outbox-theme",
            action: .rename(name: "Cedar")
        )
        _ = try migratedAdapter.applyLocalCatalog(nextRename)
        let afterNextRename = try migratedAdapter.load().pendingCatalogOutbox(for: syncIdentity)
        XCTAssertEqual(afterNextRename.map(\.mutation.catalogVersion), [4, 5, 25, 26])

        let legacyCreate = try legacyCatalogMutation(oldOutbox[0].mutation)
        _ = try migratedAdapter.applyRemoteChanges(
            [],
            catalogMutations: [legacyCreate],
            checkpoint: PreferenceSyncStudyCheckpoint(
                identity: syncIdentity,
                engineState: Data([4]),
                changeToken: Data([4])
            )
        )
        _ = try migratedAdapter.applyRemoteChanges(
            [],
            catalogMutations: [migratedOutbox[0].mutation],
            checkpoint: PreferenceSyncStudyCheckpoint(
                identity: syncIdentity,
                engineState: Data([5]),
                changeToken: Data([5])
            )
        )
        XCTAssertEqual(try migratedStore.readThemeCatalog().themes.first?.requestedName, "Cedar")
    }

    func testCatalogOrderingMigrationRollsBackAndRetriesAfterMalformedPendingPayload() throws {
        let syncIdentity = identity("account-a", "cloud-a", 1)
        let fixture = try SyncStoreFixture()
        let adapter = try PreferenceSyncPersistenceAdapter(store: PreferenceStore.open(at: fixture.url))
        try adapter.setParticipation(participation(.enabled, syncIdentity))
        _ = try adapter.applyLocalCatalog(ThemeCatalogOperation(
            operationID: "00000000-0000-0000-0000-000000000942",
            baseRevision: 0,
            themeID: "migration-atomicity-theme",
            action: .create(name: "Atomic", appearance: [:])
        ))
        let entry = try XCTUnwrap(try adapter.load().pendingCatalogOutbox(for: syncIdentity).first)
        let oldMutation = try legacyCatalogMutation(entry.mutation)
        let oldPayload = try legacyCatalogOutboxPayload(identity: entry.identity, mutation: oldMutation)
        let historical = try SyncHistoricalDatabase(fixture.url)
        try historical.execute("""
        UPDATE study_sync_catalog_outbox SET payload='malformed' WHERE operation_id='\(entry.mutation.operationID)';
        ALTER TABLE theme_catalog DROP COLUMN catalog_version;
        PRAGMA user_version=3;
        """)

        XCTAssertThrowsError(try PreferenceStore.open(at: fixture.url))
        XCTAssertEqual(try historical.integer("PRAGMA user_version"), 3)
        XCTAssertEqual(
            try historical
                .integer("SELECT count(*) FROM pragma_table_info('theme_catalog') WHERE name='catalog_version'"),
            0
        )
        XCTAssertEqual(
            try historical
                .text(
                    "SELECT payload FROM study_sync_catalog_outbox WHERE operation_id='\(entry.mutation.operationID)'"
                ),
            "malformed"
        )

        try historical.execute("""
        UPDATE study_sync_catalog_outbox SET payload='\(sqlQuoted(oldPayload))'
        WHERE operation_id='\(entry.mutation.operationID)'
        """)
        let repairedStore = try PreferenceStore.open(at: fixture.url)
        let repaired = try PreferenceSyncPersistenceAdapter(store: repairedStore).load()
        XCTAssertEqual(repaired.pendingCatalogOutbox(for: syncIdentity).first?.mutation.catalogVersion, 2)
        XCTAssertEqual(try historical.integer("PRAGMA user_version"), 4)
    }

    func testCatalogCreationMergesOnlyFieldsWithoutLaterVersionOneRevisions() throws {
        let syncIdentity = identity("account-a", "cloud-a", 1)
        let sourceFixture = try SyncStoreFixture()
        let sourceAdapter = try PreferenceSyncPersistenceAdapter(store: PreferenceStore.open(at: sourceFixture.url))
        try sourceAdapter.setParticipation(participation(.enabled, syncIdentity))
        let theme = try PreferenceScope(kind: .theme, themeID: "field-merge-theme")
        _ = try sourceAdapter.applyLocalCatalog(ThemeCatalogOperation(
            operationID: "00000000-0000-0000-0000-000000000933",
            baseRevision: 0,
            themeID: "field-merge-theme",
            action: .create(name: "Field Merge", appearance: [
                "background": .string("#123456"),
                "link": .string("blue"),
            ])
        ))
        let created = try PreferenceStore.open(at: sourceFixture.url).read(theme)
        let edit = PreferenceOperation(
            operationID: "00000000-0000-0000-0000-000000000934",
            baseRevision: created.revision,
            target: PreferenceTarget(scope: theme, expected: created.incarnation),
            action: .edit,
            edits: ["link": .null, "text": .string("#f0f0f0")]
        )
        _ = try sourceAdapter.applyLocal(edit)
        let sourceOutbox = try sourceAdapter.load()
        let currentCatalogMutation = try XCTUnwrap(sourceOutbox.pendingCatalogOutbox(for: syncIdentity).first?.mutation)
        let catalogMutation = try legacyCatalogMutation(currentCatalogMutation)
        let remoteEdit = try XCTUnwrap(sourceOutbox.pendingOutbox(for: syncIdentity).first?.remoteEdit)

        for catalogFirst in [true, false] {
            let fixture = try SyncStoreFixture()
            let store = try PreferenceStore.open(at: fixture.url)
            let adapter = PreferenceSyncPersistenceAdapter(store: store)
            try adapter.setParticipation(participation(.enabled, syncIdentity))
            let first: ([PreferenceSyncStudyRemotePreferenceEdit], [PreferenceSyncStudyCatalogMutation]) = catalogFirst
                ? ([], [catalogMutation])
                : ([remoteEdit], [])
            _ = try adapter.applyRemoteChanges(
                first.0,
                catalogMutations: first.1,
                checkpoint: PreferenceSyncStudyCheckpoint(
                    identity: syncIdentity,
                    engineState: Data([1]),
                    changeToken: Data([1])
                )
            )
            let second: ([PreferenceSyncStudyRemotePreferenceEdit], [PreferenceSyncStudyCatalogMutation]) = catalogFirst
                ? ([remoteEdit], [])
                : ([], [catalogMutation])
            _ = try adapter.applyRemoteChanges(
                second.0,
                catalogMutations: second.1,
                checkpoint: PreferenceSyncStudyCheckpoint(
                    identity: syncIdentity,
                    engineState: Data([2]),
                    changeToken: Data([2])
                )
            )

            let snapshot = try store.read(theme)
            XCTAssertEqual(snapshot.incarnation, created.incarnation)
            XCTAssertEqual(snapshot.fields, ["background": .string("#123456"), "text": .string("#f0f0f0")])
        }
    }

    func testEmptyRemoteCatalogCreationMaterializesAThemeUsableByLifecycleOperations() throws {
        let syncIdentity = identity("account-a", "cloud-a", 1)
        let sourceFixture = try SyncStoreFixture()
        let sourceAdapter = try PreferenceSyncPersistenceAdapter(store: PreferenceStore.open(at: sourceFixture.url))
        try sourceAdapter.setParticipation(participation(.enabled, syncIdentity))
        _ = try sourceAdapter.applyLocalCatalog(ThemeCatalogOperation(
            operationID: "00000000-0000-0000-0000-000000000935",
            baseRevision: 0,
            themeID: "empty-remote-theme",
            action: .create(name: "Empty", appearance: [:])
        ))
        let currentMutation = try XCTUnwrap(try sourceAdapter.load()
            .pendingCatalogOutbox(for: syncIdentity)
            .first?
            .mutation)
        let mutation = try legacyCatalogMutation(currentMutation)

        let receiverFixture = try SyncStoreFixture()
        let store = try PreferenceStore.open(at: receiverFixture.url)
        let adapter = PreferenceSyncPersistenceAdapter(store: store)
        try adapter.setParticipation(participation(.enabled, syncIdentity))
        _ = try adapter.applyRemoteChanges(
            [],
            catalogMutations: [mutation],
            checkpoint: PreferenceSyncStudyCheckpoint(
                identity: syncIdentity,
                engineState: Data([1]),
                changeToken: Data([1])
            )
        )
        let theme = try PreferenceScope(kind: .theme, themeID: "empty-remote-theme")
        XCTAssertEqual(try store.read(theme).incarnation, mutation.incarnation)

        _ = try store.applyThemeCatalog(ThemeCatalogOperation(
            operationID: "00000000-0000-0000-0000-000000000936",
            baseRevision: 1,
            themeID: "empty-remote-theme",
            action: .rename(name: "Empty Renamed")
        ))
        _ = try store.applyThemeCatalog(ThemeCatalogOperation(
            operationID: "00000000-0000-0000-0000-000000000937",
            baseRevision: 2,
            themeID: "empty-remote-copy",
            action: .duplicate(sourceThemeID: "empty-remote-theme", name: "Empty Copy")
        ))
        _ = try store.applyThemeCatalog(ThemeCatalogOperation(
            operationID: "00000000-0000-0000-0000-000000000938",
            baseRevision: 3,
            themeID: "empty-remote-theme",
            action: .delete(replacement: .replace(with: "empty-remote-copy"))
        ))
        let retired = try XCTUnwrap(try store.readThemeCatalog().themes.first { $0.themeID == "empty-remote-theme" })
        XCTAssertEqual(retired.replacement, .replace(with: "empty-remote-copy"))
        XCTAssertEqual(
            try store.read(PreferenceScope(kind: .theme, themeID: "empty-remote-copy")).incarnation != nil,
            true
        )
    }

    func testLocalCatalogRetryAfterRemoteEchoReturnsRecordedReceipt() throws {
        let fixture = try SyncStoreFixture()
        let syncIdentity = identity("account-a", "cloud-a", 1)
        let store = try PreferenceStore.open(at: fixture.url)
        let adapter = PreferenceSyncPersistenceAdapter(store: store)
        try adapter.setParticipation(participation(.enabled, syncIdentity))
        let operation = ThemeCatalogOperation(
            operationID: "00000000-0000-0000-0000-000000000390",
            baseRevision: 0,
            themeID: "echo-forest",
            action: .create(name: "Echo Forest", appearance: ["link": .string("#287a43")])
        )

        let firstReceipt = try adapter.applyLocalCatalog(operation)
        let originalOutbox = try XCTUnwrap(adapter.load().pendingCatalogOutbox(for: syncIdentity).first)
        XCTAssertTrue(try adapter.applyRemoteChanges(
            [],
            catalogMutations: [originalOutbox.mutation],
            checkpoint: PreferenceSyncStudyCheckpoint(
                identity: syncIdentity,
                engineState: Data([1]),
                changeToken: Data([1])
            )
        )
        .isEmpty)

        XCTAssertEqual(try adapter.applyLocalCatalog(operation), firstReceipt)
        let changedRetry = ThemeCatalogOperation(
            operationID: operation.operationID,
            baseRevision: operation.baseRevision,
            themeID: operation.themeID,
            action: .create(name: "Changed Echo Forest", appearance: ["link": .string("#287a43")])
        )
        XCTAssertThrowsError(try adapter.applyLocalCatalog(changedRetry)) {
            XCTAssertEqual(($0 as? PreferenceStoreError)?.code, "operationIDReused")
        }
        XCTAssertEqual(try store.read(.global).revision, firstReceipt.revision)
        XCTAssertEqual(try adapter.load().pendingCatalogOutbox(for: syncIdentity), [originalOutbox])
    }

    func testRemoteCatalogAndAppearanceBatchRollsBackWithItsCheckpoint() throws {
        let fixture = try SyncStoreFixture()
        let syncIdentity = identity("account-a", "cloud-a", 1)
        let store = try PreferenceStore.open(at: fixture.url)
        let adapter = PreferenceSyncPersistenceAdapter(store: store)
        try adapter.setParticipation(participation(.enabled, syncIdentity))
        let theme = try PreferenceScope(kind: .theme, themeID: "rollback-theme")
        let rejectedEdit = operation(
            "00000000-0000-0000-0000-000000000313",
            base: 0,
            ["link": .string("#287a43")],
            expected: "stale-incarnation",
            scope: theme
        )
        let mutation = PreferenceSyncStudyCatalogMutation(
            operationID: "00000000-0000-0000-0000-000000000314",
            baseRevision: 0,
            themeID: "rollback-theme",
            incarnation: "rollback-incarnation",
            requestedName: "Rollback",
            appearance: [:],
            isDeleted: false,
            replacement: nil
        )
        let checkpoint = PreferenceSyncStudyCheckpoint(
            identity: syncIdentity,
            engineState: Data("rolled-back".utf8),
            changeToken: Data("rolled-back-token".utf8)
        )

        XCTAssertThrowsError(try adapter.applyRemoteChanges(
            [PreferenceSyncStudyRemotePreferenceEdit(operation: rejectedEdit, themeIncarnation: mutation.incarnation)],
            catalogMutations: [mutation],
            checkpoint: checkpoint
        ))
        XCTAssertTrue(try store.readThemeCatalog().themes.isEmpty)
        XCTAssertEqual(try store.read(.global).revision, 0)
        XCTAssertNil(try adapter.load().metadata.checkpoint)
        XCTAssertTrue(try adapter.load().outbox.isEmpty)
        XCTAssertTrue(try adapter.load().catalogOutbox.isEmpty)
    }

    func testDeleteFirstDeliveryConsumesStaleThemeEditAndAdvancesCheckpoint() throws {
        let fixture = try SyncStoreFixture()
        let syncIdentity = identity("account-a", "cloud-a", 1)
        let store = try PreferenceStore.open(at: fixture.url)
        let adapter = PreferenceSyncPersistenceAdapter(store: store)
        try adapter.setParticipation(participation(.enabled, syncIdentity))
        let themeID = "delete-first-theme"
        let theme = try PreferenceScope(kind: .theme, themeID: themeID)
        let incarnation = "delete-first-incarnation"
        let created = PreferenceSyncStudyCatalogMutation(
            operationID: "40000000-0000-4000-8000-000000000003",
            baseRevision: 0,
            themeID: themeID,
            incarnation: incarnation,
            requestedName: "Delete First",
            appearance: [:],
            isDeleted: false,
            replacement: nil
        )
        let firstCheckpoint = PreferenceSyncStudyCheckpoint(
            identity: syncIdentity,
            engineState: Data([1]),
            changeToken: Data([1])
        )
        _ = try adapter.applyRemoteChanges([], catalogMutations: [created], checkpoint: firstCheckpoint)

        let deletion = PreferenceSyncStudyCatalogMutation(
            operationID: "40000000-0000-4000-8000-000000000004",
            baseRevision: 1,
            themeID: themeID,
            incarnation: incarnation,
            requestedName: "Delete First",
            appearance: [:],
            isDeleted: true,
            replacement: .inherit
        )
        let deletionCheckpoint = PreferenceSyncStudyCheckpoint(
            identity: syncIdentity,
            engineState: Data([2]),
            changeToken: Data([2])
        )
        _ = try adapter.applyRemoteChanges([], catalogMutations: [deletion], checkpoint: deletionCheckpoint)

        let staleEdit = operation(
            "40000000-0000-4000-8000-000000000005",
            base: 1,
            ["link": .string("#287a43")],
            expected: incarnation,
            scope: theme
        )
        let finalCheckpoint = PreferenceSyncStudyCheckpoint(
            identity: syncIdentity,
            engineState: Data([3]),
            changeToken: Data([3])
        )
        let snapshots = try adapter.applyRemoteChanges(
            [PreferenceSyncStudyRemotePreferenceEdit(operation: staleEdit, themeIncarnation: incarnation)],
            catalogMutations: [],
            checkpoint: finalCheckpoint
        )

        XCTAssertTrue(snapshots.isEmpty)
        XCTAssertNil(try store.read(theme).incarnation)
        XCTAssertTrue(try XCTUnwrap(store.readThemeCatalog().themes.first).isDeleted)
        XCTAssertEqual(try adapter.load().metadata.checkpoint, finalCheckpoint)
        XCTAssertTrue(try adapter.load().outbox.isEmpty)
        XCTAssertTrue(try adapter.load().catalogOutbox.isEmpty)
    }

    func testRemoteCatalogOperationIDCannotBeReusedByEitherLocalOperationPath() throws {
        let sharedID = "40000000-0000-4000-8000-000000000009"
        let syncIdentity = identity("account-a", "cloud-a", 1)
        let mutation = PreferenceSyncStudyCatalogMutation(
            operationID: sharedID,
            baseRevision: 0,
            themeID: "remote-id-theme",
            incarnation: "remote-id-incarnation",
            requestedName: "Remote ID",
            appearance: [:],
            isDeleted: false,
            replacement: nil
        )

        let remoteFirstFixture = try SyncStoreFixture()
        let remoteFirstStore = try PreferenceStore.open(at: remoteFirstFixture.url)
        let remoteFirst = PreferenceSyncPersistenceAdapter(store: remoteFirstStore)
        try remoteFirst.setParticipation(participation(.enabled, syncIdentity))
        let checkpoint = PreferenceSyncStudyCheckpoint(
            identity: syncIdentity,
            engineState: Data([1]),
            changeToken: Data([1])
        )
        _ = try remoteFirst.applyRemoteChanges([], catalogMutations: [mutation], checkpoint: checkpoint)
        let global = try remoteFirstStore.read(.global)
        XCTAssertThrowsError(try remoteFirstStore.apply(PreferenceOperation(
            operationID: sharedID,
            baseRevision: global.revision,
            target: PreferenceTarget(scope: .global, expected: global.incarnation),
            action: .edit,
            edits: ["background": .string("#204060")]
        ))) {
            XCTAssertEqual(($0 as? PreferenceStoreError)?.code, "operationIDReused")
        }
        XCTAssertThrowsError(try remoteFirstStore.applyThemeCatalog(ThemeCatalogOperation(
            operationID: sharedID,
            baseRevision: global.revision,
            themeID: "different-remote-id-theme",
            action: .create(name: "Different", appearance: [:])
        ))) {
            XCTAssertEqual(($0 as? PreferenceStoreError)?.code, "operationIDReused")
        }
        XCTAssertEqual(try remoteFirstStore.read(.global).revision, 1)
        XCTAssertEqual(try remoteFirst.load().metadata.checkpoint, checkpoint)
        XCTAssertTrue(try remoteFirst.load().outbox.isEmpty)
        XCTAssertTrue(try remoteFirst.load().catalogOutbox.isEmpty)

        let localFirstFixture = try SyncStoreFixture()
        let localFirstStore = try PreferenceStore.open(at: localFirstFixture.url)
        let localFirst = PreferenceSyncPersistenceAdapter(store: localFirstStore)
        try localFirst.setParticipation(participation(.enabled, syncIdentity))
        let emptyGlobal = try localFirstStore.read(.global)
        _ = try localFirst.applyLocal(PreferenceOperation(
            operationID: sharedID,
            baseRevision: emptyGlobal.revision,
            target: PreferenceTarget(scope: .global, expected: emptyGlobal.incarnation),
            action: .edit,
            edits: ["background": .string("#204060")]
        ))
        XCTAssertThrowsError(try localFirst.applyRemoteChanges(
            [],
            catalogMutations: [mutation],
            checkpoint: checkpoint
        )) {
            XCTAssertEqual(($0 as? PreferenceStoreError)?.code, "operationIDReused")
        }
        XCTAssertEqual(try localFirstStore.read(.global).revision, 1)
        XCTAssertTrue(try localFirstStore.readThemeCatalog().themes.isEmpty)
        XCTAssertNil(try localFirst.load().metadata.checkpoint)
        XCTAssertEqual(try localFirst.load().outbox.count, 1)
        XCTAssertTrue(try localFirst.load().catalogOutbox.isEmpty)
    }

    func testRemoteCatalogDeletionCannotCommitSelfReplacementOrCheckpoint() throws {
        let fixture = try SyncStoreFixture()
        let store = try PreferenceStore.open(at: fixture.url)
        let adapter = PreferenceSyncPersistenceAdapter(store: store)
        let syncIdentity = identity("account-a", "cloud-a", 1)
        try adapter.setParticipation(participation(.enabled, syncIdentity))
        let mutation = PreferenceSyncStudyCatalogMutation(
            operationID: "40000000-0000-4000-8000-000000000020",
            baseRevision: 0,
            themeID: "self-replacement",
            incarnation: "inc-self-replacement",
            requestedName: "Self replacement",
            appearance: [:],
            isDeleted: true,
            replacement: .replace(with: "self-replacement")
        )
        let checkpoint = PreferenceSyncStudyCheckpoint(
            identity: syncIdentity,
            engineState: Data([1]),
            changeToken: Data([1])
        )

        XCTAssertThrowsError(try adapter.applyRemoteChanges([], catalogMutations: [mutation], checkpoint: checkpoint)) {
            XCTAssertEqual(($0 as? PreferenceStoreError)?.code, "invalidOperation")
        }
        XCTAssertEqual(try store.read(.global).revision, 0)
        XCTAssertTrue(try store.readThemeCatalog().themes.isEmpty)
        XCTAssertNil(try adapter.load().metadata.checkpoint)
        XCTAssertTrue(try adapter.load().catalogOutbox.isEmpty)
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

    func testFailedAndUncertainDeletionRetriesKeepAllOutstandingZones() throws {
        let fixture = try SyncStoreFixture()
        let adapter = try PreferenceSyncPersistenceAdapter(store: PreferenceStore.open(at: fixture.url))
        let outstandingZones: Set = ["preferences", "metadata"]

        for (configurationID, phase) in [
            ("cloud-uncertain", PreferenceSyncStudyDeletionPhase.uncertain),
            ("cloud-failed", .failed),
        ] {
            let identity = identity("account-a", configurationID, 1)
            let original = PreferenceSyncStudyDeletionRecord(
                identity: identity,
                operationID: "delete-\(configurationID)",
                attempt: 1,
                phase: phase,
                zoneIDs: outstandingZones,
                failedZoneIDs: []
            )
            try adapter.recordDeletion(original)

            let wrongRetry = PreferenceSyncStudyDeletionRecord(
                identity: identity,
                operationID: original.operationID,
                attempt: 2,
                phase: .pending,
                zoneIDs: ["metadata"],
                failedZoneIDs: []
            )
            try adapter.recordDeletion(wrongRetry)
            XCTAssertEqual(try adapter.load().metadata.deletions.first { $0.identity == identity }, original)

            let retry = PreferenceSyncStudyDeletionRecord(
                identity: identity,
                operationID: original.operationID,
                attempt: 2,
                phase: .pending,
                zoneIDs: outstandingZones,
                failedZoneIDs: []
            )
            try adapter.recordDeletion(retry)
            XCTAssertEqual(try adapter.load().metadata.deletions.first { $0.identity == identity }, retry)
        }
    }

    func testPartialDeletionRetryUsesOnlyFailedZonesAndRejectsFalseConfirmation() throws {
        let fixture = try SyncStoreFixture()
        let identity = identity("account-a", "cloud-partial", 1)
        let adapter = try PreferenceSyncPersistenceAdapter(store: PreferenceStore.open(at: fixture.url))
        try adapter.setParticipation(participation(.enabled, identity))
        let partialFailure = PreferenceSyncStudyDeletionRecord(
            identity: identity,
            operationID: "delete-partial",
            attempt: 1,
            phase: .partialFailure,
            zoneIDs: ["preferences", "metadata"],
            failedZoneIDs: ["metadata"]
        )
        try adapter.recordDeletion(partialFailure)

        let reopened = try PreferenceSyncPersistenceAdapter(store: PreferenceStore.open(at: fixture.url))
        let wrongRetry = PreferenceSyncStudyDeletionRecord(
            identity: identity,
            operationID: partialFailure.operationID,
            attempt: 2,
            phase: .pending,
            zoneIDs: ["preferences"],
            failedZoneIDs: []
        )
        try reopened.recordDeletion(wrongRetry)
        XCTAssertEqual(try reopened.load().metadata.deletions, [partialFailure])

        let wrongOperationRetry = PreferenceSyncStudyDeletionRecord(
            identity: identity,
            operationID: "replacement-operation",
            attempt: 2,
            phase: .pending,
            zoneIDs: ["metadata"],
            failedZoneIDs: []
        )
        try reopened.recordDeletion(wrongOperationRetry)
        XCTAssertEqual(try reopened.load().metadata.deletions, [partialFailure])

        let falseConfirmation = PreferenceSyncStudyDeletionRecord(
            identity: identity,
            operationID: partialFailure.operationID,
            attempt: 2,
            phase: .confirmed,
            zoneIDs: ["preferences"],
            failedZoneIDs: []
        )
        try reopened.recordDeletion(falseConfirmation)
        XCTAssertEqual(try reopened.load().metadata.deletions, [partialFailure])
        XCTAssertNotEqual(
            try reopened.load().metadata.participation,
            participation(.deletionConfirmed, identity)
        )

        let retry = PreferenceSyncStudyDeletionRecord(
            identity: identity,
            operationID: partialFailure.operationID,
            attempt: 2,
            phase: .pending,
            zoneIDs: ["metadata"],
            failedZoneIDs: []
        )
        try reopened.recordDeletion(retry)
        XCTAssertEqual(try reopened.load().metadata.deletions, [retry])

        let confirmed = PreferenceSyncStudyDeletionRecord(
            identity: identity,
            operationID: retry.operationID,
            attempt: retry.attempt,
            phase: .confirmed,
            zoneIDs: retry.zoneIDs,
            failedZoneIDs: []
        )
        try reopened.recordDeletion(confirmed)
        XCTAssertEqual(try reopened.load().metadata.deletions, [confirmed])
        XCTAssertEqual(try reopened.load().metadata.participation, participation(.deletionConfirmed, identity))
    }

    func testConfirmedConfigurationRetainsNewerAttemptsWithoutAllowingRetries() throws {
        let fixture = try SyncStoreFixture()
        let olderIdentity = identity("account-a", "cloud-a", 1)
        let newerPendingIdentity = identity("account-a", "cloud-a", 2)
        let newerUncertainIdentity = identity("account-a", "cloud-a", 3)
        let adapter = try PreferenceSyncPersistenceAdapter(store: PreferenceStore.open(at: fixture.url))
        try adapter.setParticipation(participation(.enabled, newerUncertainIdentity))

        let outstandingZones: Set = ["preferences", "metadata"]
        let newerPending = PreferenceSyncStudyDeletionRecord(
            identity: newerPendingIdentity,
            operationID: "delete-generation-two",
            attempt: 1,
            phase: .pending,
            zoneIDs: outstandingZones,
            failedZoneIDs: []
        )
        let newerUncertain = PreferenceSyncStudyDeletionRecord(
            identity: newerUncertainIdentity,
            operationID: "delete-generation-three",
            attempt: 1,
            phase: .uncertain,
            zoneIDs: outstandingZones,
            failedZoneIDs: []
        )
        let olderConfirmed = PreferenceSyncStudyDeletionRecord(
            identity: olderIdentity,
            operationID: "delete-generation-one",
            attempt: 1,
            phase: .confirmed,
            zoneIDs: outstandingZones,
            failedZoneIDs: []
        )
        try adapter.recordDeletion(newerPending)
        try adapter.recordDeletion(newerUncertain)
        try adapter.recordDeletion(olderConfirmed)

        let pendingRetry = PreferenceSyncStudyDeletionRecord(
            identity: newerPending.identity,
            operationID: newerPending.operationID,
            attempt: 2,
            phase: .pending,
            zoneIDs: outstandingZones,
            failedZoneIDs: []
        )
        let uncertainRetry = PreferenceSyncStudyDeletionRecord(
            identity: newerUncertain.identity,
            operationID: newerUncertain.operationID,
            attempt: 2,
            phase: .pending,
            zoneIDs: outstandingZones,
            failedZoneIDs: []
        )
        try adapter.recordDeletion(pendingRetry)
        try adapter.recordDeletion(uncertainRetry)

        let snapshot = try adapter.load()
        XCTAssertEqual(snapshot.metadata.deletions, [olderConfirmed, newerPending, newerUncertain])
        XCTAssertEqual(snapshot.metadata.participation, participation(.deletionConfirmed, newerUncertainIdentity))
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

    func testConfirmedDeletionIsTerminalForItsIdentityAndRequiresNewConfiguration() throws {
        let fixture = try SyncStoreFixture()
        let deletedIdentity = identity("account-a", "cloud-a", 1)
        let recreatedIdentity = identity("account-a", "cloud-b", 2)
        let adapter = try PreferenceSyncPersistenceAdapter(store: PreferenceStore.open(at: fixture.url))
        try adapter.setParticipation(participation(.enabled, deletedIdentity))
        let confirmed = PreferenceSyncStudyDeletionRecord(
            identity: deletedIdentity,
            operationID: "delete-terminal-identity",
            attempt: 2,
            phase: .confirmed,
            zoneIDs: ["metadata", "preferences"],
            failedZoneIDs: []
        )
        try adapter.recordDeletion(confirmed)
        try adapter.recordDeletion(PreferenceSyncStudyDeletionRecord(
            identity: deletedIdentity,
            operationID: "new-operation-same-identity",
            attempt: 1,
            phase: .pending,
            zoneIDs: ["replacement-zone"],
            failedZoneIDs: []
        ))

        let snapshot = try adapter.load()
        XCTAssertEqual(snapshot.metadata.deletions, [confirmed])
        XCTAssertEqual(snapshot.metadata.participation, participation(.deletionConfirmed, deletedIdentity))
        XCTAssertThrowsError(try adapter.setParticipation(participation(.enabled, deletedIdentity)))

        try adapter.setParticipation(participation(.enabled, recreatedIdentity))
        XCTAssertEqual(try adapter.load().metadata.participation, participation(.enabled, recreatedIdentity))
    }

    func testDuplicateConfirmedDeletionCannotChangeItsOriginalTargetOrZones() throws {
        let fixture = try SyncStoreFixture()
        let identity = identity("account-a", "cloud-a", 1)
        let adapter = try PreferenceSyncPersistenceAdapter(store: PreferenceStore.open(at: fixture.url))
        try adapter.setParticipation(participation(.enabled, identity))
        let uncertain = PreferenceSyncStudyDeletionRecord(
            identity: identity,
            operationID: "delete-fixed-target",
            attempt: 1,
            phase: .uncertain,
            zoneIDs: ["preferences", "metadata"],
            failedZoneIDs: []
        )
        try adapter.recordDeletion(uncertain)
        let retry = PreferenceSyncStudyDeletionRecord(
            identity: identity,
            operationID: uncertain.operationID,
            attempt: 2,
            phase: .pending,
            zoneIDs: uncertain.zoneIDs,
            failedZoneIDs: []
        )
        try adapter.recordDeletion(retry)
        let confirmed = PreferenceSyncStudyDeletionRecord(
            identity: identity,
            operationID: uncertain.operationID,
            attempt: retry.attempt,
            phase: .confirmed,
            zoneIDs: retry.zoneIDs,
            failedZoneIDs: []
        )
        try adapter.recordDeletion(confirmed)
        try adapter.recordDeletion(PreferenceSyncStudyDeletionRecord(
            identity: identity,
            operationID: uncertain.operationID,
            attempt: retry.attempt + 1,
            phase: .confirmed,
            zoneIDs: ["preferences"],
            failedZoneIDs: []
        ))

        let snapshot = try adapter.load()
        XCTAssertEqual(snapshot.metadata.deletions, [confirmed])
        XCTAssertEqual(snapshot.metadata.participation, participation(.deletionConfirmed, identity))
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
        expected: String? = "global",
        scope: PreferenceScope = .global,
        action: PreferenceAction = .edit
    ) -> PreferenceOperation {
        PreferenceOperation(
            operationID: id,
            baseRevision: base,
            target: PreferenceTarget(scope: scope, expected: expected),
            action: action,
            edits: edits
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

    private func legacyCatalogMutationJSON(_ mutation: PreferenceSyncStudyCatalogMutation) throws -> String {
        let legacy = try legacyCatalogMutation(mutation)
        let data = try JSONEncoder().encode(legacy)
        return try XCTUnwrap(String(data: data, encoding: .utf8))
    }

    private func legacyCatalogOutboxPayload(
        identity: PreferenceSyncStudyIdentity,
        mutation: PreferenceSyncStudyCatalogMutation
    ) throws -> String {
        let entry = PreferenceSyncStudyCatalogOutboxEntry(identity: identity, mutation: mutation)
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(entry)) as? [String: Any]
        )
        var payloadMutation = try XCTUnwrap(object["mutation"] as? [String: Any])
        payloadMutation.removeValue(forKey: "catalogVersion")
        payloadMutation.removeValue(forKey: "isCreation")
        object["mutation"] = payloadMutation
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
        return try XCTUnwrap(String(data: data, encoding: .utf8))
    }

    private func sqlQuoted(_ value: String) -> String {
        value.replacingOccurrences(of: "'", with: "''")
    }
}

private final class SQLStatementTrace {
    var statements: [String] = []
}

/// Opens a database with direct SQL access for versioned migration fixtures.
private final class SyncHistoricalDatabase {
    private let handle: OpaquePointer

    init(_ url: URL) throws {
        var connection: OpaquePointer?
        let status = sqlite3_open(url.path, &connection)
        guard status == SQLITE_OK, let connection else {
            sqlite3_close(connection)
            throw NSError(domain: "SQLiteFixture", code: Int(status))
        }

        handle = connection
    }

    deinit {
        sqlite3_close(handle)
    }

    func execute(_ sql: String) throws {
        let status = sqlite3_exec(handle, sql, nil, nil, nil)
        guard status == SQLITE_OK else {
            throw NSError(domain: "SQLiteFixture", code: Int(status), userInfo: [
                NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(handle)),
            ])
        }
    }

    func integer(_ sql: String) throws -> Int {
        var statement: OpaquePointer?
        let status = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
        defer { sqlite3_finalize(statement) }
        guard status == SQLITE_OK, sqlite3_step(statement) == SQLITE_ROW else {
            throw NSError(domain: "SQLiteFixture", code: Int(sqlite3_errcode(handle)))
        }

        return Int(sqlite3_column_int64(statement, 0))
    }

    func text(_ sql: String) throws -> String {
        var statement: OpaquePointer?
        let status = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
        defer { sqlite3_finalize(statement) }
        guard status == SQLITE_OK, sqlite3_step(statement) == SQLITE_ROW,
              let value = sqlite3_column_text(statement, 0) else {
            throw NSError(domain: "SQLiteFixture", code: Int(sqlite3_errcode(handle)))
        }

        return String(cString: value)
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
