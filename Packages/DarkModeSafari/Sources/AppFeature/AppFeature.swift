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

/// A device-wide activation choice stored separately from website overrides.
enum DeviceActivationMode: String, CaseIterable, Equatable, Hashable, Identifiable, Sendable {
    case on
    case off
    case followSystem = "follow-system"
    case schedule

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .on:
            AppFeatureStrings.alwaysOn
        case .off:
            AppFeatureStrings.alwaysOff
        case .followSystem:
            AppFeatureStrings.followSystem
        case .schedule:
            AppFeatureStrings.schedule
        }
    }

    var isEditable: Bool {
        self != .schedule
    }

    static let editableModes: [Self] = [.on, .off, .followSystem]
}

/// One committed device record containing both app-owned settings.
struct DeviceSettingsSnapshot: Equatable, Sendable {
    let version: Int
    let operationID: String?
    let revision: Int
    let scope: PreferenceScope
    let incarnation: String?
    let isPaused: Bool
    let activationMode: DeviceActivationMode?
    let isPauseValid: Bool
    let isActivationValid: Bool

    init(
        version: Int,
        operationID: String?,
        revision: Int,
        scope: PreferenceScope,
        incarnation: String?,
        isPaused: Bool,
        activationMode: DeviceActivationMode?,
        isPauseValid: Bool = true,
        isActivationValid: Bool = true
    ) {
        self.version = version
        self.operationID = operationID
        self.revision = revision
        self.scope = scope
        self.incarnation = incarnation
        self.isPaused = isPaused
        self.activationMode = activationMode
        self.isPauseValid = isPauseValid
        self.isActivationValid = isActivationValid
    }

    var hasValidIdentity: Bool {
        version == 1 && revision >= 0 && scope == .device && incarnation == PreferenceScope.device.kind.rawValue
    }

    var isValidRead: Bool {
        hasValidIdentity && operationID == nil && isPauseValid && isActivationValid
    }

    func isValidReceipt(
        operationID: String,
        after revision: Int,
        requestedPause: Bool? = nil,
        requestedActivation: DeviceActivationMode? = nil
    ) -> Bool {
        version == 1 && self.operationID == operationID && self.revision > revision && scope == .device &&
            incarnation == PreferenceScope.device.kind.rawValue &&
            (requestedPause == nil || isPaused == requestedPause) &&
            (requestedActivation == nil || activationMode == requestedActivation)
    }

    static func decode(_ snapshot: PreferenceSnapshot) throws -> Self {
        guard snapshot.version == 1, snapshot.scope == .device, snapshot.revision >= 0,
              snapshot.incarnation == PreferenceScope.device.kind.rawValue else {
            throw DeviceSettingsClientError.invalidResponse
        }

        let paused: Bool
        let pauseValid: Bool
        switch snapshot.fields["paused"] {
        case nil,
             .some(.null):
            paused = false
            pauseValid = true
        case let .some(.bool(value)):
            paused = value
            pauseValid = true
        default:
            paused = false
            pauseValid = false
        }

        let activation: DeviceActivationMode?
        let activationValid: Bool
        switch snapshot.fields["activation"] {
        case nil,
             .some(.null):
            activation = nil
            activationValid = true
        case let .some(.string(value)):
            activation = DeviceActivationMode(rawValue: value)
            activationValid = activation != nil
        default:
            activation = nil
            activationValid = false
        }

        return Self(
            version: snapshot.version,
            operationID: snapshot.operationID,
            revision: snapshot.revision,
            scope: snapshot.scope,
            incarnation: snapshot.incarnation,
            isPaused: paused,
            activationMode: activation,
            isPauseValid: pauseValid,
            isActivationValid: activationValid
        )
    }

    var pauseSnapshot: PauseEverywhereSnapshot {
        PauseEverywhereSnapshot(
            isPaused: isPaused,
            revision: revision,
            incarnation: incarnation,
            operationID: operationID
        )
    }

    var activationSnapshot: DeviceActivationSnapshot {
        DeviceActivationSnapshot(
            mode: activationMode,
            revision: revision,
            incarnation: incarnation,
            operationID: operationID,
            version: version,
            scope: scope
        )
    }
}

