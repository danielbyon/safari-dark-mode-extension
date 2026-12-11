import XCTest
@testable import NativePreferences

final class AppearanceSliderScaleTests: XCTestCase {
    func testBrightnessAndContrastSlidersUseTheApprovedZeroToTwoHundredRange() {
        XCTAssertEqual(AppearanceSliderScale.brightness.range, 0 ... 200)
        XCTAssertEqual(AppearanceSliderScale.brightness.neutral, 100)
        XCTAssertEqual(AppearanceSliderScale.contrast.range, 0 ... 200)
        XCTAssertEqual(AppearanceSliderScale.contrast.neutral, 100)
    }

    func testOtherAdjustmentRangesKeepTheirApprovedValues() {
        XCTAssertEqual(AppearanceSliderScale.saturation.range, 0 ... 200)
        XCTAssertEqual(AppearanceSliderScale.saturation.neutral, 100)
        XCTAssertEqual(AppearanceSliderScale.warmth.range, 0 ... 100)
        XCTAssertEqual(AppearanceSliderScale.warmth.neutral, 0)
        XCTAssertEqual(AppearanceSliderScale.imageDimming.range, 0 ... 100)
        XCTAssertEqual(AppearanceSliderScale.imageDimming.neutral, 0)
    }
}
