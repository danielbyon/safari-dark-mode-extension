import Darwin
import Foundation
import SQLiteData
import StructuredQueries
import Testing
import XCTest
@testable import PreferencePersistence

private let recoveryPartitionA = "synthetic-private-zone-a"
private let recoveryPartitionB = "synthetic-private-zone-b"

private final class RecoveryTestBundleMarker: NSObject {}

private struct MockServerField: Codable, Equatable {
    var revision: Int
    var value: PreferenceValue?
    var isCleared: Bool
}

private struct MockServerRecord: Codable, Equatable {
    var incarnation: String
    var fields: [String: MockServerField]
}

private struct MockServerState: Codable, Equatable {
    var records: [String: MockServerRecord]
    var appliedMutationCount: Int
}

private struct RecoveryProcessReceipt: Codable, Equatable {
    var mode: String
    var processID: Int32
    var observedChanges: Int
    var acknowledgedChanges: Int
    var detail: String
}

private struct RecoveryChildResult {
    let processID: Int32
    let status: Int32
    let receipt: RecoveryProcessReceipt
    let logURL: URL
}

private struct RecoveryDatabaseFixture {
    let directory: URL
    let databaseURL: URL

    init(directory: URL) throws {
        self.directory = directory
        databaseURL = directory.appendingPathComponent("preferences.sqlite")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func openStore(partitionID: String? = nil) throws -> PreferenceStore {
        let writer = try DatabasePool(path: databaseURL.path, configuration: Configuration())
        if let partitionID {
            return try PreferenceStore.forRecoveryTesting(writer: writer, partitionID: partitionID)
        }
        return try PreferenceStore(writer: writer)
    }

    func recoveryEntryCount(partitionID: String) throws -> Int {
        let reader = try DatabasePool(path: databaseURL.path, configuration: Configuration())
        return try reader.read { db in
            try PreferenceSyncRecoveryEntryRecord.where { $0.partitionID.eq(partitionID) }
                .fetchAll(db)
                .count
        }
    }
}

#if os(macOS)
/// The child XCTest worker and its Process-backed parent cases run on macOS only.
final class PreferenceRecoveryWorkerTestCase: XCTestCase {
    func testRunRecoveryWorker() throws {
        try PreferenceSyncRecoveryJournalTests().recoveryJournalOwnerProcess()
    }
}
#endif

@Suite("Preference recovery journal")
struct PreferenceSyncRecoveryJournalTests {
    func recoveryJournalOwnerProcess() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let mode = environment["PREFERENCE_RECOVERY_CHILD_MODE"] else {
            return
        }
        guard let databasePath = environment["PREFERENCE_RECOVERY_DATABASE"],
              let serverPath = environment["PREFERENCE_RECOVERY_SERVER"],
              let receiptPath = environment["PREFERENCE_RECOVERY_RECEIPT"],
              let partitionID = environment["PREFERENCE_RECOVERY_PARTITION"]
        else {
            Darwin._exit(90)
        }

        let store: PreferenceStore
        do {
            let writer = try DatabasePool(path: databasePath, configuration: Configuration())
            store = try PreferenceStore.forRecoveryTesting(writer: writer, partitionID: partitionID)
        } catch {
            Darwin._exit(91)
        }

        let changes: [PreferenceRecoveryChange]
        do {
            changes = try store.pendingRecoveryChanges()
        } catch {
            Darwin._exit(92)
        }

        switch mode {
        case "crash-after-drain-before-add":
            writeChildReceipt(
                RecoveryProcessReceipt(
                    mode: mode,
                    processID: getpid(),
                    observedChanges: changes.count,
                    acknowledgedChanges: 0,
                    detail: "Read the durable journal before the simulated engine enqueue boundary."
                ),
                to: receiptPath
            )
            Darwin._exit(81)

        case "crash-after-add-before-serialization":
            let volatileEngineState = changes
            writeChildReceipt(
                RecoveryProcessReceipt(
                    mode: mode,
                    processID: getpid(),
                    observedChanges: volatileEngineState.count,
                    acknowledgedChanges: 0,
                    detail: "Copied changes into process-local simulated engine state without serializing it."
                ),
                to: receiptPath
            )
            withExtendedLifetime(volatileEngineState) {
                Darwin._exit(82)
            }

        case "reconcile",
             "reconcile-crash-before-ack":
            do {
                var server = try readJSON(MockServerState.self, at: URL(fileURLWithPath: serverPath))
                var acknowledged = 0
                for change in changes {
                    let exactIntentAccepted = try apply(change, to: &server)
                    try writeJSON(server, to: URL(fileURLWithPath: serverPath))
                    guard exactIntentAccepted else {
                        continue
                    }

                    if mode == "reconcile-crash-before-ack" {
                        writeChildReceipt(
                            RecoveryProcessReceipt(
                                mode: mode,
                                processID: getpid(),
                                observedChanges: changes.count,
                                acknowledgedChanges: acknowledged,
                                detail: "Mock server persisted the exact update before process termination and journal acknowledgement."
                            ),
                            to: receiptPath
                        )
                        Darwin._exit(83)
                    }
                    guard try store.acknowledgeRecoveryChange(change) else {
                        Darwin._exit(84)
                    }

                    acknowledged += 1
                }
                writeChildReceipt(
                    RecoveryProcessReceipt(
                        mode: mode,
                        processID: getpid(),
                        observedChanges: changes.count,
                        acknowledgedChanges: acknowledged,
                        detail: "Applied pending values to the file-backed mock and acknowledged exact journal revisions."
                    ),
                    to: receiptPath
                )
            } catch {
                Darwin._exit(85)
            }

        default:
            Darwin._exit(89)
        }
    }

    @Test
    func normalStoreKeepsRecoveryJournalDisabled() throws {
        guard ProcessInfo.processInfo.environment["PREFERENCE_RECOVERY_CHILD_MODE"] == nil else {
            return
        }

        let root = try qualificationRoot()
        let runDirectory = try makeRunDirectory(root: root, label: "normal-store-disabled")
        let fixture = try RecoveryDatabaseFixture(directory: runDirectory)
        let store = try fixture.openStore()
        let initial = try store.read(.global)

        let committed = try store.apply(edit(
            id: "normal-store-edit",
            baseRevision: initial.revision,
            scope: .global,
            incarnation: initial.incarnation,
            edits: ["mode": .string("adaptive")]
        ))
        let journalTableExists = try store.database.read { db in
            try db.tableExists("preference_sync_recovery_journal")
        }

        #expect(committed.revision == initial.revision + 1)
        #expect(journalTableExists == false)
        #expect(try store.pendingRecoveryChanges().isEmpty)
        try writeJSONObject(
            [
                "normalMutationCommitted": committed.revision == initial.revision + 1,
                "journalTableExists": journalTableExists,
                "pendingChanges": store.pendingRecoveryChanges().count,
            ],
            to: runDirectory.appendingPathComponent("summary.json")
        )
    }