enum DeviceSettingsClientError: Error {
    case unavailable
    case invalidResponse
}

/// A validated device activation value and the versioned store state it came from.
struct DeviceActivationSnapshot: Equatable, Sendable {
    let version: Int
    let operationID: String?
    let revision: Int
    let scope: PreferenceScope
    let incarnation: String?
    let mode: DeviceActivationMode?

    init(
        mode: DeviceActivationMode?,
        revision: Int,
        incarnation: String?,
        operationID: String? = nil,
        version: Int = 1,
        scope: PreferenceScope = .device
    ) {
        self.version = version
        self.operationID = operationID
        self.revision = revision
        self.scope = scope
        self.incarnation = incarnation
        self.mode = mode
    }

    var isValidRead: Bool {
        version == 1 && operationID == nil && revision >= 0 && scope == .device &&
            incarnation == PreferenceScope.device.kind.rawValue
    }

    func isValidReceipt(
        for mode: DeviceActivationMode,
        operationID: String,
        after baseRevision: Int,
        expectedIncarnation: String?
    ) -> Bool {
        version == 1 && self.operationID == operationID && revision > baseRevision &&
            scope == .device && incarnation == (expectedIncarnation ?? PreferenceScope.device.kind.rawValue) &&
            self.mode == mode
    }
}

/// Reads and changes Pause Everywhere through the shared preference store.
public struct PauseEverywhereClient: Sendable {
    let isAvailable: Bool
    private let loadOperation: @Sendable () async throws -> DeviceSettingsSnapshot
    private let savePauseOperation: @Sendable (Bool, String, Int, String?) async throws -> DeviceSettingsSnapshot
    private let saveActivationOperation: @Sendable (DeviceActivationMode, String, Int, String?) async throws
        -> DeviceSettingsSnapshot

    init(
        isAvailable: Bool,
        load: @escaping @Sendable () async throws -> DeviceSettingsSnapshot,
        savePause: @escaping @Sendable (Bool, String, Int, String?) async throws -> DeviceSettingsSnapshot,
        saveActivation: @escaping @Sendable (DeviceActivationMode, String, Int, String?) async throws
            -> DeviceSettingsSnapshot
    ) {
        self.isAvailable = isAvailable
        loadOperation = load
        savePauseOperation = savePause
        saveActivationOperation = saveActivation
    }

    /// Connects the app-session preference client to the supplied shared store.
    public init(store: PreferenceStore) {
        self.init(
            isAvailable: true,
            load: { try DeviceSettingsSnapshot.decode(store.read(.device)) },
            savePause: { isPaused, operationID, baseRevision, expectedIncarnation in
                let snapshot = try store.apply(Self.operation(
                    edits: ["paused": .bool(isPaused)],
                    operationID: operationID,
                    baseRevision: baseRevision,
                    expectedIncarnation: expectedIncarnation
                ))
                return try DeviceSettingsSnapshot.decode(snapshot)
            },
            saveActivation: { mode, operationID, baseRevision, expectedIncarnation in
                guard mode.isEditable else {
                    throw DeviceSettingsClientError.invalidResponse
                }

                let snapshot = try store.apply(Self.operation(
                    edits: ["activation": .string(mode.rawValue)],
                    operationID: operationID,
                    baseRevision: baseRevision,
                    expectedIncarnation: expectedIncarnation
                ))
                return try DeviceSettingsSnapshot.decode(snapshot)
            }
        )
    }

