import Darwin
import Foundation

/// Version 1 encoded all retirements as revocation tombstones.
struct RevocationTombstone: Codable, Equatable, Sendable {
    let contextGeneration: UInt64
    let transactionID: String
}

/// Records a verified revocation before the ledger snapshot can be updated.
struct RevocationIntent: Codable, Equatable, Hashable, Sendable {
    let contextGeneration: UInt64
    let transactionID: String
}

enum EntitlementRetirementReason: String, Codable, Equatable, Sendable {
    /// A complete current-entitlement read omitted this transaction.
    case completeReadOmission

    /// StoreKit supplied a verified revocation for this transaction.
    case verifiedRevocation

    /// A version 1 tombstone did not record why the transaction was retired.
    case legacyUnknown
}

/// Records why one transaction no longer contributes access.
struct EntitlementRetirement: Codable, Equatable, Sendable {
    let contextGeneration: UInt64
    let transactionID: String
    let reason: EntitlementRetirementReason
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
    var schemaVersion = 2
    var revision: UInt64 = 0
    var contextGeneration: UInt64 = 0
    var latestCompletedAttemptGeneration: UInt64 = 0
    var lastReadWasComplete = false
    var entitlements: [StoredEntitlement] = []
    var retirements: [EntitlementRetirement] = []

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case revision
        case contextGeneration
        case latestCompletedAttemptGeneration
        case lastReadWasComplete
        case entitlements
        case tombstones
        case retirements
    }

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        guard decodedVersion == 1 || decodedVersion == 2 else {
            throw LedgerError.unsupportedSchema(decodedVersion)
        }

        schemaVersion = 2
        revision = try container.decodeIfPresent(UInt64.self, forKey: .revision) ?? 0
        contextGeneration = try container.decodeIfPresent(UInt64.self, forKey: .contextGeneration) ?? 0
        let decodedLatestAttempt = try container.decodeIfPresent(
            UInt64.self,
            forKey: .latestCompletedAttemptGeneration
        ) ?? 0
        // Version 1 generations were process-local and cannot order shared-file writers.
        latestCompletedAttemptGeneration = decodedVersion == 1 ? revision : decodedLatestAttempt
        guard latestCompletedAttemptGeneration <= revision else {
            throw LedgerError.invalidSnapshot
        }

        lastReadWasComplete = try container.decodeIfPresent(Bool.self, forKey: .lastReadWasComplete) ?? false
        entitlements = try container.decodeIfPresent([StoredEntitlement].self, forKey: .entitlements) ?? []

        if decodedVersion == 1 {
            retirements = try container.decodeIfPresent([RevocationTombstone].self, forKey: .tombstones)?.map {
                EntitlementRetirement(
                    contextGeneration: $0.contextGeneration,
                    transactionID: $0.transactionID,
                    reason: .legacyUnknown
                )
            } ?? []
        } else {
            retirements = try container.decodeIfPresent([EntitlementRetirement].self, forKey: .retirements) ?? []
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schemaVersion, forKey: .schemaVersion)
        try container.encode(revision, forKey: .revision)
        try container.encode(contextGeneration, forKey: .contextGeneration)
        try container.encode(latestCompletedAttemptGeneration, forKey: .latestCompletedAttemptGeneration)
        try container.encode(lastReadWasComplete, forKey: .lastReadWasComplete)
        try container.encode(entitlements, forKey: .entitlements)
        try container.encode(retirements, forKey: .retirements)
    }
}

/// Loads and publishes complete ledger snapshots through one cross-process transaction.
protocol LedgerSnapshotStore: Sendable {
    func load() throws -> PersistedLedgerSnapshot?

    /// Publishes an intent under the shared store lock, including for a retired generation.
    func publishRevocationIntent(_ intent: RevocationIntent) throws

    /// Returns the stored snapshot before and after one atomic mutation.
    func updateAtomically<Result>(
        _ update: (PersistedLedgerSnapshot?) throws -> (PersistedLedgerSnapshot, Result)
    ) throws -> (previous: PersistedLedgerSnapshot?, next: PersistedLedgerSnapshot, result: Result)
}

