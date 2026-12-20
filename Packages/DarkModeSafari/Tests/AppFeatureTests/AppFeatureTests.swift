import Foundation
import ComposableArchitecture
import PreferencePersistence
import Testing
@testable import AppFeature

private final class UUIDSequence: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [UUID]

    init(_ values: [UUID]) {
        self.values = values
    }

    func next() -> UUID {
        lock.lock()
        defer { lock.unlock() }
        return values.removeFirst()
    }
}

private final class StaleOncePauseClient: @unchecked Sendable {
    private let lock = NSLock()
    private var readCount = 0
    private var operations: [(id: String, revision: Int, incarnation: String?)] = []

    func load() -> PauseEverywhereSnapshot {
        lock.lock()
        defer { lock.unlock() }
        readCount += 1
        return PauseEverywhereSnapshot(
            isPaused: false,
            revision: readCount == 1 ? 4 : 5,
            incarnation: "device-incarnation"
        )
    }

    func save(
        _ isPaused: Bool,
        operationID: String,
        baseRevision: Int,
        expectedIncarnation: String?
    ) throws -> PauseEverywhereSnapshot {
        lock.lock()
        defer { lock.unlock() }
        operations.append((operationID, baseRevision, expectedIncarnation))
        guard operations.count > 1 else {
            throw PreferenceStoreError.staleFields(["paused"])
        }
        return PauseEverywhereSnapshot(
            isPaused: isPaused,
            revision: baseRevision + 1,
            incarnation: expectedIncarnation,
            operationID: operationID
        )
    }

    var savedOperations: [(id: String, revision: Int, incarnation: String?)] {
        lock.lock()
        defer { lock.unlock() }
        return operations
    }
}

private enum PauseConflictFixture: CaseIterable, Sendable {
    case competingFirstWriteMatches
    case competingFirstWriteDiffers
    case staleFieldsWithReplacement
    case failedRefresh
}

private actor ConflictingPauseClient {
    let fixture: PauseConflictFixture
    private(set) var readCount = 0
    private(set) var savedIncarnations: [String?] = []

    init(_ fixture: PauseConflictFixture) {
        self.fixture = fixture
    }

    func load() throws -> PauseEverywhereSnapshot {
        readCount += 1
        if readCount == 1 {
            return PauseEverywhereSnapshot(
                isPaused: false,
                revision: 4,
                incarnation: fixture == .staleFieldsWithReplacement ? "original" : nil
            )
        }
        if fixture == .failedRefresh {
            throw PreferenceStoreError.invalidOperation
        }
        return PauseEverywhereSnapshot(
            isPaused: fixture == .competingFirstWriteMatches,
            revision: 5,
            incarnation: "replacement"
        )
    }

    func save(
        _ isPaused: Bool,
        operationID: String,
        baseRevision: Int,
        expectedIncarnation: String?
    ) throws -> PauseEverywhereSnapshot {
        savedIncarnations.append(expectedIncarnation)
        if savedIncarnations.count == 1 {
            if fixture == .staleFieldsWithReplacement {
                throw PreferenceStoreError.staleFields(["paused"])
            }
            throw PreferenceStoreError.targetChanged
        }
        return PauseEverywhereSnapshot(
            isPaused: isPaused,
            revision: baseRevision + 1,
            incarnation: expectedIncarnation,
            operationID: operationID
        )
    }
}

@MainActor
struct AppFeatureTests {
    @Test
    func informationStartsCollapsed() {
        #expect(!AppFeature.State().isAppInformationExpanded)
    }

    @Test
    func expandingAndCollapsingInformation() async {
        let store = TestStore(initialState: AppFeature.State()) {
            AppFeature()
        }

        await store.send(.appInformationExpansionChanged(true)) {
            $0.isAppInformationExpanded = true
        }
        await store.send(.appInformationExpansionChanged(true))
        await store.send(.appInformationExpansionChanged(false)) {
            $0.isAppInformationExpanded = false
        }
        await store.finish()
    }