    /// Creates a client that retries a failed database open on its next explicit operation.
    @preconcurrency
    public init(openStore: @escaping @Sendable () throws -> PreferenceStore) {
        let sharedStore = RetryablePreferenceStore(openStore: openStore)
        self.init(
            isAvailable: true,
            load: { try DeviceSettingsSnapshot.decode(sharedStore.withStore { try $0.read(.device) }) },
            savePause: { isPaused, operationID, baseRevision, expectedIncarnation in
                let snapshot = try sharedStore.withStore { try $0.apply(Self.operation(
                    edits: ["paused": .bool(isPaused)],
                    operationID: operationID,
                    baseRevision: baseRevision,
                    expectedIncarnation: expectedIncarnation
                )) }
                return try DeviceSettingsSnapshot.decode(snapshot)
            },
            saveActivation: { mode, operationID, baseRevision, expectedIncarnation in
                guard mode.isEditable else {
                    throw DeviceSettingsClientError.invalidResponse
                }

                let snapshot = try sharedStore.withStore { try $0.apply(Self.operation(
                    edits: ["activation": .string(mode.rawValue)],
                    operationID: operationID,
                    baseRevision: baseRevision,
                    expectedIncarnation: expectedIncarnation
                )) }
                return try DeviceSettingsSnapshot.decode(snapshot)
            }
        )
    }

    private static func operation(
        edits: [String: PreferenceValue],
        operationID: String,
        baseRevision: Int,
        expectedIncarnation: String?
    ) -> PreferenceOperation {
        PreferenceOperation(
            operationID: operationID,
            baseRevision: baseRevision,
            target: PreferenceTarget(
                scope: .device,
                expected: expectedIncarnation ?? PreferenceScope.device.kind.rawValue
            ),
            action: .edit,
            edits: edits
        )
    }

    func loadDeviceSettings() async throws -> DeviceSettingsSnapshot {
        try await loadOperation()
    }

    func savePause(
        _ isPaused: Bool,
        operationID: String,
        baseRevision: Int,
        expectedIncarnation: String?
    ) async throws -> DeviceSettingsSnapshot {
        try await savePauseOperation(isPaused, operationID, baseRevision, expectedIncarnation)
    }

    func saveDefaultActivation(
        _ mode: DeviceActivationMode,
        operationID: String,
        baseRevision: Int,
        expectedIncarnation: String?
    ) async throws -> DeviceSettingsSnapshot {
        try await saveActivationOperation(mode, operationID, baseRevision, expectedIncarnation)
    }

    /// A fail-closed client for an unavailable shared container.
    public static var unavailable: Self {
        Self(
            isAvailable: false,
            load: { throw DeviceSettingsClientError.unavailable },
            savePause: { _, _, _, _ in throw DeviceSettingsClientError.unavailable },
            saveActivation: { _, _, _, _ in throw DeviceSettingsClientError.unavailable }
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
            AppFeatureStrings.pauseReadWriteFailed
        case .conflictReadbackFailed:
            AppFeatureStrings.pauseConflictReadFailed
        case .invalidResponse:
            AppFeatureStrings.pauseInvalidResponse
        case .stale:
            AppFeatureStrings.pauseStale
        case .unavailable:
            AppFeatureStrings.sharedPreferencesUnavailable
        }
    }

    static func from(_ failure: any Error) -> Self {
        if let clientFailure = failure as? DeviceSettingsClientError, case .unavailable = clientFailure {
            return .unavailable
        }
        if failure is DeviceSettingsClientError {
            return .invalidResponse
        }
        if let storeFailure = failure as? PreferenceStoreError, case .staleFields = storeFailure {
            return .stale
        }
        return .failed
    }
}

enum ActivationRequestFailure: Error, Equatable, Sendable {
    case failed
    case conflictReadbackFailed
    case invalidResponse
    case stale
    case unavailable

    var message: String {
        switch self {
        case .failed:
            AppFeatureStrings.activationReadWriteFailed
        case .conflictReadbackFailed:
            AppFeatureStrings.activationConflictReadFailed
        case .invalidResponse:
            AppFeatureStrings.activationInvalidResponse
        case .stale:
            AppFeatureStrings.activationStale
        case .unavailable:
            AppFeatureStrings.sharedPreferencesUnavailable
        }
    }

    static func from(_ failure: any Error) -> Self {
        if let clientFailure = failure as? DeviceSettingsClientError {
            switch clientFailure {
            case .unavailable:
                return .unavailable
            case .invalidResponse:
                return .invalidResponse
            }
        }
        if let storeFailure = failure as? PreferenceStoreError, case .staleFields = storeFailure {
            return .stale
        }
        if let storeFailure = failure as? PreferenceStoreError, case .targetChanged = storeFailure {
            return .stale
        }
        return .failed
    }
}

