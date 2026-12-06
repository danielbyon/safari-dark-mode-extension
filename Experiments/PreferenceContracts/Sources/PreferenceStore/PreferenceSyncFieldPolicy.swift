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
        guard isSynchronizableRecord(scope: operation.target.scope) else {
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
        switch scope.kind {
        case .global:
            globalFields.contains(field)
        case .theme:
            themeFields.contains(field)
        case .domain,
             .host,
             .section,
             .page:
            siteRuleFields.contains(field)
        case .device:
            false
        }
    }

    package static func isSynchronizable(scopeIdentity: String, field: String) -> Bool {
        guard let identity = PreferenceSyncScopeIdentity(rawValue: scopeIdentity) else {
            return false
        }

        return isSynchronizable(scope: identity.scope, field: field)
    }

    package static func isSynchronizableRecord(scopeIdentity: String) -> Bool {
        PreferenceSyncScopeIdentity(rawValue: scopeIdentity) != nil
    }

    package static func isValidRecordIdentity(scopeIdentity: String, incarnation: String) -> Bool {
        guard let identity = PreferenceSyncScopeIdentity(rawValue: scopeIdentity) else {
            return false
        }

        return isValidRecordIdentity(scope: identity.scope, incarnation: incarnation)
    }

    package static func isValidRecordIdentity(scope: PreferenceScope, incarnation: String) -> Bool {
        guard !incarnation.isEmpty, !incarnation.utf8.contains(0) else {
            return false
        }

        return (scope.kind != .global && scope.kind != .device) || incarnation == scope.kind.rawValue
    }

    package static func isSynchronizableRecord(scopeIdentity: String, incarnation: String) -> Bool {
        guard let identity = PreferenceSyncScopeIdentity(rawValue: scopeIdentity) else {
            return false
        }

        return isValidRecordIdentity(scope: identity.scope, incarnation: incarnation)
            && isSynchronizableRecord(scope: identity.scope)
    }

    package static func acceptsSynchronizableValue(
        scopeIdentity: String,
        field: String,
        value: PreferenceValue
    ) -> Bool {
        guard let identity = PreferenceSyncScopeIdentity(rawValue: scopeIdentity),
              isSynchronizable(scope: identity.scope, field: field) else {
            return false
        }

        return PreferenceOperation.accepts(field, value: value, at: identity.scope.kind)
    }

    package static func themeReference(forScopeIdentity scopeIdentity: String) -> String? {
        guard let identity = PreferenceSyncScopeIdentity(rawValue: scopeIdentity),
              identity.scope.kind == .theme,
              let themeID = identity.scope.themeID else {
            return nil
        }

        return "theme:" + themeID
    }

    /// Maps a saved scope to the study identity and preserves every site-scope component.
    package static func synchronizationIdentity(for scope: PreferenceScope) -> String? {
        PreferenceSyncScopeIdentity(scope: scope)?.rawValue
    }

    package static func isSynchronizableRecord(scope: PreferenceScope) -> Bool {
        PreferenceSyncScopeIdentity(scope: scope) != nil
    }

    package static func scope(fromSynchronizationIdentity identity: String) -> PreferenceScope? {
        PreferenceSyncScopeIdentity(rawValue: identity)?.scope
    }
}
