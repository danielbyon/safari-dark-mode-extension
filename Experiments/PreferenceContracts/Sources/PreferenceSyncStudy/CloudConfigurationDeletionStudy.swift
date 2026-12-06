import PreferenceStore

/// A cloud configuration identity pairs an account-scoped configuration with its local participation generation.
struct CloudConfigurationIdentity: Equatable, Hashable, Codable, Sendable {
    let accountID: String
    let id: String
    let generation: UInt64
}

private struct CloudConfigurationScope: Hashable {
    let accountID: String
    let configurationID: String

    init(_ identity: CloudConfigurationIdentity) {
        accountID = identity.accountID
        configurationID = identity.id
    }
}

/// A deletion request identifies a configuration and its remote zones for removal.
struct CloudDeletionRequest: Equatable, Sendable {
    let target: CloudConfigurationIdentity
    let operationID: String
    let attempt: Int
    let zoneIDs: Set<String>
}

/// This status describes the local progress of deleting one configuration.
enum CloudDeletionStatus: Equatable, Sendable {
    case active
    case pending(CloudDeletionRequest)
    case uncertain(CloudDeletionRequest)
    case failed(CloudDeletionRequest, reason: String)
    case partialFailure(CloudDeletionRequest, failedZoneIDs: Set<String>)
    case confirmed(CloudDeletionRequest)
}

/// A scripted remote service can report any of these deletion outcomes.
enum CloudDeletionOutcome: Equatable, Sendable {
    case confirmed
    case uncertain
    case failed(String)
    case partialFailure(successfulZoneIDs: Set<String>, failedZoneIDs: Set<String>)
}

/// An upload remains bound to the configuration where the user created it.
struct CloudSyncOperation: Equatable, Sendable {
    let operationID: String
    let configuration: CloudConfigurationIdentity
    let payload: String
}

/// Each upload attempt has a serial number so a late callback cannot settle a newer request.
struct CloudUploadAttempt: Equatable, Hashable, Sendable {
    let operationID: String
    let configuration: CloudConfigurationIdentity
    let serial: UInt64
}

enum CloudConfigurationStudyError: Error, Equatable {
    case noActiveConfiguration
    case invalidRequest
    case configurationIDReused
}

/// This study deterministically models deletion retries, offline replicas, and upload fencing.
struct CloudConfigurationDeletionStudy: Sendable {
    private(set) var currentConfiguration: CloudConfigurationIdentity?
    private(set) var localPreferences: [String: PreferenceValue]
    private(set) var statuses: [CloudConfigurationIdentity: CloudDeletionStatus] = [:]
    private(set) var deletionRequests: [CloudConfigurationIdentity: CloudDeletionRequest] = [:]
    private var pendingUploads: [String: CloudSyncOperation] = [:]
    private var inFlightUploads: Set<CloudUploadAttempt> = []
    private var nextUploadSerial: UInt64 = 0
    private var usedConfigurations: Set<CloudConfigurationScope>

    init(configuration: CloudConfigurationIdentity, localPreferences: [String: PreferenceValue]) {
        currentConfiguration = configuration
        self.localPreferences = localPreferences
        statuses[configuration] = .active
        usedConfigurations = [CloudConfigurationScope(configuration)]
    }

    func status(for identity: CloudConfigurationIdentity) -> CloudDeletionStatus? {
        statuses[identity]
    }

    func deletionRequest(for identity: CloudConfigurationIdentity) -> CloudDeletionRequest? {
        deletionRequests[identity]
    }

    /// A user's latest local preference remains available if a remote deletion is discovered later.
    mutating func editLocalPreference(_ key: String, value: PreferenceValue) {
        localPreferences[key] = value
    }

    /// Requesting deletion marks the configuration pending and blocks new uploads immediately.
    mutating func requestDeletion(operationID: String, zoneIDs: Set<String>) throws -> CloudDeletionRequest {
        guard let identity = currentConfiguration,
              statuses[identity] == .active,
              !operationID.isEmpty,
              !zoneIDs.isEmpty else {
            throw CloudConfigurationStudyError.invalidRequest
        }

        let request = CloudDeletionRequest(target: identity, operationID: operationID, attempt: 1, zoneIDs: zoneIDs)
        statuses[identity] = .pending(request)
        deletionRequests[identity] = request
        currentConfiguration = nil
        return request
    }

    /// Only the response for the latest request can change the target's deletion status.
    mutating func recordDeletionOutcome(_ outcome: CloudDeletionOutcome, for request: CloudDeletionRequest) -> Bool {
        guard deletionRequests[request.target] == request else {
            return false
        }

        switch statuses[request.target] {
        case .pending(request),
             .uncertain(request):
            break
        default:
            return false
        }

        switch outcome {
        case .confirmed:
            statuses[request.target] = .confirmed(request)
        case .uncertain:
            statuses[request.target] = .uncertain(request)
        case let .failed(reason):
            statuses[request.target] = .failed(request, reason: reason)
        case let .partialFailure(successfulZoneIDs, failedZoneIDs):
            guard successfulZoneIDs.isDisjoint(with: failedZoneIDs),
                  successfulZoneIDs.union(failedZoneIDs) == request.zoneIDs else {
                return false
            }

            if failedZoneIDs.isEmpty {
                statuses[request.target] = .confirmed(request)
            } else {
                statuses[request.target] = .partialFailure(request, failedZoneIDs: failedZoneIDs)
            }
        }
        return true
    }