    // These cases launch a child XCTest process with Foundation.Process.
    #if os(macOS)
    @Test
    func committedEditSurvivesBothModeledEngineCrashBoundariesAndReconcilesAfterRestart() throws {
        guard ProcessInfo.processInfo.environment["PREFERENCE_RECOVERY_CHILD_MODE"] == nil else {
            return
        }

        let root = try qualificationRoot()
        let parentPID = getpid()

        for mode in ["crash-after-drain-before-add", "crash-after-add-before-serialization"] {
            let runDirectory = try makeRunDirectory(root: root, label: mode)
            let fixture = try RecoveryDatabaseFixture(directory: runDirectory)
            let store = try fixture.openStore(partitionID: recoveryPartitionA)
            let initial = try store.read(.global)
            let committed = try store.apply(edit(
                id: "writer-\(mode)",
                baseRevision: initial.revision,
                scope: .global,
                incarnation: initial.incarnation,
                edits: ["mode": .string("adaptive")]
            ))
            #expect(committed.revision == 1)

            let scopeID = try scopeStorageID(PreferenceScope.global).id
            let serverURL = runDirectory.appendingPathComponent("mock-server.json")
            try writeJSON(initialServer(scopeID: scopeID), to: serverURL)

            let otherPartition = try runOwnerProcess(
                mode: "reconcile",
                fixture: fixture,
                serverURL: serverURL,
                partitionID: recoveryPartitionB,
                runDirectory: runDirectory
            )
            #expect(otherPartition.status == 0)
            #expect(otherPartition.receipt.observedChanges == 0)
            #expect(otherPartition.processID != parentPID)
            #expect(try store.pendingRecoveryChanges().count == 1)

            let crash = try runOwnerProcess(
                mode: mode,
                fixture: fixture,
                serverURL: serverURL,
                partitionID: recoveryPartitionA,
                runDirectory: runDirectory
            )
            #expect(crash.status == (mode == "crash-after-drain-before-add" ? 81 : 82))
            #expect(crash.processID != parentPID)
            #expect(crash.receipt.processID == crash.processID)
            #expect(crash.receipt.observedChanges == 1)
            #expect(try store.pendingRecoveryChanges().count == 1)

            let serverAfterCrash = try readJSON(MockServerState.self, at: serverURL)
            #expect(serverAfterCrash.records[scopeID]?.fields["mode"] == nil)

            let interruptedReplay = try runOwnerProcess(
                mode: "reconcile-crash-before-ack",
                fixture: fixture,
                serverURL: serverURL,
                partitionID: recoveryPartitionA,
                runDirectory: runDirectory
            )
            #expect(interruptedReplay.status == 83)
            #expect(interruptedReplay.processID != crash.processID)
            #expect(interruptedReplay.receipt.observedChanges == 1)
            #expect(interruptedReplay.receipt.acknowledgedChanges == 0)
            #expect(try store.pendingRecoveryChanges().count == 1)

            let replay = try runOwnerProcess(
                mode: "reconcile",
                fixture: fixture,
                serverURL: serverURL,
                partitionID: recoveryPartitionA,
                runDirectory: runDirectory
            )
            #expect(replay.status == 0)
            #expect(replay.processID != interruptedReplay.processID)
            #expect(replay.receipt.observedChanges == 1)
            #expect(replay.receipt.acknowledgedChanges == 1)

            let finalServer = try readJSON(MockServerState.self, at: serverURL)
            let updatedField = finalServer.records[scopeID]?.fields["mode"]
            #expect(updatedField?.revision == committed.revision)
            #expect(updatedField?.value == .string("adaptive"))
            #expect(updatedField?.isCleared == false)
            #expect(finalServer.appliedMutationCount == 1)
            #expect(finalServer.records["untouched-record"]?.fields["brightness"]?.value == .number(0.4))
            #expect(try store.pendingRecoveryChanges().isEmpty)

            try writeJSONObject(
                [
                    "scenario": mode,
                    "startingCommit": "faa5e0bdc6b51889b87ac84dfc19ba90d2ab6f56",
                    "startingTree": "09da9fd9561e5e338c5b78cf011b596e9289ff04",
                    "writerPID": parentPID,
                    "crashProcessPID": crash.processID,
                    "interruptedReplayPID": interruptedReplay.processID,
                    "restartProcessPID": replay.processID,
                    "crashExitStatus": crash.status,
                    "interruptedReplayExitStatus": interruptedReplay.status,
                    "restartExitStatus": replay.status,
                    "committedRevision": committed.revision,
                    "serverValue": updatedField?.value.map(String.init(describing:)) ?? "missing",
                    "serverFieldRevision": updatedField?.revision ?? -1,
                    "serverFieldIsCleared": updatedField?.isCleared ?? true,
                    "serverAppliedMutationCount": finalServer.appliedMutationCount,
                    "untouchedRecordPreserved": finalServer.records["untouched-record"]?.fields["brightness"]?
                        .value == .number(0.4),
                    "pendingAfterAck": store.pendingRecoveryChanges().count,
                ],
                to: runDirectory.appendingPathComponent("summary.json")
            )
        }
    }
    #endif