/// Persists snapshots and revocation intents under one lock for app and extension writers.
struct FileLedgerSnapshotStore: LedgerSnapshotStore {
    let url: URL

    init(url: URL) throws {
        guard url.isFileURL else {
            throw LedgerError.invalidSnapshot
        }

        self.url = url
    }

    func load() throws -> PersistedLedgerSnapshot? {
        try withFileLock(operation: LOCK_SH) {
            try applyingRevocationIntents(loadRevocationIntentsUnlocked(), to: loadUnlocked())
        }
    }

    func publishRevocationIntent(_ intent: RevocationIntent) throws {
        guard !intent.transactionID.isEmpty else {
            throw LedgerError.malformedEntitlement
        }

        try withFileLock(operation: LOCK_EX) {
            let current = try loadUnlocked()
            var intents = try loadRevocationIntentsUnlocked()
            _ = try applyingRevocationIntents(intents, to: current)
            let currentGeneration = current?.contextGeneration ?? 0
            guard intent.contextGeneration <= currentGeneration else {
                throw LedgerError.invalidSnapshot
            }
            guard !intents.contains(intent) else {
                return
            }

            intents.append(intent)
            try saveRevocationIntentsUnlocked(intents)
        }
    }

    func updateAtomically<Result>(
        _ update: (PersistedLedgerSnapshot?) throws -> (PersistedLedgerSnapshot, Result)
    ) throws -> (previous: PersistedLedgerSnapshot?, next: PersistedLedgerSnapshot, result: Result) {
        try withFileLock(operation: LOCK_EX) {
            let stored = try loadUnlocked()
            let intents = try loadRevocationIntentsUnlocked()
            let current = try applyingRevocationIntents(intents, to: stored)
            if let current, stored != current {
                try saveUnlocked(current)
            }
            if !intents.isEmpty {
                let durable = try loadUnlocked() ?? PersistedLedgerSnapshot()
                try clearCommittedRevocationIntents(intents, from: durable)
            }

            let (next, result) = try update(current)
            if current != next {
                try saveUnlocked(next)
            }
            return (previous: current, next: next, result: result)
        }
    }

    private func loadRevocationIntentsUnlocked() throws -> [RevocationIntent] {
        let journalURL = url.appendingPathExtension("revocations")
        guard FileManager.default.fileExists(atPath: journalURL.path) else {
            return []
        }

        let data = try Data(contentsOf: journalURL)
        let intents = try JSONDecoder().decode([RevocationIntent].self, from: data)
        guard intents.allSatisfy({ !$0.transactionID.isEmpty }) else {
            throw LedgerError.invalidSnapshot
        }

        return Array(Set(intents)).sorted(by: revocationIntentOrder)
    }

    private func saveRevocationIntentsUnlocked(_ intents: [RevocationIntent]) throws {
        let journalURL = url.appendingPathExtension("revocations")
        let orderedIntents = Array(Set(intents)).sorted(by: revocationIntentOrder)
        guard !orderedIntents.isEmpty else {
            if FileManager.default.fileExists(atPath: journalURL.path) {
                try FileManager.default.removeItem(at: journalURL)
            }
            return
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(orderedIntents).write(to: journalURL, options: .atomic)
    }

    private func clearCommittedRevocationIntents(
        _ intents: [RevocationIntent],
        from snapshot: PersistedLedgerSnapshot
    ) throws {
        let committed = Set(intents.filter { intent in
            snapshot.retirements.contains {
                $0.contextGeneration == intent.contextGeneration &&
                    $0.transactionID == intent.transactionID &&
                    $0.reason == .verifiedRevocation
            }
        })
        guard !committed.isEmpty else {
            return
        }

        try saveRevocationIntentsUnlocked(Set(intents).subtracting(committed).map { $0 })
    }

    private func loadUnlocked() throws -> PersistedLedgerSnapshot? {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return nil
        }

        let data = try Data(contentsOf: url)
        let snapshot = try JSONDecoder().decode(PersistedLedgerSnapshot.self, from: data)
        try validate(snapshot)
        return snapshot
    }

