import Foundation
import SQLiteData

/// Every requested scope has a disposition. Only a missing website row or a
/// valid tombstone may inherit without contributing an explicit record.
public struct CommittedAppearance: Codable, Equatable, Sendable {
    struct Row: Codable, Equatable, Sendable {
        let scope: PreferenceScope
        let state: String
        var incarnation: String?
        var fields: [String: PreferenceValue]?
        var replacement: String?
    }

    let revision: Int
    let scopes: [Row]
    let themes: [Row]
    let paused: Bool

    /// The resolver owns PSL selection. Admission confines its keys to a
    /// single host, its ancestor sections and one exact page.
    static func admits(_ scopes: [PreferenceScope]?) -> Bool {
        guard let scopes, let page = scopes.last, page.kind == .page,
              let host = page.host, let path = page.path else {
            return false
        }

        var keys = scopes[...]
        if let domain = keys.first, domain.kind == .domain, let suffix = domain.host {
            guard host == suffix || host.hasSuffix("." + suffix) else {
                return false
            }

            keys = keys.dropFirst()
        }
        guard keys.first?.kind == .host, keys.first?.host == host else {
            return false
        }

        var paths: Set<String> = ["/", path]
        for index in path.indices.dropFirst() where path[index] == "/" {
            paths.insert(String(path[..<index]))
            paths.insert(String(path[...index]))
        }
        let sections = keys.dropFirst().dropLast()
        return sections.count == paths.count && sections.allSatisfy {
            $0.kind == .section && $0.host == host && paths.remove($0.path ?? "") != nil
        }
    }
}

/// A website projection cannot be reused as an arbitrary scope reader or writer.
public struct CommittedAppearanceReadPort: PreferenceMessagePort {
    let reader: any DatabaseReader

    /// Rejects single-scope reads. This port only serves a complete website projection.
    public func read(_: PreferenceScope) throws -> PreferenceSnapshot {
        throw PreferenceStoreError.invalidOperation
    }

    /// Rejects all mutations because the website reader has read-only access.
    public func apply(_: PreferenceOperation) throws -> PreferenceSnapshot {
        throw PreferenceStoreError.invalidOperation
    }

    func committedAppearance(_ requested: [PreferenceScope]) throws -> CommittedAppearance {
        guard CommittedAppearance.admits(requested) else {
            throw PreferenceStoreError.invalidScope
        }

        return try reader.read { db in
            let migrator = PreferenceSchema.migrator()
            guard db.configuration.readonly, try migrator.appliedIdentifiers(db) == Set(migrator.migrations) else {
                throw AppGroupPreferenceStoreError.storeNotReady
            }

            return try PreferenceStore.projection(requested, in: db)
        }
    }
}

extension PreferenceStore {
    static func projection(_ requested: [PreferenceScope], in db: Database) throws -> CommittedAppearance {
        let revision = try currentRevision(in: db)
        let invalid = PreferenceStoreError.invalidOperation
        guard (0 ... 9_007_199_254_740_991).contains(revision) else {
            throw invalid
        }

        func strictRow(_ scope: PreferenceScope) throws -> CommittedAppearance.Row {
            let identity = try scopeStorageID(scope)
            let singleton = scope == .global || scope == .device
            let absent = CommittedAppearance.Row(scope: scope, state: "absent")
            guard let record = try PreferenceScopeRecord.where({ $0.id.eq(identity.id) }).fetchOne(db) else {
                if singleton {
                    throw invalid
                }
                return absent
            }
            guard record.kind == scope.kind.rawValue, (0 ... revision).contains(record.revision),
                  let incarnation = record.incarnation,
                  singleton ? incarnation == record.kind : UUID(uuidString: incarnation) != nil else {
                throw invalid
            }

            if record.isDeleted {
                guard !singleton, record.scopeJSON == nil else {
                    throw invalid
                }

                return absent
            }
            guard record.scopeJSON?.utf8.elementsEqual(identity.json.utf8) == true else {
                throw invalid
            }

            // Deletion clears values but retains field history. A website edit
            // always stamps at least one field, including an explicit clear.
            let history = try PreferenceFieldRevisionRecord.where { $0.scopeID.eq(identity.id) }.fetchAll(db)
            let website = !singleton && scope.kind != .theme
            if website && !history
                .contains(where: { $0.incarnation == incarnation && $0.revision == record.revision }) {
                throw invalid
            }
            try validateFieldHistory(
                history,
                scopeID: identity.id,
                incarnation: incarnation,
                revision: record.revision
            )
            let fields = try readFields(scopeID: identity.id, incarnation: incarnation, in: db)
            guard fields.allSatisfy({ validField($0.key, value: $0.value, kind: scope.kind) }) else {
                throw invalid
            }

            return .init(scope: scope, state: "present", incarnation: incarnation, fields: fields)
        }

        let scopes = try ([PreferenceScope.global, .device] + requested).map(strictRow)
        let paused: Bool
        switch scopes[1].fields?["paused"] {
        case let .bool(value):
            paused = value
        case nil:
            paused = false
        default:
            throw invalid
        }

        // Follow only dependencies reachable from this website. Compare opaque IDs by bytes.
        var themes: [CommittedAppearance.Row] = []
        var included = Set<Data>()

        func appendThemeChain(startingAt themeID: String) throws {
            var id = themeID
            var chain = Set<Data>()
            while !builtInThemes.keys.contains(where: { $0.utf8.elementsEqual(id.utf8) }) {
                let key = Data(id.utf8)
                guard chain.insert(key).inserted else {
                    throw invalid
                }

                if !included.insert(key).inserted {
                    break
                }
                let scope = try PreferenceScope(kind: .theme, themeID: id)
                let storageID = themeStorageID(id)
                guard let entry = try PreferenceThemeCatalogRecord.where({ $0.id.eq(storageID) }).fetchOne(db),
                      entry.themeID.utf8.elementsEqual(id.utf8), (0 ... revision).contains(entry.revision)
                else {
                    throw invalid
                }

                if !entry.isDeleted {
                    let theme = try strictRow(scope)
                    guard theme.state == "present",
                          sameUTF8(theme.incarnation, entry.incarnation) else {
                        throw invalid
                    }

                    themes.append(theme)
                    break
                }
                if entry.inheritsTheme {
                    guard entry.replacementID == nil else {
                        throw invalid
                    }

                    themes.append(.init(scope: scope, state: "inherit"))
                    break
                }
                guard let next = entry.replacementID else {
                    throw invalid
                }

                themes.append(.init(scope: scope, state: "replace", replacement: next))
                id = next
            }
        }

        for row in scopes {
            guard case let .string(id) = row.fields?["theme"] else {
                continue
            }

            try appendThemeChain(startingAt: id)
        }
        return .init(revision: revision, scopes: scopes, themes: themes, paused: paused)
    }

    private static func validateFieldHistory(
        _ history: [PreferenceFieldRevisionRecord],
        scopeID: String,
        incarnation: String,
        revision: Int
    ) throws {
        for field in history {
            if field.incarnation != incarnation {
                guard field.valueJSON == nil, field.revision < revision else {
                    throw PreferenceStoreError.invalidOperation
                }

                continue
            }
            guard (0 ... revision).contains(field.revision),
                  field.id == fieldStorageID(scopeID: scopeID, incarnation: incarnation, name: field.name)
            else {
                throw PreferenceStoreError.invalidOperation
            }
        }
    }
}