enum PauseRequestOutcome: Sendable {
    case snapshot(DeviceSettingsSnapshot)
    case conflict(DeviceSettingsSnapshot)
}

enum ActivationRequestOutcome: Sendable {
    case snapshot(DeviceSettingsSnapshot)
    case conflict(DeviceSettingsSnapshot)
}

enum DeviceSettingsReadFailure: Error, Equatable, Sendable {
    case failed
    case invalidResponse
    case unavailable
    case conflictReadbackFailed
}

@Reducer
struct AppFeature {
    @ObservableState
    struct State: Equatable {
        var hasStartedPauseRead = false
        var isPauseRequestInFlight = false
        var pauseSnapshot: PauseEverywhereSnapshot?
        var pauseRequestFailure: PauseRequestFailure?
        var hasStartedActivationRead = false
        var isActivationRequestInFlight = false
        var activationSnapshot: DeviceActivationSnapshot?
        var activationRequestFailure: ActivationRequestFailure?
        var hasDismissedOnboarding = false
        var safariExtensionStatus: AppSetupClient.ExtensionStatus = .unchecked
        var isCheckingSafariExtensionStatus = false
        var isOpeningSafariSettings = false
        var safariSettingsHandoffFailed = false

        init(
            hasStartedPauseRead: Bool = false,
            isPauseRequestInFlight: Bool = false,
            pauseSnapshot: PauseEverywhereSnapshot? = nil,
            pauseRequestFailure: PauseRequestFailure? = nil,
            hasStartedActivationRead: Bool = false,
            isActivationRequestInFlight: Bool = false,
            activationSnapshot: DeviceActivationSnapshot? = nil,
            activationRequestFailure: ActivationRequestFailure? = nil
        ) {
            self.hasStartedPauseRead = hasStartedPauseRead
            self.isPauseRequestInFlight = isPauseRequestInFlight
            self.hasStartedActivationRead = hasStartedActivationRead
            self.isActivationRequestInFlight = isActivationRequestInFlight
            self.pauseRequestFailure = pauseRequestFailure
            self.activationRequestFailure = activationRequestFailure
            self.pauseSnapshot = pauseSnapshot
            self.activationSnapshot = activationSnapshot
        }

        var canRetryInitialPauseRead: Bool {
            hasStartedPauseRead && pauseSnapshot == nil && !isPauseRequestInFlight && pauseRequestFailure == .failed
        }

        var canRetryConflictReadback: Bool {
            hasStartedPauseRead && pauseSnapshot == nil && !isPauseRequestInFlight &&
                pauseRequestFailure == .conflictReadbackFailed
        }

        var canRetryPauseRead: Bool {
            canRetryInitialPauseRead || canRetryConflictReadback
        }

        var canRetryActivationRead: Bool {
            hasStartedActivationRead && activationSnapshot == nil && !isActivationRequestInFlight &&
                activationRequestFailure != nil && activationRequestFailure != .unavailable
        }

        var canRetryDeviceSettingsRead: Bool {
            !isPauseRequestInFlight && !isActivationRequestInFlight &&
                ((hasStartedPauseRead && pauseSnapshot == nil && pauseRequestFailure != nil && pauseRequestFailure !=
                        .unavailable) ||
                    (hasStartedActivationRead && activationSnapshot == nil && activationRequestFailure != nil &&
                        activationRequestFailure != .unavailable))
        }

        var hasConsistentDeviceSettings: Bool {
            guard let pauseSnapshot else {
                return false
            }
            guard let activationSnapshot else {
                return activationRequestFailure == .invalidResponse
            }

            return pauseSnapshot.revision == activationSnapshot.revision &&
                pauseSnapshot.incarnation == activationSnapshot.incarnation &&
                pauseSnapshot.operationID == activationSnapshot.operationID && activationSnapshot.scope == .device
        }
    }