    @Test
    func replayBeforeAckIsIdempotentAndStaleAckCannotClearNewerRevisionOrPartition() throws {
        guard ProcessInfo.processInfo.environment["PREFERENCE_RECOVERY_CHILD_MODE"] == nil else {
            return
        }

        let root = try qualificationRoot()
        let runDirectory = try makeRunDirectory(root: root, label: "replay-before-ack")
        let fixture = try RecoveryDatabaseFixture(directory: runDirectory)
        let store = try fixture.openStore(partitionID: recoveryPartitionA)
        let scope = try PreferenceScope(kind: .page, host: "example.com", path: "/journal/")
        let initial = try store.read(scope)
        let created = try store.apply(edit(
            id: "create-journal-scope",
            baseRevision: initial.revision,
            scope: scope,
            incarnation: initial.incarnation,
            edits: ["mode": .string("adaptive"), "brightness": .number(0.4)]
        ))

        let first = try store.apply(edit(
            id: "first-revision",
            baseRevision: created.revision,
            scope: scope,
            incarnation: created.incarnation,
            edits: ["mode": .string("palette"), "brightness": .number(0.5)]
        ))
        let firstChanges = try store.pendingRecoveryChanges()
        let staleModeChange = try #require(firstChanges.first { $0.fieldName == "mode" })
        #expect(firstChanges.count == 2)

        let second = try store.apply(edit(
            id: "second-revision",
            baseRevision: first.revision,
            scope: scope,
            incarnation: first.incarnation,
            edits: ["mode": .string("adaptive")]
        ))
        let currentChanges = try store.pendingRecoveryChanges()
        let currentModeChange = try #require(currentChanges.first { $0.fieldName == "mode" })
        #expect(currentModeChange.revision == second.revision)
        #expect(currentModeChange.value == .string("adaptive"))
        #expect(try store.acknowledgeRecoveryChange(staleModeChange) == false)
        #expect(try store.acknowledgeRecoveryChange(currentModeChange) == true)

        let partitionBStore = try fixture.openStore(partitionID: recoveryPartitionB)
        #expect(try partitionBStore.pendingRecoveryChanges().isEmpty)

        let remaining = try store.pendingRecoveryChanges()
        #expect(remaining.count == 1)
        #expect(remaining.first?.fieldName == "brightness")
        #expect(remaining.first?.revision == first.revision)
        let snapshot = try store.read(scope)
        #expect(snapshot.fields["mode"] == .string("adaptive"))
        #expect(snapshot.fields["brightness"] == .number(0.5))

        let delete = PreferenceOperation(
            version: 1,
            operationID: UUID().uuidString,
            baseRevision: snapshot.revision,
            target: PreferenceTarget(scope: scope, expected: snapshot.incarnation),
            action: .delete,
            edits: [:]
        )
        _ = try store.apply(delete)
        let tombstone = try store.read(scope)
        #expect(tombstone.incarnation == nil)
        #expect(try store.acknowledgeRecoveryChange(remaining[0]) == false)

        let recreated = try store.apply(edit(
            id: "recreate-after-delete",
            baseRevision: tombstone.revision,
            scope: scope,
            incarnation: tombstone.incarnation,
            edits: ["mode": .string("adaptive")]
        ))
        #expect(recreated.incarnation != snapshot.incarnation)
        #expect(try store.pendingRecoveryChanges().isEmpty)

        try writeJSONObject(
            [
                "firstRevision": first.revision,
                "secondRevision": second.revision,
                "staleAckRemovedEntry": false,
                "currentAckRemovedModeEntry": true,
                "partitionBVisibleChanges": partitionBStore.pendingRecoveryChanges().count,
                "remainingFields": remaining.map(\.fieldName).sorted(),
                "unrelatedValuePreserved": snapshot.fields["brightness"] == .number(0.5),
                "staleIncarnationAckRejected": true,
                "recreatedIncarnationIsNew": recreated.incarnation != snapshot.incarnation,
                "pendingAfterRecreate": store.pendingRecoveryChanges().count,
            ],
            to: runDirectory.appendingPathComponent("summary.json")
        )
    }

    @Test
    func recoveryPartitionsPreserveOtherIntentsWithoutReplayingStaleIncarnations() throws {
        guard ProcessInfo.processInfo.environment["PREFERENCE_RECOVERY_CHILD_MODE"] == nil else {
            return
        }

        let root = try qualificationRoot()
        let runDirectory = try makeRunDirectory(root: root, label: "partition-delete-isolation")
        let fixture = try RecoveryDatabaseFixture(directory: runDirectory)
        let seedStore = try fixture.openStore()
        let scope = try PreferenceScope(kind: .page, host: "example.com", path: "/partition/")

        let absent = try seedStore.read(scope)
        let created = try seedStore.apply(edit(
            id: "seed-partition-scope",
            baseRevision: absent.revision,
            scope: scope,
            incarnation: absent.incarnation,
            edits: ["mode": .string("adaptive"), "brightness": .number(0.4)]
        ))
        let storeA = try fixture.openStore(partitionID: recoveryPartitionA)
        let storeB = try fixture.openStore(partitionID: recoveryPartitionB)
        let changedByA = try storeA.apply(edit(
            id: "partition-a-edit",
            baseRevision: created.revision,
            scope: scope,
            incarnation: created.incarnation,
            edits: ["mode": .string("palette")]
        ))
        let changedByB = try storeB.apply(edit(
            id: "partition-b-edit",
            baseRevision: changedByA.revision,
            scope: scope,
            incarnation: created.incarnation,
            edits: ["brightness": .number(0.6)]
        ))
        let staleBIntent = try #require(storeB.pendingRecoveryChanges().first)
        #expect(staleBIntent.fieldName == "brightness")
        #expect(try fixture.recoveryEntryCount(partitionID: recoveryPartitionA) == 1)
        #expect(try fixture.recoveryEntryCount(partitionID: recoveryPartitionB) == 1)
        #expect(try storeA.acknowledgeRecoveryChange(staleBIntent) == false)
        #expect(try storeB.pendingRecoveryChanges() == [staleBIntent])

        _ = try storeA.apply(PreferenceOperation(
            version: 1,
            operationID: UUID().uuidString,
            baseRevision: changedByB.revision,
            target: PreferenceTarget(scope: scope, expected: changedByB.incarnation),
            action: .delete,
            edits: [:]
        ))
        let tombstone = try storeA.read(scope)
        #expect(try fixture.recoveryEntryCount(partitionID: recoveryPartitionA) == 0)
        #expect(try fixture.recoveryEntryCount(partitionID: recoveryPartitionB) == 1)
        #expect(try storeB.pendingRecoveryChanges().isEmpty)
        #expect(try storeB.acknowledgeRecoveryChange(staleBIntent) == false)

        let recreated = try storeA.apply(edit(
            id: "partition-a-recreate",
            baseRevision: tombstone.revision,
            scope: scope,
            incarnation: tombstone.incarnation,
            edits: ["mode": .string("palette")]
        ))
        let recreatedIncarnation = try #require(recreated.incarnation)
        #expect(recreatedIncarnation != created.incarnation)
        #expect(try fixture.recoveryEntryCount(partitionID: recoveryPartitionA) == 0)
        #expect(try fixture.recoveryEntryCount(partitionID: recoveryPartitionB) == 1)
        #expect(try storeB.pendingRecoveryChanges().isEmpty)
        #expect(try storeB.acknowledgeRecoveryChange(staleBIntent) == false)

        let scopeID = try scopeStorageID(scope).id
        var server = MockServerState(
            records: [scopeID: MockServerRecord(incarnation: recreatedIncarnation, fields: [:])],
            appliedMutationCount: 0
        )
        let beforeStaleReplay = server
        #expect(throws: CocoaError.self) { try apply(staleBIntent, to: &server) }
        #expect(server == beforeStaleReplay)
        try writeJSONObject(
            [
                "partitionAEntriesAfterDelete": 0,
                "partitionBEntriesAfterDelete": 1,
                "partitionAEntriesAfterRecreate": fixture.recoveryEntryCount(partitionID: recoveryPartitionA),
                "partitionBEntriesAfterRecreate": fixture.recoveryEntryCount(partitionID: recoveryPartitionB),
                "partitionBPendingAfterRecreate": storeB.pendingRecoveryChanges().count,
                "crossPartitionAckRejected": true,
                "staleAckRejected": true,
                "staleReplayRejected": server == beforeStaleReplay,
                "recreatedIncarnationIsNew": recreatedIncarnation != created.incarnation,
            ],
            to: runDirectory.appendingPathComponent("summary.json")
        )
    }

