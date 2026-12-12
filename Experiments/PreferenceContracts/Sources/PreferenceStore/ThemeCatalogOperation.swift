import Foundation

/// The destination for saved references when a custom theme is retired.
public enum ThemeCatalogReplacement: Equatable, Sendable, Codable {
    /// Routes saved references to the theme with this ID.
    case replace(with: String)

    /// Lets saved references use their inherited theme selection.
    case inherit

    private enum CodingKeys: String, CodingKey, CaseIterable { case kind, themeID }

    /// Creates a replacement policy from its encoded representation.
    public init(from decoder: any Decoder) throws {
        try requireCatalogMembers(Set(CodingKeys.allCases.map(\.rawValue)), in: decoder)
        let values = try decoder.container(keyedBy: CodingKeys.self)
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

    /// Encodes the replacement policy with its tagged representation.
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
    /// Creates a custom theme with the supplied name and appearance values.
    case create(name: String, appearance: [String: PreferenceValue])

    /// Creates a copy of the source theme with the supplied name.
    case duplicate(sourceThemeID: String, name: String)

    /// Changes the target theme's requested name.
    case rename(name: String)

    /// Retires the target theme and applies a policy to its saved references.
    case delete(replacement: ThemeCatalogReplacement)

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case kind
        case name
        case appearance
        case sourceThemeID
        case replacement
    }

    /// Creates an action from its tagged representation.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try values.decode(String.self, forKey: .kind)
        let required: Set<String>
        switch kind {
        case "create":
            required = ["kind", "name", "appearance"]
        case "duplicate":
            required = ["kind", "sourceThemeID", "name"]
        case "rename":
            required = ["kind", "name"]
        case "delete":
            required = ["kind", "replacement"]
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
            self = try .delete(replacement: values.decode(ThemeCatalogReplacement.self, forKey: .replacement))
        default:
            preconditionFailure("The action kind was checked above")
        }
    }

    /// Encodes the action with its tagged representation.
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
    /// Wire format version for this operation.
    public let version: Int

    /// Stable identifier used to deduplicate retries of this operation.
    public let operationID: String

    /// Catalog revision from which the operation was created.
    public let baseRevision: Int

    /// Stable ID of the theme this operation creates or changes.
    public let themeID: String

    /// Lifecycle change carried by this operation.
    public let action: ThemeCatalogAction

    /// Creates a versioned catalog operation.
    public init(
        operationID: String,
        baseRevision: Int,
        themeID: String,
        action: ThemeCatalogAction,
        version: Int = 1
    ) {
        self.version = version
        self.operationID = operationID
        self.baseRevision = baseRevision
        self.themeID = themeID
        self.action = action
    }

    /// Creates a catalog operation with an explicitly supplied wire version.
    public init(
        version: Int,
        operationID: String,
        baseRevision: Int,
        themeID: String,
        action: ThemeCatalogAction
    ) {
        self.init(
            operationID: operationID,
            baseRevision: baseRevision,
            themeID: themeID,
            action: action,
            version: version
        )
    }

    private enum CodingKeys: String, CodingKey,
        CaseIterable { case version, operationID, baseRevision, themeID, action }

    /// Creates an operation from its encoded representation.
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
    /// Operation ID acknowledged by the catalog store.
    public let operationID: String

    /// Catalog revision after the operation was applied.
    public let revision: Int

    /// Stable ID assigned to or changed by the operation.
    public let themeID: String

    /// Creates the receipt returned after a catalog operation is applied.
    public init(operationID: String, revision: Int, themeID: String) {
        self.operationID = operationID
        self.revision = revision
        self.themeID = themeID
    }
}

/// One retained catalog identity, including the replacement used by stale references.
public struct ThemeCatalogEntry: Equatable, Sendable, Codable {
    /// Stable ID used by saved references to this theme.
    public let themeID: String

    /// Name submitted before deterministic collision resolution.
    public let requestedName: String

    /// Unique name displayed in the catalog.
    public let displayName: String