    @Test
    func pauseEverywhereWritesToSharedStoreAndExtensionCanReadItBack() async throws {
        let containerURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("PauseEverywhere-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: containerURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: containerURL) }

        let groupIdentifier = "group.example.DarkModeSafari.tests"
        let appStore = try AppGroupPreferenceStore.open(groupIdentifier: groupIdentifier) { _ in containerURL }
        let extensionStore = try AppGroupPreferenceStore.open(groupIdentifier: groupIdentifier) { _ in containerURL }
        let client = PauseEverywhereClient(store: appStore)
        let operationID = UUID(uuidString: "60000000-0000-4000-8000-000000000041")!
        let testStore = TestStore(initialState: AppFeature.State()) {
            AppFeature()
                .dependency(\.pauseEverywhereClient, client)
                .dependency(\.uuid, UUIDGenerator { operationID })
        }

        await testStore.send(.task) {
            $0.isPauseRequestInFlight = true
        }
        await testStore.receive(\.pauseRequestCompleted) {
            $0.isPauseRequestInFlight = false
            $0.isPaused = false
        }
        await testStore.send(.pauseEverywhereChanged(true)) {
            $0.isPauseRequestInFlight = true
        }
        await testStore.receive(\.pauseRequestCompleted) {
            $0.isPauseRequestInFlight = false
            $0.isPaused = true
        }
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
    func unavailablePreferenceStoreLeavesPauseControlUnavailable() async {
        let testStore = TestStore(initialState: AppFeature.State()) {
            AppFeature()
                .dependency(\.pauseEverywhereClient, .unavailable)
        }

        await testStore.send(.task) {
            $0.pauseRequestFailure = .unavailable
        }
        #expect(testStore.state.isPaused == nil)
        await testStore.finish()
    }

    @Test(arguments: PauseConflictFixture.allCases)
    fileprivate func pauseEverywhereRefreshesConflictWithoutWritingToReplacement(
        _ fixture: PauseConflictFixture
    ) async {
        let clientState = ConflictingPauseClient(fixture)
        let client = PauseEverywhereClient(
            isAvailable: true,
            load: { try await clientState.load() },
            save: { isPaused, operationID, baseRevision, expectedIncarnation in
                try await clientState.save(
                    isPaused,
                    operationID: operationID,
                    baseRevision: baseRevision,
                    expectedIncarnation: expectedIncarnation
                )
            }
        )
        let testStore = TestStore(initialState: AppFeature.State()) {
            AppFeature()
                .dependency(\.pauseEverywhereClient, client)
                .dependency(\.uuid, .incrementing)
        }

        await testStore.send(.pauseEverywhereChanged(true)) {
            $0.isPauseRequestInFlight = true
        }
        await testStore.receive(\.pauseRequestCompleted) {
            $0.isPauseRequestInFlight = false
            switch fixture {
            case .competingFirstWriteMatches:
                $0.isPaused = true
            case .competingFirstWriteDiffers, .staleFieldsWithReplacement:
                $0.isPaused = false
                $0.pauseRequestFailure = .stale
            case .failedRefresh:
                $0.pauseRequestFailure = .failed
            }
        }
        await testStore.finish()

        let readCount = await clientState.readCount
        let savedIncarnations = await clientState.savedIncarnations
        #expect(readCount == 2)
        #expect(savedIncarnations == [
            fixture == .staleFieldsWithReplacement ? "original" : nil
        ])
    }

    @Test
    func pauseEverywhereRetriesOnceWithFreshRevisionAndOperationID() async {
        let clientState = StaleOncePauseClient()
        let client = PauseEverywhereClient(
            isAvailable: true,
            load: { clientState.load() },
            save: { isPaused, operationID, baseRevision, expectedIncarnation in
                try clientState.save(
                    isPaused,
                    operationID: operationID,
                    baseRevision: baseRevision,
                    expectedIncarnation: expectedIncarnation
                )
            }
        )
        let operationIDs = [
            UUID(uuidString: "60000000-0000-4000-8000-000000000042")!,
            UUID(uuidString: "60000000-0000-4000-8000-000000000043")!,
        ]
        let uuidSequence = UUIDSequence(operationIDs)
        let testStore = TestStore(initialState: AppFeature.State()) {
            AppFeature()
                .dependency(\.pauseEverywhereClient, client)
                .dependency(\.uuid, UUIDGenerator { uuidSequence.next() })
        }

        await testStore.send(.pauseEverywhereChanged(true)) {
            $0.isPauseRequestInFlight = true
        }
        await testStore.receive(\.pauseRequestCompleted) {
            $0.isPauseRequestInFlight = false
            $0.isPaused = true
        }
        await testStore.finish()

        let savedOperations = clientState.savedOperations
        #expect(savedOperations.map(\.id) == operationIDs.map(\.uuidString))
        #expect(savedOperations.map(\.revision) == [4, 5])
        #expect(savedOperations.allSatisfy { $0.incarnation == "device-incarnation" })
    }
}
