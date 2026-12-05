import Foundation
import XCTest

final class NativeBridgeFixtureSourceTests: XCTestCase {
    func testNativeBridgeFixtureUsesAVisibleSwiftUIWindowGroup() throws {
        let packageRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let sourceURL = packageRoot.appendingPathComponent(
            "Fixtures/NativeBridgeApp/PreferenceContractsStudyApp.swift"
        )
        let source = try String(contentsOf: sourceURL, encoding: .utf8)

        XCTAssertEqual(source.components(separatedBy: "@main").count - 1, 1)
        XCTAssertTrue(source.contains("struct PreferenceContractsStudyApp: App"))
        XCTAssertFalse(source.contains("LaunchStatusRecorder.record(stage: \"app-initialized\""))
        XCTAssertTrue(source.contains("WindowGroup(\"Preference Contracts Study\")"))
        XCTAssertTrue(source.contains(
            "BridgeControlView(group: \"HSX7X97PF8.PreferenceContractsStudy\")"
        ))
        XCTAssertTrue(source.contains("WindowPresentationProbe"))
        XCTAssertTrue(source.contains("window-visible="))
        XCTAssertTrue(source.contains("applicationSupportDirectory"))
        XCTAssertFalse(source.contains("NSWindow("))
        XCTAssertFalse(source.contains("NSApplicationDelegate"))
    }
}
