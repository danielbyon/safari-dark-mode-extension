/// Holds a saved preference scope and its canonical identity in the sync study.
///
/// Site components use UTF-8 byte lengths so exact host, path, and suffix-list boundaries survive
/// serialization without normalization.
package struct PreferenceSyncScopeIdentity: Equatable, Sendable {
    package let scope: PreferenceScope
    package let rawValue: String

    package init?(scope: PreferenceScope) {
        let identity: String
        switch scope.kind {
        case .global:
            identity = "global"
        case .device:
            return nil
        case .theme:
            guard let themeID = scope.themeID,
                  themeID != "graphite", themeID != "ocean" else {
                return nil
            }

            identity = "theme:" + Self.identityComponent(themeID)
        case .domain,
             .host,
             .section,
             .page:
            let components = [scope.kind.rawValue, scope.host ?? "", scope.path ?? "", scope.psl ?? ""]
            identity = "site:" + components.map(Self.identityComponent).joined()
        }

        self.scope = scope
        rawValue = identity
    }

    package init?(rawValue: String) {
        guard let decodedScope = Self.decodeScope(from: rawValue),
              let canonicalIdentity = Self(scope: decodedScope),
              canonicalIdentity.rawValue == rawValue else {
            return nil
        }

        self = canonicalIdentity
    }

    private static func decodeScope(from identity: String) -> PreferenceScope? {
        if identity == "global" {
            return .global
        }

        if identity.hasPrefix("theme:") {
            let encoded = String(identity.dropFirst("theme:".count))
            guard let components = decodeIdentityComponents(encoded, count: 1),
                  let themeID = components.first else {
                return nil
            }

            return try? PreferenceScope(kind: .theme, themeID: themeID)
        }

        guard identity.hasPrefix("site:") else {
            return nil
        }

        let encoded = String(identity.dropFirst("site:".count))
        guard let components = decodeIdentityComponents(encoded, count: 4),
              let kind = PreferenceScope.Kind(rawValue: components[0]),
              [.domain, .host, .section, .page].contains(kind) else {
            return nil
        }

        return try? PreferenceScope(
            kind: kind,
            host: components[1].isEmpty ? nil : components[1],
            path: components[2].isEmpty ? nil : components[2],
            psl: components[3].isEmpty ? nil : components[3]
        )
    }

    private static func identityComponent(_ value: String) -> String {
        "\(value.utf8.count):\(value)"
    }

    private static func decodeIdentityComponents(_ encoded: String, count: Int) -> [String]? {
        let bytes = Array(encoded.utf8)
        var offset = 0
        var components: [String] = []

        for _ in 0 ..< count {
            let lengthStart = offset
            while offset < bytes.count, (48 ... 57).contains(bytes[offset]) {
                offset += 1
            }
            guard offset > lengthStart, offset < bytes.count, bytes[offset] == 58 else {
                return nil
            }

            let lengthText = String(decoding: bytes[lengthStart ..< offset], as: UTF8.self)
            guard let length = Int(lengthText), String(length) == lengthText else {
                return nil
            }

            offset += 1
            guard length <= bytes.count - offset,
                  let component = String(bytes: bytes[offset ..< offset + length], encoding: .utf8) else {
                return nil
            }

            components.append(component)
            offset += length
        }

        return offset == bytes.count ? components : nil
    }
}