    enum Action {
        case pauseEverywhereChanged(Bool, displayed: PauseEverywhereSnapshot)
        case pauseRequestCompleted(Result<PauseRequestOutcome, PauseRequestFailure>)
        case retryPauseReadButtonTapped
        case task
        case activationTask
        case defaultActivationChanged(DeviceActivationMode, displayed: DeviceActivationSnapshot)
        case activationRequestCompleted(isMutation: Bool, Result<ActivationRequestOutcome, ActivationRequestFailure>)
        case retryActivationReadButtonTapped
        case onboardingSkipped
        case safariExtensionStatusCheckTapped
        case safariExtensionStatusCheckCompleted(Bool?)
        case safariSettingsTapped
        case safariSettingsHandoffCompleted(Bool)
    }

    @Dependency(\.pauseEverywhereClient)
    var pauseEverywhereClient
    @Dependency(\.uuid)
    var uuid

    @Dependency(\.appSetupClient)
    var appSetupClient

    var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .task,
                 .activationTask,
                 .retryPauseReadButtonTapped,
                 .retryActivationReadButtonTapped:
                guard pauseEverywhereClient.isAvailable else {
                    state.pauseRequestFailure = .unavailable
                    state.activationRequestFailure = .unavailable
                    return .none
                }

                let isRetry: Bool
                switch action {
                case .retryPauseReadButtonTapped,
                     .retryActivationReadButtonTapped:
                    isRetry = true
                default:
                    isRetry = false
                }
                let mayRead = isRetry
                    ? state.canRetryDeviceSettingsRead
                    : (!state.hasStartedPauseRead && !state.hasStartedActivationRead)
                let retryingConflictReadback = state.canRetryConflictReadback ||
                    state.activationRequestFailure == .conflictReadbackFailed
                let readThroughActivationAction: Bool
                switch action {
                case .activationTask,
                     .retryActivationReadButtonTapped:
                    readThroughActivationAction = true
                default:
                    readThroughActivationAction = false
                }
                guard mayRead, !state.isPauseRequestInFlight, !state.isActivationRequestInFlight else {
                    return .none
                }

                state.hasStartedPauseRead = true
                state.hasStartedActivationRead = true
                state.isPauseRequestInFlight = !readThroughActivationAction
                state.isActivationRequestInFlight = readThroughActivationAction
                state.pauseRequestFailure = nil
                state.activationRequestFailure = nil
                let client = pauseEverywhereClient
                return .run { send in
                    do {
                        let snapshot = try await client.loadDeviceSettings()
                        guard snapshot.hasValidIdentity, snapshot.operationID == nil else {
                            throw DeviceSettingsClientError.invalidResponse
                        }

                        if readThroughActivationAction {
                            await send(.activationRequestCompleted(isMutation: false, .success(.snapshot(snapshot))))
                        } else {
                            await send(.pauseRequestCompleted(.success(.snapshot(snapshot))))
                        }
                    } catch {
                        let failure: DeviceSettingsReadFailure
                        if let clientFailure = error as? DeviceSettingsClientError, case .unavailable = clientFailure {
                            failure = .unavailable
                        } else if error is DeviceSettingsClientError {
                            failure = .invalidResponse
                        } else {
                            failure = retryingConflictReadback ? .conflictReadbackFailed : .failed
                        }
                        if readThroughActivationAction {
                            let activationFailure: ActivationRequestFailure =
                                switch failure {
                                case .failed:
                                    .failed
                                case .invalidResponse:
                                    .invalidResponse
                                case .unavailable:
                                    .unavailable
                                case .conflictReadbackFailed:
                                    .conflictReadbackFailed
                                }
                            await send(.activationRequestCompleted(isMutation: false, .failure(activationFailure)))
                        } else {
                            let pauseFailure: PauseRequestFailure =
                                switch failure {
                                case .failed:
                                    .failed
                                case .invalidResponse:
                                    .invalidResponse
                                case .unavailable:
                                    .unavailable
                                case .conflictReadbackFailed:
                                    .conflictReadbackFailed
                                }
                            await send(.pauseRequestCompleted(.failure(pauseFailure)))
                        }
                    }
                }

