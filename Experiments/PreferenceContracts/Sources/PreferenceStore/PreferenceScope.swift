import Darwin
import Foundation

/// The exact key supplied by the resolver. Paths keep their case, percent escapes and empty segments.
public struct PreferenceScope: Equatable, Hashable, Sendable, Codable {
    /// Identifies which preference record owns a field.
    public enum Kind: String, Codable, Sendable {
        /// The user's global appearance defaults.
        case global
        /// Activation and suspension settings for this device.
        case device
        /// A named entry in the theme collection.
        case theme
        /// A registrable domain under the resolver's public and private suffix rules.
        case domain
        /// One exact hostname.
        case host
        /// A path on one hostname and its descendant paths.
        case section
        /// One exact path on one hostname.
        case page
    }

    /// Selects the required components of this key.
    public let kind: Kind
    /// The serialized hostname, including its terminal dot when present.
    public let host: String?
    /// The serialized section or page path, including its leading slash.
    public let path: String?
    /// The suffix-list version used to establish the registrable domain.
    public let psl: String?
    /// The opaque identifier of a named theme.
    public let themeID: String?

    /// The singleton key for global appearance defaults.
    public static let global = Self(singleton: .global)
    /// The singleton key for device-local settings.
    public static let device = Self(singleton: .device)

    /// Swift String equality folds equivalent Unicode spellings. An opaque theme ID is a wire key.
    private var themeBytes: Data? {
        themeID.map { Data($0.utf8) }
    }

    /// Compares every key component, including the original UTF-8 spelling of a theme ID.
    /// Compares theme identifiers by their stored UTF-8 bytes.
    ///
    /// Theme identifiers are opaque keys. Canonically equivalent spellings with different bytes remain distinct.
    public static func themeIDsMatch(_ lhs: String, _ rhs: String) -> Bool {
        lhs.utf8.elementsEqual(rhs.utf8)
    }

    /// Returns whether both values identify the same preference scope.
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.kind == rhs.kind && lhs.host == rhs.host && lhs.path == rhs.path &&
            lhs.psl == rhs.psl && lhs.themeBytes == rhs.themeBytes
    }

    /// Uses the same component and theme-byte boundaries as equality.
    public func hash(into hasher: inout Hasher) {
        hasher.combine(kind)
        hasher.combine(host)
        hasher.combine(path)
        hasher.combine(psl)
        hasher.combine(themeBytes)
    }

    private init(singleton: Kind) {
        kind = singleton
        host = nil
        path = nil
        psl = nil
        themeID = nil
    }

    /// Accepts canonical components. Callers resolve a URL before constructing its persistence key.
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
        let present = Set(["kind": kind.rawValue, "host": host, "path": path, "psl": psl, "themeID": themeID]
            .compactMapValues { $0 }
            .keys)
        guard present == Self.members(of: kind),
              host.map(Self.isCanonicalHost) ?? true, path.map(Self.isSerializedPath) ?? true,
              themeID.map(Self.isThemeID) ?? true
        else {
            throw PreferenceStoreError.invalidScope
        }

        if kind == .domain {
            // Registrability comes from the shared resolver. Here a domain must be a DNS name
            // with at least two labels. The check excludes both IPv4 and bracketed IPv6 literals.
            guard psl == "tldts-7.6.4", let host, !host.hasPrefix("[") else {
                throw PreferenceStoreError.invalidScope
            }

            let labels = host.split(separator: ".")
            guard labels.count >= 2, labels.last?.allSatisfy(\.isNumber) == false else {
                throw PreferenceStoreError.invalidScope
            }
        }
    }

    private enum CodingKeys: String, CodingKey { case kind, host, path, psl, themeID }

    /// Named theme keys and references both retain the original spelling of a valid identifier.
    package static func isThemeID(_ identifier: String) -> Bool {
        hasContentAfterECMAScriptTrim(identifier) && !identifier.utf8.contains(0)
    }

    /// Persisted fields are overrides. A removed field is absent, and a deleted record has no overrides.
    func acceptsStoredRecord(incarnation: String?, fields: [String: PreferenceValue]) -> Bool {
        let permanent = kind == .global || kind == .device
        guard let incarnation else {
            return !permanent && fields.isEmpty
        }
        guard !incarnation.isEmpty, !incarnation.utf8.contains(0), !permanent || incarnation == kind.rawValue else {
            return false
        }

        return fields.allSatisfy { field, value in
            value != .null && PreferenceOperation.accepts(field, value: value, at: kind)
        }
    }

    /// Rejects an incomplete key or an extra component that the requested scope cannot represent.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let scopeKind = try values.decode(Kind.self, forKey: .kind)
        try requireMembers(Self.members(of: scopeKind), in: decoder)
        try self.init(
            kind: scopeKind,
            host: values.decodeIfPresent(String.self, forKey: .host),
            path: values.decodeIfPresent(String.self, forKey: .path),
            psl: values.decodeIfPresent(String.self, forKey: .psl),
            themeID: values.decodeIfPresent(String.self, forKey: .themeID)
        )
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
        if host.hasPrefix("[") && host.hasSuffix("]") {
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
            // Darwin may print the final 32 bits in decimal. URL hostnames use two hexadecimal groups.
            if spelling.contains("."), let colon = spelling.lastIndex(of: ":") {
                let lastGroups = withUnsafeBytes(of: address) { bytes in
                    [12, 14].map { String((Int(bytes[$0]) << 8) | Int(bytes[$0 + 1]), radix: 16) }
                }
                spelling = String(spelling[...colon]) + lastGroups.joined(separator: ":")
            }
            return literal == spelling
        }
        // Validate labels without the root marker. The stored host keeps its exact supplied spelling.
        let dnsName = host.hasSuffix(".") ? host.dropLast() : host[...]
        let labels = dnsName.split(separator: ".", omittingEmptySubsequences: false)
        guard dnsName.utf8.count <= 253, labels.allSatisfy({ label in
            (1 ... 63).contains(label.utf8.count) && label.first != "-" && label.last != "-" &&
                label.utf8.allSatisfy { (97 ... 122).contains($0) || (48 ... 57).contains($0) || $0 == 45 }
        }), let last = labels.last else {
            return false
        }

        // URL parsers treat a numeric final label as IPv4, including legacy octal and hexadecimal forms.
        if last.allSatisfy(\.isNumber) || (last.hasPrefix("0x") && last.dropFirst(2).allSatisfy(\.isHexDigit)) {
            return labels.count == 4 && labels.allSatisfy { label in
                UInt8(label).map { String($0) == label } ?? false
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
                guard let high = bytes.next(), let low = bytes.next(),
                      Character(UnicodeScalar(high)).isHexDigit, Character(UnicodeScalar(low)).isHexDigit,
                      high < 128, low < 128 else {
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

/// JavaScript's trim removes Unicode space separators, ASCII tab through carriage return,
/// the line and paragraph separators, and U+FEFF. Check for content without altering the value.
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
