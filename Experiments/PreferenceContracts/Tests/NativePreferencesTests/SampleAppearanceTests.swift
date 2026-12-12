import PreferenceStore
import XCTest
@testable import NativePreferences

final class SampleAppearanceTests: XCTestCase {
    func testPendingDraftValuesAppearImmediatelyWithTheirEditScope() {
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

    func testSettledDraftKeepsMeasuredContrastAndRendererFallbackWarnings() throws {
        let scope = PreferenceScope.global
        let graphite = try PreferenceScope(kind: .theme, themeID: "graphite")
        let appearance = SampleAppearance(
            fields: ["background": .string("currentColor"), "text": .string("white")],
            sources: [:],
            colorSources: ["background": graphite, "text": .global],
            unsupportedColorFields: ["background"],
            contrastRatios: ["text": 3.2],
            renderedFields: ["background": .string("#202124")]
        )
        let draft = PreferenceEditor.Draft(
            target: PreferenceTarget(scope: scope, expected: nil),
            baseRevision: 4,
            fields: [.background: .string("currentColor")]
        )

        let completed = appearance.applyingDraft(draft)

        XCTAssertEqual(completed.contrastRatios, ["text": 3.2])
        XCTAssertEqual(completed.lowContrastFields, ["text"])
        XCTAssertTrue(completed.unsupportedColorFields.contains("background"))
        XCTAssertEqual(completed.renderedString("background"), "#202124")
        XCTAssertEqual(completed.colorSources["background"], scope)
    }

    func testRenderedContrastReportIdentifiesLowFieldsAndTheirColorScopes() {
        let appearance = SampleAppearance(
            fields: [:],
            sources: [:],
            colorSources: ["text": .global, "link": .device, "background": .global],
            unsupportedColorFields: [],
            contrastRatios: ["text": 3.8, "link": 5.1]
        )

        XCTAssertEqual(appearance.contrastRatio, 3.8)
        XCTAssertEqual(appearance.lowContrastFields, ["text"])
        XCTAssertEqual(appearance.colorSources["text"], .global)
        XCTAssertEqual(appearance.colorSources["background"], .global)
    }
}
