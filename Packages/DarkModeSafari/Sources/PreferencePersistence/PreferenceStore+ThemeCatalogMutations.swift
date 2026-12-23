import Foundation
import SQLiteData
import StructuredQueries

private struct CatalogMutationContext {
    let operation: ThemeCatalogOperation
    let digest: String
    let revision: Int
    let catalog: PreferenceThemeCatalogRecord?
    let scopeRecord: PreferenceScopeRecord?
    let identity: (id: String, json: String)
}

extension PreferenceStore {
    /// Applies one catalog operation in the same transaction as its appearance and receipt changes.
    public func apply(_ operation: ThemeCatalogOperation) throws -> ThemeCatalogReceipt {
        try validate(operation)
        let digest = try sha256(canonicalJSON(operation))
        let target = try PreferenceScope(kind: .theme, themeID: operation.themeID)
        let identity = try scopeStorageID(target)
        let outcome = try database.write { db -> Result<ThemeCatalogReceipt, PreferenceStoreError> in
            let foundReceipt = try PreferenceMutationReceiptRecord.where { $0.id.eq(operation.operationID) }
                .fetchOne(db)
            if let receipt = foundReceipt {
                guard receipt.operationKind == "catalog",
                      receipt.requestDigest.utf8.elementsEqual(digest.utf8)
                else {
                    throw PreferenceStoreError.operationIDReused
                }

                if let resultJSON = receipt.resultJSON,
                   let stored = try? JSONDecoder().decode(ThemeCatalogReceipt.self, from: Data(resultJSON.utf8)) {
                    return .success(stored)
                }
                if let errorJSON = receipt.errorJSON,
                   let failure = try? JSONDecoder().decode(StoredPreferenceFailure.self, from: Data(errorJSON.utf8)) {
                    return .failure(failure.error)
                }
                throw PreferenceStoreError.invalidOperation
            }

            let revision = try Self.currentRevision(in: db)
            if operation.baseRevision > revision {
                return try recordFailure(
                    .futureRevision,
                    operationID: operation.operationID,
                    digest: digest,
                    in: db,
                    operationKind: "catalog"
                )
            }
            guard revision < maximumJSONInteger else {
                return try recordFailure(
                    .invalidOperation,
                    operationID: operation.operationID,
                    digest: digest,
                    in: db,
                    operationKind: "catalog"
                )
            }

            let themeID = themeStorageID(operation.themeID)
            let catalog = try PreferenceThemeCatalogRecord.where { $0.id.eq(themeID) }.fetchOne(db)
            if let catalog, !catalog.themeID.utf8.elementsEqual(operation.themeID.utf8) {
                return try recordFailure(
                    .invalidScope,
                    operationID: operation.operationID,
                    digest: digest,
                    in: db,
                    operationKind: "catalog"
                )
            }
            let scopeRecord = try PreferenceScopeRecord.where { $0.id.eq(identity.id) }.fetchOne(db)
            if let scopeRecord, !scopeRecord.isDeleted,
               !(scopeRecord.scopeJSON?.utf8.elementsEqual(identity.json.utf8) ?? false) {
                return try recordFailure(
                    .invalidScope,
                    operationID: operation.operationID,
                    digest: digest,
                    in: db,
                    operationKind: "catalog"
                )
            }

            let context = CatalogMutationContext(
                operation: operation,
                digest: digest,
                revision: revision,
                catalog: catalog,
                scopeRecord: scopeRecord,
                identity: identity
            )
            return try applyCatalogAction(context, in: db)
        }
        return try outcome.get()
    }

    private func validate(_ operation: ThemeCatalogOperation) throws {
        guard operation.version == 1 else {
            throw PreferenceStoreError.unsupportedVersion(operation.version)
        }
        guard (0 ... maximumJSONInteger).contains(operation.baseRevision),
              UUID(uuidString: operation.operationID) != nil,
              (try? PreferenceScope(kind: .theme, themeID: operation.themeID)) != nil
        else {
            throw PreferenceStoreError.invalidOperation
        }

        switch operation.action {
        case .create,
             .duplicate:
            guard operation.expectedIncarnation == nil else {
                throw PreferenceStoreError.invalidOperation
            }

        case .rename,
             .delete:
            guard let incarnation = operation.expectedIncarnation, UUID(uuidString: incarnation) != nil else {
                throw PreferenceStoreError.invalidOperation
            }
        }
    }

    private func applyCatalogAction(
        _ context: CatalogMutationContext,
        in db: Database
    ) throws -> Result<ThemeCatalogReceipt, PreferenceStoreError> {
        switch context.operation.action {
        case let .create(name, appearance):
            try applyCreate(name, appearance: appearance, context: context, in: db)
        case let .duplicate(sourceThemeID, name):
            try applyDuplicate(sourceThemeID, name: name, context: context, in: db)
        case let .rename(name):
            try applyRename(name, context: context, in: db)
        case let .delete(replacement):
            try applyDelete(replacement, context: context, in: db)
        }
    }