    private func saveUnlocked(_ snapshot: PersistedLedgerSnapshot) throws {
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

    private func withFileLock<Result>(operation: Int32, _ action: () throws -> Result) throws -> Result {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let lockURL = url.appendingPathExtension("lock")
        let descriptor = open(lockURL.path, O_CREAT | O_RDWR, mode_t(0o600))
        guard descriptor >= 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }

        defer { _ = close(descriptor) }

        while flock(descriptor, operation) != 0 {
            guard errno == EINTR else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        }
        defer { _ = flock(descriptor, LOCK_UN) }
        return try action()
    }

    private func validate(_ snapshot: PersistedLedgerSnapshot) throws {
        guard snapshot.schemaVersion == 2 else {
            throw LedgerError.unsupportedSchema(snapshot.schemaVersion)
        }
        guard snapshot.latestCompletedAttemptGeneration <= snapshot.revision else {
            throw LedgerError.invalidSnapshot
        }

        let keys = snapshot.entitlements.map {
            TransactionKey(
                contextGeneration: $0.contextGeneration,
                transactionID: $0.transaction.transactionID
            )
        }
        let retirementKeys = snapshot.retirements.map {
            TransactionKey(contextGeneration: $0.contextGeneration, transactionID: $0.transactionID)
        }
        guard Set(keys).count == keys.count,
              Set(retirementKeys).count == retirementKeys.count,
              snapshot.entitlements.allSatisfy({ $0.transaction.isWellFormed }),
              snapshot.retirements.allSatisfy({ !$0.transactionID.isEmpty }) else {
            throw LedgerError.invalidSnapshot
        }
    }

    private func revocationIntentOrder(_ lhs: RevocationIntent, _ rhs: RevocationIntent) -> Bool {
        if lhs.contextGeneration != rhs.contextGeneration {
            return lhs.contextGeneration < rhs.contextGeneration
        }
        return lhs.transactionID < rhs.transactionID
    }
}

/// Applies journaled revocations to an in-memory snapshot before a reader can trust its rows.
func applyingRevocationIntents(
    _ intents: [RevocationIntent],
    to stored: PersistedLedgerSnapshot?
) throws -> PersistedLedgerSnapshot? {
    guard !intents.isEmpty else {
        return stored
    }

    var snapshot = stored ?? PersistedLedgerSnapshot()
    var changed = false
    let orderedIntents = Set(intents).sorted { lhs, rhs in
        if lhs.contextGeneration != rhs.contextGeneration {
            return lhs.contextGeneration < rhs.contextGeneration
        }
        return lhs.transactionID < rhs.transactionID
    }

    for intent in orderedIntents {
        guard !intent.transactionID.isEmpty,
              intent.contextGeneration <= snapshot.contextGeneration else {
            throw LedgerError.invalidSnapshot
        }

        let hadEntitlement = snapshot.entitlements.contains {
            $0.contextGeneration == intent.contextGeneration &&
                $0.transaction.transactionID == intent.transactionID
        }
        let retirement = snapshot.retirements.first {
            $0.contextGeneration == intent.contextGeneration && $0.transactionID == intent.transactionID
        }
        guard hadEntitlement || retirement?.reason != .verifiedRevocation else {
            continue
        }

        snapshot.entitlements.removeAll {
            $0.contextGeneration == intent.contextGeneration &&
                $0.transaction.transactionID == intent.transactionID
        }
        snapshot.retirements.removeAll {
            $0.contextGeneration == intent.contextGeneration && $0.transactionID == intent.transactionID
        }
        snapshot.retirements.append(EntitlementRetirement(
            contextGeneration: intent.contextGeneration,
            transactionID: intent.transactionID,
            reason: .verifiedRevocation
        ))
        changed = true
    }

    guard changed else {
        return stored
    }
    guard snapshot.revision < UInt64.max else {
        throw LedgerError.revisionExhausted
    }

    snapshot.revision += 1
    return snapshot
}
