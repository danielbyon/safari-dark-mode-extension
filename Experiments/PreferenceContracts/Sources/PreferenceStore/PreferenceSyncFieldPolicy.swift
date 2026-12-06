/// Defines which saved preference fields may cross a synchronization boundary.
package enum PreferenceSyncFieldPolicy {
    private static let appearanceFields: Set = [
        "background",
        "brightness",
        "contrast",
        "imageDimming",
        "link",
        "mode",
        "saturation",
        "text",
        "warmth",
    ]
    private static let globalFields = appearanceFields.union(["theme"])
    private static let themeFields = appearanceFields
    private static let siteRuleFields = appearanceFields.union(["activation", "theme", "useMyTheme"])

    package static func isSynchronizable(_ operation: PreferenceOperation) -> Bool {
        guard isSynchronizableRecord(operation.target.scope) else {
            return false
        }

        return switch operation.action {
        case .edit:
            !operation.edits.isEmpty && operation.edits.keys.allSatisfy {
                isSynchronizable(scope: operation.target.scope, field: $0)
            }
        case .delete:
            operation.edits.isEmpty
        }
    }

    package static func isSynchronizable(scope: PreferenceScope, field: String) -> Bool {
        guard let identity = synchronizationIdentity(for: scope) else {
            return false
        }

        return isSynchronizable(scopeIdentity: identity, field: field)
    }

    package static func isSynchronizable(scopeIdentity: String, field: String) -> Bool {
        switch scopeIdentity {
        case "global":
            globalFields.contains(field)
        case _ where hasNamedSuffix(scopeIdentity, prefix: "theme:"):
            themeFields.contains(field)
        case _ where hasNamedSuffix(scopeIdentity, prefix: "site:"):
            siteRuleFields.contains(field)
        default:
            false
        }
    }

    package static func isSynchronizableRecord(scopeIdentity: String) -> Bool {
        scopeIdentity == "global"
            || hasNamedSuffix(scopeIdentity, prefix: "theme:")
            || hasNamedSuffix(scopeIdentity, prefix: "site:")
    }

    /// Maps a saved scope to the study identity and preserves every site-scope component.
    package static func synchronizationIdentity(for scope: PreferenceScope) -> String? {
        switch scope.kind {
        case .global:
            return "global"
        case .device:
            return nil
        case .theme:
            guard let themeID = scope.themeID else {
                return nil
            }

            return "theme:" + identityComponent(themeID)
        case .domain,
             .host,
             .section,
             .page:
            let components = [scope.kind.rawValue, scope.host ?? "", scope.path ?? "", scope.psl ?? ""]
            return "site:" + components.map(identityComponent).joined()
        }
    }

    private static func isSynchronizableRecord(_ scope: PreferenceScope) -> Bool {
        guard let identity = synchronizationIdentity(for: scope) else {
            return false
        }

        return isSynchronizableRecord(scopeIdentity: identity)
    }

    private static func identityComponent(_ value: String) -> String {
        "\(value.utf8.count):\(value)"
    }

    private static func hasNamedSuffix(_ value: String, prefix: String) -> Bool {
        value.hasPrefix(prefix) && value.count > prefix.count
    }
}
