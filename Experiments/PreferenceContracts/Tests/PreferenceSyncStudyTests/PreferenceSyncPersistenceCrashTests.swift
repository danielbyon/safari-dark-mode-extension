import Darwin
import Foundation
import PreferenceStore
import XCTest

final class PreferenceSyncPersistenceCrashTests: XCTestCase {
    func testOrdinaryStoreApplyAndOutboxRollbackTogetherWhenProcessDiesBeforeCommit() throws {
        let fixture = try SyncCrashFixture()
        let identity = syncIdentity()
        let edit = operation("00000000-0000-0000-0000-000000000601", base: 0, ["brightness": .number(0.7)])

        let exit = try SyncWriterChild(
            fixture.database,
            mode: "--sync-local-exit-before-commit",
            request: SyncWriterRequest(identity: identity, operations: [edit], checkpoint: nil, deletion: nil)
        ).finish()

        XCTAssertEqual(exit.status, 71)
        XCTAssertTrue(exit.output.isEmpty)
        let reopened = try PreferenceStore.open(at: fixture.database)
        let adapter = PreferenceSyncPersistenceAdapter(store: reopened)
        XCTAssertEqual(try adapter.read(.global).revision, 0)
        XCTAssertNil(try adapter.read(.global).fields["brightness"])
        XCTAssertTrue(try adapter.load().outbox.isEmpty)

        let retry = try reopened.apply(edit)
        XCTAssertEqual(retry.revision, 1)
        XCTAssertEqual(try adapter.load().pendingOutbox(for: identity).map(\.operation), [edit])
    }

    func testOrdinaryStoreApplyAndOutboxSurviveProcessDeathAfterCommitBeforeAcknowledgement() throws {
        let fixture = try SyncCrashFixture()
        let identity = syncIdentity()
        let edit = operation("00000000-0000-0000-0000-000000000602", base: 0, ["brightness": .number(0.8)])

        let exit = try SyncWriterChild(
            fixture.database,
            mode: "--sync-local-exit-after-commit",
            request: SyncWriterRequest(identity: identity, operations: [edit], checkpoint: nil, deletion: nil)
        ).finish()

        XCTAssertEqual(exit.status, 72)
        XCTAssertTrue(exit.output.isEmpty)
        let adapter = try PreferenceSyncPersistenceAdapter(store: PreferenceStore.open(at: fixture.database))
        XCTAssertEqual(try adapter.read(.global).revision, 1)
        XCTAssertEqual(try adapter.read(.global).fields["brightness"], .number(0.8))
        XCTAssertEqual(try adapter.load().pendingOutbox(for: identity).map(\.operation), [edit])
        let retry = try PreferenceStore.open(at: fixture.database).apply(edit)
        XCTAssertEqual(retry.revision, 1)
        XCTAssertEqual(try adapter.load().pendingOutbox(for: identity).map(\.operation), [edit])
    }

    func testRemotePreferenceAndCheckpointRollbackTogetherWhenProcessDiesBeforeCommit() throws {
        let fixture = try SyncCrashFixture()
        let identity = syncIdentity()
        let remoteEdit = operation("00000000-0000-0000-0000-000000000603", base: 0, ["contrast": .number(1.25)])
        let checkpoint = syncCheckpoint(identity)

        let exit = try SyncWriterChild(
            fixture.database,
            mode: "--sync-remote-exit-before-commit",
            request: SyncWriterRequest(
                identity: identity,
                operations: [remoteEdit],
                checkpoint: checkpoint,
                deletion: nil
            )
        ).finish()

        XCTAssertEqual(exit.status, 71)
        XCTAssertTrue(exit.output.isEmpty)
        let adapter = try PreferenceSyncPersistenceAdapter(store: PreferenceStore.open(at: fixture.database))
        XCTAssertEqual(try adapter.read(.global).revision, 0)
        XCTAssertNil(try adapter.read(.global).fields["contrast"])
        XCTAssertNil(try adapter.load().metadata.checkpoint)
        XCTAssertTrue(try adapter.load().outbox.isEmpty)

        _ = try adapter.applyRemote([remoteEdit], checkpoint: checkpoint)
        XCTAssertEqual(try adapter.read(.global).fields["contrast"], .number(1.25))
        XCTAssertEqual(try adapter.load().metadata.checkpoint, checkpoint)
    }

