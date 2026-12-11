#if os(macOS)
import AppKit
import CryptoKit
import WebKit
import XCTest
@testable import NativePreferences

enum RendererFixtures {
    private static var buildDirectory: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("WebsiteRenderer/.build", isDirectory: true)
    }

    static func scripts() throws -> [Data] {
        try [
            "vendor/darkreader.js",
            "isolated/inline-style-lease.mjs",
            "isolated/applied-effect.mjs",
            "isolated/appearance-renderer.mjs",
        ].map { try Data(contentsOf: buildDirectory.appendingPathComponent($0)) }
    }

    static func inlineStyleBridge() throws -> Data {
        try Data(contentsOf: buildDirectory.appendingPathComponent("main-world/inline-style-bridge.js"))
    }
}

@MainActor
final class OfflineResolverTests: XCTestCase {
    func testWindowlessWebKitMatchesEverySharedExpectation() async throws {
        let bytes = try ResolverFixtures.bundle()
        let vectors = try ResolverFixtures.vectors()
        _ = NSApplication.shared
        let clock = ContinuousClock()
        let start = clock.now
        let sample = try OfflineSample(resolverBytes: bytes)
        let constructed = clock.now
        try await sample.prepare()
        let ready = clock.now
        XCTAssertNil(sample.webView.window)
        XCTAssertEqual(sample.webView.url?.absoluteString, "about:blank")
        XCTAssertFalse(sample.webView.configuration.websiteDataStore.isPersistent)
        let hash = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(sample.resolverSHA256, hash)

        let first = try XCTUnwrap(vectors.first)
        let firstStart = clock.now
        let firstResult = try await sample.evaluate(first.input)
        let firstCall = firstStart.duration(to: clock.now)
        XCTAssertEqual(try ResolverFixtures.json(firstResult), first.expected)
        let warmStart = clock.now
        for vector in vectors {
            let output = try await sample.evaluate(vector.input)
            XCTAssertEqual(try ResolverFixtures.json(output), vector.expected, vector.name)
        }
        print(
            "WKWebView resolver sha256=\(hash) bytes=\(bytes.count)",
            "construct=\(start.duration(to: constructed)) load=\(constructed.duration(to: ready))",
            "startup=\(start.duration(to: ready)) first=\(firstCall)",
            "warmChecked=\(warmStart.duration(to: clock.now)) vectors=\(vectors.count)"
        )
    }

    func testFailedLoadAndMalformedCallPermitAnotherEvaluation() async throws {
        _ = NSApplication.shared
        let sample = try OfflineSample(resolverBytes: ResolverFixtures.bundle())
        let start = ContinuousClock.now
        do {
            try await sample.prepare(timeout: .zero)
            XCTFail("The startup deadline elapsed before the local document could load")
        } catch OfflineSample.Failure.timedOut {}
        let elapsed = start.duration(to: .now)
        print("WKWebView expired startup returned after \(elapsed)")
        XCTAssertLessThan(elapsed, .seconds(5))

        try await sample.prepare()
        do {
            _ = try await sample.evaluate(Data("{".utf8))
            XCTFail("An incomplete JSON object must fail")
        } catch OfflineSample.Failure.invalidInput {}
        let vector = try XCTUnwrap(ResolverFixtures.vectors().first)
        let recovered = try await sample.evaluate(vector.input)
        XCTAssertEqual(try ResolverFixtures.json(recovered), vector.expected)
    }