    private func applyCreate(
        _ name: String,
        appearance: [String: PreferenceValue],
        context: CatalogMutationContext,
        in db: Database
    ) throws -> Result<ThemeCatalogReceipt, PreferenceStoreError> {
        let prepared: (name: String, comparisonKey: String)
        switch try prepareThemeCreation(name, context: context, in: db) {
        case let .success(value):
            prepared = value
        case let .failure(error):
            return .failure(error)
        }
        guard validAppearance(appearance) else {
            return try catalogFailure(.invalidOperation, context.operation, context.digest, in: db)
        }

        return try commitTheme(
            context.operation,
            context: context,
            name: prepared.name,
            comparisonKey: prepared.comparisonKey,
            appearance: appearance,
            in: db
        )
    }

    private func applyDuplicate(
        _ sourceThemeID: String,
        name: String,
        context: CatalogMutationContext,
        in db: Database
    ) throws -> Result<ThemeCatalogReceipt, PreferenceStoreError> {
        let operation = context.operation
        let prepared: (name: String, comparisonKey: String)
        switch try prepareThemeCreation(name, context: context, in: db) {
        case let .success(value):
            prepared = value
        case let .failure(error):
            return .failure(error)
        }
        let source: [String: PreferenceValue]
        if builtInThemes.keys.contains(where: { $0.utf8.elementsEqual(sourceThemeID.utf8) }) {
            source = builtInAppearance(sourceThemeID)
        } else {
            let sourceScope = try PreferenceScope(kind: .theme, themeID: sourceThemeID)
            let sourceIdentity = try scopeStorageID(sourceScope)
            guard let sourceCatalog = try PreferenceThemeCatalogRecord
                .where({ $0.id.eq(themeStorageID(sourceThemeID)) })
                .fetchOne(db), !sourceCatalog.isDeleted,
                let sourceRecord = try PreferenceScopeRecord.where({ $0.id.eq(sourceIdentity.id) }).fetchOne(db),
                !sourceRecord.isDeleted, let sourceIncarnation = sourceRecord.incarnation,
                sourceRecord.scopeJSON?.utf8.elementsEqual(sourceIdentity.json.utf8) == true,
                sameUTF8(sourceCatalog.incarnation, sourceIncarnation),
                sourceRecord.revision <= operation.baseRevision
            else {
                return try catalogFailure(.themeChanged, operation, context.digest, in: db)
            }

            source = try Self.readFields(scopeID: sourceIdentity.id, incarnation: sourceIncarnation, in: db)
        }
        guard validAppearance(source) else {
            return try catalogFailure(.invalidOperation, operation, context.digest, in: db)
        }

        return try commitTheme(
            operation,
            context: context,
            name: prepared.name,
            comparisonKey: prepared.comparisonKey,
            appearance: source,
            in: db
        )
    }

    private func prepareThemeCreation(
        _ name: String,
        context: CatalogMutationContext,
        in db: Database
    ) throws -> Result<(name: String, comparisonKey: String), PreferenceStoreError> {
        let operation = context.operation
        guard operation.expectedIncarnation == nil else {
            return try catalogFailure(.targetChanged, operation, context.digest, in: db)
        }

        if context.catalog?.isDeleted == true {
            return try catalogFailure(.themeRetired, operation, context.digest, in: db)
        }
        guard context.catalog == nil, context.scopeRecord == nil, !builtInThemes.keys.contains(where: {
            $0.utf8.elementsEqual(operation.themeID.utf8)
        }) else {
            return try catalogFailure(.targetChanged, operation, context.digest, in: db)
        }
        guard let normalizedName = ThemeName.normalized(name) else {
            return try catalogFailure(.invalidThemeName, operation, context.digest, in: db)
        }

        let comparisonKey = ThemeName.comparisonKey(normalizedName)
        guard try !themeNameIsOccupied(comparisonKey, excluding: nil, in: db) else {
            return try catalogFailure(.duplicateThemeName, operation, context.digest, in: db)
        }

        return .success((normalizedName, comparisonKey))
    }

