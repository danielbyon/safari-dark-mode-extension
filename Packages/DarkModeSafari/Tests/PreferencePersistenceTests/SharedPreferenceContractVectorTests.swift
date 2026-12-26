import Foundation
import SQLiteData
import StructuredQueries
import XCTest
@testable import PreferencePersistence

private struct SharedContractVectors: Decodable {
    let appearanceScopes: [PreferenceScope]
    let unicodeVersion: String
    let themeNames: [ThemeNameVector]
    let copyName: CopyNameVector
    let mutation: MutationVector
    let retirement: RetirementVector
}

private struct ThemeNameVector: Decodable {
    let input: String
    let normalized: String
    let comparisonKey: String
    let graphemeCount: Int
}

private struct CopyNameVector: Decodable {
    let source: String
    let occupied: [String]
    let expected: String
}

private struct MutationVector: Decodable {
    let operationID: String
    let baseRevision: Int
    let scope: PreferenceScope
    let expectedIncarnation: String?
    let edits: [String: PreferenceValue]
    let expectedRevision: Int
    let expectedIncarnationAfterCommit: String
    let expectedDigest: String
}

private struct RetirementVector: Decodable {
    let operationIDs: [String]
    let themes: [ThemeVector]
    let scope: PreferenceScope
    let fields: [String: PreferenceValue]
    let replacementChain: [String: String]
    let fallbackCases: [FallbackCase]
    let expected: RetirementExpectation
}

private struct FallbackCase: Decodable {
    let replacements: [String: String?]
    let expectedTheme: String
}

private struct ThemeVector: Decodable {
    let id: String
    let name: String
    let appearance: [String: PreferenceValue]
}

private struct RetirementExpectation: Decodable {
    let revision: Int
    let savedReference: String
    let resolvedTheme: String
    let link: String
    let brightness: Double
    let text: String
}

final class SharedPreferenceContractVectorTests: XCTestCase {
    func testNativeThemeNamesMatchTheSharedBrowserVectors() throws {
        let vectors = try loadVectors()
        XCTAssertEqual(vectors.unicodeVersion, "16.0.0")
        for vector in vectors.themeNames {
            XCTAssertEqual(ThemeName.normalized(vector.input), vector.normalized)
            XCTAssertEqual(ThemeName.comparisonKey(vector.input), vector.comparisonKey)
            XCTAssertEqual(ThemeName.graphemes(vector.input).count, vector.graphemeCount)
        }
        XCTAssertEqual(
            ThemeName.copyName(from: vectors.copyName.source, occupiedNames: vectors.copyName.occupied),
            vectors.copyName.expected
        )
    }