    /// Whether the theme has been retired.
    public let isDeleted: Bool

    /// Policy applied to saved references when the theme is retired.
    public let replacement: ThemeCatalogReplacement?

    /// Creates an entry describing a theme's catalog state.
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
    /// Catalog revision represented by this snapshot.
    public let revision: Int

    /// Theme entries available at this revision.
    public let themes: [ThemeCatalogEntry]

    /// Creates a snapshot from its revision and theme entries.
    public init(revision: Int, themes: [ThemeCatalogEntry]) {
        self.revision = revision
        self.themes = themes
    }
}

/// A catalog change queued with the identity that created it.
package struct PreferenceSyncStudyCatalogMutation: Equatable, Sendable, Codable {
    package let operationID: String
    package let baseRevision: Int
    package let catalogVersion: Int
    /// Tracks whether an older payload omitted the synchronized catalog version.
    package let catalogVersionWasPresent: Bool
    /// Marks a version changed during migration so earlier retries can still match.
    package let catalogVersionWasMigrated: Bool
    /// Original version when the migrated payload already had one.
    package let catalogVersionBeforeMigration: Int?
    package let isCreation: Bool
    /// Tracks whether an older payload omitted the creation marker.
    package let isCreationWasPresent: Bool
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
        replacement: ThemeCatalogReplacement?,
        catalogVersion: Int? = nil,
        isCreation: Bool = false,
        isCreationWasPresent: Bool = true,
        catalogVersionWasMigrated: Bool = false,
        catalogVersionBeforeMigration: Int? = nil
    ) {
        self.operationID = operationID
        self.baseRevision = baseRevision
        self.catalogVersion = catalogVersion ?? baseRevision
        catalogVersionWasPresent = true
        self.catalogVersionWasMigrated = catalogVersionWasMigrated
        self.catalogVersionBeforeMigration = catalogVersionBeforeMigration
        self.isCreation = isCreation
        self.isCreationWasPresent = isCreationWasPresent
        self.themeID = themeID
        self.incarnation = incarnation
        self.requestedName = requestedName
        self.appearance = appearance
        self.isDeleted = isDeleted
        self.replacement = replacement
    }

    private enum CodingKeys: String, CodingKey {
        case operationID
        case baseRevision
        case catalogVersion
        case catalogVersionWasMigrated
        case catalogVersionBeforeMigration
        case isCreation
        case themeID
        case incarnation
        case requestedName
        case appearance
        case isDeleted
        case replacement
    }

    package init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        operationID = try container.decode(String.self, forKey: .operationID)
        baseRevision = try container.decode(Int.self, forKey: .baseRevision)
        let decodedCatalogVersion = try container.decodeIfPresent(Int.self, forKey: .catalogVersion)
        catalogVersion = decodedCatalogVersion ?? baseRevision
        catalogVersionWasPresent = decodedCatalogVersion != nil
        catalogVersionWasMigrated = try container
            .decodeIfPresent(Bool.self, forKey: .catalogVersionWasMigrated) ?? false
        catalogVersionBeforeMigration = try container.decodeIfPresent(Int.self, forKey: .catalogVersionBeforeMigration)
        if container.contains(.isCreation) {
            isCreation = try container.decode(Bool.self, forKey: .isCreation)
            isCreationWasPresent = true
        } else {
            isCreation = false
            isCreationWasPresent = false
        }
        themeID = try container.decode(String.self, forKey: .themeID)
        incarnation = try container.decodeIfPresent(String.self, forKey: .incarnation)
        requestedName = try container.decodeIfPresent(String.self, forKey: .requestedName)
        appearance = try container.decode([String: PreferenceValue].self, forKey: .appearance)
        isDeleted = try container.decode(Bool.self, forKey: .isDeleted)
        replacement = try container.decodeIfPresent(ThemeCatalogReplacement.self, forKey: .replacement)
    }

    package func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(operationID, forKey: .operationID)
        try container.encode(baseRevision, forKey: .baseRevision)
        if catalogVersionWasPresent {
            try container.encode(catalogVersion, forKey: .catalogVersion)
        }
        if catalogVersionWasMigrated {
            try container.encode(true, forKey: .catalogVersionWasMigrated)
            try container.encodeIfPresent(catalogVersionBeforeMigration, forKey: .catalogVersionBeforeMigration)
        }
        if isCreationWasPresent {
            try container.encode(isCreation, forKey: .isCreation)
        }
        try container.encode(themeID, forKey: .themeID)
        try container.encodeIfPresent(incarnation, forKey: .incarnation)
        try container.encodeIfPresent(requestedName, forKey: .requestedName)
        try container.encode(appearance, forKey: .appearance)
        try container.encode(isDeleted, forKey: .isDeleted)
        try container.encodeIfPresent(replacement, forKey: .replacement)
    }

    /// Legacy retries may omit the catalog version or creation marker; compare each when both are present.
    package func matchesForRetry(_ other: Self) -> Bool {
        guard matchesMutationContent(as: other) else {
            return false
        }

        let catalogVersionsMatch = matchesCatalogVersionForRetry(as: other)
        let creationMarkersMatch = !isCreationWasPresent || !other.isCreationWasPresent ||
            isCreation == other.isCreation
        return catalogVersionsMatch && creationMarkersMatch
    }

    private func matchesCatalogVersionForRetry(as other: Self) -> Bool {
        if catalogVersionWasMigrated && other.catalogVersionWasMigrated {
            return catalogVersionBeforeMigration == other.catalogVersionBeforeMigration ||
                catalogVersion == other.catalogVersion
        }
        if catalogVersionWasMigrated {
            return !other.catalogVersionWasPresent || catalogVersion == other.catalogVersion ||
                catalogVersionBeforeMigration == other.catalogVersion
        }
        if other.catalogVersionWasMigrated {
            return other.matchesCatalogVersionForRetry(as: self)
        }
        return !catalogVersionWasPresent || !other.catalogVersionWasPresent || catalogVersion == other.catalogVersion
    }

    package static func == (left: Self, right: Self) -> Bool {
        left.matchesMutationContent(as: right)
            && left.catalogVersion == right.catalogVersion
            && left.isCreation == right.isCreation
    }

    /// Compares the mutation content shared by ordinary equality and legacy retries.
    private func matchesMutationContent(as other: Self) -> Bool {
        guard operationID.utf8.elementsEqual(other.operationID.utf8),
              baseRevision == other.baseRevision,
              themeID.utf8.elementsEqual(other.themeID.utf8),
              Self.sameUTF8(incarnation, other.incarnation),
              Self.sameUTF8(requestedName, other.requestedName),
              isDeleted == other.isDeleted,
              Self.sameReplacement(replacement, other.replacement),
              let leftAppearance = try? canonicalJSON(appearance),
              let rightAppearance = try? canonicalJSON(other.appearance),
              leftAppearance.utf8.elementsEqual(rightAppearance.utf8)
        else {
            return false
        }

        return true
    }

    private static func sameUTF8(_ left: String?, _ right: String?) -> Bool {
        switch (left, right) {
        case (nil, nil):
            true
        case let (.some(left), .some(right)):
            left.utf8.elementsEqual(right.utf8)
        default:
            false
        }
    }

    private static func sameReplacement(_ left: ThemeCatalogReplacement?, _ right: ThemeCatalogReplacement?) -> Bool {
        switch (left, right) {
        case (nil, nil),
             (.some(.inherit), .some(.inherit)):
            true
        case let (.some(.replace(leftID)), .some(.replace(rightID))):
            leftID.utf8.elementsEqual(rightID.utf8)
        default:
            false
        }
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
    var intValue: Int? {
        nil
    }

    init?(stringValue: String) {
        self.stringValue = stringValue
    }

    init?(intValue _: Int) {
        nil
    }
}