    func testRemotePreferenceAndCheckpointSurviveProcessDeathAfterCommitWithoutEcho() throws {
        let fixture = try SyncCrashFixture()
        let identity = syncIdentity()
        let remoteEdit = operation("00000000-0000-0000-0000-000000000604", base: 0, ["contrast": .number(1.5)])
        let checkpoint = syncCheckpoint(identity)

        let exit = try SyncWriterChild(
            fixture.database,
            mode: "--sync-remote-exit-after-commit",
            request: SyncWriterRequest(
                identity: identity,
                operations: [remoteEdit],
                checkpoint: checkpoint,
                deletion: nil
            )
        ).finish()

        XCTAssertEqual(exit.status, 72)
        XCTAssertTrue(exit.output.isEmpty)
        let adapter = try PreferenceSyncPersistenceAdapter(store: PreferenceStore.open(at: fixture.database))
        XCTAssertEqual(try adapter.read(.global).revision, 1)
        XCTAssertEqual(try adapter.read(.global).fields["contrast"], .number(1.5))
        XCTAssertEqual(try adapter.load().metadata.checkpoint, checkpoint)
        XCTAssertTrue(try adapter.load().outbox.isEmpty)
        _ = try adapter.applyLocal(remoteEdit)
        XCTAssertTrue(try adapter.load().outbox.isEmpty)

        let replay = try adapter.applyRemote([remoteEdit], checkpoint: checkpoint)
        XCTAssertEqual(replay.first?.revision, 1)
        XCTAssertEqual(try adapter.read(.global).revision, 1)
        XCTAssertEqual(try adapter.load().metadata.checkpoint, checkpoint)
        XCTAssertTrue(try adapter.load().outbox.isEmpty)
    }

    func testDeletionDecisionRollsBackWhenProcessDiesBeforeCommit() throws {
        let fixture = try SyncCrashFixture()
        let identity = syncIdentity()
        let deletion = syncDeletion(identity, attempt: 1, phase: .pending)

        let exit = try SyncWriterChild(
            fixture.database,
            mode: "--sync-deletion-exit-before-commit",
            request: SyncWriterRequest(
                identity: identity,
                operations: [],
                checkpoint: nil,
                deletion: deletion
            )
        ).finish()

        XCTAssertEqual(exit.status, 71)
        XCTAssertTrue(exit.output.isEmpty)
        let snapshot = try PreferenceSyncPersistenceAdapter(
            store: PreferenceStore.open(at: fixture.database)
        ).load()
        XCTAssertEqual(snapshot.metadata.participation, enabledParticipation(identity))
        XCTAssertTrue(snapshot.metadata.deletions.isEmpty)
    }

    func testInterruptedDeletionRecoversUncertainOutcomeWithoutLosingLocalState() throws {
        let fixture = try SyncCrashFixture()
        let identity = syncIdentity()
        let localEdit = operation("00000000-0000-0000-0000-000000000605", base: 0, ["brightness": .number(0.6)])
        let initial = try PreferenceSyncPersistenceAdapter(store: PreferenceStore.open(at: fixture.database))
        try initial.setParticipation(enabledParticipation(identity))
        _ = try initial.applyLocal(localEdit)
        let firstAttempt = syncDeletion(identity, attempt: 1, phase: .pending)

        let exit = try SyncWriterChild(
            fixture.database,
            mode: "--sync-deletion-exit-after-commit",
            request: SyncWriterRequest(
                identity: identity,
                operations: [],
                checkpoint: nil,
                deletion: firstAttempt
            )
        ).finish()

        XCTAssertEqual(exit.status, 72)
        XCTAssertTrue(exit.output.isEmpty)
        let reopened = try PreferenceSyncPersistenceAdapter(store: PreferenceStore.open(at: fixture.database))
        let pending = try reopened.load()
        XCTAssertEqual(pending.metadata.deletions, [firstAttempt])
        XCTAssertEqual(pending.metadata.participation, enabledParticipation(identity, status: .deletionPending))
        XCTAssertEqual(try reopened.read(.global).fields["brightness"], .number(0.6))
        XCTAssertEqual(pending.pendingOutbox(for: identity).map(\.operation), [localEdit])

        let uncertain = syncDeletion(identity, attempt: 1, phase: .uncertain)
        try reopened.recordDeletion(uncertain)
        let afterUncertainOutcome = try PreferenceSyncPersistenceAdapter(
            store: PreferenceStore.open(at: fixture.database)
        ).load()
        XCTAssertEqual(afterUncertainOutcome.metadata.deletions, [uncertain])
        XCTAssertEqual(
            afterUncertainOutcome.metadata.participation,
            enabledParticipation(identity, status: .deletionUncertain)
        )
        XCTAssertEqual(afterUncertainOutcome.pendingOutbox(for: identity).map(\.operation), [localEdit])

        let retry = syncDeletion(identity, attempt: 2, phase: .pending)
        let retryStore = try PreferenceSyncPersistenceAdapter(store: PreferenceStore.open(at: fixture.database))
        try retryStore.recordDeletion(retry)
        let recovered = try PreferenceSyncPersistenceAdapter(
            store: PreferenceStore.open(at: fixture.database)
        ).load()
        XCTAssertEqual(recovered.metadata.deletions, [retry])
        XCTAssertEqual(recovered.metadata.participation, enabledParticipation(identity, status: .deletionPending))
        XCTAssertEqual(recovered.pendingOutbox(for: identity).map(\.operation), [localEdit])
    }

