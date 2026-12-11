import PreferenceStore
import XCTest
@testable import NativePreferences

final class SampleAppearanceTests: XCTestCase {
    func testPendingDraftValuesAppearImmediatelyWithTheirEditScope() throws {
        let scope = PreferenceScope.global
        let appearance = SampleAppearance(
            fields: ["brightness": .number(100), "link": .string("#102030")],
            sources: [:],
            colorSources: [:],
            unsupportedColorFields: []
        )
        let draft = PreferenceEditor.Draft(
            target: PreferenceTarget(scope: scope, expected: nil),
            baseRevision: 0,
            fields: [.brightness: .number(120), .link: .string("purple")]
        )

        let displayed = appearance.applyingDraft(draft)

        XCTAssertEqual(displayed.number("brightness", fallback: 0), 120)
        XCTAssertEqual(displayed.string("link"), "purple")
        XCTAssertEqual(displayed.source("brightness"), scope)
        XCTAssertEqual(displayed.source("link"), scope)
        XCTAssertNil(displayed.contrastRatio)
        XCTAssertEqual(appearance.number("brightness", fallback: 0), 100)
        XCTAssertEqual(appearance.string("link"), "#102030")
    }
}
