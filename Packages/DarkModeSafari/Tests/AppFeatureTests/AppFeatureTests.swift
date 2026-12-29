import ComposableArchitecture
import Foundation
import PreferencePersistence
import Testing
@testable import AppFeature

private actor DeviceSettingsTrace {
    enum Event: Equatable {
        case load
        case pauseSave(Int)
        case activationSave(Int)
    }

    private(set) var events: [Event] = []
    private var loads = 0
    private var saves = 0
    private var failFirstLoad: Bool
    private let initial: DeviceSettingsSnapshot
    private let latest: DeviceSettingsSnapshot

    init(initial: DeviceSettingsSnapshot, latest: DeviceSettingsSnapshot? = nil, failFirstLoad: Bool = false) {
        self.initial = initial
        self.latest = latest ?? initial
        self.failFirstLoad = failFirstLoad
    }

    nonisolated var client: PauseEverywhereClient {
        PauseEverywhereClient(
            isAvailable: true,
            load: { try await self.load() },
            savePause: { try await self.savePause($0, id: $1, revision: $2, incarnation: $3) },
            saveActivation: { try await self.saveActivation($0, id: $1, revision: $2, incarnation: $3) }
        )
    }

    private func load() throws -> DeviceSettingsSnapshot {
        events.append(.load)
        loads += 1
        if failFirstLoad && loads == 1 {
            throw PreferenceStoreError.invalidOperation
        }
        if loads == 2 && !failFirstLoad {
            throw PreferenceStoreError.invalidOperation
        }
        return loads == 1 ? initial : latest
    }

    private func savePause(
        _ value: Bool,
        id: String,
        revision: Int,
        incarnation: String?
    ) throws -> DeviceSettingsSnapshot {
        events.append(.pauseSave(revision))
        saves += 1
        if saves == 1 {
            throw PreferenceStoreError.staleFields(["paused"])
        }
        return DeviceSettingsSnapshot(
            version: 1,
            operationID: id,
            revision: revision + 1,
            scope: .device,
            incarnation: incarnation ?? "device",
            isPaused: value,
            activationMode: latest.activationMode
        )
    }

    private func saveActivation(
        _ mode: DeviceActivationMode,
        id: String,
        revision: Int,
        incarnation: String?
    ) throws -> DeviceSettingsSnapshot {
        events.append(.activationSave(revision))
        return DeviceSettingsSnapshot(
            version: 1,
            operationID: id,
            revision: revision + 1,
            scope: .device,
            incarnation: incarnation ?? "device",
            isPaused: latest.isPaused,
            activationMode: mode
        )
    }
}

private actor PairedRecoveryTrace {
    private let malformed: DeviceSettingsSnapshot
    private let recovered: DeviceSettingsSnapshot
    private var loads = 0
    private var saves = 0

    init(malformed: DeviceSettingsSnapshot, recovered: DeviceSettingsSnapshot) {
        self.malformed = malformed
        self.recovered = recovered
    }

    nonisolated var client: PauseEverywhereClient {
        PauseEverywhereClient(
            isAvailable: true,
            load: { try await self.load() },
            savePause: { _, _, _, _ in try await self.recordSave() },
            saveActivation: { _, _, _, _ in try await self.recordSave() }
        )
    }

    private func load() -> DeviceSettingsSnapshot {
        loads += 1
        return loads == 1 ? malformed : recovered
    }

    private func recordSave() throws -> DeviceSettingsSnapshot {
        saves += 1
        throw DeviceSettingsClientError.invalidResponse
    }

    var saveCount: Int {
        saves
    }
}

private final class TemporaryPreferenceDatabase {
    let store: PreferenceStore
    private let url: URL

    init() throws {
        url = FileManager.default
            .temporaryDirectory
            .appendingPathComponent("PairedSettings-\(UUID().uuidString).sqlite")
        store = try PreferenceStore.open(at: url)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
        try? FileManager.default.removeItem(atPath: url.path + "-wal")
        try? FileManager.default.removeItem(atPath: url.path + "-shm")
    }
}

@MainActor
struct AppFeatureTests {
    @Test
    func startupUsesOneReadAndPublishesBothFieldsAtOneRevision() async {
        let snapshot = DeviceSettingsSnapshot(
            version: 1,
            operationID: nil,
            revision: 7,
            scope: .device,
            incarnation: "device",
            isPaused: true,
            activationMode: .schedule
        )
        let trace = DeviceSettingsTrace(initial: snapshot)
        let store = TestStore(initialState: AppFeature.State()) {
            AppFeature().dependency(\.pauseEverywhereClient, trace.client)
        }
        store.exhaustivity = .off

        await store.send(.task)
        await store.receive(\.pauseRequestCompleted)
        await store.send(.activationTask)

        #expect(store.state.pauseSnapshot?.revision == 7)
        #expect(store.state.activationSnapshot?.revision == 7)
        #expect(store.state.activationSnapshot?.mode == .schedule)
        #expect(await trace.events == [.load])
        await store.finish()
    }

