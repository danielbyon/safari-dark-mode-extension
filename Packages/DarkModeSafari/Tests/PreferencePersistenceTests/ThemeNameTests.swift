import Foundation
import XCTest
@testable import PreferencePersistence

final class ThemeNameTests: XCTestCase {
    func testPinnedUnicode16GraphemeBoundaryAndFullConformanceData() throws {
        let newerCombiningMark = "a\u{1ACF}b"
        XCTAssertEqual(ThemeName.graphemes(newerCombiningMark).count, 3)
        XCTAssertNil(ThemeName.normalized(newerCombiningMark.repeating(22)))

        let fixtureURL = try XCTUnwrap(
            Bundle.module.url(forResource: "GraphemeBreakTest-16", withExtension: "txt", subdirectory: "Fixtures")
        )
        let fixture = try String(contentsOf: fixtureURL, encoding: .utf8)
        for (lineNumber, rawLine) in fixture.split(separator: "\n").enumerated() {
            let content = rawLine.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
            let tokens = content.split(whereSeparator: \.isWhitespace)
            guard !tokens.isEmpty else {
                continue
            }

            var expectedClusters: [String] = []
            var current: [Unicode.Scalar] = []
            for token in tokens {
                if token == "÷" {
                    if !current.isEmpty {
                        expectedClusters.append(String(String.UnicodeScalarView(current)))
                        current.removeAll(keepingCapacity: true)
                    }
                } else if token != "×" {
                    let codePoint = try XCTUnwrap(UInt32(token, radix: 16))
                    try current.append(XCTUnwrap(Unicode.Scalar(codePoint)))
                }
            }
            if !current.isEmpty {
                expectedClusters.append(String(String.UnicodeScalarView(current)))
            }
            XCTAssertEqual(
                ThemeName.graphemes(expectedClusters.joined()),
                expectedClusters,
                "Unicode 16 test line \(lineNumber + 1)"
            )
        }
    }

    func testProductionNamesMatchUnicode16NormalizationAndCaseFoldRules() {
        XCTAssertEqual(ThemeName.normalized("\u{00A0} Cafe\u{0301} \u{2003}"), "Café")
        XCTAssertNil(ThemeName.normalized("bad\u{0000}name"))
        XCTAssertEqual(ThemeName.comparisonKey("Straße"), ThemeName.comparisonKey("STRASSE"))
        XCTAssertEqual(ThemeName.comparisonKey("Σ"), ThemeName.comparisonKey("ς"))
        XCTAssertNotEqual(ThemeName.comparisonKey("i"), ThemeName.comparisonKey("ı"))
        XCTAssertEqual(ThemeName.copyName(from: "Ocean", occupiedNames: ["Ocean Copy"]), "Ocean Copy 2")
    }

    func testActiveNameCollisionProjectionUsesStableUTF8IDOrdering() {
        let names = ThemeName.effectiveDisplayNames([
            (id: "zeta-live", requestedName: "STRASSE"),
            (id: "alpha-live", requestedName: "Straße"),
        ])

        XCTAssertEqual(names.first { $0.themeID == "alpha-live" }?.value, "Straße")
        XCTAssertEqual(names.first { $0.themeID == "zeta-live" }?.value, "STRASSE Copy")
    }

    func testCatalogRejectsCaseFoldCollisionsAndSuggestsUniqueCopy() throws {
        let fixture = try DatabaseFixture()
        defer { try? fixture.remove() }
        let store = try fixture.openStore()
        _ = try store.apply(ThemeCatalogOperation(
            operationID: "50000000-0000-4000-8000-000000000001",
            baseRevision: 0,
            themeID: "street",
            expectedIncarnation: nil,
            action: .create(name: "Straße", appearance: [:])
        ))

        XCTAssertThrowsError(try store.apply(ThemeCatalogOperation(
            operationID: "50000000-0000-4000-8000-000000000002",
            baseRevision: 1,
            themeID: "street-copy",
            expectedIncarnation: nil,
            action: .create(name: "STRASSE", appearance: [:])
        ))) { error in
            XCTAssertEqual(error as? PreferenceStoreError, .duplicateThemeName)
        }
        XCTAssertEqual(try store.suggestedCopyName(for: "street"), "Straße Copy")
    }
}

extension String {
    fileprivate func repeating(_ count: Int) -> String {
        String(repeating: self, count: count)
    }
}
