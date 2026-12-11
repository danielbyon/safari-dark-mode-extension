import XCTest
@testable import PreferenceStore

final class ThemeNameTests: XCTestCase {
    func testUnicode16GraphemeCountingIsIndependentOfRuntimeUnicodeTables() {
        let postUnicode16Sequence = "a\u{1ACF}b"

        XCTAssertEqual(ThemeName.graphemes(postUnicode16Sequence).count, 3)
        XCTAssertNil(ThemeName.normalized(String(repeating: postUnicode16Sequence, count: 22)))

        let copy = ThemeName.copyName(
            from: String(repeating: postUnicode16Sequence, count: 21),
            occupiedNames: []
        )
        XCTAssertEqual(ThemeName.graphemes(copy).count, 64)
    }

    func testUnicode16ExtendedGraphemeBreakConformance() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "GraphemeBreakTest-16", withExtension: "txt"))
        let contents = try String(contentsOf: url, encoding: .utf8)

        for (lineNumber, rawLine) in contents.split(separator: "\n").enumerated() {
            let content = rawLine.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
            let tokens = content.split(whereSeparator: \.isWhitespace)
            guard !tokens.isEmpty else {
                continue
            }

            var expectedClusters: [String] = []
            var currentScalars: [Unicode.Scalar] = []
            for token in tokens {
                if token == "÷" {
                    if !currentScalars.isEmpty {
                        expectedClusters.append(String(String.UnicodeScalarView(currentScalars)))
                        currentScalars.removeAll(keepingCapacity: true)
                    }
                } else if token != "×" {
                    let value = try XCTUnwrap(UInt32(token, radix: 16))
                    try currentScalars.append(XCTUnwrap(Unicode.Scalar(value)))
                }
            }
            if !currentScalars.isEmpty {
                expectedClusters.append(String(String.UnicodeScalarView(currentScalars)))
            }

            let input = expectedClusters.joined()
            XCTAssertEqual(ThemeName.graphemes(input), expectedClusters, "Unicode 16 test line \(lineNumber + 1)")
        }
    }

    func testNormalizationTrimsUnicodeWhitespaceAndCountsGraphemeClusters() {
        XCTAssertEqual(ThemeName.normalized("\u{00A0} Cafe\u{0301} \u{2003}"), "Café")
        XCTAssertNil(ThemeName.normalized("bad\u{0000}name"))
        XCTAssertNil(ThemeName.normalized("\tname\n"))
        XCTAssertNil(ThemeName.normalized("\u{0085}name\u{009F}"))
        XCTAssertNil(ThemeName.normalized(String(repeating: "a", count: 65)))
        XCTAssertEqual(ThemeName.normalized(String(repeating: "👩‍👩‍👧‍👦", count: 64))?.count, 64)
        XCTAssertNil(ThemeName.normalized(String(repeating: "👩‍👩‍👧‍👦", count: 65)))
    }

    func testComparisonUsesLocaleIndependentFullUnicodeCaseFolding() {
        XCTAssertEqual(ThemeName.comparisonKey("Straße"), ThemeName.comparisonKey("STRASSE"))
        XCTAssertEqual(ThemeName.comparisonKey("Σ"), ThemeName.comparisonKey("ς"))
        XCTAssertNotEqual(ThemeName.comparisonKey("i"), ThemeName.comparisonKey("ı"))
    }

    func testOfflineCollisionProjectionUsesOneStableNamePoolAcrossGroups() {
        let longName = String(repeating: "a", count: 64)
        let reservedCopy = String(repeating: "a", count: 59) + " Copy"
        let names = ThemeName.effectiveDisplayNames([
            (id: "a-winner", requestedName: String(repeating: "A", count: 64)),
            (id: "b-loser", requestedName: longName),
            (id: "c-reserved", requestedName: reservedCopy),
        ])

        XCTAssertEqual(displayName(for: "a-winner", in: names), String(repeating: "A", count: 64))
        XCTAssertEqual(displayName(for: "b-loser", in: names), String(repeating: "a", count: 57) + " Copy 2")
        XCTAssertEqual(displayName(for: "c-reserved", in: names), reservedCopy)
        XCTAssertEqual(Set(names.map(\.value)).count, 3)
    }

    func testCaseFoldExpansionKeepsLongReservedKeysDuringCopyAllocation() {
        let longName = String(repeating: "ß", count: 64)
        let reservedCopy = String(repeating: "ß", count: 59) + " Copy"
        let names = ThemeName.effectiveDisplayNames([
            (id: "a-winner", requestedName: longName),
            (id: "b-loser", requestedName: longName),
            (id: "c-reserved", requestedName: reservedCopy),
        ])

        XCTAssertEqual(displayName(for: "a-winner", in: names), longName)
        XCTAssertEqual(displayName(for: "b-loser", in: names), String(repeating: "ß", count: 57) + " Copy 2")
        XCTAssertEqual(displayName(for: "c-reserved", in: names), reservedCopy)
        XCTAssertEqual(Set(names.map(\.value)).count, 3)
    }

    func testDuplicateNameUsesCopyThenNumberedCopyAndTruncatesByGrapheme() {
        XCTAssertEqual(ThemeName.copyName(from: "Ocean", occupiedNames: ["Ocean Copy"]), "Ocean Copy 2")

        let source = String(repeating: "👩‍👩‍👧‍👦", count: 64)
        let copy = ThemeName.copyName(from: source, occupiedNames: [])
        XCTAssertEqual(copy.count, 64)
        XCTAssertTrue(copy.hasSuffix(" Copy"))
    }

    func testNumberedCopySuffixCountsTowardTheGraphemeLimit() {
        let source = String(repeating: "a", count: 64)
        var occupied = [String(repeating: "a", count: 59) + " Copy"]
        for number in 2 ... 9 {
            let suffix = " Copy \(number)"
            occupied.append(String(repeating: "a", count: 64 - suffix.count) + suffix)
        }

        let copy = ThemeName.copyName(from: source, occupiedNames: occupied)
        XCTAssertEqual(copy, String(repeating: "a", count: 56) + " Copy 10")
        XCTAssertEqual(copy.count, 64)
    }

    private func displayName(for id: String, in names: [ThemeName.DisplayName]) -> String? {
        names.first { $0.themeID.utf8.elementsEqual(id.utf8) }?.value
    }
}