    @Test
    func pauseEverywhereWritesToSharedStoreAndExtensionCanReadItBack() async throws {
        let container = FileManager.default
            .temporaryDirectory
            .appendingPathComponent("PauseEverywhere-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: container) }
        let group = "group.example.DarkModeSafari.tests"
        let appStore = try AppGroupPreferenceStore.open(groupIdentifier: group) { _ in container }
        let reader = try AppGroupPreferenceStore.openPauseReader(groupIdentifier: group) { _ in container }
        let fixedUUID = try #require(UUID(uuidString: "70000000-0000-4000-8000-000000000012"))
        let featureStore = TestStore(initialState: AppFeature.State()) {
            AppFeature()
                .dependency(\.pauseEverywhereClient, PauseEverywhereClient(store: appStore))
                .dependency(\.uuid, UUIDGenerator { fixedUUID })
        }
        featureStore.exhaustivity = .off
        await featureStore.send(.task)
        await featureStore.receive(\.pauseRequestCompleted)
        let displayed = try #require(featureStore.state.pauseSnapshot)
        await featureStore.send(.pauseEverywhereChanged(true, displayed: displayed))
        await featureStore.receive(\.pauseRequestCompleted)
        #expect(featureStore.state.pauseSnapshot?.isPaused == true)
        #expect(featureStore.state.pauseSnapshot?.revision == featureStore.state.activationSnapshot?.revision)
        let response = ExtensionMessageDispatcher(preferences: reader)
            .dispatch(ExtensionMessageRequest(requestID: "paired-pause-read", operation: "read", scope: .device))
        #expect(response.status == "success")
        #expect(response.snapshot?.fields["paused"] == .bool(true))
        await featureStore.finish()
    }

    @Test
    func initialFailureWaitsForExplicitReadRetryAndDoesNotRunAnotherWindowTask() async {
        let snapshot = DeviceSettingsSnapshot(
            version: 1,
            operationID: nil,
            revision: 0,
            scope: .device,
            incarnation: "device",
            isPaused: false,
            activationMode: nil
        )
        let trace = DeviceSettingsTrace(initial: snapshot, failFirstLoad: true)
        let featureStore = TestStore(initialState: AppFeature.State()) {
            AppFeature().dependency(\.pauseEverywhereClient, trace.client)
        }
        featureStore.exhaustivity = .off
        await featureStore.send(.task)
        await featureStore.receive(\.pauseRequestCompleted)
        #expect(featureStore.state.pauseSnapshot == nil)
        #expect(featureStore.state.canRetryDeviceSettingsRead)
        await featureStore.send(.task)
        #expect(await trace.events == [.load])
        await featureStore.send(.retryPauseReadButtonTapped)
        await featureStore.receive(\.pauseRequestCompleted)
        #expect(featureStore.state.pauseSnapshot?.revision == 0)
        #expect(featureStore.state.activationSnapshot?.revision == 0)
        #expect(await trace.events == [.load, .load])
        await featureStore.finish()
    }

    @Test
    func pauseReceiptIncludesConcurrentActivationEdit() async throws {
        let database = try TemporaryPreferenceDatabase()
        let store = database.store
        let fixedUUID = try #require(UUID(uuidString: "70000000-0000-4000-8000-000000000001"))
        let featureStore = TestStore(initialState: AppFeature.State()) {
            AppFeature()
                .dependency(\.pauseEverywhereClient, PauseEverywhereClient(store: store))
                .dependency(\.uuid, UUIDGenerator { fixedUUID })
        }
        featureStore.exhaustivity = .off
        await featureStore.send(.task)
        await featureStore.receive(\.pauseRequestCompleted)
        let displayed = try #require(featureStore.state.pauseSnapshot)

        _ = try store.apply(operation(
            "70000000-0000-4000-8000-000000000002",
            revision: displayed.revision,
            edits: ["activation": .string("on")]
        ))
        await featureStore.send(.pauseEverywhereChanged(true, displayed: displayed))
        await featureStore.receive(\.pauseRequestCompleted)

        #expect(featureStore.state.pauseSnapshot?.isPaused == true)
        #expect(featureStore.state.activationSnapshot?.mode == .on)
        #expect(featureStore.state.pauseSnapshot?.revision == featureStore.state.activationSnapshot?.revision)
        #expect(featureStore.state.pauseSnapshot?.revision == 2)
        await featureStore.finish()
    }

    @Test
    func activationReceiptIncludesConcurrentPauseEdit() async throws {
        let database = try TemporaryPreferenceDatabase()
        let store = database.store
        let fixedUUID = try #require(UUID(uuidString: "70000000-0000-4000-8000-000000000003"))
        let featureStore = TestStore(initialState: AppFeature.State()) {
            AppFeature()
                .dependency(\.pauseEverywhereClient, PauseEverywhereClient(store: store))
                .dependency(\.uuid, UUIDGenerator { fixedUUID })
        }
        featureStore.exhaustivity = .off
        await featureStore.send(.task)
        await featureStore.receive(\.pauseRequestCompleted)
        let displayed = try #require(featureStore.state.activationSnapshot)

        _ = try store.apply(operation(
            "70000000-0000-4000-8000-000000000004",
            revision: displayed.revision,
            edits: ["paused": .bool(true)]
        ))
        await featureStore.send(.defaultActivationChanged(.on, displayed: displayed))
        await featureStore.receive(\.activationRequestCompleted)

        #expect(featureStore.state.pauseSnapshot?.isPaused == true)
        #expect(featureStore.state.activationSnapshot?.mode == .on)
        #expect(featureStore.state.pauseSnapshot?.revision == featureStore.state.activationSnapshot?.revision)
        #expect(featureStore.state.activationSnapshot?.revision == 2)
        await featureStore.finish()
    }

    @Test
    func absentActivationIsNotWrittenUntilTheUserChoosesAMode() async throws {
        let database = try TemporaryPreferenceDatabase()
        let fixedUUID = try #require(UUID(uuidString: "70000000-0000-4000-8000-000000000011"))
        let featureStore = TestStore(initialState: AppFeature.State()) {
            AppFeature()
                .dependency(\.pauseEverywhereClient, PauseEverywhereClient(store: database.store))
                .dependency(\.uuid, UUIDGenerator { fixedUUID })
        }
        featureStore.exhaustivity = .off
        await featureStore.send(.task)
        await featureStore.receive(\.pauseRequestCompleted)
        let displayed = try #require(featureStore.state.activationSnapshot)

        #expect(displayed.mode == nil)
        #expect(try database.store.read(.device).fields["activation"] == nil)
        await featureStore.send(.defaultActivationChanged(.followSystem, displayed: displayed))
        await featureStore.receive(\.activationRequestCompleted)
        #expect(featureStore.state.activationSnapshot?.mode == .followSystem)
        #expect(try database.store.read(.device).fields["activation"] == .string("follow-system"))
        await featureStore.finish()
    }

    @Test
    func pauseConflictReadbackPublishesBothFieldsFromLatestRevision() async throws {
        let database = try TemporaryPreferenceDatabase()
        let store = database.store
        _ = try store.apply(operation(
            "70000000-0000-4000-8000-000000000005",
            revision: 0,
            edits: ["paused": .bool(true)]
        ))
        let fixedUUID = try #require(UUID(uuidString: "70000000-0000-4000-8000-000000000006"))
        let featureStore = TestStore(initialState: AppFeature.State()) {
            AppFeature()
                .dependency(\.pauseEverywhereClient, PauseEverywhereClient(store: store))
                .dependency(\.uuid, UUIDGenerator { fixedUUID })
        }
        featureStore.exhaustivity = .off
        await featureStore.send(.task)
        await featureStore.receive(\.pauseRequestCompleted)
        let displayed = try #require(featureStore.state.pauseSnapshot)
        _ = try store.apply(operation(
            "70000000-0000-4000-8000-000000000007",
            revision: displayed.revision,
            edits: ["paused": .bool(false), "activation": .string("follow-system")]
        ))

        await featureStore.send(.pauseEverywhereChanged(false, displayed: displayed))
        await featureStore.receive(\.pauseRequestCompleted)

        #expect(featureStore.state.pauseSnapshot?.isPaused == false)
        #expect(featureStore.state.activationSnapshot?.mode == .followSystem)
        #expect(featureStore.state.pauseSnapshot?.revision == 2)
        #expect(featureStore.state.activationSnapshot?.revision == 2)
        await featureStore.finish()
    }

    @Test
    func activationConflictReadbackPublishesBothFieldsFromLatestRevision() async throws {
        let database = try TemporaryPreferenceDatabase()
        let store = database.store
        _ = try store.apply(operation(
            "70000000-0000-4000-8000-000000000008",
            revision: 0,
            edits: ["activation": .string("off")]
        ))
        let fixedUUID = try #require(UUID(uuidString: "70000000-0000-4000-8000-000000000009"))
        let featureStore = TestStore(initialState: AppFeature.State()) {
            AppFeature()
                .dependency(\.pauseEverywhereClient, PauseEverywhereClient(store: store))
                .dependency(\.uuid, UUIDGenerator { fixedUUID })
        }
        featureStore.exhaustivity = .off
        await featureStore.send(.task)
        await featureStore.receive(\.pauseRequestCompleted)
        let displayed = try #require(featureStore.state.activationSnapshot)
        _ = try store.apply(operation(
            "70000000-0000-4000-8000-000000000010",
            revision: displayed.revision,
            edits: ["paused": .bool(true), "activation": .string("on")]
        ))

        await featureStore.send(.defaultActivationChanged(.on, displayed: displayed))
        await featureStore.receive(\.activationRequestCompleted)

        #expect(featureStore.state.pauseSnapshot?.isPaused == true)
        #expect(featureStore.state.activationSnapshot?.mode == .on)
        #expect(featureStore.state.pauseSnapshot?.revision == 2)
        #expect(featureStore.state.activationSnapshot?.revision == 2)
        await featureStore.finish()
    }

    @Test
    func uncertainPauseConflictBlocksWritesUntilPairedRetrySucceeds() async throws {
        let initial = DeviceSettingsSnapshot(
            version: 1,
            operationID: nil,
            revision: 1,
            scope: .device,
            incarnation: "device",
            isPaused: true,
            activationMode: .off
        )
        let latest = DeviceSettingsSnapshot(
            version: 1,
            operationID: nil,
            revision: 2,
            scope: .device,
            incarnation: "device",
            isPaused: false,
            activationMode: .on
        )
        let trace = DeviceSettingsTrace(initial: initial, latest: latest)
        let featureStore = TestStore(initialState: AppFeature.State()) {
            AppFeature()
                .dependency(\.pauseEverywhereClient, trace.client)
                .dependency(\.uuid, .incrementing)
        }
        featureStore.exhaustivity = .off

        await featureStore.send(.task)
        await featureStore.receive(\.pauseRequestCompleted)
        let displayed = try #require(featureStore.state.pauseSnapshot)
        await featureStore.send(.pauseEverywhereChanged(false, displayed: displayed))
        await featureStore.receive(\.pauseRequestCompleted)
        #expect(featureStore.state.pauseSnapshot == nil)
        #expect(featureStore.state.activationSnapshot == nil)
        #expect(featureStore.state.pauseRequestFailure == .conflictReadbackFailed)
        await featureStore.send(.pauseEverywhereChanged(false, displayed: displayed))
        #expect(await trace.events == [.load, .pauseSave(1), .load])

        await featureStore.send(.retryActivationReadButtonTapped)
        await featureStore.receive(\.activationRequestCompleted)
        #expect(featureStore.state.pauseSnapshot?.revision == 2)
        #expect(featureStore.state.activationSnapshot?.revision == 2)
        try await featureStore.send(.pauseEverywhereChanged(
            true,
            displayed: #require(featureStore.state.pauseSnapshot)
        ))
        await featureStore.receive(\.pauseRequestCompleted)
        #expect(await trace.events == [.load, .pauseSave(1), .load, .load, .pauseSave(2)])
        await featureStore.finish()
    }

    @Test
    func malformedPauseBlocksActivationEditUntilPairedRetrySucceeds() async throws {
        let malformed = DeviceSettingsSnapshot(
            version: 1,
            operationID: nil,
            revision: 4,
            scope: .device,
            incarnation: "device",
            isPaused: false,
            activationMode: .off,
            isPauseValid: false
        )
        let recovered = DeviceSettingsSnapshot(
            version: 1,
            operationID: nil,
            revision: 5,
            scope: .device,
            incarnation: "device",
            isPaused: true,
            activationMode: .on
        )
        let trace = PairedRecoveryTrace(malformed: malformed, recovered: recovered)
        let featureStore = TestStore(initialState: AppFeature.State()) {
            AppFeature().dependency(\.pauseEverywhereClient, trace.client)
        }
        featureStore.exhaustivity = .off

        await featureStore.send(.task)
        await featureStore.receive(\.pauseRequestCompleted)
        #expect(featureStore.state.pauseSnapshot == nil)
        #expect(featureStore.state.activationSnapshot?.mode == .off)
        #expect(!featureStore.state.hasConsistentDeviceSettings)
        #expect(featureStore.state.canRetryDeviceSettingsRead)
        let displayed = try #require(featureStore.state.activationSnapshot)
        await featureStore.send(.defaultActivationChanged(.on, displayed: displayed))
        #expect(await trace.saveCount == 0)
        await featureStore.send(.retryActivationReadButtonTapped)
        await featureStore.receive(\.activationRequestCompleted)
        #expect(featureStore.state.pauseSnapshot?.isPaused == true)
        #expect(featureStore.state.activationSnapshot?.mode == .on)
        #expect(featureStore.state.hasConsistentDeviceSettings)
        #expect(!featureStore.state.canRetryDeviceSettingsRead)
        await featureStore.finish()
    }

    @Test
    func scheduleStaysDistinctAndMissingDeviceIncarnationFailsClosed() throws {
        let scheduled = PreferenceSnapshot(
            revision: 3,
            scope: .device,
            incarnation: "device",
            fields: ["activation": .string("schedule")]
        )
        #expect(try DeviceSettingsSnapshot.decode(scheduled).activationMode == .schedule)
        let missing = PreferenceSnapshot(revision: 3, scope: .device, incarnation: nil, fields: [:])
        #expect(throws: DeviceSettingsClientError.invalidResponse) {
            try DeviceSettingsSnapshot.decode(missing)
        }
        let malformedActivation = PreferenceSnapshot(
            revision: 3,
            scope: .device,
            incarnation: "device",
            fields: ["paused": .bool(true), "activation": .string("unknown-mode")]
        )
        let partial = try DeviceSettingsSnapshot.decode(malformedActivation)
        #expect(partial.isPauseValid)
        #expect(!partial.isActivationValid)
        #expect(partial.isPaused)
    }

