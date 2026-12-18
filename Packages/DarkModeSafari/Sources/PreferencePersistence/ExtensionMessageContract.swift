import Foundation

public struct ExtensionMessageRequest: Codable, Equatable, Sendable {
    public let version: Int
    public let requestID: String
    public let operation: String
    public let scope: PreferenceScope?
    public let preference: PreferenceOperation?

    private enum CodingKeys: String, CodingKey, CaseIterable { case version, requestID, operation, scope, preference }
    private struct AnyCodingKey: CodingKey {
        let stringValue: String
        let intValue: Int? = nil
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { return nil }
    }

    public init(version: Int = 1, requestID: String, operation: String, scope: PreferenceScope? = nil, preference: PreferenceOperation? = nil) {
        self.version = version
        self.requestID = requestID
        self.operation = operation
        self.scope = scope
        self.preference = preference
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let keys = try decoder.container(keyedBy: AnyCodingKey.self).allKeys
        guard Set(keys.map { $0.stringValue }).isSubset(of: Set(CodingKeys.allCases.map { $0.rawValue })) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unknown extension message member"))
        }
        version = try values.decode(Int.self, forKey: .version)
        requestID = try values.decode(String.self, forKey: .requestID)
        operation = try values.decode(String.self, forKey: .operation)
        scope = try values.decodeIfPresent(PreferenceScope.self, forKey: .scope)
        preference = try values.decodeIfPresent(PreferenceOperation.self, forKey: .preference)
    }
}

public struct ExtensionMessageResponse: Codable, Equatable, Sendable {
    public let version: Int
    public let requestID: String
    public let status: String
    public let snapshot: PreferenceSnapshot?
    public let error: String?

    public init(version: Int = 1, requestID: String, status: String, snapshot: PreferenceSnapshot? = nil, error: String? = nil) {
        self.version = version
        self.requestID = requestID
        self.status = status
        self.snapshot = snapshot
        self.error = error
    }
}

public protocol PreferenceMessagePort: Sendable {
    func read(_ scope: PreferenceScope) throws -> PreferenceSnapshot
    func apply(_ operation: PreferenceOperation) throws -> PreferenceSnapshot
}

extension PreferenceStore: PreferenceMessagePort {}

public protocol NativeAccessAuthority: Sendable {
    func accessResult() -> String
}

public struct UnavailableNativeAccessAuthority: NativeAccessAuthority {
    public init() {}
    public func accessResult() -> String { "access-unavailable" }
}

public struct ExtensionMessageDispatcher: Sendable {
    private let preferences: any PreferenceMessagePort
    private let authority: any NativeAccessAuthority

    public init(preferences: any PreferenceMessagePort, authority: any NativeAccessAuthority = UnavailableNativeAccessAuthority()) {
        self.preferences = preferences
        self.authority = authority
    }

    public func dispatch(_ request: ExtensionMessageRequest) -> ExtensionMessageResponse {
        guard request.version == 1 else {
            return .init(requestID: request.requestID, status: "failure", error: "unsupported-version")
        }
        guard !request.requestID.isEmpty else {
            return .init(requestID: request.requestID, status: "failure", error: "invalid-request")
        }
        do {
            switch request.operation {
            case "read":
                guard let scope = request.scope, request.preference == nil else {
                    return .init(requestID: request.requestID, status: "failure", error: "invalid-request")
                }
                let snapshot = try preferences.read(scope)
                return .init(requestID: request.requestID, status: "success", snapshot: snapshot)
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
        case .invalidScope: "invalid-scope"
        case .invalidOperation: "invalid-operation"
        case .unsupportedVersion: "unsupported-version"
        case .futureRevision: "future-revision"
        case .targetChanged: "target-changed"
        case .staleFields: "stale-fields"
        case .operationIDReused: "operation-id-reused"
        case .duplicateThemeName: "duplicate-theme-name"
        case .themeNotFound: "theme-not-found"
        case .themeRetired: "theme-retired"
        case .themeChanged: "theme-changed"
        case .invalidThemeName: "invalid-theme-name"
        case .invalidReplacement: "invalid-replacement"
        case .replacementCycle: "replacement-cycle"
        }
    }
}
