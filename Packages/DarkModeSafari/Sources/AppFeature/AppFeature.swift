import ComposableArchitecture
import Foundation
import PreferencePersistence

/// A snapshot of the device-level Pause Everywhere value and its store revision.
struct PauseEverywhereSnapshot: Equatable, Sendable {
    let isPaused: Bool
    let revision: Int
    let incarnation: String?
    let operationID: String?

    init(isPaused: Bool, revision: Int, incarnation: String?, operationID: String? = nil) {
        self.isPaused = isPaused
        self.revision = revision
        self.incarnation = incarnation
        self.operationID = operationID
    }
}

/// Reads and changes Pause Everywhere through the shared preference store.
public struct PauseEverywhereClient: Sendable {
    let isAvailable: Bool
    private let loadOperation: @Sendable () async throws -> PauseEverywhereSnapshot
    private let saveOperation: @Sendable (Bool, String, Int, String?) async throws -> PauseEverywhereSnapshot

    init(
        isAvailable: Bool,
        load: @escaping @Sendable () async throws -> PauseEverywhereSnapshot,
        save: @escaping @Sendable (Bool, String, Int, String?) async throws -> PauseEverywhereSnapshot
    ) {
        self.isAvailable = isAvailable
        loadOperation = load
        saveOperation = save
    }

    /// Connects the app-session preference client to the supplied shared store.
    public init(store: PreferenceStore) {
        self.init(
            isAvailable: true,
            load: {
                try Self.snapshot(from: store.read(.device))
            },
            save: { isPaused, operationID, baseRevision, expectedIncarnation in
                let operation = PreferenceOperation(
                    operationID: operationID,
                    baseRevision: baseRevision,
                    target: PreferenceTarget(scope: .device, expected: expectedIncarnation),
                    action: .edit,
                    edits: ["paused": .bool(isPaused)]
                )
                let snapshot = try store.apply(operation)
                guard snapshot.operationID == operationID else {
                    throw PreferenceStoreError.invalidOperation
                }

                return try Self.snapshot(from: snapshot)
            }
        )
    }

    /// Creates a client that retries a failed database open on its next explicit operation.
    @preconcurrency
    public init(openStore: @escaping @Sendable () throws -> PreferenceStore) {
        let sharedStore = RetryablePreferenceStore(openStore: openStore)
        self.init(
            isAvailable: true,
            load: {
                try Self.snapshot(from: sharedStore.withStore { try $0.read(.device) })
            },
            save: { isPaused, operationID, baseRevision, expectedIncarnation in
                let operation = PreferenceOperation(
                    operationID: operationID,
                    baseRevision: baseRevision,
                    target: PreferenceTarget(scope: .device, expected: expectedIncarnation),
                    action: .edit,
                    edits: ["paused": .bool(isPaused)]
                )
                let snapshot = try sharedStore.withStore { try $0.apply(operation) }
                guard snapshot.operationID == operationID else {
                    throw PreferenceStoreError.invalidOperation
                }

                return try Self.snapshot(from: snapshot)
            }
        )
    }

    func load() async throws -> PauseEverywhereSnapshot {
        try await loadOperation()
    }

    func save(
        _ isPaused: Bool,
        operationID: String,
        baseRevision: Int,
        expectedIncarnation: String?
    ) async throws -> PauseEverywhereSnapshot {
        try await saveOperation(isPaused, operationID, baseRevision, expectedIncarnation)
    }

    /// A fail-closed client for an unavailable shared container.
    public static var unavailable: Self {
        Self(
            isAvailable: false,
            load: { throw PauseEverywhereClientError.unavailable },
            save: { _, _, _, _ in throw PauseEverywhereClientError.unavailable }
        )
    }

    private static func snapshot(from snapshot: PreferenceSnapshot) throws -> PauseEverywhereSnapshot {
        guard snapshot.version == 1, snapshot.scope == .device else {
            throw PreferenceStoreError.invalidOperation
        }

        let isPaused: Bool
        if let value = snapshot.fields["paused"] {
            switch value {
            case let .bool(value):
                isPaused = value
            case .null:
                isPaused = false
            default:
                throw PreferenceStoreError.invalidOperation
            }
        } else {
            isPaused = false
        }

        return PauseEverywhereSnapshot(
            isPaused: isPaused,
            revision: snapshot.revision,
            incarnation: snapshot.incarnation,
            operationID: snapshot.operationID
        )
    }
}

private final class RetryablePreferenceStore: @unchecked Sendable {
    private let lock = NSLock()
    private let openStore: @Sendable () throws -> PreferenceStore
    private var store: PreferenceStore?

    init(openStore: @escaping @Sendable () throws -> PreferenceStore) {
        self.openStore = openStore
    }

    func withStore<Value>(_ operation: (PreferenceStore) throws -> Value) throws -> Value {
        lock.lock()
        defer { lock.unlock() }
        let resolvedStore: PreferenceStore
        if let store {
            resolvedStore = store
        } else {
            let openedStore = try openStore()
            store = openedStore
            resolvedStore = openedStore
        }
        return try operation(resolvedStore)
    }
}

private enum PauseEverywhereClientError: Error {
    case unavailable
}

private enum PauseEverywhereClientKey: DependencyKey {
    static var liveValue: PauseEverywhereClient {
        .unavailable
    }

    static var testValue: PauseEverywhereClient {
        .unavailable
    }
}

extension DependencyValues {
    var pauseEverywhereClient: PauseEverywhereClient {
        get { self[PauseEverywhereClientKey.self] }
        set { self[PauseEverywhereClientKey.self] = newValue }
    }
}

