import Foundation
import SQLiteData
import StructuredQueries

/// Describes whether replay should set one field or remove its override.
enum PreferenceRecoveryIntent: String, Equatable, Sendable {
    case set
    case clear
}

/// Pairs one durable intent with the field value read from the same database snapshot.
struct PreferenceRecoveryChange: Equatable, Sendable {
    let id: String
    let partitionID: String
    let scope: PreferenceScope
    let incarnation: String
    let fieldName: String
    let revision: Int
    let intent: PreferenceRecoveryIntent
    let value: PreferenceValue?
}

private struct PreferenceRecoveryEntryKey: Codable {
    let partitionID: String
    let scopeID: String
    let incarnation: String
    let fieldName: String
}

/// Stores local recovery intent for committed edits to existing preference fields.
///
/// A replay partition keeps synthetic owner contexts isolated. Normal store initialization leaves
/// this journal and its schema migration disabled.
enum PreferenceSyncRecoveryJournal {
    static func record(
        partitionID: String,
        scope: PreferenceScope,
        scopeID: String,
        incarnation: String,
        fieldName: String,
        revision: Int,
        previousValueJSON: String?,
        valueJSON: String?,
        in db: Database
    ) throws {
        guard isEligible(fieldName, in: scope) else {
            return
        }

        let key = PreferenceRecoveryEntryKey(
            partitionID: partitionID,
            scopeID: scopeID,
            incarnation: incarnation,
            fieldName: fieldName
        )
        let id = try sha256(canonicalJSON(key))
        let existing = try PreferenceSyncRecoveryEntryRecord.where { $0.id.eq(id) }.fetchOne(db)

        // Keep an outstanding intent current while avoiding entries for unchanged fields.
        guard previousValueJSON != valueJSON || existing != nil else {
            return
        }

        try #sql(
            """
            INSERT INTO preference_sync_recovery_journal
                (id, partition_id, scope_id, incarnation, field_name, revision, intent)
            VALUES
                (\(bind: id), \(bind: partitionID), \(bind: scopeID), \(bind: incarnation),
                 \(bind: fieldName), \(bind: revision), \(bind: valueJSON == nil ? "clear" : "set"))
            ON CONFLICT(partition_id, scope_id, incarnation, field_name)
            DO UPDATE SET revision = excluded.revision, intent = excluded.intent
            """
        ).execute(db)
    }

    static func removeEntries(partitionID: String, scopeID: String, in db: Database) throws {
        try #sql(
            """
            DELETE FROM preference_sync_recovery_journal
            WHERE partition_id = \(bind: partitionID)
              AND scope_id = \(bind: scopeID)
            """
        ).execute(db)
    }

    static func pendingChanges(
        partitionID: String,
        in db: Database
    ) throws -> [PreferenceRecoveryChange] {
        let entries = try PreferenceSyncRecoveryEntryRecord
            .where { $0.partitionID.eq(partitionID) }
            .fetchAll(db)
            .sorted {
                if $0.scopeID != $1.scopeID {
                    return $0.scopeID < $1.scopeID
                }
                return $0.fieldName < $1.fieldName
            }

        return try entries.compactMap { entry in
            guard let scopeRecord = try PreferenceScopeRecord.where({ $0.id.eq(entry.scopeID) }).fetchOne(db),
                  !scopeRecord.isDeleted,
                  scopeRecord.incarnation == entry.incarnation,
                  let scopeJSON = scopeRecord.scopeJSON
            else {
                return nil
            }

            let scopeData = Data(scopeJSON.utf8)
            let scope = try JSONDecoder().decode(PreferenceScope.self, from: scopeData)
            guard scope.kind.rawValue == scopeRecord.kind,
                  try scopeStorageID(scope).id == entry.scopeID,
                  isEligible(entry.fieldName, in: scope)
            else {
                return nil
            }

            let fieldID = fieldStorageID(
                scopeID: entry.scopeID,
                incarnation: entry.incarnation,
                name: entry.fieldName
            )
            guard let field = try PreferenceFieldRevisionRecord.where({ $0.id.eq(fieldID) }).fetchOne(db),
                  field.scopeID == entry.scopeID,
                  field.incarnation == entry.incarnation,
                  field.name == entry.fieldName,
                  field.revision == entry.revision
            else {
                return nil
            }

            let intent = try recoveryIntent(entry.intent)
            let value: PreferenceValue?
            switch intent {
            case .set:
                guard let valueJSON = field.valueJSON else {
                    return nil
                }

                let data = Data(valueJSON.utf8)
                value = try JSONDecoder().decode(PreferenceValue.self, from: data)
            case .clear:
                guard field.valueJSON == nil else {
                    return nil
                }

                value = nil
            }

            return PreferenceRecoveryChange(
                id: entry.id,
                partitionID: entry.partitionID,
                scope: scope,
                incarnation: entry.incarnation,
                fieldName: entry.fieldName,
                revision: entry.revision,
                intent: intent,
                value: value
            )
        }
    }

    static func acknowledge(
        _ change: PreferenceRecoveryChange,
        partitionID: String,
        in db: Database
    ) throws -> Bool {
        guard change.partitionID == partitionID else {
            return false
        }

        let scopeID = try scopeStorageID(change.scope).id
        let exactEntry = try PreferenceSyncRecoveryEntryRecord.where {
            $0.id.eq(change.id)
                && $0.partitionID.eq(partitionID)
                && $0.scopeID.eq(scopeID)
                && $0.incarnation.eq(change.incarnation)
                && $0.fieldName.eq(change.fieldName)
                && $0.revision.eq(change.revision)
        }
        .fetchOne(db)
        guard let exactEntry else {
            return false
        }

        let scopeRecord = try PreferenceScopeRecord.where { $0.id.eq(exactEntry.scopeID) }.fetchOne(db)
        let fieldID = fieldStorageID(
            scopeID: exactEntry.scopeID,
            incarnation: exactEntry.incarnation,
            name: exactEntry.fieldName
        )
        let field = try PreferenceFieldRevisionRecord.where { $0.id.eq(fieldID) }.fetchOne(db)
        guard let scopeRecord,
              !scopeRecord.isDeleted,
              scopeRecord.incarnation == exactEntry.incarnation,
              scopeRecord.revision >= exactEntry.revision,
              let field,
              field.revision == exactEntry.revision
        else {
            return false
        }

        try #sql(
            """
            DELETE FROM preference_sync_recovery_journal
            WHERE id = \(bind: exactEntry.id)
              AND partition_id = \(bind: partitionID)
              AND scope_id = \(bind: exactEntry.scopeID)
              AND incarnation = \(bind: exactEntry.incarnation)
              AND field_name = \(bind: exactEntry.fieldName)
              AND revision = \(bind: exactEntry.revision)
            """
        ).execute(db)
        return true
    }

    private static let appearanceFields: Set = [
        "mode",
        "text",
        "link",
        "background",
        "brightness",
        "contrast",
        "saturation",
        "warmth",
        "imageDimming",
    ]

    private static let preferenceFields = appearanceFields.union([
        "activation",
        "useMyTheme",
        "theme",
    ])

    private static func isEligible(_ field: String, in scope: PreferenceScope) -> Bool {
        guard scope.kind != .device else {
            return false
        }

        let allowedFields = scope.kind == .theme ? appearanceFields : preferenceFields
        return allowedFields.contains(field)
    }

    private static func recoveryIntent(_ rawValue: String) throws -> PreferenceRecoveryIntent {
        guard let intent = PreferenceRecoveryIntent(rawValue: rawValue) else {
            throw PreferenceStoreError.invalidOperation
        }

        return intent
    }
}
