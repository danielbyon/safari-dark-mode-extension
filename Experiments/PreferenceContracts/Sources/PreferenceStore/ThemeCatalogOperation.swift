import Foundation

/// The destination for saved references when a custom theme is retired.
public enum ThemeCatalogReplacement: Equatable, Sendable, Codable {
    case replace(with: String)
    case inherit

    private enum CodingKeys: String, CodingKey, CaseIterable { case kind, themeID }

    public init(from decoder: any Decoder) throws {
        try requireCatalogMembers(Set(CodingKeys.allCases.map(\.rawValue)), in: decoder)
        let values = try decoder.container(keyedBy: CodingKeys.self)
        switch try values.decode(String.self, forKey: .kind) {
        case "replace":
            self = .replace(with: try values.decode(String.self, forKey: .themeID))
        case "inherit":
            guard try values.decodeNil(forKey: .themeID) else {
                throw DecodingError.dataCorruptedError(
                    forKey: .themeID,
                    in: values,
                    debugDescription: "Inheritance has no replacement theme"
                )
            }
            self = .inherit
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .kind,
                in: values,
                debugDescription: "Unknown theme replacement choice"
            )
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .replace(themeID):
            try values.encode("replace", forKey: .kind)
            try values.encode(themeID, forKey: .themeID)
        case .inherit:
            try values.encode("inherit", forKey: .kind)
            try values.encodeNil(forKey: .themeID)
        }
    }
}

/// One catalog decision. Appearance fields remain ordinary version-one preference edits.
public enum ThemeCatalogAction: Equatable, Sendable, Codable {
    case create(name: String, appearance: [String: PreferenceValue])
    case duplicate(sourceThemeID: String, name: String)
    case rename(name: String)
    case delete(replacement: ThemeCatalogReplacement)

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case kind, name, appearance, sourceThemeID, replacement
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try values.decode(String.self, forKey: .kind)
        let required: Set<String>
        switch kind {
        case "create": required = ["kind", "name", "appearance"]
        case "duplicate": required = ["kind", "sourceThemeID", "name"]
        case "rename": required = ["kind", "name"]
        case "delete": required = ["kind", "replacement"]
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .kind,
                in: values,
                debugDescription: "Unknown theme catalog action"
            )
        }
        try requireCatalogMembers(required, in: decoder)

        switch kind {
        case "create":
            self = .create(
                name: try values.decode(String.self, forKey: .name),
                appearance: try values.decode([String: PreferenceValue].self, forKey: .appearance)
            )
        case "duplicate":
            self = .duplicate(
                sourceThemeID: try values.decode(String.self, forKey: .sourceThemeID),
                name: try values.decode(String.self, forKey: .name)
            )
        case "rename":
            self = .rename(name: try values.decode(String.self, forKey: .name))
        case "delete":
            self = .delete(replacement: try values.decode(ThemeCatalogReplacement.self, forKey: .replacement))
        default:
            preconditionFailure("The action kind was checked above")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .create(name, appearance):
            try values.encode("create", forKey: .kind)
            try values.encode(name, forKey: .name)
            try values.encode(appearance, forKey: .appearance)
        case let .duplicate(sourceThemeID, name):
            try values.encode("duplicate", forKey: .kind)
            try values.encode(sourceThemeID, forKey: .sourceThemeID)
            try values.encode(name, forKey: .name)
        case let .rename(name):
            try values.encode("rename", forKey: .kind)
            try values.encode(name, forKey: .name)
        case let .delete(replacement):
            try values.encode("delete", forKey: .kind)
            try values.encode(replacement, forKey: .replacement)
        }
    }
}

/// A separately versioned catalog request with an idempotent operation identifier.
public struct ThemeCatalogOperation: Equatable, Sendable, Codable {
    public let version: Int
    public let operationID: String
    public let baseRevision: Int
    public let themeID: String
    public let action: ThemeCatalogAction

    public init(
        version: Int = 1,
        operationID: String,
        baseRevision: Int,
        themeID: String,
        action: ThemeCatalogAction
    ) {
        self.version = version
        self.operationID = operationID
        self.baseRevision = baseRevision
        self.themeID = themeID
        self.action = action
    }

    private enum CodingKeys: String, CodingKey, CaseIterable { case version, operationID, baseRevision, themeID, action }

    public init(from decoder: any Decoder) throws {
        try requireCatalogMembers(Set(CodingKeys.allCases.map(\.rawValue)), in: decoder)
        let values = try decoder.container(keyedBy: CodingKeys.self)
        version = try values.decode(Int.self, forKey: .version)
        operationID = try values.decode(String.self, forKey: .operationID)
        baseRevision = try values.decode(Int.self, forKey: .baseRevision)
        themeID = try values.decode(String.self, forKey: .themeID)
        action = try values.decode(ThemeCatalogAction.self, forKey: .action)
    }
}

/// The result recorded for one accepted catalog operation.
public struct ThemeCatalogReceipt: Equatable, Sendable, Codable {
    public let operationID: String
    public let revision: Int
    public let themeID: String

    public init(operationID: String, revision: Int, themeID: String) {
        self.operationID = operationID
        self.revision = revision
        self.themeID = themeID
    }
}

/// One retained catalog identity, including the replacement used by stale references.
public struct ThemeCatalogEntry: Equatable, Sendable, Codable {
    public let themeID: String
    public let requestedName: String
    public let displayName: String
    public let isDeleted: Bool
    public let replacement: ThemeCatalogReplacement?

    public init(
        themeID: String,
        requestedName: String,
        displayName: String,
        isDeleted: Bool,
        replacement: ThemeCatalogReplacement?
    ) {
        self.themeID = themeID
        self.requestedName = requestedName
        self.displayName = displayName
        self.isDeleted = isDeleted
        self.replacement = replacement
    }
}

/// A catalog read at one store revision.
public struct ThemeCatalogSnapshot: Equatable, Sendable, Codable {
    public let revision: Int
    public let themes: [ThemeCatalogEntry]

    public init(revision: Int, themes: [ThemeCatalogEntry]) {
        self.revision = revision
        self.themes = themes
    }
}

/// A catalog change queued with the identity that created it.
package struct PreferenceSyncStudyCatalogMutation: Equatable, Sendable, Codable {
    package let operationID: String
    package let baseRevision: Int
    package let themeID: String
    package let incarnation: String?
    package let requestedName: String?
    package let appearance: [String: PreferenceValue]
    package let isDeleted: Bool
    package let replacement: ThemeCatalogReplacement?

    package init(
        operationID: String,
        baseRevision: Int,
        themeID: String,
        incarnation: String?,
        requestedName: String?,
        appearance: [String: PreferenceValue],
        isDeleted: Bool,
        replacement: ThemeCatalogReplacement?
    ) {
        self.operationID = operationID
        self.baseRevision = baseRevision
        self.themeID = themeID
        self.incarnation = incarnation
        self.requestedName = requestedName
        self.appearance = appearance
        self.isDeleted = isDeleted
        self.replacement = replacement
    }
}

func requireCatalogMembers(_ expected: Set<String>, in decoder: any Decoder) throws {
    let members = try decoder.container(keyedBy: CatalogWireKey.self).allKeys
    guard Set(members.map(\.stringValue)) == expected else {
        throw DecodingError.dataCorrupted(.init(
            codingPath: decoder.codingPath,
            debugDescription: "Unexpected or missing theme catalog member"
        ))
    }
}

private struct CatalogWireKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}