    #if os(macOS)
    @Test
    func newerServerValueDoesNotAcknowledgeDifferentPendingIntent() throws {
        guard ProcessInfo.processInfo.environment["PREFERENCE_RECOVERY_CHILD_MODE"] == nil else {
            return
        }

        let root = try qualificationRoot()
        let runDirectory = try makeRunDirectory(root: root, label: "newer-server-value")
        let fixture = try RecoveryDatabaseFixture(directory: runDirectory)
        let store = try fixture.openStore(partitionID: recoveryPartitionA)
        let scope = try PreferenceScope(kind: .page, host: "example.com", path: "/acknowledgement/")

        let absent = try store.read(scope)
        let created = try store.apply(edit(
            id: "ack-create",
            baseRevision: absent.revision,
            scope: scope,
            incarnation: absent.incarnation,
            edits: ["mode": .string("adaptive")]
        ))
        let updated = try store.apply(edit(
            id: "ack-update",
            baseRevision: created.revision,
            scope: scope,
            incarnation: created.incarnation,
            edits: ["mode": .string("palette")]
        ))
        let intent = try #require(store.pendingRecoveryChanges().first)
        let scopeID = try scopeStorageID(scope).id
        var server = MockServerState(
            records: [scopeID: MockServerRecord(
                incarnation: intent.incarnation,
                fields: [intent.fieldName: MockServerField(
                    revision: intent.revision + 1,
                    value: .string("external"),
                    isCleared: false
                )]
            )],
            appliedMutationCount: 1
        )
        let serverURL = runDirectory.appendingPathComponent("server.json")
        try writeJSON(server, to: serverURL)

        let conflict = try runOwnerProcess(
            mode: "reconcile",
            fixture: fixture,
            serverURL: serverURL,
            partitionID: recoveryPartitionA,
            runDirectory: runDirectory
        )
        #expect(conflict.status == 0)
        #expect(conflict.processID != getpid())
        #expect(conflict.receipt.observedChanges == 1)
        #expect(conflict.receipt.acknowledgedChanges == 0)
        #expect(try readJSON(MockServerState.self, at: serverURL) == server)
        #expect(try store.pendingRecoveryChanges() == [intent])

        server.records[scopeID]?.fields[intent.fieldName] = MockServerField(
            revision: intent.revision + 1,
            value: intent.value,
            isCleared: intent.intent == .clear
        )
        try writeJSON(server, to: serverURL)
        let exactValue = try runOwnerProcess(
            mode: "reconcile",
            fixture: fixture,
            serverURL: serverURL,
            partitionID: recoveryPartitionA,
            runDirectory: runDirectory
        )
        #expect(exactValue.status == 0)
        #expect(exactValue.processID != getpid())
        #expect(exactValue.processID != conflict.processID)
        #expect(exactValue.receipt.observedChanges == 1)
        #expect(exactValue.receipt.acknowledgedChanges == 1)
        #expect(try store.pendingRecoveryChanges().isEmpty)
        #expect(updated.revision == intent.revision)

        let acknowledgedServer = try readJSON(MockServerState.self, at: serverURL)
        #expect(acknowledgedServer == server)
        #expect(acknowledgedServer.appliedMutationCount == 1)
        try writeJSONObject(
            [
                "conflictAcknowledgedChanges": conflict.receipt.acknowledgedChanges,
                "pendingAfterConflict": 1,
                "exactValueAcknowledgedChanges": exactValue.receipt.acknowledgedChanges,
                "pendingAfterExactValue": store.pendingRecoveryChanges().count,
                "conflictProcessID": conflict.processID,
                "exactValueProcessID": exactValue.processID,
                "serverMutationCount": acknowledgedServer.appliedMutationCount,
            ],
            to: runDirectory.appendingPathComponent("summary.json")
        )
    }
    #endif

    @Test
    func noOpDeviceOnlyAndRollbackDoNotCreateRecoveryEntries() throws {
        guard ProcessInfo.processInfo.environment["PREFERENCE_RECOVERY_CHILD_MODE"] == nil else {
            return
        }

        let root = try qualificationRoot()
        let runDirectory = try makeRunDirectory(root: root, label: "no-op-rollback")
        let fixture = try RecoveryDatabaseFixture(directory: runDirectory)
        let store = try fixture.openStore(partitionID: recoveryPartitionA)
        let initial = try store.read(.global)

        try store.database.write { db in
            try #sql(
                """
                CREATE TRIGGER fail_preference_receipt
                BEFORE INSERT ON preference_mutation_receipts
                WHEN NEW.operation_kind = 'preference'
                BEGIN
                    SELECT RAISE(ABORT, 'injected receipt failure');
                END
                """
            ).execute(db)
        }

