import ComposableArchitecture
import Foundation
import PreferencePersistence
import Testing
@testable import AppFeature

enum PauseConflictFixture: CaseIterable, Sendable {
    case competingFirstWriteMatches
    case competingFirstWriteDiffers
    case staleFieldsWithReplacement
    case staleFieldsSameTarget

    var displayed: PauseEverywhereSnapshot {
        .init(
            isPaused: false,
            revision: 4,
            incarnation: self == .staleFieldsWithReplacement || self == .staleFieldsSameTarget ? "original" : nil
        )
    }

    var latest: PauseEverywhereSnapshot {
        .init(
            isPaused: self == .competingFirstWriteMatches,
            revision: 5,
            incarnation: self == .staleFieldsSameTarget ? "original" : "replacement"
        )
    }

    var saveFailure: PreferenceStoreError {
        switch self {
        case .staleFieldsWithReplacement,
             .staleFieldsSameTarget:
            .staleFields(["paused"])
        default:
            .targetChanged
        }
    }
}

private actor PauseClientTrace {
    enum Event: Equatable {
        case load
        case save(revision: Int, incarnation: String?)
    }

    private(set) var events: [Event] = []
    var loads: [Result<PauseEverywhereSnapshot, PreferenceStoreError>]
    var saveFailure: PreferenceStoreError?

    init(loads: [Result<PauseEverywhereSnapshot, PreferenceStoreError>], saveFailure: PreferenceStoreError? = nil) {
        self.loads = loads
        self.saveFailure = saveFailure
    }

    nonisolated var client: PauseEverywhereClient {
        PauseEverywhereClient(
            isAvailable: true,
            load: { try await self.load() },
            save: { try await self.save($0, id: $1, revision: $2, incarnation: $3) }
        )
    }

    private func load() throws -> PauseEverywhereSnapshot {
        events.append(.load)
        guard !loads.isEmpty else {
            throw PreferenceStoreError.invalidOperation
        }

        return try loads.removeFirst().get()
    }

    private func save(
        _ isPaused: Bool,
        id: String,
        revision: Int,
        incarnation: String?
    ) throws -> PauseEverywhereSnapshot {
        events.append(.save(revision: revision, incarnation: incarnation))
        if let failure = saveFailure {
            saveFailure = nil
            throw failure
        }
        return .init(isPaused: isPaused, revision: revision + 1, incarnation: incarnation, operationID: id)
    }
}

private final class PreferenceOpenTrace: @unchecked Sendable {
    private let lock = NSLock()
    private var attempts = 0
    private let store: PreferenceStore

    init(store: PreferenceStore) {
        self.store = store
    }

    func open() throws -> PreferenceStore {
        lock.lock()
        defer { lock.unlock() }
        attempts += 1
        if attempts == 1 {
            throw PreferenceStoreError.invalidOperation
        }
        return store
    }
}