    func testProductionCatalogAndResolverMatchTheSharedRetirementVector() throws {
        let vectors = try loadVectors()
        let fixture = try DatabaseFixture()
        defer { try? fixture.remove() }
        let store = try fixture.openStore()
        var nextOperation = 0
        func operationID() -> String {
            defer { nextOperation += 1 }
            return vectors.retirement.operationIDs[nextOperation]
        }

        for theme in vectors.retirement.themes {
            let revision = try store.read(.global).revision
            _ = try store.apply(ThemeCatalogOperation(
                operationID: operationID(),
                baseRevision: revision,
                themeID: theme.id,
                expectedIncarnation: nil,
                action: .create(name: theme.name, appearance: theme.appearance)
            ))
        }

        let observed = try store.read(vectors.retirement.scope)
        let saved = try store.apply(PreferenceOperation(
            operationID: operationID(),
            baseRevision: observed.revision,
            target: PreferenceTarget(scope: vectors.retirement.scope, expected: observed.incarnation),
            action: .edit,
            edits: vectors.retirement.fields
        ))

        let firstTheme = vectors.retirement.themes[0]
        let firstScope = try PreferenceScope(kind: .theme, themeID: firstTheme.id)
        let firstState = try store.read(firstScope)
        let firstReplacement = try XCTUnwrap(vectors.retirement.replacementChain[firstTheme.id])
        _ = try store.apply(ThemeCatalogOperation(
            operationID: operationID(),
            baseRevision: saved.revision,
            themeID: firstTheme.id,
            expectedIncarnation: firstState.incarnation,
            action: .delete(replacement: .replace(with: firstReplacement))
        ))

        let secondTheme = vectors.retirement.themes[1]
        let secondScope = try PreferenceScope(kind: .theme, themeID: secondTheme.id)
        let secondState = try store.read(secondScope)
        let secondReplacement = try XCTUnwrap(vectors.retirement.replacementChain[secondTheme.id])
        _ = try store.apply(ThemeCatalogOperation(
            operationID: operationID(),
            baseRevision: store.read(.global).revision,
            themeID: secondTheme.id,
            expectedIncarnation: secondState.incarnation,
            action: .delete(replacement: .replace(with: secondReplacement))
        ))

        let actual = try store.read(vectors.retirement.scope)
        XCTAssertEqual(actual.revision, vectors.retirement.expected.revision)
        XCTAssertEqual(actual.fields["theme"], .string(vectors.retirement.expected.savedReference))
        XCTAssertEqual(actual.fields["link"], .string(vectors.retirement.expected.link))
        XCTAssertEqual(actual.fields["brightness"], .number(vectors.retirement.expected.brightness))
        XCTAssertEqual(
            try store.resolveThemeReference(vectors.retirement.expected.savedReference),
            vectors.retirement.expected.resolvedTheme
        )
        let projection = try store.database.read { db in
            try PreferenceStore.projection(vectors.appearanceScopes, in: db)
        }
        XCTAssertEqual(projection.revision, vectors.retirement.expected.revision)
        XCTAssertEqual(projection.themes.map(\.state), ["replace", "replace", "present"])
        XCTAssertEqual(projection.themes.last?.fields?["text"], .string("linen"))
        XCTAssertEqual(try store.readThemeCatalog().revision, vectors.retirement.expected.revision)

        for fallback in vectors.retirement.fallbackCases {
            try store.database.write { db in
                for (retiredID, replacementID) in fallback.replacements {
                    try db.execute(
                        sql: """
                        UPDATE preference_theme_catalog
                        SET replacement_id = ?, inherits_theme = ?
                        WHERE theme_id COLLATE BINARY = ?
                        """,
                        arguments: [replacementID, replacementID == nil, retiredID]
                    )
                }
            }
            XCTAssertNil(try store.resolveThemeReference(vectors.retirement.expected.savedReference))
            XCTAssertEqual(
                try store.read(vectors.retirement.scope).fields["theme"],
                .string(vectors.retirement.expected.savedReference)
            )
            XCTAssertEqual(fallback.expectedTheme, "graphite")
        }
    }

    func testProductionMutationServiceMatchesTheSharedBrowserPatchVector() throws {
        let vectors = try loadVectors()
        let fixture = try DatabaseFixture()
        defer { try? fixture.remove() }
        let store = try fixture.openStore()
        let operation = PreferenceOperation(
            operationID: vectors.mutation.operationID,
            baseRevision: vectors.mutation.baseRevision,
            target: PreferenceTarget(scope: vectors.mutation.scope, expected: vectors.mutation.expectedIncarnation),
            action: .edit,
            edits: vectors.mutation.edits
        )

        let result = try store.apply(operation)
        let identity = try scopeStorageID(vectors.mutation.scope)
        let digest = try store.database.read { db in
            try #sql(
                "SELECT request_digest FROM preference_mutation_receipts WHERE id = \(bind: vectors.mutation.operationID)",
                as: String.self
            ).fetchOne(db)
        }

        XCTAssertEqual(result.revision, vectors.mutation.expectedRevision)
        XCTAssertEqual(result.incarnation, vectors.mutation.expectedIncarnationAfterCommit)
        XCTAssertEqual(result.fields, vectors.mutation.edits)
        XCTAssertEqual(digest, vectors.mutation.expectedDigest)
        XCTAssertEqual(identity.json, try String(decoding: canonicalJSON(vectors.mutation.scope), as: UTF8.self))
    }

    private func loadVectors() throws -> SharedContractVectors {
        let url = try XCTUnwrap(
            Bundle.module.url(
                forResource: "preference-contract-vectors",
                withExtension: "json",
                subdirectory: "Fixtures"
            )
        )
        return try JSONDecoder().decode(SharedContractVectors.self, from: Data(contentsOf: url))
    }
}