        var failed = false
        do {
            _ = try store.apply(edit(
                id: "rollback-write",
                baseRevision: initial.revision,
                scope: .global,
                incarnation: initial.incarnation,
                edits: ["mode": .string("adaptive")]
            ))
        } catch {
            failed = true
        }
        let rollbackRevision = try store.read(.global).revision
        #expect(failed)
        #expect(rollbackRevision == initial.revision)
        #expect(try store.pendingRecoveryChanges().isEmpty)

        try store.database.write { db in
            try #sql("DROP TRIGGER fail_preference_receipt").execute(db)
        }

        let committed = try store.apply(edit(
            id: "first-commit",
            baseRevision: initial.revision,
            scope: .global,
            incarnation: initial.incarnation,
            edits: ["mode": .string("adaptive")]
        ))
        let firstChange = try #require(store.pendingRecoveryChanges().first)
        #expect(firstChange.revision == committed.revision)
        #expect(try store.acknowledgeRecoveryChange(firstChange))

        let unchanged = try store.apply(edit(
            id: "same-value",
            baseRevision: committed.revision,
            scope: .global,
            incarnation: committed.incarnation,
            edits: ["mode": .string("adaptive")]
        ))
        #expect(try store.pendingRecoveryChanges().isEmpty)

        let cleared = try store.apply(edit(
            id: "clear-value",
            baseRevision: unchanged.revision,
            scope: .global,
            incarnation: unchanged.incarnation,
            edits: ["mode": .null]
        ))
        let clearChange = try #require(store.pendingRecoveryChanges().first)
        #expect(clearChange.intent == .clear)
        #expect(clearChange.value == nil)
        #expect(clearChange.revision == cleared.revision)
        #expect(try store.acknowledgeRecoveryChange(clearChange))

        let clearAgain = try store.apply(edit(
            id: "clear-unchanged-value",
            baseRevision: cleared.revision,
            scope: .global,
            incarnation: cleared.incarnation,
            edits: ["mode": .null]
        ))
        #expect(try store.pendingRecoveryChanges().isEmpty)

        let device = try store.read(.device)
        _ = try store.apply(edit(
            id: "device-only",
            baseRevision: clearAgain.revision,
            scope: .device,
            incarnation: device.incarnation,
            edits: ["paused": .bool(true)]
        ))
        #expect(try store.pendingRecoveryChanges().isEmpty)

