import Darwin
import Foundation
import PreferenceStore
import SQLite3

/// The parent releases a writer through stdin after it observes the matching byte on stderr.
private func waitForRelease(_ event: UInt8) {
    var marker = event
    var release: UInt8 = 0
    guard Darwin.write(STDERR_FILENO, &marker, 1) == 1,
          Darwin.read(STDIN_FILENO, &release, 1) == 1, release == 10 else {
        _exit(73)
    }
}

private func write(
    _ operation: PreferenceOperation,
    to store: PreferenceStore,
    mode: String?
) throws -> PreferenceSnapshot {
    switch mode {
    case nil:
        return try store.apply(operation)
    case "--exit-after-commit":
        _ = try store.apply(operation)
        _exit(72)
    case "--exit-before-commit",
         "--hold-before-commit":
        // A statement trace runs before COMMIT executes. The record, revision and receipt have all been written.
        var shouldExit = mode == "--exit-before-commit"
        return try withUnsafeMutablePointer(to: &shouldExit) { flag in
            sqlite3_trace_v2(store.sqliteHandle, UInt32(SQLITE_TRACE_STMT), { _, context, statement, _ in
                guard let statement, let sql = sqlite3_sql(OpaquePointer(statement)),
                      String(cString: sql) == "COMMIT" else {
                    return 0
                }

                if context?.load(as: Bool.self) == true {
                    _exit(71)
                }
                waitForRelease(72) // H, holding the write transaction.
                return 0
            }, flag)
            defer { sqlite3_trace_v2(store.sqliteHandle, 0, nil, nil) }
            return try store.apply(operation)
        }
    case "--observe-contention":
        sqlite3_busy_handler(store.sqliteHandle, { _, attempts in
            guard attempts == 0 else {
                return 0
            }

            waitForRelease(66) // B, SQLite found another writer holding the lock.
            return 1
        }, nil)
        defer { sqlite3_busy_handler(store.sqliteHandle, nil, nil) }
        return try store.apply(operation)
    default:
        throw PreferenceStoreError.invalidOperation
    }
}

// One invocation represents one independent native writer. Only a committed receipt goes to stdout.
do {
    let args = CommandLine.arguments
    guard (2 ... 4).contains(args.count), let line = readLine() else {
        throw PreferenceStoreError.invalidOperation
    }

    var verified: Set<PreferenceScope> = []
    let mode = args.count == 3 ? args[2] : nil
    let operation = try JSONDecoder().decode(PreferenceOperation.self, from: Data(line.utf8))
    if args.count == 4 {
        // The trusted harness supplies the shared resolver's verdict separately from the operation on stdin.
        guard args[2] == "--verified-domain" else {
            throw PreferenceStoreError.invalidOperation
        }

        let domain = try JSONDecoder().decode(PreferenceScope.self, from: Data(args[3].utf8))
        guard domain.kind == .domain else {
            throw PreferenceStoreError.invalidScope
        }

        verified.insert(domain)
    }

    let store = try PreferenceStore.open(at: URL(fileURLWithPath: args[1]), verifiedDomains: verified)
    let receipt = try write(operation, to: store, mode: mode)
    try FileHandle.standardOutput.write(contentsOf: JSONEncoder().encode(receipt) + Data([10]))
} catch {
    let code = (error as? PreferenceStoreError)?.code ?? "invalidRequest"
    let diagnostic = try JSONEncoder().encode(["code": code])
    try FileHandle.standardError.write(contentsOf: diagnostic + Data([10]))
    exit(1)
}