    func testSampleTextIsInertAndPageHasNoResolverOrNativeWriteChannel() async throws {
        _ = NSApplication.shared
        let sample = try OfflineSample(
            resolverBytes: ResolverFixtures.bundle(),
            rendererScripts: try RendererFixtures.scripts(),
            inlineStyleBridgeBytes: try RendererFixtures.inlineStyleBridge()
        )
        let vector = try XCTUnwrap(ResolverFixtures.vectors().first)
        let before = try await sample.evaluate(vector.input)
        let title = #"<b id="unexpected-element">Reader's "notebook" & notes</b>"#
        let appearance = SampleAppearance(
            fields: [
                "theme": .string("graphite"),
                "mode": .string("adaptive"),
                "background": .string("#202124"),
                "text": .string("#e8eaed"),
                "link": .string("#90bfff"),
                "brightness": .number(100),
                "contrast": .number(100),
                "saturation": .number(100),
                "warmth": .number(0),
                "imageDimming": .number(0),
            ],
            sources: [:],
            colorSources: [:],
            unsupportedColorFields: []
        )
        let report = try await sample.display(title: title, appearance: appearance)
        XCTAssertGreaterThan(report.contrastRatio ?? 0, 4.5)
        let document = try await sample.webView.callAsyncJavaScript(
            """
            return [
                document.querySelector('h1').textContent,
                getComputedStyle(document.querySelector('#sample-link')).color,
                String(!!document.querySelector('#unexpected-element')),
                typeof globalThis.PreferenceResolver,
                typeof globalThis.webkit?.messageHandlers,
                document.baseURI,
                await fetch('data:text/plain,local').then(() => 'loaded', () => 'blocked')
            ];
            """,
            contentWorld: .page
        )
        XCTAssertEqual(
            document as? [String],
            [title, "rgb(144, 191, 255)", "false", "undefined", "undefined", "about:blank", "blocked"]
        )
        let after = try await sample.evaluate(vector.input)
        XCTAssertEqual(try ResolverFixtures.json(after), vector.expected)
        XCTAssertEqual(before, after)
    }

    func testCSSColorCandidateUsesWebKitAssignmentAcceptance() async throws {
        _ = NSApplication.shared
        let sample = try OfflineSample(resolverBytes: ResolverFixtures.bundle())
        let accepted = try await sample.firstAcceptedCSSColor(in: [
            "rgb(8 12 16 / nope)",
            "rgb(18 52 86)",
        ])
        XCTAssertEqual(accepted, 1)
    }

    func testOnlyTheInitialMainFrameBlankDocumentCanNavigate() {
        for address in [
            "https://example.invalid",
            "file:///example.html",
            "data:text/html,sample",
            "about:blank#other",
        ] {
            XCTAssertFalse(
                OfflineSample.permitsNavigation(URL(string: address), initialLoad: true, mainFrame: true),
                address
            )
        }
        let blank = URL(string: "about:blank")
        XCTAssertFalse(OfflineSample.permitsNavigation(blank, initialLoad: false, mainFrame: true))
        XCTAssertFalse(OfflineSample.permitsNavigation(blank, initialLoad: true, mainFrame: false))
        XCTAssertTrue(OfflineSample.permitsNavigation(blank, initialLoad: true, mainFrame: true))
    }

    func testConcurrentStartupReportsAMissingResolverToBothCallers() async throws {
        _ = NSApplication.shared
        for bytes in [Data(), Data([0xff])] {
            XCTAssertThrowsError(try OfflineSample(resolverBytes: bytes)) { error in
                XCTAssertEqual(error as? OfflineSample.Failure, .invalidBundle)
            }
        }
        let sample = try OfflineSample(resolverBytes: Data("void 0".utf8))
        let original = sample.webView
        let first = Task { try await sample.prepare() }
        let second = Task { try await sample.prepare() }
        for attempt in [first, second] {
            do {
                try await attempt.value
                XCTFail("A local document without the resolver cannot serve the native editor")
            } catch OfflineSample.Failure.invalidBundle {}
        }
        XCTAssertFalse(sample.webView === original)
        XCTAssertEqual(sample.readiness, .unavailable)
    }
}

/// Both adapters read the resolver build and the expected JSON from the same package paths.
enum ResolverFixtures {
    struct Vector {
        let name: String
        let input: Data
        let expected: String
    }

    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    static func bundle() throws -> Data {
        try Data(contentsOf: root.appendingPathComponent("Web/dist/resolver.js"))
    }

    static func vectors() throws -> [Vector] {
        let bytes = try Data(contentsOf: root.appendingPathComponent("Fixtures/resolver-vectors.json"))
        let rows = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [[String: Any]])
        XCTAssertFalse(rows.isEmpty, "A missing or empty resolver corpus provides no parity evidence")
        return try rows.map {
            let name = try XCTUnwrap($0["name"] as? String)
            let input = try XCTUnwrap($0["input"])
            let expected = try XCTUnwrap($0["expected"])
            return try Vector(name: name, input: encoded(input), expected: json(encoded(expected)))
        }
    }

    static func encoded(_ object: Any) throws -> Data {
        try JSONSerialization.data(withJSONObject: object, options: [.fragmentsAllowed, .sortedKeys])
    }

    static func json(_ data: Data) throws -> String {
        let value = try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)
        return try String(decoding: encoded(value), as: UTF8.self)
    }
}
#endif