enum PauseRequestFailure: Error, Equatable, Sendable {
    case failed
    case conflictReadbackFailed
    case invalidResponse
    case stale
    case unavailable

    var message: String {
        switch self {
        case .failed:
            "Pause Everywhere couldn't be read or updated."
        case .conflictReadbackFailed:
            "Pause Everywhere changed elsewhere, but its latest state couldn't be read."
        case .invalidResponse:
            "Pause Everywhere returned an invalid response."
        case .stale:
            "Pause Everywhere changed elsewhere. Try again."
        case .unavailable:
            "Shared preferences are unavailable."
        }
    }

    static func from(_ failure: any Error) -> Self {
        if failure is PauseEverywhereClientError {
            return .unavailable
        }
        if let storeFailure = failure as? PreferenceStoreError, case .staleFields = storeFailure {
            return .stale
        }
        return .failed
    }
}

enum PauseRequestOutcome: Sendable {
    case snapshot(PauseEverywhereSnapshot)
    case conflict(PauseEverywhereSnapshot)
}

@Reducer
struct AppFeature {
    @ObservableState
    struct State: Equatable {
        var hasStartedPauseRead = false
        var isPauseRequestInFlight = false
        var pauseSnapshot: PauseEverywhereSnapshot?
        var pauseRequestFailure: PauseRequestFailure?

        var canRetryInitialPauseRead: Bool {
            hasStartedPauseRead && pauseSnapshot == nil && !isPauseRequestInFlight && pauseRequestFailure == .failed
        }

        var canRetryConflictReadback: Bool {
            pauseSnapshot != nil && !isPauseRequestInFlight && pauseRequestFailure == .conflictReadbackFailed
        }

        var canRetryPauseRead: Bool {
            canRetryInitialPauseRead || canRetryConflictReadback
        }
    }

    enum Action {
        case pauseEverywhereChanged(Bool, displayed: PauseEverywhereSnapshot)
        case pauseRequestCompleted(Result<PauseRequestOutcome, PauseRequestFailure>)
        case retryPauseReadButtonTapped
        case task
    }

    @Dependency(\.pauseEverywhereClient)
    var pauseEverywhereClient
    @Dependency(\.uuid)
    var uuid

    var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .task,
                 .retryPauseReadButtonTapped:
                guard pauseEverywhereClient.isAvailable else {
                    state.pauseRequestFailure = .unavailable
                    return .none
                }

                let mayRead =
                    switch action {
                    case .task:
                        !state.hasStartedPauseRead
                    default:
                        state.canRetryInitialPauseRead || state.canRetryConflictReadback
                    }
                guard mayRead, !state.isPauseRequestInFlight else {
                    return .none
                }

                let retryingConflictReadback = state.canRetryConflictReadback
                state.hasStartedPauseRead = true
                state.isPauseRequestInFlight = true
                state.pauseRequestFailure = nil
                let client = pauseEverywhereClient
                return .run { send in
                    do {
                        let snapshot = try await client.load()
                        await send(.pauseRequestCompleted(.success(.snapshot(snapshot))))
                    } catch {
                        let failure = retryingConflictReadback
                            ? .conflictReadbackFailed
                            : PauseRequestFailure.from(error)
                        await send(.pauseRequestCompleted(.failure(failure)))
                    }
                }

            case let .pauseEverywhereChanged(isPaused, displayed):
                guard pauseEverywhereClient.isAvailable else {
                    state.pauseRequestFailure = .unavailable
                    return .none
                }
                guard !state.isPauseRequestInFlight, state.pauseSnapshot == displayed,
                      displayed.isPaused != isPaused else {
                    return .none
                }

                state.isPauseRequestInFlight = true
                state.pauseRequestFailure = nil
                let client = pauseEverywhereClient
                let operationID = uuid().uuidString
                return .run { send in
                    let result = await Self.updatePauseEverywhere(
                        isPaused,
                        displayed: displayed,
                        client: client,
                        operationID: operationID
                    )
                    await send(.pauseRequestCompleted(result))
                }

            case let .pauseRequestCompleted(result):
                state.isPauseRequestInFlight = false
                switch result {
                case let .success(.snapshot(snapshot)):
                    state.pauseSnapshot = snapshot
                    state.pauseRequestFailure = nil
                case let .success(.conflict(snapshot)):
                    state.pauseSnapshot = snapshot
                    state.pauseRequestFailure = .stale
                case let .failure(failure):
                    state.pauseRequestFailure = failure
                }
                return .none
            }
        }
    }

    private static func updatePauseEverywhere(
        _ isPaused: Bool,
        displayed: PauseEverywhereSnapshot,
        client: PauseEverywhereClient,
        operationID: String
    ) async -> Result<PauseRequestOutcome, PauseRequestFailure> {
        do {
            let updated = try await client.save(
                isPaused,
                operationID: operationID,
                baseRevision: displayed.revision,
                expectedIncarnation: displayed.incarnation
            )
            guard updated.operationID == operationID else {
                return .failure(.invalidResponse)
            }

            return .success(.snapshot(updated))
        } catch {
            guard let storeFailure = error as? PreferenceStoreError else {
                return .failure(PauseRequestFailure.from(error))
            }

            switch storeFailure {
            case .staleFields,
                 .targetChanged:
                do {
                    let latest = try await client.load()
                    return .success(latest.isPaused == isPaused ? .snapshot(latest) : .conflict(latest))
                } catch {
                    return .failure(.conflictReadbackFailed)
                }
            default:
                return .failure(PauseRequestFailure.from(storeFailure))
            }
        }
    }
}
