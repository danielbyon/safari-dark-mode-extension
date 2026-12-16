import Foundation
import SQLiteData
import StructuredQueries

@Table("preference_scopes")
struct PreferenceScopeRecord: Identifiable, Hashable {
    let id: String
    @Column("scope_json")
    var scopeJSON: String?
    var kind: String
    var incarnation: String?
    var revision: Int
    @Column("is_deleted")
    var isDeleted: Bool
}

@Table("preference_field_revisions")
struct PreferenceFieldRevisionRecord: Identifiable, Hashable {
    let id: String
    @Column("scope_id")
    var scopeID: String
    var incarnation: String
    var name: String
    @Column("value_json")
    var valueJSON: String?
    var revision: Int
}

@Table("preference_store_revisions")
struct PreferenceStoreRevisionRecord: Identifiable, Hashable {
    let id: Int
    var revision: Int
}

@Table("preference_mutation_receipts")
struct PreferenceMutationReceiptRecord: Identifiable, Hashable {
    let id: String
    @Column("operation_kind")
    var operationKind: String
    @Column("request_digest")
    var requestDigest: String
    @Column("result_json")
    var resultJSON: String?
    @Column("error_json")
    var errorJSON: String?
}

@Table("preference_theme_catalog")
struct PreferenceThemeCatalogRecord: Identifiable, Hashable {
    let id: String
    @Column("theme_id")
    var themeID: String
    @Column("requested_name")
    var requestedName: String
    @Column("comparison_key")
    var comparisonKey: String
    var incarnation: String?
    @Column("is_deleted")
    var isDeleted: Bool
    @Column("replacement_id")
    var replacementID: String?
    @Column("inherits_theme")
    var inheritsTheme: Bool
    var revision: Int
}

@Table("preference_sync_recovery_journal")
struct PreferenceSyncRecoveryEntryRecord: Identifiable, Hashable {
    let id: String
    @Column("partition_id")
    var partitionID: String
    @Column("scope_id")
    var scopeID: String
    var incarnation: String
    @Column("field_name")
    var fieldName: String
    var revision: Int
    var intent: String
}

enum PreferenceSchema {
    static func migrate(_ database: any DatabaseWriter, enableRecoveryJournal: Bool = false) throws {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("preference-persistence-v1") { db in
            try #sql(
                """
                CREATE TABLE preference_store_revisions (
                    id INTEGER PRIMARY KEY CHECK (id = 1),
                    revision INTEGER NOT NULL CHECK (revision >= 0)
                ) STRICT
                """
            ).execute(db)
            try #sql(
                """
                CREATE TABLE preference_scopes (
                    id TEXT PRIMARY KEY COLLATE BINARY NOT NULL,
                    scope_json TEXT COLLATE BINARY,
                    kind TEXT NOT NULL,
                    incarnation TEXT,
                    revision INTEGER NOT NULL CHECK (revision >= 0),
                    is_deleted INTEGER NOT NULL CHECK (is_deleted IN (0, 1))
                ) STRICT
                """
            ).execute(db)
            try #sql(
                """
                CREATE TABLE preference_field_revisions (
                    id TEXT PRIMARY KEY COLLATE BINARY NOT NULL,
                    scope_id TEXT NOT NULL COLLATE BINARY,
                    incarnation TEXT NOT NULL COLLATE BINARY,
                    name TEXT NOT NULL COLLATE BINARY,
                    value_json TEXT,
                    revision INTEGER NOT NULL CHECK (revision >= 0)
                ) STRICT
                """
            ).execute(db)
            try #sql(
                """
                CREATE INDEX preference_field_scope_lookup
                ON preference_field_revisions(scope_id COLLATE BINARY, incarnation COLLATE BINARY)
                """
            ).execute(db)
            try #sql(
                """
                CREATE TABLE preference_mutation_receipts (
                    id TEXT PRIMARY KEY COLLATE BINARY NOT NULL,
                    operation_kind TEXT NOT NULL CHECK (operation_kind IN ('preference', 'catalog')),
                    request_digest TEXT NOT NULL COLLATE BINARY,
                    result_json TEXT,
                    error_json TEXT,
                    CHECK ((result_json IS NULL) != (error_json IS NULL))
                ) STRICT
                """
            ).execute(db)
            try #sql(
                """
                CREATE TABLE preference_theme_catalog (
                    id TEXT PRIMARY KEY COLLATE BINARY NOT NULL,
                    theme_id TEXT NOT NULL COLLATE BINARY,
                    requested_name TEXT NOT NULL,
                    comparison_key TEXT NOT NULL COLLATE BINARY,
                    incarnation TEXT,
                    is_deleted INTEGER NOT NULL CHECK (is_deleted IN (0, 1)),
                    replacement_id TEXT COLLATE BINARY,
                    inherits_theme INTEGER NOT NULL CHECK (inherits_theme IN (0, 1)),
                    revision INTEGER NOT NULL CHECK (revision >= 0)
                ) STRICT
                """
            ).execute(db)
            try #sql("INSERT INTO preference_store_revisions (id, revision) VALUES (1, 0)").execute(db)
            for scope in [PreferenceScope.global, .device] {
                let data = try canonicalJSON(scope)
                let scopeJSON = String(decoding: data, as: UTF8.self)
                let id = sha256(data)
                try PreferenceScopeRecord.insert {
                    PreferenceScopeRecord(
                        id: id,
                        scopeJSON: scopeJSON,
                        kind: scope.kind.rawValue,
                        incarnation: scope.kind.rawValue,
                        revision: 0,
                        isDeleted: false
                    )
                }
                .execute(db)
            }
        }
        if enableRecoveryJournal {
            migrator.registerMigration("preference-persistence-v2-recovery-journal") { db in
                try #sql(
                    """
                    CREATE TABLE preference_sync_recovery_journal (
                        id TEXT PRIMARY KEY COLLATE BINARY NOT NULL,
                        partition_id TEXT NOT NULL COLLATE BINARY CHECK (length(partition_id) > 0),
                        scope_id TEXT NOT NULL COLLATE BINARY,
                        incarnation TEXT NOT NULL COLLATE BINARY,
                        field_name TEXT NOT NULL COLLATE BINARY,
                        revision INTEGER NOT NULL CHECK (revision >= 0),
                        intent TEXT NOT NULL CHECK (intent IN ('set', 'clear')),
                        UNIQUE (partition_id, scope_id, incarnation, field_name)
                    ) STRICT
                    """
                ).execute(db)
                try #sql(
                    """
                    CREATE INDEX preference_sync_recovery_partition
                    ON preference_sync_recovery_journal(partition_id COLLATE BINARY, scope_id COLLATE BINARY)
                    """
                ).execute(db)
            }
        }
        try migrator.migrate(database)
    }
}

func scopeStorageID(_ scope: PreferenceScope) throws -> (id: String, json: String) {
    let data = try canonicalJSON(scope)
    return (sha256(data), String(decoding: data, as: UTF8.self))
}

func fieldStorageID(scopeID: String, incarnation: String, name: String) -> String {
    sha256(Data((scopeID + "\0" + incarnation + "\0" + name).utf8))
}
