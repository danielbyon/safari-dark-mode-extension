import CryptoKit
import Darwin
import Foundation

/// A JSON primitive stored as one explicit preference override.
public enum PreferenceValue: Equatable, Sendable, Codable {
    /// Stores a string setting such as a color or theme ID.
    case string(String)
    /// Stores a finite numeric adjustment.
    case number(Double)
    /// Stores a Boolean setting.
    case bool(Bool)
    /// Removes this field's override. An omitted field stays unchanged.
    case null

    /// Decodes one JSON primitive without accepting arrays or objects.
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

    /// Encodes this value as a JSON primitive.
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

/// A canonical resolver key. Construction checks its shape without changing any component.
public struct PreferenceScope: Equatable, Hashable, Sendable, Codable {
    /// The preference collection that owns one record.
    public enum Kind: String, Codable, Sendable {
        /// Shared appearance defaults.
        case global
        /// Device activation and pause settings.
        case device
        /// One reusable theme identified by its stable ID.
        case theme
        /// A registrable domain under the pinned suffix-list version.
        case domain
        /// One exact hostname.
        case host
        /// A path and its descendants on one hostname.
        case section
        /// One exact serialized path on one hostname.
        case page
    }

    /// Scope category.
    public let kind: Kind
    /// Canonical ASCII hostname, including a terminal dot when present.
    public let host: String?
    /// Exact serialized path used by a section or page scope.
    public let path: String?
    /// Suffix-list version used to validate a domain scope.
    public let psl: String?
    /// Stable opaque identifier used by a theme scope.
    public let themeID: String?

    /// The singleton scope for shared appearance defaults.
    public static let global = Self(singleton: .global)
    /// The singleton scope for device-local settings.
    public static let device = Self(singleton: .device)

    private init(singleton: Kind) {
        kind = singleton
        host = nil
        path = nil
        psl = nil
        themeID = nil
    }

    /// Creates a scope from exactly the components its kind requires.
    ///
    /// Hostnames and paths must already be canonical. Domain scopes accept only `tldts-7.6.4`.
    public init(
        kind: Kind,
        host: String? = nil,
        path: String? = nil,
        psl: String? = nil,
        themeID: String? = nil
    ) throws {
        self.kind = kind
        self.host = host
        self.path = path
        self.psl = psl
        self.themeID = themeID
        guard Self.members(of: kind) == Set([
            "kind",
            host == nil ? nil : "host",
            path == nil ? nil : "path",
            psl == nil ? nil : "psl",
            themeID == nil ? nil : "themeID",
        ].compactMap { $0 }),
            host.map(Self.isCanonicalHost) ?? true,
            path.map(Self.isSerializedPath) ?? true,
            themeID.map(Self.isThemeID) ?? true
        else {
            throw PreferenceStoreError.invalidScope
        }

        if kind == .domain {
            guard psl == "tldts-7.6.4", let host, !host.hasPrefix("["),
                  host.split(separator: ".").count >= 2,
                  host.split(separator: ".").last?.allSatisfy({ $0.isNumber }) == false
            else {
                throw PreferenceStoreError.invalidScope
            }
        }
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case kind
        case host
        case path
        case psl
        case themeID
    }

    /// Decodes a scope while rejecting missing and extra components.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let decodedKind = try values.decode(Kind.self, forKey: .kind)
        let keys = try decoder.container(keyedBy: WireKey.self).allKeys
        guard Set(keys.map(\.stringValue)) == Self.members(of: decodedKind) else {
            throw DecodingError.dataCorrupted(.init(
                codingPath: decoder.codingPath,
                debugDescription: "Unexpected or missing preference scope member"
            ))
        }

        try self.init(
            kind: decodedKind,
            host: values.decodeIfPresent(String.self, forKey: .host),
            path: values.decodeIfPresent(String.self, forKey: .path),
            psl: values.decodeIfPresent(String.self, forKey: .psl),
            themeID: values.decodeIfPresent(String.self, forKey: .themeID)
        )
    }

