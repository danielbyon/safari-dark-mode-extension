import Foundation
import SQLite3

/// Checks the legacy tables and records before a migration adds field revisions and retry receipts.
enum VersionOnePreferences {
    private static let malformed = PreferenceStoreError.database(
        SQLITE_CORRUPT,
        "Malformed version-one preference store"
    )

    static func validate(in db: SQLiteDatabase) throws {
        try requireColumns(["id": "INTEGER", "revision": "INTEGER"], table: "store_revision", primaryKey: "id", db: db)
        try requireColumns(
            ["scope": "TEXT", "incarnation": "TEXT", "guard_revision": "INTEGER", "fields": "TEXT"],
            table: "preferences",
            primaryKey: "scope",
            db: db
        )
        guard try db.integer("SELECT count(*) FROM store_revision") == 1,
              let revision = try db.first(
                  "SELECT revision FROM store_revision WHERE id=1 AND typeof(revision)='integer'",
                  [],
                  { Int(sqlite3_column_int64($0, 0)) }
              ),
              (0 ..< 9_007_199_254_740_991).contains(revision) else {
            throw malformed
        }

        try db.forEachRow("SELECT scope, incarnation, guard_revision, fields FROM preferences") { row in
            try validateRecord(row, revision: revision)
        }
    }

    private static func requireColumns(
        _ columns: [String: String],
        table: String,
        primaryKey: String,
        db: SQLiteDatabase
    ) throws {
        var remaining = columns
        try db
            .forEachRow(#"SELECT name, upper(type), pk, "notnull" FROM pragma_table_info(?)"#, [.text(table)]) { row in
                guard let name = storedText(row, 0), let type = storedText(row, 1),
                      remaining.removeValue(forKey: name) == type,
                      sqlite3_column_int(row, 2) == (name == primaryKey ? 1 : 0) else {
                    throw malformed
                }

                if name != primaryKey {
                    let required = sqlite3_column_int(row, 3) != 0
                    guard required == (name != "incarnation") else {
                        throw malformed
                    }
                }
            }
        guard remaining.isEmpty else {
            throw malformed
        }

        try requireBinaryKey(primaryKey, table: table, db: db)
    }

    /// The legacy tables enforce uniqueness on their exact primary key. An expression such as
    /// lower(scope) can merge two paths even when SQLite reports a binary collation for the index.
    private static func requireBinaryKey(_ column: String, table: String, db: SQLiteDatabase) throws {
        var collation: UnsafePointer<CChar>?
        let status = sqlite3_table_column_metadata(db.handle, "main", table, column, nil, &collation, nil, nil, nil)
        guard status == SQLITE_OK, let collation, sqlite3_stricmp(collation, "BINARY") == 0 else {
            throw malformed
        }

        let unsupportedKey = try db.first("""
        SELECT 1 FROM pragma_index_list(?) AS idx
        CROSS JOIN pragma_index_xinfo(idx.name) AS term
        WHERE idx."unique"=1 AND term."key"=1
          AND (term.name IS NOT ? OR upper(term.coll) IS NOT 'BINARY')
        LIMIT 1
        """, [.text(table), .text(column)]) { _ in true }
        if unsupportedKey == true {
            throw malformed
        }
    }

    private static func validateRecord(_ row: OpaquePointer, revision: Int) throws {
        let incarnation = storedText(row, 1)
        guard let key = storedText(row, 0), let values = storedText(row, 3),
              incarnation != nil || sqlite3_column_type(row, 1) == SQLITE_NULL,
              sqlite3_column_type(row, 2) == SQLITE_INTEGER,
              (0 ... revision).contains(Int(sqlite3_column_int64(row, 2))) else {
            throw malformed
        }

        let decoder = JSONDecoder()
        guard let scope = try? decoder.decode(PreferenceScope.self, from: Data(key.utf8)),
              try canonicalJSON(scope).utf8.elementsEqual(key.utf8),
              let fields = try? decoder.decode([String: PreferenceValue].self, from: Data(values.utf8)),
              scope.acceptsStoredRecord(incarnation: incarnation, fields: fields)
        else {
            throw malformed
        }
    }
}
