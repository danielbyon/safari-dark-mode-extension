import Foundation
import SQLiteData
import StructuredQueries

let builtInThemes = ["graphite": "Graphite", "ocean": "Ocean"]

extension PreferenceStore {
    /// Returns the catalog as stored. Saved preference references remain their original IDs.
    public func readThemeCatalog() throws -> ThemeCatalogSnapshot {
        try database.read { db in
            let revision = try Self.currentRevision(in: db)
            let rows = try PreferenceThemeCatalogRecord.all.fetchAll(db)
            let activeRows = rows.filter { !$0.isDeleted }
            let displayNames = ThemeName.effectiveDisplayNames(
                activeRows.map { (id: $0.themeID, requestedName: $0.requestedName) }
            )
            let names = Dictionary(uniqueKeysWithValues: displayNames.map { (Data($0.themeID.utf8), $0.value) })
            let entries = rows.map { row in
                ThemeCatalogEntry(
                    themeID: row.themeID,
                    requestedName: row.requestedName,
                    displayName: names[Data(row.themeID.utf8)] ?? row.requestedName,
                    isDeleted: row.isDeleted,
                    replacement: replacement(for: row)
                )
            }
            .sorted { $0.themeID.utf8.lexicographicallyPrecedes($1.themeID.utf8) }
            return ThemeCatalogSnapshot(revision: revision, themes: entries)
        }
    }

    /// Resolves a saved ID through retirement records without rewriting the saved reference.
    public func resolveThemeReference(_ themeID: String) throws -> String? {
        guard PreferenceScope.isThemeID(themeID) else {
            return nil
        }

        return try database.read { db in
            var currentID = themeID
            var visited = Set<Data>()
            while true {
                if builtInThemes.keys.contains(where: { $0.utf8.elementsEqual(currentID.utf8) }) {
                    return currentID
                }
                let identity = Data(currentID.utf8)
                guard visited.insert(identity).inserted else {
                    return nil
                }
                guard let row = try PreferenceThemeCatalogRecord
                    .where({ $0.id.eq(themeStorageID(currentID)) })
                    .fetchOne(db), row.themeID.utf8.elementsEqual(currentID.utf8)
                else {
                    return nil
                }

                if !row.isDeleted {
                    let scope = try PreferenceScope(kind: .theme, themeID: currentID)
                    let scopeID = try scopeStorageID(scope)
                    guard let record = try PreferenceScopeRecord.where({ $0.id.eq(scopeID.id) }).fetchOne(db),
                          !record.isDeleted, record.incarnation != nil,
                          sameUTF8(row.incarnation, record.incarnation),
                          record.scopeJSON?.utf8.elementsEqual(scopeID.json.utf8) == true
                    else {
                        return nil
                    }

                    return currentID
                }
                if row.inheritsTheme {
                    return nil
                }
                guard let replacementID = row.replacementID else {
                    return nil
                }

                currentID = replacementID
            }
        }
    }

    /// Suggests a collision-free copy name using the bundled Unicode 16.0 rules.
    public func suggestedCopyName(for themeID: String) throws -> String {
        try database.read { db in
            let sourceName: String
            if let builtInName = builtInThemes.first(where: { $0.key.utf8.elementsEqual(themeID.utf8) })?.value {
                sourceName = builtInName
            } else if let row = try PreferenceThemeCatalogRecord
                .where({ $0.id.eq(themeStorageID(themeID)) })
                .fetchOne(db), row.themeID.utf8.elementsEqual(themeID.utf8) {
                sourceName = row.requestedName
            } else {
                sourceName = themeID
            }
            let activeNames = try PreferenceThemeCatalogRecord.all
                .fetchAll(db)
                .filter { !$0.isDeleted }
                .map(\.requestedName)
            let names = builtInThemes.values + activeNames
            return ThemeName.copyName(from: sourceName, occupiedNames: names)
        }
    }
}

func themeStorageID(_ themeID: String) -> String {
    sha256(Data(themeID.utf8))
}

func builtInAppearance(_ themeID: String) -> [String: PreferenceValue] {
    guard themeID.utf8.elementsEqual("ocean".utf8) else {
        return [:]
    }

    return [
        "mode": .string("palette"),
        "background": .string("#102030"),
        "text": .string("#e0f4ff"),
        "link": .string("#62d2ed"),
    ]
}

private func replacement(for row: PreferenceThemeCatalogRecord) -> ThemeCatalogReplacement? {
    guard row.isDeleted else {
        return nil
    }

    if row.inheritsTheme {
        return .inherit
    }
    return row.replacementID.map(ThemeCatalogReplacement.replace(with:))
}