    /// Encodes only the components required for this scope kind.
    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(kind, forKey: .kind)
        try values.encodeIfPresent(host, forKey: .host)
        try values.encodeIfPresent(path, forKey: .path)
        try values.encodeIfPresent(psl, forKey: .psl)
        try values.encodeIfPresent(themeID, forKey: .themeID)
    }

    /// Compares theme IDs by their original UTF-8 bytes.
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.kind == rhs.kind && lhs.host == rhs.host && lhs.path == rhs.path &&
            lhs.psl == rhs.psl && sameUTF8(lhs.themeID, rhs.themeID)
    }

    /// Hashes the same identity components used by equality.
    public func hash(into hasher: inout Hasher) {
        hasher.combine(kind)
        hasher.combine(host)
        hasher.combine(path)
        hasher.combine(psl)
        hasher.combine(themeID.map { Data($0.utf8) })
    }

    static func isThemeID(_ identifier: String) -> Bool {
        hasContentAfterECMAScriptTrim(identifier) && !identifier.utf8.contains(0)
    }

    private static func members(of kind: Kind) -> Set<String> {
        switch kind {
        case .global,
             .device:
            ["kind"]
        case .theme:
            ["kind", "themeID"]
        case .domain:
            ["kind", "host", "psl"]
        case .host:
            ["kind", "host"]
        case .section,
             .page:
            ["kind", "host", "path"]
        }
    }

    private static func isCanonicalHost(_ host: String) -> Bool {
        if host.hasPrefix("["), host.hasSuffix("]") {
            let literal = String(host.dropFirst().dropLast())
            var address = in6_addr()
            guard inet_pton(AF_INET6, literal, &address) == 1 else {
                return false
            }

            var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
            guard inet_ntop(AF_INET6, &address, &buffer, socklen_t(buffer.count)) != nil else {
                return false
            }

            var spelling = String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
            if spelling.contains("."), let colon = spelling.lastIndex(of: ":") {
                let lastGroups = withUnsafeBytes(of: address) { bytes in
                    [12, 14].map { String((Int(bytes[$0]) << 8) | Int(bytes[$0 + 1]), radix: 16) }
                }
                spelling = String(spelling[...colon]) + lastGroups.joined(separator: ":")
            }
            return literal == spelling
        }

        let dnsName = host.hasSuffix(".") ? host.dropLast() : host[...]
        let labels = dnsName.split(separator: ".", omittingEmptySubsequences: false)
        guard dnsName.utf8.count <= 253,
              labels.allSatisfy({ label in
                  (1 ... 63).contains(label.utf8.count) && label.first != "-" && label.last != "-" &&
                      label.utf8.allSatisfy { (97 ... 122).contains($0) || (48 ... 57).contains($0) || $0 == 45 }
              }),
              let last = labels.last
        else {
            return false
        }

        if last.allSatisfy(\.isNumber) || (last.hasPrefix("0x") && last.dropFirst(2).allSatisfy(\.isHexDigit)) {
            return labels.count == 4 && labels.allSatisfy { label in
                guard let value = UInt8(label) else {
                    return false
                }

                return String(value) == label
            }
        }
        return true
    }

    private static func isSerializedPath(_ path: String) -> Bool {
        guard path.hasPrefix("/") else {
            return false
        }

        let forbidden = Set("\"#<>?\\{}\u{60}".utf8)
        var bytes = path.utf8.makeIterator()
        while let byte = bytes.next() {
            guard (33 ... 126).contains(byte), !forbidden.contains(byte) else {
                return false
            }

            if byte == 37 {
                guard let high = bytes.next(), let low = bytes.next(), high < 128, low < 128,
                      Character(UnicodeScalar(high)).isHexDigit, Character(UnicodeScalar(low)).isHexDigit
                else {
                    return false
                }
            }
        }
        return path.split(separator: "/").allSatisfy { segment in
            let dots = segment.replacingOccurrences(of: "%2e", with: ".", options: .caseInsensitive)
            return dots != "." && dots != ".."
        }
    }
}

/// A destination bound to the incarnation an editor observed.
public struct PreferenceTarget: Equatable, Sendable, Codable {
    /// Exact persistence scope selected by the caller.
    public let scope: PreferenceScope
    /// Incarnation at read time, or `nil` when the scope was absent.
    public let expected: String?

    /// Creates an observed target. The precondition is required even for an absent scope.
    public init(scope: PreferenceScope, expected: String?) {
        self.scope = scope
        self.expected = expected
    }

    private enum CodingKeys: String, CodingKey, CaseIterable { case scope, expected }

    /// Decodes a target that includes its scope and observed incarnation.
    public init(from decoder: any Decoder) throws {
        try requireMembers(Set(CodingKeys.allCases.map(\.rawValue)), in: decoder)
        let values = try decoder.container(keyedBy: CodingKeys.self)
        scope = try values.decode(PreferenceScope.self, forKey: .scope)
        expected = try values.decode(String?.self, forKey: .expected)
    }

    /// Encodes an absent incarnation as explicit JSON null.
    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(scope, forKey: .scope)
        try values.encode(expected, forKey: .expected)
    }
}

/// The kind of change applied to one preference scope.
public enum PreferenceAction: String, Equatable, Sendable, Codable {
    /// Sets or removes only the fields named in the operation.
    case edit
    /// Removes the target while retaining a deletion marker.
    case delete
}

/// One versioned edit. Only named fields participate in stale conflict checks.
public struct PreferenceOperation: Equatable, Sendable, Codable {
    /// Wire contract version.
    public let version: Int
    /// Stable UUID used to recognize retries.
    public let operationID: String
    /// Revision observed when the operation was prepared.
    public let baseRevision: Int
    /// Scope and incarnation the caller intends to change.
    public let target: PreferenceTarget
    /// Whether the request edits fields or deletes the target.
    public let action: PreferenceAction
    /// Explicit values and removals. Omitted names remain untouched.
    public let edits: [String: PreferenceValue]

    /// Creates a version-one operation.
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

    /// Creates an operation with an explicit version for validation.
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

