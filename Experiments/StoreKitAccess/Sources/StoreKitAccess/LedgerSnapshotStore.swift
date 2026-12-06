import Foundation

struct RevocationTombstone: Codable, Equatable, Sendable {
    let contextGeneration: UInt64
    let transactionID: String
}

struct StoredEntitlement: Codable, Equatable, Sendable {
    let contextGeneration: UInt64
    let transaction: VerifiedEntitlement
    let mutationRevision: UInt64
    /// Identifies the refresh read that supplied this row; nil means a verified transaction update.
    let readAttemptGeneration: UInt64?

    /// A read may supersede this row if it predates the read or came from an older read.
    func canBeSuperseded(by ticket: RefreshTicket) -> Bool {
        mutationRevision <= ticket.baselineRevision ||
            (readAttemptGeneration.map { $0 < ticket.attemptGeneration } ?? false)
    }
}

struct PersistedLedgerSnapshot: Codable, Equatable, Sendable {
    var schemaVersion = 1
    var revision: UInt64 = 0
    var contextGeneration: UInt64 = 0
    var latestCompletedAttemptGeneration: UInt64 = 0
    var lastReadWasComplete = false
    var entitlements: [StoredEntitlement] = []
    var tombstones: [RevocationTombstone] = []
}

/// Loads and publishes one complete ledger state at a time.
protocol LedgerSnapshotStore: Sendable {
    func load() throws -> PersistedLedgerSnapshot?
    func saveAtomically(_ snapshot: PersistedLedgerSnapshot) throws
}

/// Persists the revision, evidence, and revocation tombstones in one atomic file replacement.
struct FileLedgerSnapshotStore: LedgerSnapshotStore {
    let url: URL

    init(url: URL) throws {
        guard url.isFileURL else {
            throw LedgerError.invalidSnapshot
        }

        self.url = url
    }

    func load() throws -> PersistedLedgerSnapshot? {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return nil
        }

        let data = try Data(contentsOf: url)
        let snapshot = try JSONDecoder().decode(PersistedLedgerSnapshot.self, from: data)
        try validate(snapshot)
        return snapshot
    }

    func saveAtomically(_ snapshot: PersistedLedgerSnapshot) throws {
        try validate(snapshot)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(snapshot)
        try data.write(to: url, options: .atomic)
    }

    private func validate(_ snapshot: PersistedLedgerSnapshot) throws {
        guard snapshot.schemaVersion == 1 else {
            throw LedgerError.unsupportedSchema(snapshot.schemaVersion)
        }

        let keys = snapshot.entitlements.map {
            TransactionKey(
                contextGeneration: $0.contextGeneration,
                transactionID: $0.transaction.transactionID
            )
        }
        guard Set(keys).count == keys.count,
              snapshot.entitlements.allSatisfy({ $0.transaction.isWellFormed }),
              snapshot.tombstones.allSatisfy({ !$0.transactionID.isEmpty }) else {
            throw LedgerError.invalidSnapshot
        }
    }
}
