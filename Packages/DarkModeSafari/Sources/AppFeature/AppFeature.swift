import Foundation
import ComposableArchitecture
import PreferencePersistence

/// A snapshot of the device-level Pause Everywhere value and its store revision.
public struct PauseEverywhereSnapshot: Equatable, Sendable {
    public let isPaused: Bool
    public let revision: Int
    public let incarnation: String?
    public let operationID: String?

    public init(isPaused: Bool, revision: Int, incarnation: String?, operationID: String? = nil) {
        self.isPaused = isPaused
        self.revision = revision
        self.incarnation = incarnation
        self.operationID = operationID
    }
}

/// Reads and changes Pause Everywhere through the shared preference store.
public struct PauseEverywhereClient: Sendable {
    public let isAvailable: Bool
    private let loadOperation: @Sendable () async throws -> PauseEverywhereSnapshot
    private let saveOperation: @Sendable (Bool, String, Int, String?) async throws -> PauseEverywhereSnapshot

    public init(
        isAvailable: Bool,
        load: @escaping @Sendable () async throws -> PauseEverywhereSnapshot,
        save: @escaping @Sendable (Bool, String, Int, String?) async throws -> PauseEverywhereSnapshot
    ) {
        self.isAvailable = isAvailable
        self.loadOperation = load
        self.saveOperation = save
    }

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

    public func load() async throws -> PauseEverywhereSnapshot {
        try await loadOperation()
    }

    public func save(
        _ isPaused: Bool,
        operationID: String,
        baseRevision: Int,
        expectedIncarnation: String?
    ) async throws -> PauseEverywhereSnapshot {
        try await saveOperation(isPaused, operationID, baseRevision, expectedIncarnation)
    }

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

private enum PauseEverywhereClientError: Error {
    case unavailable
}

private enum PauseEverywhereClientKey: DependencyKey {
    static var liveValue: PauseEverywhereClient { .unavailable }
    static var testValue: PauseEverywhereClient { .unavailable }
}

extension DependencyValues {
    var pauseEverywhereClient: PauseEverywhereClient {
        get { self[PauseEverywhereClientKey.self] }
        set { self[PauseEverywhereClientKey.self] = newValue }
    }
}

enum PauseRequestFailure: Error, Equatable, Sendable {
    case failed
    case invalidResponse
    case stale
    case unavailable

    var message: String {
        switch self {
        case .failed:
            "Pause Everywhere couldn't be read or updated."
        case .invalidResponse:
            "Pause Everywhere returned an invalid response."
        case .stale:
            "Pause Everywhere changed elsewhere. Try again."
        case .unavailable:
            "Shared preferences are unavailable."
        }
    }

    static func from(_ error: any Error) -> Self {
        if error is PauseEverywhereClientError {
            return .unavailable
        }
        if let error = error as? PreferenceStoreError, case .staleFields = error {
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
        var isAppInformationExpanded = false
        var isPauseRequestInFlight = false
        var isPaused: Bool?
        var pauseRequestFailure: PauseRequestFailure?
    }

    enum Action {
        case appInformationExpansionChanged(Bool)
        case pauseEverywhereChanged(Bool)
        case pauseRequestCompleted(Result<PauseRequestOutcome, PauseRequestFailure>)
        case task
    }

    @Dependency(\.pauseEverywhereClient) var pauseEverywhereClient
    @Dependency(\.uuid) var uuid

    var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case let .appInformationExpansionChanged(expanded):
                state.isAppInformationExpanded = expanded
                return .none

            case .task:
                guard pauseEverywhereClient.isAvailable else {
                    state.pauseRequestFailure = .unavailable
                    return .none
                }
                guard !state.isPauseRequestInFlight else { return .none }

                state.isPauseRequestInFlight = true
                state.pauseRequestFailure = nil
                let client = pauseEverywhereClient
                return .run { send in
                    do {
                        let snapshot = try await client.load()
                        await send(.pauseRequestCompleted(.success(.snapshot(snapshot))))
                    } catch {
                        await send(.pauseRequestCompleted(.failure(PauseRequestFailure.from(error))))
                    }
                }

            case let .pauseEverywhereChanged(isPaused):
                guard pauseEverywhereClient.isAvailable else {
                    state.pauseRequestFailure = .unavailable
                    return .none
                }
                guard !state.isPauseRequestInFlight, state.isPaused != isPaused else { return .none }

                state.isPauseRequestInFlight = true
                state.pauseRequestFailure = nil
                let client = pauseEverywhereClient
                let uuid = self.uuid
                return .run { send in
                    let result = await Self.updatePauseEverywhere(isPaused, client: client, uuid: { uuid() })
                    await send(.pauseRequestCompleted(result))
                }

            case let .pauseRequestCompleted(result):
                state.isPauseRequestInFlight = false
                switch result {
                case let .success(.snapshot(snapshot)):
                    state.isPaused = snapshot.isPaused
                    state.pauseRequestFailure = nil
                case let .success(.conflict(snapshot)):
                    state.isPaused = snapshot.isPaused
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
        client: PauseEverywhereClient,
        uuid: @Sendable () -> UUID
    ) async -> Result<PauseRequestOutcome, PauseRequestFailure> {
        do {
            var snapshot = try await client.load()
            for attempt in 0...1 {
                if snapshot.isPaused == isPaused {
                    return .success(.snapshot(snapshot))
                }

                let operationID = uuid().uuidString
                do {
                    let updated = try await client.save(
                        isPaused,
                        operationID: operationID,
                        baseRevision: snapshot.revision,
                        expectedIncarnation: snapshot.incarnation
                    )
                    guard updated.operationID == operationID else {
                        return .failure(.invalidResponse)
                    }
                    return .success(.snapshot(updated))
                } catch {
                    guard let storeError = error as? PreferenceStoreError else {
                        return .failure(PauseRequestFailure.from(error))
                    }
                    let mayRetrySameTarget: Bool
                    switch storeError {
                    case .staleFields:
                        mayRetrySameTarget = true
                    case .targetChanged:
                        mayRetrySameTarget = false
                    default:
                        return .failure(PauseRequestFailure.from(error))
                    }

                    let latest = try await client.load()
                    if latest.isPaused == isPaused {
                        return .success(.snapshot(latest))
                    }
                    // An old toggle may retry once, but only against the same incarnation.
                    guard attempt == 0, mayRetrySameTarget,
                          latest.incarnation == snapshot.incarnation
                    else {
                        return .success(.conflict(latest))
                    }
                    snapshot = latest
                }
            }
            return .failure(.stale)
        } catch {
            return .failure(PauseRequestFailure.from(error))
        }
    }
}
