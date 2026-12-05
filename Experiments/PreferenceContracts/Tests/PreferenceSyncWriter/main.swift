import Darwin
import Foundation
import PreferenceStore
import SQLite3

private struct SyncWriterRequest: Codable {
    let identity: PreferenceSyncStudyIdentity
    let operations: [PreferenceOperation]
    let checkpoint: PreferenceSyncStudyCheckpoint?
    let deletion: PreferenceSyncStudyDeletionRecord?
}

private func execute(_ request: SyncWriterRequest, using store: PreferenceStore, mode: String) throws {
    let adapter = PreferenceSyncPersistenceAdapter(store: store)
    try adapter.setParticipation(PreferenceSyncStudyParticipation(
        status: .enabled,
        identity: request.identity,
        pendingAccountID: nil,
        generation: request.identity.generation
    ))

    let transaction: () throws -> Void = {
        switch mode {
        case "--sync-local-exit-before-commit",
             "--sync-local-exit-after-commit":
            guard request.operations.count == 1, request.checkpoint == nil, request.deletion == nil else {
                throw PreferenceStoreError.invalidOperation
            }

            _ = try adapter.applyLocal(request.operations[0])
        case "--sync-remote-exit-before-commit",
             "--sync-remote-exit-after-commit":
            guard let checkpoint = request.checkpoint, request.deletion == nil else {
                throw PreferenceStoreError.invalidOperation
            }

            _ = try adapter.applyRemote(request.operations, checkpoint: checkpoint)
        case "--sync-deletion-exit-before-commit",
             "--sync-deletion-exit-after-commit":
            guard let deletion = request.deletion,
                  request.operations.isEmpty,
                  request.checkpoint == nil else {
                throw PreferenceStoreError.invalidOperation
            }

            try adapter.recordDeletion(deletion)
        default:
            throw PreferenceStoreError.invalidOperation
        }
    }

    if mode.hasSuffix("exit-before-commit") {
        var exitAtCommit = true
        try withUnsafeMutablePointer(to: &exitAtCommit) { flag in
            sqlite3_trace_v2(store.sqliteHandle, UInt32(SQLITE_TRACE_STMT), { _, context, statement, _ in
                guard let statement, let sql = sqlite3_sql(OpaquePointer(statement)),
                      String(cString: sql) == "COMMIT" else {
                    return 0
                }

                if context?.load(as: Bool.self) == true {
                    _exit(71)
                }
                return 0
            }, flag)
            defer { sqlite3_trace_v2(store.sqliteHandle, 0, nil, nil) }
            try transaction()
            throw PreferenceStoreError.invalidOperation
        }
        return
    }

    try transaction()
    _exit(72)
}

do {
    let arguments = CommandLine.arguments
    guard arguments.count == 3,
          arguments[2].hasPrefix("--sync-"),
          let line = readLine() else {
        throw PreferenceStoreError.invalidOperation
    }

    let request = try JSONDecoder().decode(SyncWriterRequest.self, from: Data(line.utf8))
    let store = try PreferenceStore.open(at: URL(fileURLWithPath: arguments[1]))
    try execute(request, using: store, mode: arguments[2])
} catch {
    let code = (error as? PreferenceStoreError)?.code ?? "invalidRequest"
    let diagnostic = try JSONEncoder().encode(["code": code])
    try FileHandle.standardError.write(contentsOf: diagnostic + Data([10]))
    exit(1)
}
