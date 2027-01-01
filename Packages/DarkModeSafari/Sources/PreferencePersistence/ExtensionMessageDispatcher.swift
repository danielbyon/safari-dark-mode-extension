import Foundation
import SQLiteData

/// A decoded request sent from the browser extension to its native message receiver.
public struct ExtensionMessageRequest: Codable, Equatable, Sendable {
    /// Protocol version requested by the sender.
    public let version: Int
    /// Opaque correlation identifier echoed in the response.
    public let requestID: String
    /// Requested operation, validated again at the receiving port.
    public let operation: String
    /// Scope for a read request.
    public let scope: PreferenceScope?
    /// Mutation carried by an apply request.
    public let preference: PreferenceOperation?

    /// Website scopes requested by `readCommittedAppearance`, ending with the exact page.
    public private(set) var scopes: [PreferenceScope]?
    private enum CodingKeys: String, CodingKey,
        CaseIterable { case version, requestID, operation, scope, preference, scopes }
    private struct AnyCodingKey: CodingKey {
        let stringValue: String
        let intValue: Int? = nil
        init?(stringValue: String) {
            self.stringValue = stringValue
        }

        init?(intValue _: Int) {
            return nil
        }
    }

    /// Creates a request envelope, defaulting to protocol version one.
    public init(
        requestID: String,
        operation: String,
        scope: PreferenceScope? = nil,
        preference: PreferenceOperation? = nil,
        version: Int = 1
    ) {
        self.version = version
        self.requestID = requestID
        self.operation = operation
        self.scope = scope
        self.preference = preference
    }

    /// Decodes the envelope and rejects fields outside the versioned message contract.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let keys = try decoder.container(keyedBy: AnyCodingKey.self).allKeys
        guard Set(keys.map { $0.stringValue }).isSubset(of: Set(CodingKeys.allCases.map { $0.rawValue })) else {
            throw DecodingError.dataCorrupted(.init(
                codingPath: decoder.codingPath,
                debugDescription: "Unknown extension message member"
            ))
        }

        version = try values.decode(Int.self, forKey: .version)
        requestID = try values.decode(String.self, forKey: .requestID)
        operation = try values.decode(String.self, forKey: .operation)
        if operation == "readCommittedAppearance" {
            guard Set(keys.map { $0.stringValue }) == ["version", "operation", "requestID", "scopes"] else {
                throw PreferenceStoreError.invalidOperation
            }

            scopes = try values.decode([PreferenceScope].self, forKey: .scopes)
        } else if operation == "savePopup" {
            guard Set(keys.map { $0.stringValue }) == ["version", "operation", "requestID", "preference"] else {
                throw PreferenceStoreError.invalidOperation
            }
        } else if values.contains(.scopes) {
            throw PreferenceStoreError.invalidOperation
        }
        if version == 1 {
            scope = try values.decodeIfPresent(PreferenceScope.self, forKey: .scope)
            preference = try values.decodeIfPresent(PreferenceOperation.self, forKey: .preference)
        } else {
            // The dispatcher rejects unsupported versions before v1 payload decoding.
            scope = nil
            preference = nil
        }
    }
}

/// A versioned result correlated with the request that produced it.
public struct ExtensionMessageResponse: Codable, Equatable, Sendable {
    /// Protocol version used by the response.
    public let version: Int
    /// Identifier copied from the request.
    public let requestID: String
    /// `success` for a completed read or mutation; otherwise `failure`.
    public let status: String
    /// Read result or durable mutation receipt on success.
    public let snapshot: PreferenceSnapshot?
    /// Appearance settings and referenced themes from a single committed revision.
    public private(set) var projection: CommittedAppearance?
    /// Identifies a successful `readCommittedAppearance` response.
    public private(set) var operation: String?

    init(requestID: String, projection: CommittedAppearance) {
        self.init(requestID: requestID, status: "success")
        self.projection = projection
        operation = "readCommittedAppearance"
    }

    /// Stable error code on failure.
    public let error: String?