        try writeJSONObject(
            [
                "rollbackFailed": failed,
                "rollbackRevisionUnchanged": rollbackRevision == initial.revision,
                "sameValueCreatedEntry": false,
                "clearIntentRevision": clearChange.revision,
                "repeatClearCreatedEntry": false,
                "deviceOnlyCreatedEntry": false,
                "pendingAfterControls": store.pendingRecoveryChanges().count,
            ],
            to: runDirectory.appendingPathComponent("summary.json")
        )
    }

    @Test
    func sameValueEditsDoNotCreateOrDuplicateRecoveryIntents() throws {
        guard ProcessInfo.processInfo.environment["PREFERENCE_RECOVERY_CHILD_MODE"] == nil else {
            return
        }

        let runDirectory = try makeRunDirectory(root: qualificationRoot(), label: "same-value-intent")
        let fixture = try RecoveryDatabaseFixture(directory: runDirectory)
        let store = try fixture.openStore(partitionID: recoveryPartitionA)
        let initial = try store.read(.global)
        let firstWrite = try store.apply(edit(
            id: "same-value-first-write",
            baseRevision: initial.revision,
            scope: .global,
            incarnation: initial.incarnation,
            edits: ["mode": .string("adaptive")]
        ))
        let firstIntent = try #require(store.pendingRecoveryChanges().first)
        #expect(firstIntent.revision == firstWrite.revision)
        #expect(try fixture.recoveryEntryCount(partitionID: recoveryPartitionA) == 1)
        #expect(try store.acknowledgeRecoveryChange(firstIntent))
        #expect(try fixture.recoveryEntryCount(partitionID: recoveryPartitionA) == 0)

        let sameValueWithoutPendingIntent = try store.apply(edit(
            id: "same-value-without-pending-intent",
            baseRevision: firstWrite.revision,
            scope: .global,
            incarnation: firstWrite.incarnation,
            edits: ["mode": .string("adaptive")]
        ))
        #expect(sameValueWithoutPendingIntent.revision > firstWrite.revision)
        #expect(try store.pendingRecoveryChanges().isEmpty)
        #expect(try fixture.recoveryEntryCount(partitionID: recoveryPartitionA) == 0)

        let setWrite = try store.apply(edit(
            id: "same-value-set-write",
            baseRevision: sameValueWithoutPendingIntent.revision,
            scope: .global,
            incarnation: sameValueWithoutPendingIntent.incarnation,
            edits: ["mode": .string("palette")]
        ))
        let pendingSetIntent = try #require(store.pendingRecoveryChanges().first)
        let sameValueSetRefresh = try store.apply(edit(
            id: "same-value-set-refresh",
            baseRevision: setWrite.revision,
            scope: .global,
            incarnation: setWrite.incarnation,
            edits: ["mode": .string("palette")]
        ))
        let refreshedSetIntent = try #require(store.pendingRecoveryChanges().first)
        #expect(try store.pendingRecoveryChanges().count == 1)
        #expect(try fixture.recoveryEntryCount(partitionID: recoveryPartitionA) == 1)
        #expect(refreshedSetIntent.id == pendingSetIntent.id)
        #expect(refreshedSetIntent.revision == sameValueSetRefresh.revision)
        #expect(refreshedSetIntent.intent == .set)
        #expect(refreshedSetIntent.value == .string("palette"))
        #expect(try store.acknowledgeRecoveryChange(pendingSetIntent) == false)
        #expect(try store.pendingRecoveryChanges().count == 1)
        #expect(try store.acknowledgeRecoveryChange(refreshedSetIntent))
        #expect(try fixture.recoveryEntryCount(partitionID: recoveryPartitionA) == 0)

        let clearWrite = try store.apply(edit(
            id: "same-value-clear-write",
            baseRevision: sameValueSetRefresh.revision,
            scope: .global,
            incarnation: sameValueSetRefresh.incarnation,
            edits: ["mode": .null]
        ))
        let pendingClearIntent = try #require(store.pendingRecoveryChanges().first)
        let sameValueClearRefresh = try store.apply(edit(
            id: "same-value-clear-refresh",
            baseRevision: clearWrite.revision,
            scope: .global,
            incarnation: clearWrite.incarnation,
            edits: ["mode": .null]
        ))
        let refreshedClearIntent = try #require(store.pendingRecoveryChanges().first)
        #expect(try store.pendingRecoveryChanges().count == 1)
        #expect(try fixture.recoveryEntryCount(partitionID: recoveryPartitionA) == 1)
        #expect(refreshedClearIntent.id == pendingClearIntent.id)
        #expect(refreshedClearIntent.revision == sameValueClearRefresh.revision)
        #expect(refreshedClearIntent.intent == .clear)
        #expect(refreshedClearIntent.value == nil)
        #expect(try store.acknowledgeRecoveryChange(pendingClearIntent) == false)
        #expect(try store.pendingRecoveryChanges().count == 1)
        #expect(try store.acknowledgeRecoveryChange(refreshedClearIntent))
        #expect(try store.pendingRecoveryChanges().isEmpty)
        #expect(try fixture.recoveryEntryCount(partitionID: recoveryPartitionA) == 0)
    }

    @Test
    func existingThemeAppearanceSetAndClearReplaysAndAcknowledgesWithoutRemovingSibling() throws {
        guard ProcessInfo.processInfo.environment["PREFERENCE_RECOVERY_CHILD_MODE"] == nil else {
            return
        }

        let root = try qualificationRoot()
        let runDirectory = try makeRunDirectory(root: root, label: "theme-clear-replay")
        let fixture = try RecoveryDatabaseFixture(directory: runDirectory)
        let store = try fixture.openStore(partitionID: recoveryPartitionA)
        let theme = try PreferenceScope(kind: .theme, themeID: "forest")

        _ = try store.apply(ThemeCatalogOperation(
            operationID: "52000000-0000-4000-8000-000000000001",
            baseRevision: 0,
            themeID: "forest",
            expectedIncarnation: nil,
            action: .create(name: "Forest", appearance: [
                "background": .string("#123456"),
                "text": .string("#ffffff"),
            ])
        ))

        let initial = try store.read(theme)
        let incarnation = try #require(initial.incarnation)
        let scopeID = try scopeStorageID(theme).id
        #expect(try store.pendingRecoveryChanges().isEmpty)
        var server = MockServerState(
            records: [scopeID: MockServerRecord(
                incarnation: incarnation,
                fields: [
                    "background": MockServerField(
                        revision: initial.revision,
                        value: .string("#123456"),
                        isCleared: false
                    ),
                    "text": MockServerField(
                        revision: initial.revision,
                        value: .string("#ffffff"),
                        isCleared: false
                    ),
                ]
            )],
            appliedMutationCount: 0
        )

        let set = try store.apply(edit(
            id: "theme-background-set",
            baseRevision: initial.revision,
            scope: theme,
            incarnation: incarnation,
            edits: ["background": .string("#234567")]
        ))
        let setChange = try #require(try store.pendingRecoveryChanges().first)
        #expect(setChange.partitionID == recoveryPartitionA)
        #expect(setChange.scope == theme)
        #expect(setChange.incarnation == incarnation)
        #expect(setChange.fieldName == "background")
        #expect(setChange.revision == set.revision)
        #expect(setChange.intent == .set)
        #expect(setChange.value == .string("#234567"))
        #expect(try apply(setChange, to: &server))
        #expect(try store.acknowledgeRecoveryChange(setChange))

        let cleared = try store.apply(edit(
            id: "theme-background-clear",
            baseRevision: set.revision,
            scope: theme,
            incarnation: incarnation,
            edits: ["background": .null]
        ))
        let clearChange = try #require(try store.pendingRecoveryChanges().first)
        #expect(clearChange.partitionID == recoveryPartitionA)
        #expect(clearChange.scope == theme)
        #expect(clearChange.incarnation == incarnation)
        #expect(clearChange.fieldName == "background")
        #expect(clearChange.revision == cleared.revision)
        #expect(clearChange.intent == .clear)
        #expect(clearChange.value == nil)
        #expect(try apply(clearChange, to: &server))
        #expect(try store.acknowledgeRecoveryChange(clearChange))

        let serverRecord = try #require(server.records[scopeID])
        #expect(serverRecord.fields["background"]?.isCleared == true)
        #expect(serverRecord.fields["background"]?.value == nil)
        #expect(serverRecord.fields["text"]?.value == .string("#ffffff"))
        let final = try store.read(theme)
        #expect(final.fields["background"] == nil)
        #expect(final.fields["text"] == .string("#ffffff"))
        #expect(try store.pendingRecoveryChanges().isEmpty)
        #expect(server.appliedMutationCount == 2)
    }

    @Test
    func retiringThemeInvalidatesIntentsWithoutRetargetingOrDeletingForeignPartitionEntry() throws {
        guard ProcessInfo.processInfo.environment["PREFERENCE_RECOVERY_CHILD_MODE"] == nil else {
            return
        }

        let root = try qualificationRoot()
        let runDirectory = try makeRunDirectory(root: root, label: "theme-retirement-partition")
        let fixture = try RecoveryDatabaseFixture(directory: runDirectory)
        let seedStore = try fixture.openStore()
        let theme = try PreferenceScope(kind: .theme, themeID: "forest")
        let replacement = try PreferenceScope(kind: .theme, themeID: "harbor")

        _ = try seedStore.apply(ThemeCatalogOperation(
            operationID: "53000000-0000-4000-8000-000000000001",
            baseRevision: 0,
            themeID: "forest",
            expectedIncarnation: nil,
            action: .create(name: "Forest", appearance: [
                "background": .string("#123456"),
                "text": .string("#ffffff"),
            ])
        ))
        _ = try seedStore.apply(ThemeCatalogOperation(
            operationID: "53000000-0000-4000-8000-000000000002",
            baseRevision: 1,
            themeID: "harbor",
            expectedIncarnation: nil,
            action: .create(name: "Harbor", appearance: [
                "background": .string("#445566"),
                "text": .string("#eeeeee"),
            ])
        ))
        let global = try seedStore.read(.global)
        _ = try seedStore.apply(PreferenceOperation(
            version: 1,
            operationID: "53000000-0000-4000-8000-000000000003",
            baseRevision: global.revision,
            target: PreferenceTarget(scope: .global, expected: global.incarnation),
            action: .edit,
            edits: ["theme": .string("forest")]
        ))

        let storeA = try fixture.openStore(partitionID: recoveryPartitionA)
        let storeB = try fixture.openStore(partitionID: recoveryPartitionB)
        let original = try storeA.read(theme)
        let incarnation = try #require(original.incarnation)
        let changedByA = try storeA.apply(edit(
            id: "theme-partition-a-background",
            baseRevision: original.revision,
            scope: theme,
            incarnation: incarnation,
            edits: ["background": .string("#234567")]
        ))
        let beforeB = try storeB.read(theme)
        let changedByB = try storeB.apply(edit(
            id: "theme-partition-b-text",
            baseRevision: beforeB.revision,
            scope: theme,
            incarnation: incarnation,
            edits: ["text": .string("#dddddd")]
        ))
        let intentA = try #require(try storeA.pendingRecoveryChanges().first)
        let intentB = try #require(try storeB.pendingRecoveryChanges().first)
        #expect(intentA.fieldName == "background")
        #expect(intentB.fieldName == "text")
        #expect(try fixture.recoveryEntryCount(partitionID: recoveryPartitionA) == 1)
        #expect(try fixture.recoveryEntryCount(partitionID: recoveryPartitionB) == 1)

        let staleEdit = edit(
            id: "theme-stale-edit-after-retirement",
            baseRevision: changedByB.revision,
            scope: theme,
            incarnation: incarnation,
            edits: ["link": .string("#abcdef")]
        )
        _ = try storeA.apply(ThemeCatalogOperation(
            operationID: "53000000-0000-4000-8000-000000000004",
            baseRevision: changedByB.revision,
            themeID: "forest",
            expectedIncarnation: incarnation,
            action: .delete(replacement: .replace(with: "harbor"))
        ))

        #expect(try fixture.recoveryEntryCount(partitionID: recoveryPartitionA) == 1)
        #expect(try fixture.recoveryEntryCount(partitionID: recoveryPartitionB) == 1)
        #expect(try storeA.pendingRecoveryChanges().isEmpty)
        #expect(try storeB.pendingRecoveryChanges().isEmpty)
        #expect(try storeA.acknowledgeRecoveryChange(intentA) == false)
        #expect(try storeB.acknowledgeRecoveryChange(intentB) == false)
        #expect(try storeA.resolveThemeReference("forest") == "harbor")
        #expect(try storeA.read(.global).fields["theme"] == .string("forest"))
        #expect(try storeA.read(replacement).fields == [
            "background": .string("#445566"),
            "text": .string("#eeeeee"),
        ])

        var staleEditRejected = false
        do {
            _ = try storeA.apply(staleEdit)
        } catch {
            staleEditRejected = (error as? PreferenceStoreError) == .targetChanged
        }
        #expect(staleEditRejected)
        let replacementAfter = try storeA.read(replacement)
        let replacementIncarnation = try #require(replacementAfter.incarnation)
        let replacementID = try scopeStorageID(replacement).id
        var mockServer = MockServerState(
            records: [replacementID: MockServerRecord(
                incarnation: replacementIncarnation,
                fields: [
                    "background": MockServerField(
                        revision: replacementAfter.revision,
                        value: .string("#445566"),
                        isCleared: false
                    ),
                    "text": MockServerField(
                        revision: replacementAfter.revision,
                        value: .string("#eeeeee"),
                        isCleared: false
                    ),
                ]
            )],
            appliedMutationCount: 0
        )
        let serverBeforeReplay = mockServer
        for change in try storeA.pendingRecoveryChanges() + storeB.pendingRecoveryChanges() {
            _ = try apply(change, to: &mockServer)
        }
        #expect(mockServer == serverBeforeReplay)
        #expect(changedByA.revision < changedByB.revision)
    }

    @Test
    func themeJournalRollbackLeavesFieldRevisionReceiptAndPriorIntentUnchanged() throws {
        guard ProcessInfo.processInfo.environment["PREFERENCE_RECOVERY_CHILD_MODE"] == nil else {
            return
        }

        let root = try qualificationRoot()
        let runDirectory = try makeRunDirectory(root: root, label: "theme-journal-rollback")
        let fixture = try RecoveryDatabaseFixture(directory: runDirectory)
        let store = try fixture.openStore(partitionID: recoveryPartitionA)
        let theme = try PreferenceScope(kind: .theme, themeID: "forest")

        _ = try store.apply(ThemeCatalogOperation(
            operationID: "54000000-0000-4000-8000-000000000001",
            baseRevision: 0,
            themeID: "forest",
            expectedIncarnation: nil,
            action: .create(name: "Forest", appearance: ["background": .string("#123456")])
        ))
        let initial = try store.read(theme)
        let incarnation = try #require(initial.incarnation)
        let first = try store.apply(edit(
            id: "theme-rollback-prior-intent",
            baseRevision: initial.revision,
            scope: theme,
            incarnation: incarnation,
            edits: ["background": .string("#234567")]
        ))
        let pendingBefore = try #require(try store.pendingRecoveryChanges().first)
        #expect(pendingBefore.revision == first.revision)

        let before = try store.read(theme)
        let failedOperation = edit(
            id: "theme-rollback-failed-edit",
            baseRevision: before.revision,
            scope: theme,
            incarnation: incarnation,
            edits: ["background": .string("#345678")]
        )
        try store.database.write { db in
            try #sql(
                """
                CREATE TRIGGER fail_theme_preference_receipt
                BEFORE INSERT ON preference_mutation_receipts
                WHEN NEW.operation_kind = 'preference'
                BEGIN
                    SELECT RAISE(ABORT, 'injected theme receipt failure');
                END
                """
            ).execute(db)
        }

        var failed = false
        do {
            _ = try store.apply(failedOperation)
        } catch {
            failed = true
        }
        try store.database.write { db in
            try #sql("DROP TRIGGER fail_theme_preference_receipt").execute(db)
        }

        let after = try store.read(theme)
        let failedReceipt = try store.database.read { db in
            try PreferenceMutationReceiptRecord.where { $0.id.eq(failedOperation.operationID) }.fetchOne(db)
        }
        #expect(failed)
        #expect(after.fields == before.fields)
        #expect(after.revision == before.revision)
        #expect(after.incarnation == before.incarnation)
        #expect(failedReceipt == nil)
        #expect(try store.pendingRecoveryChanges() == [pendingBefore])
        #expect(try store.pendingRecoveryChanges().first?.revision == first.revision)
    }

    private func edit(
        id: String,
        baseRevision: Int,
        scope: PreferenceScope,
        incarnation: String?,
        edits: [String: PreferenceValue]
    ) -> PreferenceOperation {
        let hex = String(sha256(Data(id.utf8)).dropFirst("sha256:".count).prefix(32))
        let operationID = [
            String(hex.prefix(8)),
            String(hex.dropFirst(8).prefix(4)),
            String(hex.dropFirst(12).prefix(4)),
            String(hex.dropFirst(16).prefix(4)),
            String(hex.dropFirst(20).prefix(12)),
        ].joined(separator: "-")
        return PreferenceOperation(
            version: 1,
            operationID: operationID,
            baseRevision: baseRevision,
            target: PreferenceTarget(scope: scope, expected: incarnation),
            action: .edit,
            edits: edits
        )
    }

    private func qualificationRoot() throws -> URL {
        let source = URL(fileURLWithPath: #filePath)
        let repositoryRoot = source
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let root = repositoryRoot.appendingPathComponent(".build/qualification/preference-recovery-journal")
        let expectedSuffix = "/.build/qualification/preference-recovery-journal"
        guard root.standardizedFileURL.path.hasSuffix(expectedSuffix) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }

        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func makeRunDirectory(root: URL, label: String) throws -> URL {
        let runDirectory = root.appendingPathComponent("runs/\(label)-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: runDirectory, withIntermediateDirectories: true)
        return runDirectory
    }

    private func initialServer(scopeID: String) -> MockServerState {
        MockServerState(
            records: [
                scopeID: MockServerRecord(
                    incarnation: "global",
                    fields: [
                        "brightness": MockServerField(
                            revision: 0,
                            value: .number(0.4),
                            isCleared: false
                        ),
                    ]
                ),
                "untouched-record": MockServerRecord(
                    incarnation: "untouched-incarnation",
                    fields: [
                        "brightness": MockServerField(
                            revision: 4,
                            value: .number(0.4),
                            isCleared: false
                        ),
                    ]
                ),
            ],
            appliedMutationCount: 0
        )
    }

    #if os(macOS)
    private func runOwnerProcess(
        mode: String,
        fixture: RecoveryDatabaseFixture,
        serverURL: URL,
        partitionID: String,
        runDirectory: URL
    ) throws -> RecoveryChildResult {
        let receiptURL = runDirectory.appendingPathComponent("\(mode)-\(UUID().uuidString).json")
        let logURL = runDirectory.appendingPathComponent("\(mode)-\(UUID().uuidString).log")
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        let log = try FileHandle(forWritingTo: logURL)
        var environment = ProcessInfo.processInfo.environment
        environment["PREFERENCE_RECOVERY_CHILD_MODE"] = mode
        environment["PREFERENCE_RECOVERY_DATABASE"] = fixture.databaseURL.path
        environment["PREFERENCE_RECOVERY_SERVER"] = serverURL.path
        environment["PREFERENCE_RECOVERY_RECEIPT"] = receiptURL.path
        environment["PREFERENCE_RECOVERY_PARTITION"] = partitionID

        let bundleURL = try testBundleURL()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = [
            "xctest",
            "-XCTest",
            "PreferenceRecoveryWorkerTestCase/testRunRecoveryWorker",
            bundleURL.path,
        ]
        process.environment = environment
        process.currentDirectoryURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        process.standardOutput = log
        process.standardError = log
        try process.run()
        let processID = process.processIdentifier
        process.waitUntilExit()
        try log.close()

        let receipt = try readJSON(RecoveryProcessReceipt.self, at: receiptURL)
        return RecoveryChildResult(
            processID: processID,
            status: process.terminationStatus,
            receipt: receipt,
            logURL: logURL
        )
    }
    #endif

    private func testBundleURL() throws -> URL {
        let url: URL =
            if let bundlePath = ProcessInfo.processInfo.environment["PREFERENCE_RECOVERY_TEST_BUNDLE"] {
                URL(fileURLWithPath: bundlePath)
            } else {
                Bundle(for: RecoveryTestBundleMarker.self).bundleURL
            }
        guard url.pathExtension == "xctest", FileManager.default.fileExists(atPath: url.path) else {
            throw CocoaError(.fileNoSuchFile)
        }

        return url
    }

    private func apply(_ change: PreferenceRecoveryChange, to server: inout MockServerState) throws -> Bool {
        let scopeID = try scopeStorageID(change.scope).id
        var record = server.records[scopeID] ?? MockServerRecord(
            incarnation: change.incarnation,
            fields: [:]
        )
        guard record.incarnation == change.incarnation else {
            throw CocoaError(.fileReadCorruptFile)
        }

        let current = record.fields[change.fieldName]
        if let current, current.revision > change.revision {
            return current.value == change.value && current.isCleared == (change.intent == .clear)
        }
        if let current, current.revision == change.revision {
            guard current.value == change.value, current.isCleared == (change.intent == .clear) else {
                throw CocoaError(.fileReadCorruptFile)
            }

            return true
        }

        record.fields[change.fieldName] = MockServerField(
            revision: change.revision,
            value: change.value,
            isCleared: change.intent == .clear
        )
        server.records[scopeID] = record
        server.appliedMutationCount += 1
        return true
    }
}

private func writeChildReceipt(_ receipt: RecoveryProcessReceipt, to path: String) {
    do {
        try writeJSON(receipt, to: URL(fileURLWithPath: path))
    } catch {
        Darwin._exit(88)
    }
}

private func writeJSON(_ value: some Encodable, to url: URL) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    try encoder.encode(value).write(to: url, options: .atomic)
}

private func writeJSONObject(_ value: [String: Any], to url: URL) throws {
    let data = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
    try data.write(to: url, options: .atomic)
}

private func readJSON<Value: Decodable>(_ type: Value.Type, at url: URL) throws -> Value {
    try JSONDecoder().decode(type, from: Data(contentsOf: url))
}