    /// Decodes the complete operation envelope and rejects missing or unfamiliar members.
    public init(from decoder: any Decoder) throws {
        try requireMembers(Set(CodingKeys.allCases.map(\.rawValue)), in: decoder)
        let values = try decoder.container(keyedBy: CodingKeys.self)
        version = try values.decode(Int.self, forKey: .version)
        operationID = try values.decode(String.self, forKey: .operationID)
        baseRevision = try values.decode(Int.self, forKey: .baseRevision)
        target = try values.decode(PreferenceTarget.self, forKey: .target)
        action = try values.decode(PreferenceAction.self, forKey: .action)
        edits = try values.decode([String: PreferenceValue].self, forKey: .edits)
    }

    /// Encodes every member so the request digest covers the full payload.
    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(version, forKey: .version)
        try values.encode(operationID, forKey: .operationID)
        try values.encode(baseRevision, forKey: .baseRevision)
        try values.encode(target, forKey: .target)
        try values.encode(action, forKey: .action)
        try values.encode(edits, forKey: .edits)
    }
}

/// Explicit overrides at one scope and the revision associated with the result.
public struct PreferenceSnapshot: Equatable, Sendable, Codable {
    /// Snapshot wire version.
    public let version: Int
    /// Operation ID on an acknowledged mutation; absent for an ordinary read.
    public let operationID: String?
    /// Global monotonic revision observed or committed.
    public let revision: Int
    /// Scope represented by this snapshot.
    public let scope: PreferenceScope
    /// Live record incarnation, or `nil` when the record is absent.
    public let incarnation: String?
    /// Explicit fields at this scope. Inherited values have no entry.
    public let fields: [String: PreferenceValue]

    /// Creates a snapshot returned by a read or mutation.
    public init(
        revision: Int,
        scope: PreferenceScope,
        incarnation: String?,
        fields: [String: PreferenceValue],
        version: Int = 1,
        operationID: String? = nil
    ) {
        self.version = version
        self.operationID = operationID
        self.revision = revision
        self.scope = scope
        self.incarnation = incarnation
        self.fields = fields
    }

    private enum CodingKeys: String, CodingKey { case version, operationID, revision, scope, incarnation, fields }

    /// Encodes the operation ID only for mutation receipts.
    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(version, forKey: .version)
        try values.encodeIfPresent(operationID, forKey: .operationID)
        try values.encode(revision, forKey: .revision)
        try values.encode(scope, forKey: .scope)
        try values.encode(incarnation, forKey: .incarnation)
        try values.encode(fields, forKey: .fields)
    }
}

/// A validation, conflict, or catalog error returned by the persistence service.
public enum PreferenceStoreError: Error, Equatable, Sendable {
    /// A scope is incomplete, noncanonical, or contains unsupported components.
    case invalidScope
    /// The operation payload is inconsistent with the scope or field contract.
    case invalidOperation
    /// The request uses a wire version this service does not understand.
    case unsupportedVersion(Int)
    /// The requested base revision is ahead of the current store revision.
    case futureRevision
    /// The target no longer has the observed incarnation.
    case targetChanged
    /// One or more edited fields changed after the caller's base revision.
    case staleFields([String])
    /// An operation ID was reused for a different request or request kind.
    case operationIDReused
    /// Another active theme already owns the normalized name.
    case duplicateThemeName
    /// A requested source or theme record does not exist.
    case themeNotFound
    /// A theme ID was already retired and cannot be recreated.
    case themeRetired
    /// A source theme changed after the catalog operation was prepared.
    case themeChanged
    /// A theme name is empty, contains controls, or exceeds the grapheme limit.
    case invalidThemeName
    /// A replacement is not a distinct, live theme observed by the operation.
    case invalidReplacement
    /// Replacement records contain a cycle.
    case replacementCycle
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

func requireMembers(_ expected: Set<String>, in decoder: any Decoder) throws {
    let keys = try decoder.container(keyedBy: WireKey.self).allKeys
    guard Set(keys.map(\.stringValue)) == expected else {
        throw DecodingError.dataCorrupted(.init(
            codingPath: decoder.codingPath,
            debugDescription: "Unexpected or missing preference request member"
        ))
    }
}

func canonicalJSON<Value: Encodable>(_ value: Value) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return try encoder.encode(value)
}

func sha256(_ data: Data) -> String {
    let digest = SHA256.hash(data: data)
    return "sha256:" + digest.map { String(format: "%02x", $0) }.joined()
}

func sameUTF8(_ lhs: String?, _ rhs: String?) -> Bool {
    switch (lhs, rhs) {
    case (nil, nil):
        true
    case let (.some(lhs), .some(rhs)):
        lhs.utf8.elementsEqual(rhs.utf8)
    default:
        false
    }
}

func hasContentAfterECMAScriptTrim(_ text: String) -> Bool {
    text.unicodeScalars.contains { scalar in
        switch scalar {
        case "\t" ... "\r",
             "\u{2028}",
             "\u{2029}",
             "\u{FEFF}":
            false
        default:
            scalar.properties.generalCategory != .spaceSeparator
        }
    }
}
