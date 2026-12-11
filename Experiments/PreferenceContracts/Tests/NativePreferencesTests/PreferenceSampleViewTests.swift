import PreferenceStore
import XCTest
@testable import NativePreferences

@MainActor
final class PreferenceSampleViewTests: XCTestCase {
    func testAdjustmentDisplayValuePreservesFractionalValues() {
        XCTAssertEqual(PreferenceSampleView.adjustmentDisplayValue(99.9), "99.9")
    }

    func testContrastFindingAccessibilityLabelNamesTheFieldAndBothColorSources() {
        let finding = AppearanceContrastFinding(
            field: "text",
            ratio: 3.9,
            foregroundSource: "This page · /docs",
            backgroundSource: "All websites"
        )

        XCTAssertEqual(finding.accessibilityLabel, finding.summary)
        XCTAssertTrue(finding.accessibilityLabel.contains("Text contrast"))
        XCTAssertTrue(finding.accessibilityLabel.contains("This page · /docs"))
        XCTAssertTrue(finding.accessibilityLabel.contains("All websites"))
    }

    func testBuiltInThemeDuplicationCreatesAThemeWithItsBuiltInAppearance() throws {
        let action = try XCTUnwrap(PreferenceSampleView.duplicationAction(
            sourceThemeID: "ocean",
            name: "Ocean Copy",
            customThemeExists: false
        ))

        guard case let .create(name, appearance) = action else {
            XCTFail("A built-in theme copy must create a new catalog record")
            return
        }

        XCTAssertEqual(name, "Ocean Copy")
        XCTAssertEqual(appearance["mode"], .string("palette"))
        XCTAssertEqual(appearance["background"], .string("#102030"))
        XCTAssertEqual(appearance["text"], .string("#e0f4ff"))
        XCTAssertEqual(appearance["link"], .string("#62d2ed"))
        XCTAssertEqual(appearance["brightness"], .number(100))
        XCTAssertEqual(appearance["contrast"], .number(100))
        XCTAssertEqual(appearance["saturation"], .number(100))
        XCTAssertEqual(appearance["warmth"], .number(0))
        XCTAssertEqual(appearance["imageDimming"], .number(0))
    }

    func testCustomThemeDuplicationKeepsTheExistingCatalogOperation() throws {
        let action = try XCTUnwrap(PreferenceSampleView.duplicationAction(
            sourceThemeID: "custom-theme",
            name: "Custom Copy",
            customThemeExists: true
        ))

        XCTAssertEqual(action, .duplicate(sourceThemeID: "custom-theme", name: "Custom Copy"))
    }

    func testCatalogRetryRequiresTheSameByteExactTargetAndRevision() {
        let action = ThemeCatalogAction.delete(replacement: .inherit)
        let previous = ThemeCatalogOperation(
            operationID: "10000000-0000-4000-8000-000000000031",
            baseRevision: 4,
            themeID: "theme-a",
            action: action
        )

        XCTAssertEqual(PreferenceSampleView.retryableThemeID(
            previous: previous,
            action: action,
            targetThemeID: "theme-a",
            baseRevision: 4
        ), "theme-a")
        XCTAssertNil(PreferenceSampleView.retryableThemeID(
            previous: previous,
            action: action,
            targetThemeID: "theme-b",
            baseRevision: 4
        ))
        XCTAssertNil(PreferenceSampleView.retryableThemeID(
            previous: previous,
            action: action,
            targetThemeID: "theme-a",
            baseRevision: 5
        ))

        let composed = ThemeCatalogOperation(
            operationID: "10000000-0000-4000-8000-000000000032",
            baseRevision: 4,
            themeID: "\u{00E9}",
            action: action
        )
        XCTAssertNil(PreferenceSampleView.retryableThemeID(
            previous: composed,
            action: action,
            targetThemeID: "e\u{0301}",
            baseRevision: 4
        ))
    }
}