    /// Creating a configuration requires an explicit caller choice.
    mutating func createConfiguration(_ identity: CloudConfigurationIdentity) throws {
        guard currentConfiguration == nil,
              !identity.accountID.isEmpty,
              !identity.id.isEmpty,
              !usedConfigurations.contains(CloudConfigurationScope(identity)) else {
            throw CloudConfigurationStudyError.configurationIDReused
        }

        usedConfigurations.insert(CloudConfigurationScope(identity))
        currentConfiguration = identity
        statuses[identity] = .active
    }

    /// A retry keeps the original target and operation ID; partial retries include only failed zones.
    mutating func retryDeletion(for identity: CloudConfigurationIdentity) -> CloudDeletionRequest? {
        let configurationHasConfirmedDeletion = statuses.contains { entry in
            let (existingIdentity, status) = entry
            guard existingIdentity.accountID == identity.accountID,
                  existingIdentity.id == identity.id else {
                return false
            }

            if case .confirmed = status {
                return true
            }
            return false
        }
        guard !configurationHasConfirmedDeletion,
              let status = statuses[identity] else {
            return nil
        }

        let previous: CloudDeletionRequest
        let retryZones: Set<String>
        switch status {
        case let .uncertain(request),
             let .failed(request, _):
            previous = request
            retryZones = request.zoneIDs
        case let .partialFailure(request, failedZoneIDs):
            previous = request
            retryZones = failedZoneIDs
        case .active,
             .pending,
             .confirmed:
            return nil
        }

        let request = CloudDeletionRequest(
            target: identity,
            operationID: previous.operationID,
            attempt: previous.attempt + 1,
            zoneIDs: retryZones
        )
        statuses[identity] = .pending(request)
        deletionRequests[identity] = request
        return request
    }

    /// The study queues an upload only while its exact configuration remains active.
    mutating func queueUpload(_ operation: CloudSyncOperation) -> Bool {
        guard currentConfiguration == operation.configuration,
              statuses[operation.configuration] == .active,
              !operation.operationID.isEmpty else {
            return false
        }

        if let prior = pendingUploads[operation.operationID] {
            return prior == operation
        }
        pendingUploads[operation.operationID] = operation
        return true
    }

    /// An upload can start only while its matching configuration remains active.
    mutating func beginUpload(operationID: String) -> CloudUploadAttempt? {
        guard let operation = pendingUploads[operationID],
              currentConfiguration == operation.configuration,
              statuses[operation.configuration] == .active else {
            return nil
        }

        nextUploadSerial += 1
        let attempt = CloudUploadAttempt(
            operationID: operationID,
            configuration: operation.configuration,
            serial: nextUploadSerial
        )
        inFlightUploads.insert(attempt)
        return attempt
    }

    /// The study accepts an acknowledgement only while the upload's configuration remains active.
    mutating func completeUpload(_ attempt: CloudUploadAttempt) -> Bool {
        guard inFlightUploads.remove(attempt) != nil,
              currentConfiguration == attempt.configuration,
              statuses[attempt.configuration] == .active,
              pendingUploads[attempt.operationID]?.configuration == attempt.configuration else {
            return false
        }

        pendingUploads[attempt.operationID] = nil
        return true
    }

    /// A confirmed deletion fences every generation of the same account and configuration.
    mutating func observeRemoteDeletion(
        _ identity: CloudConfigurationIdentity,
        operationID: String
    ) -> Bool {
        let hasNewerConfirmedDeletion = statuses.contains { entry in
            let (existingIdentity, status) = entry
            guard existingIdentity.accountID == identity.accountID,
                  existingIdentity.id == identity.id,
                  existingIdentity.generation >= identity.generation else {
                return false
            }

            if case .confirmed = status {
                return true
            }
            return false
        }
        guard !operationID.isEmpty, !hasNewerConfirmedDeletion else {
            return false
        }

        let request = deletionRequests[identity] ?? syntheticRequest(identity, operationID)
        let scope = CloudConfigurationScope(identity)
        statuses[identity] = .confirmed(request)
        deletionRequests[identity] = request
        usedConfigurations.insert(scope)
        if currentConfiguration.map(CloudConfigurationScope.init) == scope {
            currentConfiguration = nil
        }
        pendingUploads = pendingUploads.filter {
            CloudConfigurationScope($0.value.configuration) != scope
        }
        inFlightUploads = inFlightUploads.filter {
            CloudConfigurationScope($0.configuration) != scope
        }
        return true
    }

    private func syntheticRequest(
        _ identity: CloudConfigurationIdentity,
        _ operationID: String
    ) -> CloudDeletionRequest {
        CloudDeletionRequest(target: identity, operationID: operationID, attempt: 1, zoneIDs: [])
    }
}
