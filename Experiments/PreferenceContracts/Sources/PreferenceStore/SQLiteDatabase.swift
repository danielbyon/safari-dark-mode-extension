import Foundation
import SQLite3

/// An admitted operation keeps its state-dependent outcome across retries. Malformed inputs never receive a receipt.
public enum PreferenceStoreError: Error, Equatable, Sendable, Codable {
    /// The supplied components do not describe a canonical scope of the requested kind.
    case invalidScope
    /// The trusted resolver supplied no verdict for this exact domain key.
    case unverifiedDomain
    /// The request has an invalid identifier, field type, field owner or action payload.
    case invalidOperation
    /// The editor claims a base revision that the store has yet to reach.
    case futureRevision
    /// The target's existence or incarnation changed since the editor observed it.
    case targetChanged
    /// A receipt already binds this UUID to a different operation.
    case operationIDReused
    /// A requested display name is already used by another active custom theme.
    case duplicateThemeName
    /// A deleted custom-theme identity cannot be reused.
    case themeRetired
    /// Another connection held the SQLite lock through the busy timeout.
    case databaseLocked
    /// These fields changed after the operation's base revision.
    case staleFields([String])
    /// The store cannot interpret the operation's wire version.
    case unsupportedVersion(Int)
    /// Opening or using this database would require an unknown schema.
    case unsupportedSchema(Int)
    /// A SQLite result code and the diagnostic for the failed storage operation.
    case database(Int32, String)

    /// The stable error name emitted by the writer on stderr.
    package var code: String {
        switch self {
        case .invalidScope:
            "invalidScope"
        case .unverifiedDomain:
            "unverifiedDomain"
        case .invalidOperation:
            "invalidOperation"
        case .futureRevision:
            "futureRevision"
        case .targetChanged:
            "targetChanged"
        case .operationIDReused:
            "operationIDReused"
        case .duplicateThemeName:
            "duplicateThemeName"
        case .themeRetired:
            "themeRetired"
        case .databaseLocked:
            "databaseLocked"
        case .staleFields:
            "staleFields"
        case .unsupportedVersion:
            "unsupportedVersion"
        case .unsupportedSchema:
            "unsupportedSchema"
        case .database:
            "database"
        }
    }
}

/// Bound text keeps JSON and scope keys out of SQL. SQLite owns a copy until the statement is finalized.
enum Binding {
    case text(String)
    case integer(Int)
    case null
}

/// Reads the full UTF-8 value so embedded NUL bytes remain visible to the caller.
func storedText(_ row: OpaquePointer, _ column: Int32) -> String? {
    guard sqlite3_column_type(row, column) == SQLITE_TEXT, let bytes = sqlite3_column_text(row, column) else {
        return nil
    }

    return String(
        bytes: UnsafeBufferPointer(start: bytes, count: Int(sqlite3_column_bytes(row, column))),
        encoding: .utf8
    )
}

final class SQLiteDatabase {
    let handle: OpaquePointer

    init(at url: URL, flags: Int32) throws {
        var opened: OpaquePointer?
        let status = sqlite3_open_v2(url.path, &opened, flags, nil)
        guard status == SQLITE_OK, let opened else {
            let message = String(cString: sqlite3_errmsg(opened))
            sqlite3_close(opened)
            throw PreferenceStoreError.database(status, message)
        }

        handle = opened
        sqlite3_busy_timeout(handle, 500)
    }

    deinit { sqlite3_close(handle) }

    func execute(_ sql: String, _ bindings: [Binding] = []) throws {
        try withStatement(sql, bindings) { statement in
            try check(sqlite3_step(statement), expecting: SQLITE_DONE)
        }
    }

    func first<T>(_ sql: String, _ bindings: [Binding] = [], _ read: (OpaquePointer) throws -> T) throws -> T? {
        try withStatement(sql, bindings) { statement in
            let status = sqlite3_step(statement)
            if status == SQLITE_DONE {
                return nil
            }
            try check(status, expecting: SQLITE_ROW)
            return try read(statement)
        }
    }

    func integer(_ sql: String) throws -> Int {
        guard let result = try first(sql, [], { Int(sqlite3_column_int64($0, 0)) }) else {
            throw PreferenceStoreError.database(SQLITE_CORRUPT, "Missing preference store metadata")
        }

        return result
    }

    /// Visits each row while the caller's transaction holds its snapshot.
    func forEachRow(_ sql: String, _ bindings: [Binding] = [], _ visit: (OpaquePointer) throws -> Void) throws {
        try withStatement(sql, bindings) { statement in
            var status = sqlite3_step(statement)
            while status == SQLITE_ROW {
                try visit(statement)
                status = sqlite3_step(statement)
            }
            try check(status, expecting: SQLITE_DONE)
        }
    }

    func transaction<T>(writing: Bool, _ work: () throws -> T) throws -> T {
        try execute(writing ? "BEGIN IMMEDIATE" : "BEGIN")
        do {
            let result = try work()
            try execute("COMMIT")
            return result
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    private func withStatement<T>(
        _ sql: String,
        _ bindings: [Binding],
        _ body: (OpaquePointer) throws -> T
    ) throws -> T {
        var prepared: OpaquePointer?
        let status = sqlite3_prepare_v2(handle, sql, -1, &prepared, nil)
        defer { sqlite3_finalize(prepared) }
        try check(status, expecting: SQLITE_OK)
        guard let prepared else {
            throw PreferenceStoreError.database(SQLITE_ERROR, "Empty preference query")
        }

        for (index, binding) in bindings.enumerated() {
            let position = Int32(index + 1)
            let bound: Int32
            switch binding {
            case let .text(value):
                bound = sqlite3_bind_text(
                    prepared,
                    position,
                    value,
                    Int32(value.utf8.count),
                    unsafeBitCast(-1, to: sqlite3_destructor_type.self)
                )
            case let .integer(value):
                bound = sqlite3_bind_int64(prepared, position, Int64(value))
            case .null:
                bound = sqlite3_bind_null(prepared, position)
            }
            try check(bound, expecting: SQLITE_OK)
        }
        return try body(prepared)
    }

    private func check(_ status: Int32, expecting expected: Int32) throws {
        guard status != expected else {
            return
        }

        if status & 0xff == SQLITE_BUSY || status & 0xff == SQLITE_LOCKED {
            throw PreferenceStoreError.databaseLocked
        }
        throw PreferenceStoreError.database(status, String(cString: sqlite3_errmsg(handle)))
    }
}
