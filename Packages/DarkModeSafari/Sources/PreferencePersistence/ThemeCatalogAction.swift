import Foundation

/// The outcome used to resolve saved references after a custom theme is retired.
public enum ThemeCatalogReplacement: Equatable, Sendable, Codable {
    /// Resolve a saved reference through this stable theme ID.
    case replace(with: String)
    /// Let the broader scope or built-in appearance provide the theme.
    case inherit

    private enum CodingKeys: String, CodingKey, CaseIterable { case kind, themeID }

    /// Decodes a tagged replacement or inheritance outcome.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try requireMembers(Set(CodingKeys.allCases.map(\.rawValue)), in: decoder)
        switch try values.decode(String.self, forKey: .kind) {
        case "replace":
            self = try .replace(with: values.decode(String.self, forKey: .themeID))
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

    /// Encodes the outcome with its explicit kind and optional theme ID.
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

/// One catalog decision, bound to the incarnation observed by its editor.
public enum ThemeCatalogAction: Equatable, Sendable, Codable {
    /// Creates a custom theme with its requested name and appearance overrides.
    case create(name: String, appearance: [String: PreferenceValue])
    /// Creates a copy of a live custom or built-in theme.
    case duplicate(sourceThemeID: String, name: String)
    /// Changes the requested display name without changing stable identity.
    case rename(name: String)
    /// Retires the theme and records how existing references will resolve.
    case delete(replacement: ThemeCatalogReplacement)

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case kind
        case name
        case appearance
        case sourceThemeID
        case replacement
    }

    /// Decodes an action and rejects fields that do not belong to its kind.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try values.decode(String.self, forKey: .kind)
        let members: Set<String>
        switch kind {
        case "create":
            members = ["kind", "name", "appearance"]
        case "duplicate":
            members = ["kind", "sourceThemeID", "name"]
        case "rename":
            members = ["kind", "name"]
        case "delete":
            members = ["kind", "replacement"]
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .kind,
                in: values,
                debugDescription: "Unknown theme catalog action"
            )
        }
        try requireMembers(members, in: decoder)
        switch kind {
        case "create":
            self = try .create(
                name: values.decode(String.self, forKey: .name),
                appearance: values.decode([String: PreferenceValue].self, forKey: .appearance)
            )
        case "duplicate":
            self = try .duplicate(
                sourceThemeID: values.decode(String.self, forKey: .sourceThemeID),
                name: values.decode(String.self, forKey: .name)
            )
        case "rename":
            self = try .rename(name: values.decode(String.self, forKey: .name))
        case "delete":
            self = try .delete(replacement: values.decode(
                ThemeCatalogReplacement.self,
                forKey: .replacement
            ))
        default:
            preconditionFailure("The action kind was checked above")
        }
    }

    /// Encodes only the fields defined for the selected action.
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

/// A create, duplicate, rename, or retirement request for one stable theme ID.
public struct ThemeCatalogOperation: Equatable, Sendable, Codable {
    /// Catalog wire version.
    public let version: Int
    /// Stable UUID used to recognize retries.
    public let operationID: String
    /// Revision observed when the request was prepared.
    public let baseRevision: Int
    /// Stable theme identity being created or changed.
    public let themeID: String
    /// Observed live incarnation, or `nil` for an observed absent target.
    public let expectedIncarnation: String?
    /// Catalog action to apply.
    public let action: ThemeCatalogAction

    /// Creates a version-one catalog operation unless another version is supplied.
    public init(
        operationID: String,
        baseRevision: Int,
        themeID: String,
        expectedIncarnation: String?,
        action: ThemeCatalogAction,
        version: Int = 1
    ) {
        self.version = version
        self.operationID = operationID
        self.baseRevision = baseRevision
        self.themeID = themeID
        self.expectedIncarnation = expectedIncarnation
        self.action = action
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case version
        case operationID
        case baseRevision
        case themeID
        case expectedIncarnation
        case action
    }

    /// Decodes the complete catalog request.
    public init(from decoder: any Decoder) throws {
        try requireMembers(Set(CodingKeys.allCases.map(\.rawValue)), in: decoder)
        let values = try decoder.container(keyedBy: CodingKeys.self)
        version = try values.decode(Int.self, forKey: .version)
        operationID = try values.decode(String.self, forKey: .operationID)
        baseRevision = try values.decode(Int.self, forKey: .baseRevision)
        themeID = try values.decode(String.self, forKey: .themeID)
        expectedIncarnation = try values.decode(String?.self, forKey: .expectedIncarnation)
        action = try values.decode(ThemeCatalogAction.self, forKey: .action)
    }

    /// Encodes all catalog request members for receipt digesting.
    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(version, forKey: .version)
        try values.encode(operationID, forKey: .operationID)
        try values.encode(baseRevision, forKey: .baseRevision)
        try values.encode(themeID, forKey: .themeID)
        try values.encode(expectedIncarnation, forKey: .expectedIncarnation)
        try values.encode(action, forKey: .action)
    }
}

/// The receipt returned by an accepted catalog operation.
public struct ThemeCatalogReceipt: Equatable, Sendable, Codable {
    /// Operation ID acknowledged by the catalog.
    public let operationID: String
    /// Revision committed by the operation.
    public let revision: Int
    /// Stable theme ID changed by the operation.
    public let themeID: String

    /// Creates an acknowledged catalog result.
    public init(operationID: String, revision: Int, themeID: String) {
        self.operationID = operationID
        self.revision = revision
        self.themeID = themeID
    }
}

/// One stable theme identity and its retained retirement outcome.
public struct ThemeCatalogEntry: Equatable, Sendable, Codable {
    /// Stable identity used by saved preference references.
    public let themeID: String
    /// Name provided by the user before display collision resolution.
    public let requestedName: String
    /// Display name derived with the shared Unicode 16 rules.
    public let displayName: String
    /// Whether the theme has been retired.
    public let isDeleted: Bool
    /// Replacement or inheritance outcome retained for stale references.
    public let replacement: ThemeCatalogReplacement?

    /// Creates one catalog entry.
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

/// Catalog entries from one committed store revision.
public struct ThemeCatalogSnapshot: Equatable, Sendable, Codable {
    /// Global preference revision represented by the snapshot.
    public let revision: Int
    /// Themes ordered by their stable UTF-8 identifiers.
    public let themes: [ThemeCatalogEntry]

    /// Creates a consistent catalog snapshot.
    public init(revision: Int, themes: [ThemeCatalogEntry]) {
        self.revision = revision
        self.themes = themes
    }
}