    private func applyRename(
        _ name: String,
        context: CatalogMutationContext,
        in db: Database
    ) throws -> Result<ThemeCatalogReceipt, PreferenceStoreError> {
        let operation = context.operation
        guard let (incarnation, row) = try activeTheme(
            catalog: context.catalog,
            scopeRecord: context.scopeRecord,
            operation: operation,
            baseRevision: operation.baseRevision
        ) else {
            return try catalogFailure(
                context.catalog?.isDeleted == true ? .themeRetired : .themeChanged,
                operation,
                context.digest,
                in: db
            )
        }
        guard let normalizedName = ThemeName.normalized(name) else {
            return try catalogFailure(.invalidThemeName, operation, context.digest, in: db)
        }

        let comparisonKey = ThemeName.comparisonKey(normalizedName)
        guard try !themeNameIsOccupied(comparisonKey, excluding: operation.themeID, in: db) else {
            return try catalogFailure(.duplicateThemeName, operation, context.digest, in: db)
        }

        let next = context.revision + 1
        try updateThemeName(id: row.id, name: normalizedName, comparisonKey: comparisonKey, revision: next, in: db)
        try upsertScope(
            id: context.identity.id,
            scopeJSON: context.identity.json,
            kind: "theme",
            incarnation: incarnation,
            revision: next,
            isDeleted: false,
            in: db
        )
        return try commitRevision(next, for: operation, digest: context.digest, in: db)
    }

    private func applyDelete(
        _ replacement: ThemeCatalogReplacement,
        context: CatalogMutationContext,
        in db: Database
    ) throws -> Result<ThemeCatalogReceipt, PreferenceStoreError> {
        let operation = context.operation
        guard let (incarnation, row) = try activeTheme(
            catalog: context.catalog,
            scopeRecord: context.scopeRecord,
            operation: operation,
            baseRevision: operation.baseRevision
        ) else {
            return try catalogFailure(
                context.catalog?.isDeleted == true ? .themeRetired : .themeChanged,
                operation,
                context.digest,
                in: db
            )
        }

        let oldFields = try Self.readFieldRows(scopeID: context.identity.id, incarnation: incarnation, in: db)
        let staleFields = oldFields.filter { $0.revision > operation.baseRevision }.map(\.name).sorted()
        guard staleFields.isEmpty else {
            return try catalogFailure(.staleFields(staleFields), operation, context.digest, in: db)
        }

        let replacementID: String?
        let inherits: Bool
        switch replacement {
        case .inherit:
            replacementID = nil
            inherits = true
        case let .replace(with: identifier):
            guard !identifier.utf8.elementsEqual(operation.themeID.utf8),
                  try isLiveReplacement(
                      identifier,
                      observedAt: operation.baseRevision,
                      replacing: operation.themeID,
                      in: db
                  )
            else {
                return try catalogFailure(.invalidReplacement, operation, context.digest, in: db)
            }

            replacementID = identifier
            inherits = false
        }
        let next = context.revision + 1
        try retireTheme(
            row: row,
            identity: context.identity,
            incarnation: incarnation,
            replacementID: replacementID,
            inherits: inherits,
            revision: next,
            in: db
        )
        return try commitRevision(next, for: operation, digest: context.digest, in: db)
    }

    private func commitTheme(
        _ operation: ThemeCatalogOperation,
        context: CatalogMutationContext,
        name: String,
        comparisonKey: String,
        appearance: [String: PreferenceValue],
        in db: Database
    ) throws -> Result<ThemeCatalogReceipt, PreferenceStoreError> {
        let next = context.revision + 1
        try createTheme(
            themeID: operation.themeID,
            identity: context.identity,
            name: name,
            comparisonKey: comparisonKey,
            appearance: appearance,
            incarnation: operation.operationID,
            revision: next,
            in: db
        )
        return try commitRevision(next, for: operation, digest: context.digest, in: db)
    }

    private func commitRevision(
        _ revision: Int,
        for operation: ThemeCatalogOperation,
        digest: String,
        in db: Database
    ) throws -> Result<ThemeCatalogReceipt, PreferenceStoreError> {
        try setRevision(revision, in: db)
        let receipt = ThemeCatalogReceipt(
            operationID: operation.operationID,
            revision: revision,
            themeID: operation.themeID
        )
        try recordSuccess(receipt, operationID: operation.operationID, digest: digest, in: db, operationKind: "catalog")
        return .success(receipt)
    }

    private func activeTheme(
        catalog: PreferenceThemeCatalogRecord?,
        scopeRecord: PreferenceScopeRecord?,
        operation: ThemeCatalogOperation,
        baseRevision: Int
    ) throws -> (incarnation: String, row: PreferenceThemeCatalogRecord)? {
        guard let catalog, !catalog.isDeleted,
              let scopeRecord, !scopeRecord.isDeleted,
              let incarnation = scopeRecord.incarnation,
              sameUTF8(catalog.incarnation, incarnation),
              sameUTF8(operation.expectedIncarnation, incarnation),
              catalog.revision <= baseRevision,
              scopeRecord.revision <= baseRevision
        else {
            return nil
        }

        return (incarnation, catalog)
    }

