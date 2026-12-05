import Foundation
import PreferenceStore

enum SampleContractError: Error, Equatable {
    case resolver(String)
    case inconsistentRead
}

/// The host names the records its sample needs. One SQLite read transaction supplies their values and revision.
struct SampleSettings: Equatable, Sendable {
    let revision: Int
    let rows: [PreferenceSnapshot]

    static func read(database: URL, scopes: [PreferenceScope]) throws -> Self {
        let store = try PreferenceStore.open(at: database)
        let snapshot = try store.read(scopes: scopes)
        return Self(revision: snapshot.revision, rows: snapshot.rows)
    }

    func target(_ scope: PreferenceScope) -> PreferenceTarget? {
        rows.first { $0.scope == scope }.map { PreferenceTarget(scope: scope, expected: $0.incarnation) }
    }
}

struct SampleWrite: Sendable {
    let receipt: PreferenceSnapshot
    let settings: SampleSettings

    /// A replay can return an old receipt. A separate read supplies current values for the preview.
    static func apply(_ operation: PreferenceOperation, database: URL, scopes: [PreferenceScope]) throws -> Self {
        let committed = try PreferenceStore.open(at: database).apply(operation)
        return try Self(receipt: committed, settings: SampleSettings.read(database: database, scopes: scopes))
    }
}

struct SampleLink: Equatable {
    let color: String
    let source: PreferenceScope
}

extension OfflineSample {
    /// The shared resolver owns URL identity, including IDNA, encoded paths and suffix boundaries.
    func identity(kind: String, address: String) async throws -> PreferenceScope {
        try await decoded(["op": "identity", "kind": kind, "url": address], as: PreferenceScope.self)
    }

    /// The sample paints one color and names its owner. All inheritance runs in the packaged resolver.
    func link(address: String, saved: SampleSettings, draft: PreferenceEditor.Draft?) async throws -> SampleLink {
        struct Record: Encodable {
            var scope: PreferenceScope
            var fields: [String: PreferenceValue]
        }
        struct Saved: Encodable {
            var revision: Int
            var records: [Record]
        }
        struct Patch: Encodable {
            var scope: PreferenceScope
            var edits: [String: PreferenceValue]
        }
        struct Request: Encodable {
            let op = "resolve"
            var url: String
            var saved: Saved
            var draft: Patch?
        }
        struct Response: Decodable {
            struct Appearance: Decodable { var link: String }
            struct Sources: Decodable { var link: PreferenceScope }
            var revision: Int
            var appearance: Appearance
            var sources: Sources
        }

        let records = saved.rows.filter { $0.incarnation != nil }.map { Record(scope: $0.scope, fields: $0.fields) }
        let request = Request(
            url: address,
            saved: Saved(revision: saved.revision, records: records),
            draft: draft.map { Patch(scope: $0.target.scope, edits: ["link": $0.link]) }
        )
        let result = try await decoded(request, as: Response.self)
        guard result.revision == saved.revision else {
            throw SampleContractError.inconsistentRead
        }

        return SampleLink(color: result.appearance.link, source: result.sources.link)
    }

    private func decoded<T: Decodable>(_ request: some Encodable, as type: T.Type) async throws -> T {
        let output = try await evaluate(JSONEncoder().encode(request))
        let decoder = JSONDecoder()
        if let rejection = try? decoder.decode([String: String].self, from: output), let code = rejection["error"] {
            throw SampleContractError.resolver(code)
        }
        return try decoder.decode(type, from: output)
    }
}