@MainActor
struct AppFeatureTests {
    @Test
    func pauseEverywhereWritesToSharedStoreAndExtensionCanReadItBack() async throws {
        let containerURL = FileManager.default
            .temporaryDirectory
            .appendingPathComponent("PauseEverywhere-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: containerURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: containerURL) }

        let groupIdentifier = "group.example.DarkModeSafari.tests"
        let appStore = try AppGroupPreferenceStore.open(groupIdentifier: groupIdentifier) { _ in containerURL }
        let extensionStore = try AppGroupPreferenceStore.open(groupIdentifier: groupIdentifier) { _ in containerURL }
        let client = PauseEverywhereClient(store: appStore)
        let operationID = try #require(UUID(uuidString: "60000000-0000-4000-8000-000000000041"))
        let testStore = TestStore(initialState: AppFeature.State()) {
            AppFeature()
                .dependency(\.pauseEverywhereClient, client)
                .dependency(\.uuid, UUIDGenerator { operationID })
        }

        testStore.exhaustivity = .off
        await testStore.send(.task)
        await testStore.receive(\.pauseRequestCompleted)
        let displayed = try #require(testStore.state.pauseSnapshot)
        #expect(!displayed.isPaused)
        await testStore.send(.pauseEverywhereChanged(true, displayed: displayed))
        await testStore.receive(\.pauseRequestCompleted)
        #expect(testStore.state.pauseSnapshot?.isPaused == true)
        await testStore.finish()

        let request = ExtensionMessageRequest(requestID: "pause-readback-1", operation: "read", scope: .device)
        let response = ExtensionMessageDispatcher(preferences: PauseEverywhereReadPort(store: extensionStore))
            .dispatch(request)
        #expect(response.version == 1)
        #expect(response.requestID == request.requestID)
        #expect(response.status == "success")
        #expect(response.snapshot?.fields == ["paused": .bool(true)])
        #expect(response.snapshot?.operationID == nil)
    }

    @Test
    func unavailablePreferenceStoreNeverOffersReadRetry() async {
        let testStore = TestStore(initialState: AppFeature.State()) {
            AppFeature().dependency(\.pauseEverywhereClient, .unavailable)
        }

        await testStore.send(.task) {
            $0.pauseRequestFailure = .unavailable
        }
        #expect(!testStore.state.canRetryInitialPauseRead)
        #expect(!testStore.state.canRetryPauseRead)
        await testStore.send(.retryPauseReadButtonTapped)
        await testStore.finish()
    }

    @Test
    func explicitRetryReopensStoreAfterTransientInitialOpenFailure() async throws {
        let databaseURL = FileManager.default
            .temporaryDirectory
            .appendingPathComponent("PauseRetry-\(UUID().uuidString).sqlite")
        defer {
            try? FileManager.default.removeItem(at: databaseURL)
            try? FileManager.default.removeItem(atPath: databaseURL.path + "-wal")
            try? FileManager.default.removeItem(atPath: databaseURL.path + "-shm")
        }
        let store = try PreferenceStore.open(at: databaseURL)
        let opener = PreferenceOpenTrace(store: store)
        let testStore = TestStore(initialState: AppFeature.State()) {
            AppFeature().dependency(\.pauseEverywhereClient, PauseEverywhereClient(openStore: { try opener.open() }))
        }

        await testStore.send(.task) {
            $0.hasStartedPauseRead = true
            $0.isPauseRequestInFlight = true
        }
        await testStore.receive(\.pauseRequestCompleted) {
            $0.isPauseRequestInFlight = false
            $0.pauseRequestFailure = .failed
        }
        #expect(testStore.state.canRetryInitialPauseRead)
        await testStore.send(.retryPauseReadButtonTapped) {
            $0.pauseRequestFailure = nil
            $0.isPauseRequestInFlight = true
        }
        await testStore.receive(\.pauseRequestCompleted) {
            $0.isPauseRequestInFlight = false
            $0.pauseSnapshot = PauseEverywhereSnapshot(isPaused: false, revision: 0, incarnation: "device")
        }
        await testStore.finish()
    }

    @Test
    func initialFailureWaitsForExplicitReadRetryAndDoesNotRunAnotherWindowTask() async {
        let latest = PauseConflictFixture.staleFieldsSameTarget.latest
        let trace = PauseClientTrace(loads: [.failure(.invalidOperation), .success(latest)])
        let testStore = TestStore(initialState: AppFeature.State()) {
            AppFeature().dependency(\.pauseEverywhereClient, trace.client)
        }

        await testStore.send(.retryPauseReadButtonTapped)
        await testStore.send(.pauseEverywhereChanged(true, displayed: latest))
        await testStore.send(.task) {
            $0.hasStartedPauseRead = true
            $0.isPauseRequestInFlight = true
        }
        await testStore.receive(\.pauseRequestCompleted) {
            $0.isPauseRequestInFlight = false
            $0.pauseRequestFailure = .failed
        }
        #expect(testStore.state.canRetryInitialPauseRead)
        #expect(testStore.state.canRetryPauseRead)
        await testStore.send(.task)
        await testStore.send(.retryPauseReadButtonTapped) {
            $0.pauseRequestFailure = nil
            $0.isPauseRequestInFlight = true
        }
        #expect(!testStore.state.canRetryPauseRead)
        await testStore.receive(\.pauseRequestCompleted) {
            $0.isPauseRequestInFlight = false
            $0.pauseSnapshot = latest
        }
        await testStore.send(.task)
        await testStore.finish()
        let events = await trace.events
        #expect(events == [.load, .load])
    }

    @Test
    func failedConflictReadbackOffersReadOnlyRetryAndRequiresFreshIntentAfterRefresh() async {
        let fixture = PauseConflictFixture.staleFieldsSameTarget
        let displayed = fixture.displayed
        let latest = fixture.latest
        let trace = PauseClientTrace(
            loads: [.failure(.invalidOperation), .failure(.invalidOperation), .success(latest)],
            saveFailure: fixture.saveFailure
        )
        let testStore = TestStore(initialState: AppFeature.State(hasStartedPauseRead: true, pauseSnapshot: displayed)) {
            AppFeature()
                .dependency(\.pauseEverywhereClient, trace.client)
                .dependency(\.uuid, .incrementing)
        }

        await testStore.send(.pauseEverywhereChanged(true, displayed: displayed)) {
            $0.isPauseRequestInFlight = true
        }
        await testStore.receive(\.pauseRequestCompleted) {
            $0.isPauseRequestInFlight = false
            $0.pauseRequestFailure = .conflictReadbackFailed
        }
        #expect(testStore.state.pauseSnapshot == displayed)
        #expect(testStore.state.canRetryConflictReadback)
        #expect(testStore.state.canRetryPauseRead)

        await testStore.send(.retryPauseReadButtonTapped) {
            $0.pauseRequestFailure = nil
            $0.isPauseRequestInFlight = true
        }
        await testStore.receive(\.pauseRequestCompleted) {
            $0.isPauseRequestInFlight = false
            $0.pauseRequestFailure = .conflictReadbackFailed
        }

        await testStore.send(.retryPauseReadButtonTapped) {
            $0.pauseRequestFailure = nil
            $0.isPauseRequestInFlight = true
        }
        await testStore.receive(\.pauseRequestCompleted) {
            $0.isPauseRequestInFlight = false
            $0.pauseSnapshot = latest
        }

        await testStore.send(.pauseEverywhereChanged(true, displayed: displayed))
        let eventsAfterStaleIntent = await trace.events
        #expect(eventsAfterStaleIntent == [
            .save(revision: displayed.revision, incarnation: displayed.incarnation),
            .load,
            .load,
            .load,
        ])

