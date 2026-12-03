import Foundation

/// A wire value of null removes the override. Omitting a field leaves it alone.
public enum PreferenceValue: Equatable, Sendable, Codable {
    /// A theme reference, color, appearance mode or activation choice.
    case string(String)
    /// An adjustment such as brightness or image dimming.
    case number(Double)
    /// A switch such as Pause Everywhere or Use My Theme.
    case bool(Bool)
    /// Removes the field from the target and restores inheritance.
    case null

    /// Reads the JSON primitive carried by an edit or stored field.
    public init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() {
            self = .null
        } else if let boolean = try? value.decode(Bool.self) {
            self = .bool(boolean)
        } else if let number = try? value.decode(Double.self) {
            self = .number(number)
        } else {
            self = try .string(value.decode(String.self))
        }
    }

    /// Writes the value directly as a JSON primitive.
    public func encode(to encoder: any Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case let .string(string):
            try value.encode(string)
        case let .number(number):
            try value.encode(number)
        case let .bool(boolean):
            try value.encode(boolean)
        case .null:
            try value.encodeNil()
        }
    }
}

/// A null precondition means the caller observed an absent target at its base revision.
public struct PreferenceTarget: Equatable, Sendable, Codable {
    /// The absolute destination chosen by the editor.
    public let scope: PreferenceScope
    /// The incarnation observed there, or nil when the scope had no record.
    public let expected: String?

    /// Binds the destination and its observed incarnation to the same operation.
    public init(scope: PreferenceScope, expected: String?) {
        self.scope = scope
        self.expected = expected
    }

    private enum CodingKeys: String, CodingKey { case scope, expected }

    /// Requires the precondition even when the sender observed an absent target.
    public init(from decoder: any Decoder) throws {
        try requireMembers(["scope", "expected"], in: decoder)
        let members = try decoder.container(keyedBy: CodingKeys.self)
        scope = try members.decode(PreferenceScope.self, forKey: .scope)
        expected = try members.decode(String?.self, forKey: .expected)
    }

    /// Writes an explicit null for an observed absence.
    public func encode(to encoder: any Encoder) throws {
        var members = encoder.container(keyedBy: CodingKeys.self)
        try members.encode(scope, forKey: .scope)
        try members.encode(expected, forKey: .expected)
    }
}

/// An edit applies its named fields. Deleting a target requires an empty edits object.
public enum PreferenceAction: String, Equatable, Sendable, Codable {
    /// Sets or removes the fields named in the operation.
    case edit
    /// Removes the record and retains its deletion revision.
    case delete
}

/// One decision by an editor. Retries carry the original ID, target, precondition and edits.
public struct PreferenceOperation: Equatable, Sendable, Codable {
    /// The wire format the sender used to describe this mutation.
    public let version: Int
    /// A UUID string that identifies this editor decision across retries.
    public let operationID: String
    /// The store revision the editor saw when it prepared the change.
    public let baseRevision: Int
    /// The chosen scope and the incarnation the editor expects there.
    public let target: PreferenceTarget
    /// Whether to change specific fields or delete the whole record.
    public let action: PreferenceAction
    /// Only these fields participate in an edit. Deletions carry an empty dictionary.
    public let edits: [String: PreferenceValue]

    /// Creates a version-one request from an editor's saved target and pending changes.
    public init(
        operationID: String,
        baseRevision: Int,
        target: PreferenceTarget,
        action: PreferenceAction,
        edits: [String: PreferenceValue]
    ) {
        self.init(
            version: 1,
            operationID: operationID,
            baseRevision: baseRevision,
            target: target,
            action: action,
            edits: edits
        )
    }

    /// Keeps the sender's version and payload for receipt comparison and version checking.
    public init(
        version: Int,
        operationID: String,
        baseRevision: Int,
        target: PreferenceTarget,
        action: PreferenceAction,
        edits: [String: PreferenceValue]
    ) {
        self.version = version
        self.operationID = operationID
        self.baseRevision = baseRevision
        self.target = target
        self.action = action
        self.edits = edits
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case version
        case operationID
        case baseRevision
        case target
        case action
        case edits
    }

    /// Requires every envelope member so an omitted action or edits object cannot change a request's meaning.
    public init(from decoder: any Decoder) throws {
        try requireMembers(Set(CodingKeys.allCases.map(\.rawValue)), in: decoder)
        let members = try decoder.container(keyedBy: CodingKeys.self)
        version = try members.decode(Int.self, forKey: .version)
        operationID = try members.decode(String.self, forKey: .operationID)
        baseRevision = try members.decode(Int.self, forKey: .baseRevision)
        target = try members.decode(PreferenceTarget.self, forKey: .target)
        action = try members.decode(PreferenceAction.self, forKey: .action)
        edits = try members.decode([String: PreferenceValue].self, forKey: .edits)
    }
}

/// Explicit values stored at one absolute scope. A receipt keeps the revision and fields from its commit.
public struct PreferenceSnapshot: Equatable, Sendable, Codable {
    /// The response wire version, independent of the database schema.
    public let version: Int
    /// The acknowledged operation's UUID. An ordinary read has no associated operation.
    public let operationID: String?
    /// The store revision observed by a read or recorded when a change committed.
    public let revision: Int
    /// The exact record these fields describe.
    public let scope: PreferenceScope
    /// The live record's identity, or nil when the record is absent.
    public let incarnation: String?
    /// The target's saved overrides. Inherited values have no entry.
    public let fields: [String: PreferenceValue]

    private enum CodingKeys: String, CodingKey { case version, operationID, revision, scope, incarnation, fields }

    /// Encodes an absent incarnation as null and includes the operation ID only for acknowledgements.
    public func encode(to encoder: any Encoder) throws {
        var members = encoder.container(keyedBy: CodingKeys.self)
        try members.encode(version, forKey: .version)
        try members.encodeIfPresent(operationID, forKey: .operationID)
        try members.encode(revision, forKey: .revision)
        try members.encode(scope, forKey: .scope)
        try members.encode(incarnation, forKey: .incarnation)
        try members.encode(fields, forKey: .fields)
    }
}

/// Codable normally ignores unfamiliar object members. In a target, ignoring one could widen an edit.
func requireMembers(_ names: Set<String>, in decoder: any Decoder) throws {
    let keys = try decoder.container(keyedBy: WireKey.self).allKeys
    guard Set(keys.map(\.stringValue)) == names else {
        throw DecodingError.dataCorrupted(.init(
            codingPath: decoder.codingPath,
            debugDescription: "Unexpected or missing preference wire member"
        ))
    }
}

private struct WireKey: CodingKey {
    let stringValue: String
    var intValue: Int? {
        nil
    }

    init?(stringValue: String) {
        self.stringValue = stringValue
    }

    init?(intValue _: Int) {
        return nil
    }
}
