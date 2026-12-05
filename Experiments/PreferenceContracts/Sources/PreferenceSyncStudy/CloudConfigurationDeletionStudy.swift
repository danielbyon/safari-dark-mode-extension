import PreferenceStore

/// Names one remote configuration instance and its local participation generation.
struct CloudConfigurationIdentity: Equatable, Hashable, Codable, Sendable {
    let id: String
    let generation: UInt64
}

/// One request to remove a specific configuration and its listed remote zones.
struct CloudDeletionRequest: Equatable, Sendable {
    let target: CloudConfigurationIdentity
    let operationID: String
    let attempt: Int
    let zoneIDs: Set<String>
}

/// The local view of one configuration's deletion progress.
enum CloudDeletionStatus: Equatable, Sendable {
    case active
    case pending(CloudDeletionRequest)
    case uncertain(CloudDeletionRequest)
    case failed(CloudDeletionRequest, reason: String)
    case partialFailure(CloudDeletionRequest, failedZoneIDs: Set<String>)
    case confirmed(CloudDeletionRequest)
}

/// The outcomes a scripted remote service can report.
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

/// Identifies one upload attempt so a late callback cannot settle a newer request.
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

/// A deterministic model for deletion retries, offline replicas, and upload fencing.
struct CloudConfigurationDeletionStudy: Sendable {
    private(set) var currentConfiguration: CloudConfigurationIdentity?
    private(set) var localPreferences: [String: PreferenceValue]
    private(set) var statuses: [CloudConfigurationIdentity: CloudDeletionStatus] = [:]
    private(set) var deletionRequests: [CloudConfigurationIdentity: CloudDeletionRequest] = [:]
    private var pendingUploads: [String: CloudSyncOperation] = [:]
    private var inFlightUploads: Set<CloudUploadAttempt> = []
    private var nextUploadSerial: UInt64 = 0
    private var usedConfigurationIDs: Set<String>

    init(configuration: CloudConfigurationIdentity, localPreferences: [String: PreferenceValue]) {
        currentConfiguration = configuration
        self.localPreferences = localPreferences
        statuses[configuration] = .active
        usedConfigurationIDs = [configuration.id]
    }

    func status(for identity: CloudConfigurationIdentity) -> CloudDeletionStatus? {
        statuses[identity]
    }

    func deletionRequest(for identity: CloudConfigurationIdentity) -> CloudDeletionRequest? {
        deletionRequests[identity]
    }

    /// Keeps an offline user's latest local value when a remote deletion is discovered later.
    mutating func editLocalPreference(_ key: String, value: PreferenceValue) {
        localPreferences[key] = value
    }

    /// Starts deletion and immediately fences new uploads for the selected configuration.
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

    /// Changes status only when the response belongs to the latest request for its target.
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

    /// Creates a new configuration only after an explicit caller choice.
    mutating func createConfiguration(_ identity: CloudConfigurationIdentity) throws {
        guard currentConfiguration == nil,
              !identity.id.isEmpty,
              !usedConfigurationIDs.contains(identity.id) else {
            throw CloudConfigurationStudyError.configurationIDReused
        }

        usedConfigurationIDs.insert(identity.id)
        currentConfiguration = identity
        statuses[identity] = .active
    }

    /// Reuses the old target and operation ID while limiting partial retries to failed zones.
    mutating func retryDeletion(for identity: CloudConfigurationIdentity) -> CloudDeletionRequest? {
        guard let status = statuses[identity] else {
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

    /// Adds a pending operation only while its exact configuration is active.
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

    /// Starts an upload only while the matching configuration still participates.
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

    /// Accepts an acknowledgement only while the upload's configuration remains active.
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

    /// Records a deletion learned after a replica has been offline.
    mutating func observeRemoteDeletion(
        _ identity: CloudConfigurationIdentity,
        operationID: String
    ) -> Bool {
        if case .confirmed? = statuses[identity] {
            return false
        }
        guard !operationID.isEmpty else {
            return false
        }

        let request = syntheticRequest(identity, operationID)
        statuses[identity] = .confirmed(request)
        deletionRequests[identity] = request
        if currentConfiguration == identity {
            currentConfiguration = nil
        }
        inFlightUploads = inFlightUploads.filter { $0.configuration != identity }
        return true
    }

    private func syntheticRequest(
        _ identity: CloudConfigurationIdentity,
        _ operationID: String
    ) -> CloudDeletionRequest {
        CloudDeletionRequest(target: identity, operationID: operationID, attempt: 1, zoneIDs: [])
    }
}