        await testStore.send(.pauseEverywhereChanged(true, displayed: latest)) {
            $0.isPauseRequestInFlight = true
        }
        await testStore.receive(\.pauseRequestCompleted) {
            $0.isPauseRequestInFlight = false
            $0.pauseSnapshot = PauseEverywhereSnapshot(
                isPaused: true,
                revision: latest.revision + 1,
                incarnation: latest.incarnation,
                operationID: "00000000-0000-0000-0000-000000000001"
            )
        }
        await testStore.finish()
        let events = await trace.events
        #expect(events.count == 5)
        #expect(events[0] == .save(revision: displayed.revision, incarnation: displayed.incarnation))
        #expect(events[1 ... 3] == [.load, .load, .load])
        #expect(events[4] == .save(revision: latest.revision, incarnation: latest.incarnation))
    }

    @Test(arguments: PauseConflictFixture.allCases)
    func conflictingPauseIntentUsesDisplayedRevisionThenReadsWithoutRewriting(
        _ fixture: PauseConflictFixture
    ) async throws {
        let displayed = fixture.displayed
        let latest = fixture.latest
        let trace = PauseClientTrace(loads: [.success(latest)], saveFailure: fixture.saveFailure)
        let testStore = TestStore(initialState: AppFeature.State(hasStartedPauseRead: true, pauseSnapshot: displayed)) {
            AppFeature()
                .dependency(\.pauseEverywhereClient, trace.client)
                .dependency(\.uuid, .incrementing)
        }

        await testStore.send(.pauseEverywhereChanged(true, displayed: displayed)) {
            $0.isPauseRequestInFlight = true
        }
        await testStore.receive(\.pauseRequestCompleted) {
            $0.isPauseRequestInFlight = false
            $0.pauseSnapshot = latest
            if !latest.isPaused {
                $0.pauseRequestFailure = .stale
            }
        }
        await testStore.send(.retryPauseReadButtonTapped)
        if fixture == .staleFieldsSameTarget {
            // A delayed intent from another window may not rebind to the refreshed revision.
            await testStore.send(.pauseEverywhereChanged(true, displayed: displayed))
            let eventsBeforeFreshTap = await trace.events
            #expect(eventsBeforeFreshTap == [
                .save(revision: displayed.revision, incarnation: displayed.incarnation),
                .load,
            ])
            // A new tap bound to the refreshed display is allowed to write.
            let operationID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000001"))
            let updated = PauseEverywhereSnapshot(
                isPaused: true,
                revision: latest.revision + 1,
                incarnation: latest.incarnation,
                operationID: operationID.uuidString
            )
            await testStore.send(.pauseEverywhereChanged(true, displayed: latest)) {
                $0.isPauseRequestInFlight = true
                $0.pauseRequestFailure = nil
            }
            await testStore.receive(\.pauseRequestCompleted) {
                $0.isPauseRequestInFlight = false
                $0.pauseSnapshot = updated
            }
        }
        await testStore.finish()
        let events = await trace.events
        var expectedEvents: [PauseClientTrace.Event] = [
            .save(revision: displayed.revision, incarnation: displayed.incarnation),
            .load,
        ]
        if fixture == .staleFieldsSameTarget {
            expectedEvents.append(.save(revision: latest.revision, incarnation: latest.incarnation))
        }
        #expect(events == expectedEvents)
    }
}