    /// Creates a response envelope, defaulting to protocol version one.
    public init(
        requestID: String,
        status: String,
        snapshot: PreferenceSnapshot? = nil,
        error: String? = nil,
        version: Int = 1
    ) {
        self.version = version
        self.requestID = requestID
        self.status = status
        self.snapshot = snapshot
        self.error = error
    }
}

/// The admitted local preference operations used by the message dispatcher.
public protocol PreferenceMessagePort: Sendable {
    /// Reads one canonical preference scope.
    func read(_ scope: PreferenceScope) throws -> PreferenceSnapshot
    /// Applies one versioned mutation and returns its stored receipt.
    func apply(_ operation: PreferenceOperation) throws -> PreferenceSnapshot
}

extension PreferenceStore: PreferenceMessagePort {}

/// Limits a native message connection to the device pause value and rejects writes.
public struct PauseEverywhereReadPort: PreferenceMessagePort {
    private let reader: any DatabaseReader

    init(reader: any DatabaseReader) {
        self.reader = reader
    }

    /// Reads the device pause field without exposing any other preference fields.
    public func read(_ scope: PreferenceScope) throws -> PreferenceSnapshot {
        guard scope == .device else {
            throw PreferenceStoreError.invalidScope
        }

        let snapshot = try reader.read { db in
            let migrator = PreferenceSchema.migrator()
            guard db.configuration.readonly,
                  try migrator.appliedIdentifiers(db) == Set(migrator.migrations)
            else {
                throw AppGroupPreferenceStoreError.storeNotReady
            }

            return try PreferenceStore.read(.device, in: db)
        }
        guard snapshot.incarnation == PreferenceScope.device.kind.rawValue else {
            throw AppGroupPreferenceStoreError.storeNotReady
        }

        if let value = snapshot.fields["paused"] {
            switch value {
            case .bool,
                 .null:
                break
            default:
                throw PreferenceStoreError.invalidOperation
            }
        }
        let fields = snapshot.fields["paused"].map { ["paused": $0] } ?? [:]
        return PreferenceSnapshot(
            revision: snapshot.revision,
            scope: .device,
            incarnation: snapshot.incarnation,
            fields: fields,
            version: snapshot.version,
            operationID: snapshot.operationID
        )
    }

    /// Rejects every attempted mutation through this read-only port.
    public func apply(_: PreferenceOperation) throws -> PreferenceSnapshot {
        throw PreferenceStoreError.invalidOperation
    }
}

/// Allows access queries, pause reads, single-website projections and scoped popup edits.
public enum SafariNativeMessageAdmission {
    /// Returns whether the decoded request has an admitted operation and shape.
    public static func allows(_ request: ExtensionMessageRequest) -> Bool {
        guard request.version == 1, !request.requestID.isEmpty else {
            return false
        }

        switch request.operation {
        case "savePopup":
            guard UUID(uuidString: request.requestID) != nil, request.scope == nil,
                  let edit = request.preference else {
                return false
            }

            return PopupPreferenceWritePort.admits(edit)
        case "readCommittedAppearance":
            return CommittedAppearance.admits(request.scopes)
        case "access":
            return request.scope == nil && request.preference == nil
        case "read":
            return request.scope == .device && request.preference == nil
        default:
            return false
        }
    }
}

/// Supplies the native access decision without granting authority to browser code.
public protocol NativeAccessAuthority: Sendable {
    /// Returns the stable access result code.
    func accessResult() -> String
}

/// Access provider used until an approved native provider is injected.
public struct UnavailableNativeAccessAuthority: NativeAccessAuthority {
    /// Creates the fail-closed provider.
    public init() {}

    /// Reports that native access has not been provided.
    public func accessResult() -> String {
        "access-unavailable"
    }
}

/// Validates message intent and delegates preference work to injected native dependencies.
public struct ExtensionMessageDispatcher: Sendable {
    private let preferences: any PreferenceMessagePort
    private let authority: any NativeAccessAuthority