            case let .pauseEverywhereChanged(isPaused, displayed):
                guard pauseEverywhereClient.isAvailable else {
                    state.pauseRequestFailure = .unavailable
                    return .none
                }
                guard !state.isPauseRequestInFlight, !state.isActivationRequestInFlight,
                      state.pauseRequestFailure != .conflictReadbackFailed,
                      state.hasConsistentDeviceSettings,
                      state.pauseSnapshot == displayed,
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

            case .onboardingSkipped:
                guard !state.hasDismissedOnboarding else {
                    return .none
                }

                state.hasDismissedOnboarding = true
                let setupClient = appSetupClient
                return .run { _ in
                    setupClient.dismissOnboarding()
                }

            case .safariExtensionStatusCheckTapped:
                guard !state.isCheckingSafariExtensionStatus else {
                    return .none
                }

                state.isCheckingSafariExtensionStatus = true
                let setupClient = appSetupClient
                return .run { send in
                    let isEnabled = await setupClient.readExtensionStatus()
                    await send(.safariExtensionStatusCheckCompleted(isEnabled))
                }

            case let .safariExtensionStatusCheckCompleted(isEnabled):
                state.isCheckingSafariExtensionStatus = false
                state.safariExtensionStatus = isEnabled.map { $0 ? .enabled : .disabled } ?? .unknown
                return .none

            case .safariSettingsTapped:
                guard !state.isOpeningSafariSettings else {
                    return .none
                }

                state.isOpeningSafariSettings = true
                state.safariSettingsHandoffFailed = false
                let setupClient = appSetupClient
                return .run { send in
                    let succeeded = await setupClient.openExtensionSettings()
                    await send(.safariSettingsHandoffCompleted(succeeded))
                }

            case let .safariSettingsHandoffCompleted(succeeded):
                state.isOpeningSafariSettings = false
                state.safariSettingsHandoffFailed = !succeeded
                return .none

            case let .defaultActivationChanged(mode, displayed):
                guard pauseEverywhereClient.isAvailable else {
                    state.activationRequestFailure = .unavailable
                    return .none
                }
                guard mode.isEditable, !state.isActivationRequestInFlight, !state.isPauseRequestInFlight,
                      state.hasConsistentDeviceSettings,
                      state.activationSnapshot == displayed, displayed.mode != mode
                else {
                    return .none
                }

                state.isActivationRequestInFlight = true
                state.activationRequestFailure = nil
                let client = pauseEverywhereClient
                let operationID = uuid().uuidString
                return .run { send in
                    let result = await Self.updateDefaultActivation(
                        mode,
                        displayed: displayed,
                        client: client,
                        operationID: operationID
                    )
                    await send(.activationRequestCompleted(isMutation: true, result))
                }

            case let .activationRequestCompleted(isMutation, result):
                state.isActivationRequestInFlight = false
                state.isPauseRequestInFlight = false
                if isMutation {
                    // A failed write cannot leave the old value writable as a last-known edit base.
                    state.activationSnapshot = nil
                }
                switch result {
                case let .success(.snapshot(snapshot)):
                    state.pauseSnapshot = snapshot.isPauseValid ? snapshot.pauseSnapshot : nil
                    state.activationSnapshot = snapshot.isActivationValid ? snapshot.activationSnapshot : nil
                    state.activationRequestFailure = snapshot.isActivationValid ? nil : .invalidResponse
                    state.pauseRequestFailure = snapshot.isPauseValid ? nil : .invalidResponse
                case let .success(.conflict(snapshot)):
                    state.pauseSnapshot = snapshot.isPauseValid ? snapshot.pauseSnapshot : nil
                    state.activationSnapshot = snapshot.isActivationValid ? snapshot.activationSnapshot : nil
                    state.activationRequestFailure = snapshot.isActivationValid ? .stale : .invalidResponse
                    state.pauseRequestFailure = snapshot.isPauseValid ? nil : .invalidResponse
                case let .failure(failure):
                    state.pauseSnapshot = nil
                    state.activationSnapshot = nil
                    state.activationRequestFailure = failure
                    state.pauseRequestFailure =
                        switch failure {
                        case .failed:
                            .failed
                        case .conflictReadbackFailed:
                            .conflictReadbackFailed
                        case .invalidResponse:
                            .invalidResponse
                        case .stale:
                            .stale
                        case .unavailable:
                            .unavailable
                        }
                }
                return .none