    private func validAppearance(_ fields: [String: PreferenceValue]) -> Bool {
        fields.allSatisfy { accepts($0.key, value: $0.value, kind: .theme) }
    }

    private func themeNameIsOccupied(
        _ comparisonKey: String,
        excluding themeID: String?,
        in db: Database
    ) throws -> Bool {
        if builtInThemes.values.contains(where: { ThemeName.comparisonKey($0) == comparisonKey }) {
            return true
        }
        return try PreferenceThemeCatalogRecord.all.fetchAll(db).contains { row in
            !row.isDeleted && !(themeID.map { sameUTF8(row.themeID, $0) } ?? false) &&
                row.comparisonKey.utf8.elementsEqual(comparisonKey.utf8)
        }
    }

    private func createTheme(
        themeID: String,
        identity: (id: String, json: String),
        name: String,
        comparisonKey: String,
        appearance: [String: PreferenceValue],
        incarnation: String,
        revision: Int,
        in db: Database
    ) throws {
        try db.execute(
            sql: """
            INSERT INTO preference_theme_catalog
                (id, theme_id, requested_name, comparison_key, incarnation, is_deleted, replacement_id, inherits_theme, revision)
            VALUES (?, ?, ?, ?, ?, 0, NULL, 0, ?)
            """,
            arguments: [themeStorageID(themeID), themeID, name, comparisonKey, incarnation, revision]
        )
        try upsertScope(
            id: identity.id,
            scopeJSON: identity.json,
            kind: "theme",
            incarnation: incarnation,
            revision: revision,
            isDeleted: false,
            in: db
        )
        for field in appearance.keys.sorted() {
            guard let value = appearance[field], value != .null else {
                continue
            }

            try upsertField(
                id: fieldStorageID(scopeID: identity.id, incarnation: incarnation, name: field),
                scopeID: identity.id,
                incarnation: incarnation,
                name: field,
                valueJSON: String(decoding: canonicalJSON(value), as: UTF8.self),
                revision: revision,
                in: db
            )
        }
    }

    private func updateThemeName(
        id: String,
        name: String,
        comparisonKey: String,
        revision: Int,
        in db: Database
    ) throws {
        try db.execute(
            sql: "UPDATE preference_theme_catalog SET requested_name = ?, comparison_key = ?, revision = ? WHERE id = ?",
            arguments: [name, comparisonKey, revision, id]
        )
    }

    private func retireTheme(
        row: PreferenceThemeCatalogRecord,
        identity: (id: String, json: String),
        incarnation: String,
        replacementID: String?,
        inherits: Bool,
        revision: Int,
        in db: Database
    ) throws {
        try db.execute(
            sql: """
            UPDATE preference_theme_catalog
            SET is_deleted = 1, replacement_id = ?, inherits_theme = ?, revision = ?
            WHERE id = ? AND theme_id COLLATE BINARY = ?
            """,
            arguments: [replacementID, inherits, revision, row.id, row.themeID]
        )
        try upsertScope(
            id: identity.id,
            scopeJSON: nil,
            kind: "theme",
            incarnation: incarnation,
            revision: revision,
            isDeleted: true,
            in: db
        )
        try clearFieldValues(scopeID: identity.id, incarnation: incarnation, in: db)
    }

    private func isLiveReplacement(
        _ replacementID: String,
        observedAt baseRevision: Int,
        replacing themeID: String,
        in db: Database
    ) throws -> Bool {
        if builtInThemes.keys.contains(where: { $0.utf8.elementsEqual(replacementID.utf8) }) {
            return true
        }
        guard let replacementScope = try? PreferenceScope(kind: .theme, themeID: replacementID) else {
            return false
        }

        let identity = try scopeStorageID(replacementScope)
        guard let row = try PreferenceThemeCatalogRecord.where({ $0.id.eq(themeStorageID(replacementID)) })
            .fetchOne(db),
            row.themeID.utf8.elementsEqual(replacementID.utf8), !row.isDeleted,
            let record = try PreferenceScopeRecord.where({ $0.id.eq(identity.id) }).fetchOne(db),
            !record.isDeleted, record.incarnation != nil,
            sameUTF8(row.incarnation, record.incarnation),
            record.scopeJSON?.utf8.elementsEqual(identity.json.utf8) == true
        else {
            return false
        }

        if row.themeID.utf8.elementsEqual(themeID.utf8) {
            return false
        }
        if row.revision > baseRevision {
            return false
        }
        return true
    }

    private func catalogFailure<Value>(
        _ error: PreferenceStoreError,
        _ operation: ThemeCatalogOperation,
        _ digest: String,
        in db: Database
    ) throws -> Result<Value, PreferenceStoreError> {
        try recordFailure(
            error,
            operationID: operation.operationID,
            digest: digest,
            in: db,
            operationKind: "catalog"
        )
    }
}