    /// Creates a dispatcher with an admitted preference port and a fail-closed access provider.
    public init(
        preferences: any PreferenceMessagePort,
        authority: any NativeAccessAuthority = UnavailableNativeAccessAuthority()
    ) {
        self.preferences = preferences
        self.authority = authority
    }

    #if DEBUG
    /// Resolves one development access read for its native receiver.
    ///
    /// Invalid requests and provider failures return nil so the caller can use the existing fail-closed reply.
    public static func readDevelopmentAccess(
        _ request: ExtensionMessageRequest,
        receiverID: UUID,
        using provider: any NativeAccessProvider
    ) async -> NativeAccessRead? {
        guard request.operation == "access",
              SafariNativeMessageAdmission.allows(request),
              let requestID = UUID(uuidString: request.requestID) else {
            return nil
        }

        let context = NativeAccessContext(requestID: requestID, receiverID: receiverID)
        return try? await NativeAccessRead.resolve(context: context, using: provider)
    }
    #endif

    /// Dispatches a supported message and preserves its correlation identifier in the result.
    public func dispatch(_ request: ExtensionMessageRequest) -> ExtensionMessageResponse {
        guard !request.requestID.isEmpty else {
            return .init(requestID: request.requestID, status: "failure", error: "invalid-request")
        }
        guard request.version == 1 else {
            return .init(requestID: request.requestID, status: "failure", error: "unsupported-version")
        }

        do {
            switch request.operation {
            case "readCommittedAppearance":
                guard let port = preferences as? CommittedAppearanceReadPort,
                      let scopes = request.scopes, SafariNativeMessageAdmission.allows(request) else {
                    return .init(requestID: request.requestID, status: "failure", error: "invalid-request")
                }

                return try .init(requestID: request.requestID, projection: port.committedAppearance(scopes))
            case "read":
                guard let scope = request.scope, request.preference == nil else {
                    return .init(requestID: request.requestID, status: "failure", error: "invalid-request")
                }

                let snapshot = try preferences.read(scope)
                return .init(requestID: request.requestID, status: "success", snapshot: snapshot)
            case "savePopup":
                guard let writer = preferences as? PopupPreferenceWritePort,
                      SafariNativeMessageAdmission.allows(request), let edit = request.preference else {
                    return .init(requestID: request.requestID, status: "failure", error: "invalid-request")
                }

                let receipt = try writer.apply(edit)
                return .init(requestID: request.requestID, status: "success", snapshot: receipt)
            case "apply":
                guard request.scope == nil, let operation = request.preference else {
                    return .init(requestID: request.requestID, status: "failure", error: "invalid-request")
                }

                let snapshot = try preferences.apply(operation)
                return .init(requestID: request.requestID, status: "success", snapshot: snapshot)
            case "access":
                guard request.scope == nil, request.preference == nil else {
                    return .init(requestID: request.requestID, status: "failure", error: "invalid-request")
                }

                return .init(requestID: request.requestID, status: "failure", error: authority.accessResult())
            default:
                return .init(requestID: request.requestID, status: "failure", error: "unsupported-operation")
            }
        } catch let error as PreferenceStoreError {
            return .init(requestID: request.requestID, status: "failure", error: Self.wireCode(for: error))
        } catch {
            return .init(requestID: request.requestID, status: "failure", error: "unavailable")
        }
    }

    private static func wireCode(for error: PreferenceStoreError) -> String {
        switch error {
        case .invalidScope:
            "invalid-scope"
        case .invalidOperation:
            "invalid-operation"
        case .unsupportedVersion:
            "unsupported-version"
        case .futureRevision:
            "future-revision"
        case .targetChanged:
            "target-changed"
        case .staleFields:
            "stale-fields"
        case .operationIDReused:
            "operation-id-reused"
        case .duplicateThemeName:
            "duplicate-theme-name"
        case .themeNotFound:
            "theme-not-found"
        case .themeRetired:
            "theme-retired"
        case .themeChanged:
            "theme-changed"
        case .invalidThemeName:
            "invalid-theme-name"
        case .invalidReplacement:
            "invalid-replacement"
        case .replacementCycle:
            "replacement-cycle"
        }
    }
}