            case let .pauseRequestCompleted(result):
                state.isPauseRequestInFlight = false
                state.isActivationRequestInFlight = false
                switch result {
                case let .success(.snapshot(snapshot)):
                    state.pauseSnapshot = snapshot.isPauseValid ? snapshot.pauseSnapshot : nil
                    state.activationSnapshot = snapshot.isActivationValid ? snapshot.activationSnapshot : nil
                    state.pauseRequestFailure = snapshot.isPauseValid ? nil : .invalidResponse
                    state.activationRequestFailure = snapshot.isActivationValid ? nil : .invalidResponse
                case let .success(.conflict(snapshot)):
                    state.pauseSnapshot = snapshot.isPauseValid ? snapshot.pauseSnapshot : nil
                    state.activationSnapshot = snapshot.isActivationValid ? snapshot.activationSnapshot : nil
                    state.pauseRequestFailure = snapshot.isPauseValid ? .stale : .invalidResponse
                    state.activationRequestFailure = snapshot.isActivationValid ? nil : .invalidResponse
                case let .failure(failure):
                    state.pauseSnapshot = nil
                    state.activationSnapshot = nil
                    state.pauseRequestFailure = failure
                    state.activationRequestFailure =
                        switch failure {
                        case .failed:
                            .failed
                        case .conflictReadbackFailed:
                            .conflictReadbackFailed
                        case .invalidResponse:
                            .invalidResponse
                        case .stale:
                            .stale
                        case .unavailable:
                            .unavailable
                        }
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
            let updated = try await client.savePause(
                isPaused,
                operationID: operationID,
                baseRevision: displayed.revision,
                expectedIncarnation: displayed.incarnation
            )
            guard updated.hasValidIdentity, updated.isPauseValid,
                  updated.isValidReceipt(operationID: operationID, after: displayed.revision, requestedPause: isPaused)
            else {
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
                    let latest = try await client.loadDeviceSettings()
                    guard latest.hasValidIdentity, latest.isPauseValid else {
                        return .failure(.conflictReadbackFailed)
                    }

                    return .success(latest.isPaused == isPaused ? .snapshot(latest) : .conflict(latest))
                } catch {
                    return .failure(.conflictReadbackFailed)
                }
            default:
                return .failure(PauseRequestFailure.from(storeFailure))
            }
        }
    }

    private static func updateDefaultActivation(
        _ mode: DeviceActivationMode,
        displayed: DeviceActivationSnapshot,
        client: PauseEverywhereClient,
        operationID: String
    ) async -> Result<ActivationRequestOutcome, ActivationRequestFailure> {
        do {
            let updated = try await client.saveDefaultActivation(
                mode,
                operationID: operationID,
                baseRevision: displayed.revision,
                expectedIncarnation: displayed.incarnation
            )
            guard updated.hasValidIdentity, updated.isActivationValid,
                  updated.isValidReceipt(
                      operationID: operationID,
                      after: displayed.revision,
                      requestedActivation: mode
                  ) else {
                return .failure(.invalidResponse)
            }

            return .success(.snapshot(updated))
        } catch {
            guard let storeFailure = error as? PreferenceStoreError else {
                return .failure(ActivationRequestFailure.from(error))
            }

            switch storeFailure {
            case .staleFields,
                 .targetChanged:
                do {
                    let latest = try await client.loadDeviceSettings()
                    guard latest.hasValidIdentity, latest.isActivationValid else {
                        return .failure(.conflictReadbackFailed)
                    }

                    return .success(latest.activationMode == mode ? .snapshot(latest) : .conflict(latest))
                } catch {
                    return .failure(.conflictReadbackFailed)
                }
            default:
                return .failure(ActivationRequestFailure.from(storeFailure))
            }
        }
    }
}