    private func syncIdentity() -> PreferenceSyncStudyIdentity {
        PreferenceSyncStudyIdentity(accountID: "writer-account", configurationID: "writer-config", generation: 1)
    }

    private func syncDeletion(
        _ identity: PreferenceSyncStudyIdentity,
        attempt: Int,
        phase: PreferenceSyncStudyDeletionPhase
    ) -> PreferenceSyncStudyDeletionRecord {
        PreferenceSyncStudyDeletionRecord(
            identity: identity,
            operationID: "delete-writer-config",
            attempt: attempt,
            phase: phase,
            zoneIDs: ["preferences", "metadata"],
            failedZoneIDs: []
        )
    }

    private func enabledParticipation(
        _ identity: PreferenceSyncStudyIdentity,
        status: PreferenceSyncStudyStatus = .enabled
    ) -> PreferenceSyncStudyParticipation {
        PreferenceSyncStudyParticipation(
            status: status,
            identity: identity,
            pendingAccountID: nil,
            generation: identity.generation
        )
    }

    private func syncCheckpoint(_ identity: PreferenceSyncStudyIdentity) -> PreferenceSyncStudyCheckpoint {
        PreferenceSyncStudyCheckpoint(
            identity: identity,
            engineState: Data("engine-state".utf8),
            changeToken: Data("change-token".utf8)
        )
    }

    private func operation(_ id: String, base: Int, _ edits: [String: PreferenceValue]) -> PreferenceOperation {
        PreferenceOperation(
            operationID: id,
            baseRevision: base,
            target: PreferenceTarget(scope: .global, expected: "global"),
            action: .edit,
            edits: edits
        )
    }
}

private struct SyncWriterRequest: Codable {
    let identity: PreferenceSyncStudyIdentity
    let operations: [PreferenceOperation]
    let checkpoint: PreferenceSyncStudyCheckpoint?
    let deletion: PreferenceSyncStudyDeletionRecord?
}

private struct SyncWriterExit {
    let status: Int32
    let output: Data
    let error: Data
}

private final class SyncWriterChild {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let errors = Pipe()
    private let stopped = DispatchSemaphore(value: 0)

    init(_ database: URL, mode: String, request: SyncWriterRequest) throws {
        let products = Bundle(for: PreferenceSyncPersistenceCrashTests.self).bundleURL.deletingLastPathComponent()
        process.executableURL = products.appendingPathComponent("PreferenceSyncWriter")
        process.arguments = [database.path, mode]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        process.terminationHandler = { [stopped] _ in stopped.signal() }
        try process.run()
        try input.fileHandleForWriting.write(contentsOf: JSONEncoder().encode(request) + Data([10]))
    }

    deinit {
        if process.isRunning {
            kill(process.processIdentifier, SIGKILL)
            process.waitUntilExit()
        }
    }

    func finish() throws -> SyncWriterExit {
        try input.fileHandleForWriting.close()
        guard stopped.wait(timeout: .now() + 10) == .success else {
            throw NSError(domain: "SyncWriterDidNotExit", code: Int(process.processIdentifier))
        }

        return SyncWriterExit(
            status: process.terminationStatus,
            output: output.fileHandleForReading.readDataToEndOfFile(),
            error: errors.fileHandleForReading.readDataToEndOfFile()
        )
    }
}

private final class SyncCrashFixture {
    let directory: URL
    let database: URL

    init() throws {
        let products = Bundle(for: PreferenceSyncPersistenceCrashTests.self).bundleURL.deletingLastPathComponent()
        directory = products.appendingPathComponent("preference-sync-crash-" + UUID().uuidString)
        database = directory.appendingPathComponent("preferences.sqlite")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }
}