    @Test
    func malformedActivationDoesNotDisableValidPauseAtSameRevision() async throws {
        let malformed = try DeviceSettingsSnapshot.decode(PreferenceSnapshot(
            revision: 4,
            scope: .device,
            incarnation: "device",
            fields: ["paused": .bool(true), "activation": .string("unknown-mode")]
        ))
        let client = PauseEverywhereClient(
            isAvailable: true,
            load: { malformed },
            savePause: { value, id, revision, incarnation in
                DeviceSettingsSnapshot(
                    version: 1,
                    operationID: id,
                    revision: revision + 1,
                    scope: .device,
                    incarnation: incarnation ?? "device",
                    isPaused: value,
                    activationMode: nil,
                    isActivationValid: false
                )
            },
            saveActivation: { _, _, _, _ in throw DeviceSettingsClientError.invalidResponse }
        )
        let fixedUUID = try #require(UUID(uuidString: "70000000-0000-4000-8000-000000000014"))
        let featureStore = TestStore(initialState: AppFeature.State()) {
            AppFeature()
                .dependency(\.pauseEverywhereClient, client)
                .dependency(\.uuid, UUIDGenerator { fixedUUID })
        }
        featureStore.exhaustivity = .off
        await featureStore.send(.task)
        await featureStore.receive(\.pauseRequestCompleted)
        #expect(featureStore.state.pauseSnapshot?.isPaused == true)
        #expect(featureStore.state.activationSnapshot == nil)
        #expect(featureStore.state.hasConsistentDeviceSettings)
        #expect(featureStore.state.canRetryDeviceSettingsRead)
        #expect(featureStore.state.activationRequestFailure == .invalidResponse)
        let displayed = try #require(featureStore.state.pauseSnapshot)
        await featureStore.send(.pauseEverywhereChanged(false, displayed: displayed))
        await featureStore.receive(\.pauseRequestCompleted)
        #expect(featureStore.state.pauseSnapshot?.isPaused == false)
        #expect(featureStore.state.activationSnapshot == nil)
        await featureStore.finish()
    }

    @Test
    func unavailablePreferenceStoreFailsClosed() async {
        let store = TestStore(initialState: AppFeature.State()) {
            AppFeature().dependency(\.pauseEverywhereClient, .unavailable)
        }
        store.exhaustivity = .off
        await store.send(.task)
        #expect(store.state.pauseRequestFailure == .unavailable)
        #expect(store.state.activationRequestFailure == .unavailable)
        #expect(!store.state.canRetryDeviceSettingsRead)
        await store.finish()
    }

    private func operation(_ id: String, revision: Int, edits: [String: PreferenceValue]) -> PreferenceOperation {
        PreferenceOperation(
            operationID: id,
            baseRevision: revision,
            target: PreferenceTarget(scope: .device, expected: "device"),
            action: .edit,
            edits: edits
        )
    }
}
