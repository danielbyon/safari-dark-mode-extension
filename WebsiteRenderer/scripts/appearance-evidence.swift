import AppKit
import CryptoKit
import Foundation
import WebKit

private enum EvidenceError: Error, CustomStringConvertible {
    case message(String)

    var description: String {
        switch self {
        case let .message(text): text
        }
    }
}

private struct Region: Decodable {
    let x: Double
    let y: Double
    let width: Double
    let height: Double
    let visible: Bool?
}

private struct PixelImage {
    let width: Int
    let height: Int
    let bytes: [UInt8]
    let cgImage: CGImage

    func colorCount(in region: Region) -> Int {
        var colors = Set<UInt32>()
        let bounds = pixelBounds(region)
        for y in bounds.minY..<bounds.maxY {
            for x in bounds.minX..<bounds.maxX {
                let index = (y * width + x) * 4
                let color = UInt32(bytes[index]) << 24 | UInt32(bytes[index + 1]) << 16 |
                    UInt32(bytes[index + 2]) << 8 | UInt32(bytes[index + 3])
                colors.insert(color)
            }
        }
        return colors.count
    }

    func sample(x: Double, y: Double) -> PixelColor? {
        let pixelX = Int(floor(x))
        let pixelY = Int(floor(y))
        guard pixelX >= 0, pixelX < width, pixelY >= 0, pixelY < height else { return nil }
        let index = (pixelY * width + pixelX) * 4
        return PixelColor(
            red: Double(bytes[index]) / 255,
            green: Double(bytes[index + 1]) / 255,
            blue: Double(bytes[index + 2]) / 255
        )
    }

    func difference(from other: PixelImage, region: Region? = nil) -> PixelDifference {
        let bounds = region.map(pixelBounds) ?? (minX: 0, minY: 0, maxX: width, maxY: height)
        var totalDifference = 0.0
        var changedPixels = 0
        var pixels = 0
        for y in bounds.minY..<bounds.maxY {
            for x in bounds.minX..<bounds.maxX {
                let index = (y * width + x) * 4
                let deltas = (0..<3).map { abs(Int(bytes[index + $0]) - Int(other.bytes[index + $0])) }
                totalDifference += Double(deltas.reduce(0, +)) / 3
                if deltas.max() ?? 0 >= 8 { changedPixels += 1 }
                pixels += 1
            }
        }
        let denominator = Double(max(1, pixels))
        return PixelDifference(
            meanAbsoluteChannelDifference: totalDifference / denominator,
            changedPixelFraction: Double(changedPixels) / denominator
        )
    }

    private func pixelBounds(_ region: Region) -> (minX: Int, minY: Int, maxX: Int, maxY: Int) {
        let minX = min(width, max(0, Int(floor(region.x))))
        let minY = min(height, max(0, Int(floor(region.y))))
        let maxX = min(width, max(minX, Int(ceil(region.x + region.width))))
        let maxY = min(height, max(minY, Int(ceil(region.y + region.height))))
        return (minX, minY, maxX, maxY)
    }
}

private struct PixelDifference: Encodable {
    let meanAbsoluteChannelDifference: Double
    let changedPixelFraction: Double
}

private struct PixelColor {
    let red: Double
    let green: Double
    let blue: Double

    private var relativeLuminance: Double {
        func linearize(_ channel: Double) -> Double {
            channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }

        return 0.2126 * linearize(red) + 0.7152 * linearize(green) + 0.0722 * linearize(blue)
    }

    func contrastRatio(to other: Self) -> Double {
        let first = relativeLuminance
        let second = other.relativeLuminance
        return (max(first, second) + 0.05) / (min(first, second) + 0.05)
    }
}

private enum EligibilityCase: String {
    case active
    case inactive
    case savedOffPreview
    case nativeDarkPreview
    case permissionDeniedPreview
    case invalidAccessPreview
    case unknownAccessPreview
    case pausedPreview
}

private struct Scenario {
    let name: String
    let condition: String
    let eligibility: EligibilityCase
    let useBundledFix: Bool
    let disposeBeforeCapture: Bool
    let imageDimming: Double
    let nativeDark: Bool
    var appearanceMode: String = "palette"
    var themeID: String = "ocean"
    var background: String = "#102030"
    var text: String = "#e0f4ff"
    var link: String = "#62d2ed"

    var recoveryKind: String? {
        switch name {
        case "recovery-custom": "custom"
        case "recovery-built-in": "built-in"
        default: nil
        }
    }

    var hasPreview: Bool {
        switch eligibility {
        case .savedOffPreview, .nativeDarkPreview, .permissionDeniedPreview, .invalidAccessPreview,
             .unknownAccessPreview, .pausedPreview:
            true
        case .active, .inactive:
            false
        }
    }

    var savedActivationIsActive: Bool {
        eligibility != .inactive && eligibility != .savedOffPreview && eligibility != .nativeDarkPreview
    }

    var expectedEffect: Bool {
        guard !disposeBeforeCapture else { return false }
        switch eligibility {
        case .active, .savedOffPreview, .nativeDarkPreview:
            return true
        case .inactive, .permissionDeniedPreview, .invalidAccessPreview, .unknownAccessPreview, .pausedPreview:
            return false
        }
    }

    var verifiesPreviewDismissal: Bool {
        eligibility == .savedOffPreview || eligibility == .nativeDarkPreview
    }
}

/// Resolves one WebKit callback exactly once, even when its deadline expires first.
@MainActor
private final class EvidenceRequest<Value> {
    private var continuation: CheckedContinuation<Value, Error>?
    private var timeout: Task<Void, Never>?
    private let timeoutMessage: String

    init(continuation: CheckedContinuation<Value, Error>, timeoutMessage: String) {
        self.continuation = continuation
        self.timeoutMessage = timeoutMessage
        // Keep the continuation alive until WebKit replies or the bounded timeout resolves it.
        timeout = Task.detached { [request = self] in
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
            await MainActor.run { request.finishTimeout() }
        }
    }

    private func finishTimeout() {
        finish(.failure(EvidenceError.message(timeoutMessage)))
    }

    func finish(_ result: Result<Value, Error>) {
        guard let continuation else { return }
        self.continuation = nil
        timeout?.cancel()
        timeout = nil
        continuation.resume(with: result)
    }
}

@MainActor
/// Creates a short-lived key window so WebKit can evaluate the real `:focus` state.
@available(macOS 14.0, *)
private final class EvidenceFocusWindow {
    private static let width = 960
    private static let height = 800
    let window: NSWindow
    private let application: NSApplication
    private var isClosed = false

    init() {
        let application = NSApplication.shared
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: CGFloat(Self.width), height: CGFloat(Self.height)),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.titleVisibility = NSWindow.TitleVisibility.hidden
        window.titlebarAppearsTransparent = true
        window.isOpaque = false
        window.backgroundColor = NSColor.clear
        window.alphaValue = 0.01
        window.ignoresMouseEvents = true
        // A native key window is required for WebKit to report the real :focus state.
        window.makeKeyAndOrderFront(nil)
        application.activate()
        window.makeKey()
        self.window = window
        self.application = application
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        window.orderOut(nil)
        window.close()
    }
}

@MainActor
private final class EvidencePage: NSObject, WKNavigationDelegate {
    private let world = WKContentWorld.world(name: "Issue15AppearanceEvidence")
    let webView: WKWebView
    private var loadContinuation: CheckedContinuation<Void, Error>?
    private var loadTimeout: Task<Void, Never>?

    init(window: NSWindow?, rendererDirectory: URL, resolverURL: URL, receiverURL: URL, nativeDark: Bool) throws {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let controller = configuration.userContentController
        let bridge = try String(contentsOf: rendererDirectory.appendingPathComponent("main-world/inline-style-bridge.js"), encoding: .utf8)
        controller.addUserScript(WKUserScript(source: bridge, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
        let resolver = try String(contentsOf: resolverURL, encoding: .utf8)
        controller.addUserScript(WKUserScript(source: resolver, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: world))
        let receiver = try String(contentsOf: receiverURL, encoding: .utf8)
        controller.addUserScript(WKUserScript(source: receiver, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: world))
        for path in [
            "vendor/darkreader.js",
            "isolated/inline-style-lease.mjs",
            "isolated/applied-effect.mjs",
            "isolated/appearance-renderer.mjs",
        ] {
            let source = try String(contentsOf: rendererDirectory.appendingPathComponent(path), encoding: .utf8)
            controller.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: world))
        }
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 960, height: 800), configuration: configuration)
        webView.appearance = NSAppearance(named: nativeDark ? .darkAqua : .aqua)
        super.init()
        if let window {
            window.contentView = webView
            window.makeKey()
            window.makeFirstResponder(webView)
        }
        webView.navigationDelegate = self
    }

    func load(_ html: String, baseURL: URL) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            loadContinuation = continuation
            guard webView.loadHTMLString(html, baseURL: baseURL) != nil else {
                finishLoad(.failure(EvidenceError.message("WebKit rejected the local fixture")))
                return
            }
            loadTimeout = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(15)) } catch { return }
                self?.finishLoad(.failure(EvidenceError.message("WebKit did not finish loading the local fixture")))
            }
        }
    }

    func evaluate(_ script: String, purpose: String, arguments: [String: Any] = [:]) async throws -> Any {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Any, Error>) in
            let request = EvidenceRequest(
                continuation: continuation,
                timeoutMessage: "WebKit did not finish \(purpose) within 15 seconds"
            )
            webView.callAsyncJavaScript(script, arguments: arguments, in: nil, in: world) { [request] result in
                request.finish(result)
            }
        }
    }

    func snapshot() async throws -> NSImage {
        let configuration = WKSnapshotConfiguration()
        configuration.snapshotWidth = NSNumber(value: 960)
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<NSImage, Error>) in
            let request = EvidenceRequest(
                continuation: continuation,
                timeoutMessage: "WebKit did not finish capturing the appearance fixture"
            )
            webView.takeSnapshot(with: configuration) { [request] image, error in
                let result: Result<NSImage, Error>
                if let error {
                    result = .failure(error)
                } else if let image {
                    result = .success(image)
                } else {
                    result = .failure(EvidenceError.message("WebKit returned no snapshot"))
                }
                request.finish(result)
            }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finishLoad(.success(()))
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finishLoad(.failure(error))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finishLoad(.failure(error))
    }

    private func finishLoad(_ result: Result<Void, Error>) {
        guard let continuation = loadContinuation else { return }
        loadContinuation = nil
        loadTimeout?.cancel()
        loadTimeout = nil
        continuation.resume(with: result)
    }
}

@MainActor
private struct AppearanceEvidence {
    private static let width = 960
    private static let height = 800
    private static let regionIDs = [
        "article-panel", "article-copy", "sample-link", "sample-focus", "sample-toggle", "sample-input", "compatibility-banner",
        "semantic-image", "semantic-background", "ambiguous-background", "decorative-image", "navigation-icon",
        "sample-svg", "sample-chart", "sample-video",
    ]
    private static let scenarios = [
        Scenario(name: "baseline", condition: "extension off", eligibility: .inactive, useBundledFix: false, disposeBeforeCapture: false, imageDimming: 0, nativeDark: false),
        Scenario(name: "appearance", condition: "saved appearance active", eligibility: .active, useBundledFix: false, disposeBeforeCapture: false, imageDimming: 0, nativeDark: false),
        Scenario(name: "adaptive-appearance", condition: "built-in adaptive appearance", eligibility: .active, useBundledFix: false, disposeBeforeCapture: false, imageDimming: 0, nativeDark: false, appearanceMode: "adaptive", themeID: "graphite", background: "#202124", text: "#e8eaed", link: "#90bfff"),
        Scenario(name: "recovery-custom", condition: "host color owners removed; custom theme and remaining page link render", eligibility: .active, useBundledFix: false, disposeBeforeCapture: false, imageDimming: 0, nativeDark: false),
        Scenario(name: "recovery-built-in", condition: "host color owners removed; built-in theme and remaining page link render", eligibility: .active, useBundledFix: false, disposeBeforeCapture: false, imageDimming: 0, nativeDark: false),
        Scenario(name: "image-dimming-on", condition: "content-image dimming at 75 percent", eligibility: .active, useBundledFix: false, disposeBeforeCapture: false, imageDimming: 75, nativeDark: false),
        Scenario(name: "compatibility-active", condition: "active appearance with a matching compatibility fix", eligibility: .active, useBundledFix: true, disposeBeforeCapture: false, imageDimming: 0, nativeDark: false),
        Scenario(name: "preview-saved-off", condition: "saved activation off with an eligible preview", eligibility: .savedOffPreview, useBundledFix: true, disposeBeforeCapture: false, imageDimming: 0, nativeDark: false),
        Scenario(name: "preview-native-dark", condition: "native dark appearance with an eligible preview", eligibility: .nativeDarkPreview, useBundledFix: true, disposeBeforeCapture: false, imageDimming: 0, nativeDark: true),
        Scenario(name: "permission-denied", condition: "host permission denied", eligibility: .permissionDeniedPreview, useBundledFix: true, disposeBeforeCapture: false, imageDimming: 0, nativeDark: false),
        Scenario(name: "invalid-access", condition: "finite access evidence expired", eligibility: .invalidAccessPreview, useBundledFix: true, disposeBeforeCapture: false, imageDimming: 0, nativeDark: false),
        Scenario(name: "unknown-access", condition: "access status unknown", eligibility: .unknownAccessPreview, useBundledFix: true, disposeBeforeCapture: false, imageDimming: 0, nativeDark: false),
        Scenario(name: "pause-everywhere", condition: "Pause Everywhere enabled", eligibility: .pausedPreview, useBundledFix: true, disposeBeforeCapture: false, imageDimming: 0, nativeDark: false),
        Scenario(name: "restored", condition: "eligible effect disposed before capture", eligibility: .active, useBundledFix: false, disposeBeforeCapture: true, imageDimming: 0, nativeDark: false),
    ]

    private let root: URL
    private let rendererDirectory: URL
    private let fixtureURL: URL
    private let receiverBundleURL: URL
    private let outputDirectory: URL
    private let candidate: String
    private let fixtureDigest: String
    private let preferenceBundleDigest: String
    private let receiverBundleDigest: String
    private let rendererDigests: [String: String]

    init(root: URL) throws {
        let rendererDirectory = root.appendingPathComponent("WebsiteRenderer/.build", isDirectory: true)
        let fixtureURL = root.appendingPathComponent("WebsiteRenderer/tests/fixtures/appearance-evidence.html")
        let receiverBundleURL = root.appendingPathComponent("Experiments/PreferenceContracts/Web/dist/appearance-receiver.js")
        let candidate = try Self.process("git", ["rev-parse", "HEAD"], in: root)
        let status = try Self.process("git", ["status", "--porcelain", "--untracked-files=all"], in: root)
        guard status.isEmpty else {
            throw EvidenceError.message("Appearance captures require a clean committed candidate; git status is not clean")
        }
        let outputDirectory = root.appendingPathComponent("WebsiteRenderer/.build/appearance-evidence/\(candidate)", isDirectory: true)
        let fixtureDigest = Self.digest(try Data(contentsOf: fixtureURL))
        let resolverURL = root.appendingPathComponent("Experiments/PreferenceContracts/Web/dist/resolver.js")
        let preferenceBundleDigest = Self.digest(try Data(contentsOf: resolverURL))
        let receiverBundleDigest = Self.digest(try Data(contentsOf: receiverBundleURL))
        var digests: [String: String] = [:]
        for path in [
            "vendor/darkreader.js",
            "main-world/inline-style-bridge.js",
            "isolated/inline-style-lease.mjs",
            "isolated/applied-effect.mjs",
            "isolated/appearance-renderer.mjs",
        ] {
            digests[path] = Self.digest(try Data(contentsOf: rendererDirectory.appendingPathComponent(path)))
        }
        self.root = root
        self.rendererDirectory = rendererDirectory
        self.fixtureURL = fixtureURL
        self.receiverBundleURL = receiverBundleURL
        self.outputDirectory = outputDirectory
        self.candidate = candidate
        self.fixtureDigest = fixtureDigest
        self.preferenceBundleDigest = preferenceBundleDigest
        self.receiverBundleDigest = receiverBundleDigest
        rendererDigests = digests
    }

    func run() async throws {
        _ = NSApplication.shared
        let html = try String(contentsOf: fixtureURL, encoding: .utf8)
        let resolverURL = root.appendingPathComponent("Experiments/PreferenceContracts/Web/dist/resolver.js")
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        var images: [String: PixelImage] = [:]
        var regionsByScenario: [String: [String: Region]] = [:]
        var records: [String: Any] = [:]
        var focusHost: EvidenceFocusWindow?
        defer { focusHost?.close() }

        for scenario in Self.scenarios {
            if scenario.name == "appearance" {
                guard #available(macOS 14.0, *) else {
                    throw EvidenceError.message("The maintained focus fixture requires macOS 14 or later")
                }
                focusHost = EvidenceFocusWindow()
            }
            let page = try EvidencePage(
                window: scenario.name == "appearance" ? focusHost?.window : nil,
                rendererDirectory: rendererDirectory,
                resolverURL: resolverURL,
                receiverURL: receiverBundleURL,
                nativeDark: scenario.nativeDark
            )
            try await page.load(html, baseURL: fixtureURL.deletingLastPathComponent())
            try await prepareFixture(page, scenario: scenario)
            if scenario.verifiesPreviewDismissal {
                let focused = try await page.evaluate(
                    "document.querySelector('#sample-control').focus(); return document.activeElement.id === 'sample-control';",
                    purpose: "preparing the preview baseline"
                ) as? Bool
                guard focused == true else {
                    throw EvidenceError.message("The preview baseline could not focus its control")
                }
                let baselineName = "\(scenario.name)-before-preview"
                let baselineRegions = try await readRegions(page)
                let baselineImage = try Self.normalize(try await page.snapshot())
                let baselineContrast = try validateRegions(baselineRegions, image: baselineImage, scenario: scenario)
                try Self.savePNG(
                    baselineImage.cgImage,
                    at: outputDirectory.appendingPathComponent("\(baselineName).png")
                )
                images[baselineName] = baselineImage
                regionsByScenario[baselineName] = baselineRegions
                records[baselineName] = [
                    "condition": "same document before eligible preview",
                    "nativeAppearance": scenario.nativeDark ? "dark" : "light",
                    "pixelContrast": baselineContrast,
                    "snapshotPixels": ["width": baselineImage.width, "height": baselineImage.height],
                ]
            }
            let state = try await configure(page, scenario: scenario)
            let regions = try await readRegions(page)
            let image = try Self.normalize(try await page.snapshot())
            try Self.savePNG(image.cgImage, at: outputDirectory.appendingPathComponent("\(scenario.name).png"))
            let pixelContrast = try validateRegions(regions, image: image, scenario: scenario)
            images[scenario.name] = image
            regionsByScenario[scenario.name] = regions
            records[scenario.name] = [
                "condition": scenario.condition,
                "nativeAppearance": scenario.nativeDark ? "dark" : "light",
                "state": state,
                "regions": regions.mapValues { ["x": $0.x, "y": $0.y, "width": $0.width, "height": $0.height] },
                "distinctColors": Dictionary(uniqueKeysWithValues: regions.map { ($0.key, image.colorCount(in: $0.value)) }),
                "pixelContrast": pixelContrast,
                "snapshotPixels": ["width": image.width, "height": image.height],
            ]
            if scenario.verifiesPreviewDismissal {
                let dismissal = try await dismissPreview(page, scenario: scenario)
                let dismissedName = "\(scenario.name)-dismissed"
                let dismissedRegions = try await readRegions(page)
                let dismissedImage = try Self.normalize(try await page.snapshot())
                let dismissedContrast = try validateRegions(dismissedRegions, image: dismissedImage, scenario: scenario)
                try Self.savePNG(
                    dismissedImage.cgImage,
                    at: outputDirectory.appendingPathComponent("\(dismissedName).png")
                )
                images[dismissedName] = dismissedImage
                regionsByScenario[dismissedName] = dismissedRegions
                records[dismissedName] = [
                    "condition": "preview dismissed with saved activation unchanged",
                    "nativeAppearance": scenario.nativeDark ? "dark" : "light",
                    "state": dismissal,
                    "regions": dismissedRegions.mapValues { ["x": $0.x, "y": $0.y, "width": $0.width, "height": $0.height] },
                    "distinctColors": Dictionary(uniqueKeysWithValues: dismissedRegions.map { ($0.key, dismissedImage.colorCount(in: $0.value)) }),
                    "pixelContrast": dismissedContrast,
                    "snapshotPixels": ["width": dismissedImage.width, "height": dismissedImage.height],
                ]
            }
            if scenario.name == "appearance" {
                focusHost?.window.orderOut(nil)
            }
        }

        let comparisons = try compare(images, regionsByScenario: regionsByScenario)
        let sidecar: [String: Any] = [
            "candidate": candidate,
            "policyRevision": "cf0537b14343b64f4080ff0c0c5b809ca64fd776",
            "fixtureSHA256": fixtureDigest,
            "preferenceBundleSHA256": preferenceBundleDigest,
            "receiverBundleSHA256": receiverBundleDigest,
            "rendererSHA256": rendererDigests,
            "capture": [
                "engine": "WKWebView",
                "viewportPoints": [960, 800],
                "snapshotWidthPoints": 960,
                "widthPixels": Self.width,
                "heightPixels": Self.height,
                "colorSpace": "sRGB",
                "pixelNormalization": "Each snapshot is drawn into a fixed 960 by 800 sRGB bitmap before comparison.",
            ],
            "invalidCaptureRules": [
                "Every named region must be visible, nonempty, inside the capture, and represented by multiple pixel colors.",
                "The canvas chart and video poster must contain rendered pixels in their named regions.",
                "Fonts, image elements, CSS background images, and the video poster must finish decoding before capture.",
                "Input-boundary pixels and every chart-series pair must meet the 3:1 contrast threshold.",
                "Permission-denied, invalid-access, unknown-access, Pause Everywhere, and restored output must match the no-effect baseline within the stated pixel tolerance.",
                "Eligible previews pass through DocumentReceiver; dismissal must preserve saved activation and appearance and match the same page before preview.",
            ],
            "scenarios": records,
            "comparisons": comparisons,
        ]
        let data = try JSONSerialization.data(withJSONObject: sidecar, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: outputDirectory.appendingPathComponent("sidecar.json"), options: .atomic)
        focusHost?.close()
        focusHost = nil
        let log = [
            "result=PASS",
            "candidate=\(candidate)",
            "fixtureSHA256=\(fixtureDigest)",
            "preferenceBundleSHA256=\(preferenceBundleDigest)",
            "receiverBundleSHA256=\(receiverBundleDigest)",
            "scenarios=\(Self.scenarios.map(\.name).joined(separator: ","))",
            "comparisons=\(comparisons.count)",
            "captures=\(records.count)",
        ].joined(separator: "\n") + "\n"
        try Data(log.utf8).write(to: outputDirectory.appendingPathComponent("run.log"), options: .atomic)
        print("Appearance evidence passed for \(candidate)")
        print("Evidence: \(outputDirectory.path)")
    }

    static func writeFailure(_ error: Error, root: URL) {
        do {
            let candidate = try process("git", ["rev-parse", "HEAD"], in: root)
            let outputDirectory = root.appendingPathComponent(
                "WebsiteRenderer/.build/appearance-evidence/\(candidate)",
                isDirectory: true
            )
            recordFailure(error, candidate: candidate, outputDirectory: outputDirectory)
        } catch {
            fputs("Could not record appearance startup failure: \(error)\n", stderr)
        }
    }

    private static func recordFailure(_ error: Error, candidate: String, outputDirectory: URL) {
        let log = "result=FAIL\ncandidate=\(candidate)\nerror=\(error)\n"
        try? FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        try? Data(log.utf8).write(to: outputDirectory.appendingPathComponent("run.log"), options: .atomic)
    }

    private func prepareFixture(_ page: EvidencePage, scenario: Scenario) async throws {
        let value = try await page.evaluate(
            """
            const waitForFixturePromise = (promise, label) => new Promise((resolve, reject) => {
                const timeout = setTimeout(() => reject(new Error(`Fixture timed out waiting for ${label}`)), 8000);
                Promise.resolve(promise).then(
                    (result) => { clearTimeout(timeout); resolve(result); },
                    (error) => { clearTimeout(timeout); reject(error); },
                );
            });
            const chart = document.querySelector('#sample-chart');
            const context = chart.getContext('2d');
            const chartSeries = [
                {x: 0, fill: '#000000', label: '12'},
                {x: 87, fill: '#767676', label: '18'},
                {x: 174, fill: '#ffffff', label: '24'},
            ];
            for (const series of chartSeries) {
                context.fillStyle = series.fill;
                context.fillRect(series.x, 0, 86, 96);
                context.strokeStyle = series.fill === '#000000' ? '#ffffff' : '#000000';
                context.lineWidth = 2;
                context.strokeRect(series.x + 1, 1, 84, 94);
                context.fillStyle = series.fill === '#000000' ? '#ffffff' : '#000000';
                context.font = 'bold 12px sans-serif';
                context.textAlign = 'center';
                context.textBaseline = 'top';
                context.fillText(series.label, series.x + 43, 6);
            }
            await waitForFixturePromise(document.fonts.ready, 'fonts');
            await waitForFixturePromise(Promise.all(Array.from(document.images, (image) => image.decode())), 'images');
            const decodeImage = async (source) => {
                const image = new Image();
                image.src = source;
                await image.decode();
                if (image.naturalWidth === 0 || image.naturalHeight === 0) throw new Error('Fixture image did not decode');
            };
            const backgroundSources = ['#semantic-background', '#ambiguous-background'].map((selector) => {
                const value = getComputedStyle(document.querySelector(selector)).backgroundImage;
                const match = value.match(/^url\\(["']?(.*?)["']?\\)$/);
                if (!match) throw new Error(`Missing fixture background image: ${selector}`);
                return match[1];
            });
            await waitForFixturePromise(Promise.all(backgroundSources.map(decodeImage)), 'background images');
            await waitForFixturePromise(decodeImage(document.querySelector('#sample-video').poster), 'video poster');
            const fixtureReady = {
                fonts: document.fonts.status === 'loaded',
                images: Array.from(document.images).every((image) => image.complete && image.naturalWidth > 0),
                backgrounds: backgroundSources.length === 2,
                videoPoster: Boolean(document.querySelector('#sample-video').poster),
                canvas: chart.width === 260 && chart.height === 96,
                nativeAppearanceMatchesScenario: window.matchMedia('(prefers-color-scheme: dark)').matches === expectedNativeDark,
            };
            if (Object.values(fixtureReady).some((ready) => !ready)) throw new Error('Fixture rendering was not ready');
            globalThis.__issue15FixtureReady = fixtureReady;
            return JSON.stringify(fixtureReady);
            """,
            purpose: "preparing rendered fixture assets",
            arguments: ["expectedNativeDark": scenario.nativeDark]
        )
        guard let json = value as? String,
              let data = json.data(using: .utf8),
              let readiness = try JSONSerialization.jsonObject(with: data) as? [String: Bool],
              readiness["nativeAppearanceMatchesScenario"] == true,
              readiness.values.allSatisfy({ $0 })
        else {
            throw EvidenceError.message("The rendered fixture assets were not ready before capture")
        }
    }

    private func configure(_ page: EvidencePage, scenario: Scenario) async throws -> [String: Any] {
        let appearance: [String: Any] = [
            "mode": scenario.appearanceMode,
            "theme": scenario.themeID,
            "background": scenario.background,
            "text": scenario.text,
            "link": scenario.link,
            "brightness": 120,
            "contrast": 110,
            "saturation": 140,
            "warmth": 25,
            "imageDimming": scenario.imageDimming,
        ]
        let result = try await page.evaluate(
            """
            let effectiveAppearance = appearance;
            const fixtureReady = globalThis.__issue15FixtureReady;
            if (!fixtureReady || Object.values(fixtureReady).some((ready) => !ready)) {
                throw new Error('Fixture preparation did not finish before renderer setup');
            }
            let recoveryState = null;
            if (scenario.recoveryKind) {
                const custom = scenario.recoveryKind === 'custom';
                const selectedTheme = custom ? 'night' : 'ocean';
                const records = [
                    {scope: {kind: 'global'}, fields: {theme: selectedTheme}},
                    {scope: {kind: 'host', host: 'appearance.example'}, fields: {
                        background: '#ffffff', link: '#ff00ff',
                    }},
                    {scope: {kind: 'page', host: 'appearance.example', path: '/fixture'}, fields: {link: '#00ff00'}},
                ];
                if (custom) {
                    records.push({scope: {kind: 'theme', themeID: 'night'}, fields: {
                        mode: 'palette', background: '#182838', text: '#e0f4ff', link: '#62d2ed',
                    }});
                }
                const saved = {revision: 1, records};
                const savedBefore = JSON.stringify(saved);
                const resolved = globalThis.PreferenceResolver.evaluate({
                    op: 'render',
                    source: 'committed',
                    url: 'https://appearance.example/fixture',
                    saved,
                    draft: {
                        scope: {kind: 'host', host: 'appearance.example'},
                        edits: {background: null, link: null},
                    },
                });
                const expectedBackground = custom ? '#182838' : '#102030';
                const backgroundSource = resolved.sources?.background;
                const linkSource = resolved.sources?.link;
                if (resolved.error ||
                    resolved.appearance?.theme !== selectedTheme ||
                    resolved.appearance?.background !== expectedBackground ||
                    resolved.appearance?.link !== '#00ff00' ||
                    backgroundSource?.kind !== 'theme' || backgroundSource.themeID !== selectedTheme ||
                    linkSource?.kind !== 'page' || linkSource.path !== '/fixture' ||
                    JSON.stringify(saved) !== savedBefore) {
                    throw new Error('Recovery did not reveal the selected theme and preserve the narrower page override');
                }
                effectiveAppearance = resolved.appearance;
                recoveryState = {
                    theme: resolved.appearance.theme,
                    backgroundSource: 'theme:' + backgroundSource.themeID,
                    remainingLinkSource: 'page:' + linkSource.path,
                    remainingLink: resolved.appearance.link,
                    savedUnchanged: JSON.stringify(saved) === savedBefore,
                };
            }
            const focusControl = document.querySelector('#sample-control');
            focusControl.focus();
            let effect;
            let compatibilityLookups = 0;
            let configuration;
            const url = 'https://appearance.example/fixture';
            const recipient = {
                profile: 'normal', privateBrowsing: false, tab: 1, frame: 1,
                document: scenario.name, connection: 'appearance-evidence',
            };
            const topDocument = `top-${scenario.name}`;
            const eligibility = scenario.eligibility;
            const authority = {
                grant: eligibility === 'permissionDeniedPreview' ? 'denied' : 'granted',
                paused: eligibility === 'pausedPreview',
                access: eligibility === 'invalidAccessPreview'
                    ? {status: 'valid', evidence: {validity: {kind: 'finite', validUntil: Date.now() - 1}}}
                    : eligibility === 'unknownAccessPreview'
                        ? {status: 'unknown'}
                        : {status: 'valid', evidence: {validity: {kind: 'nonExpiring'}}},
                nativeAppearance: scenario.nativeDark ? 'dark' : 'light',
                topDocument,
                navigation: 0,
                topLevelURL: url,
                editor: 'appearance-editor',
            };
            const savedState = Object.freeze({
                revision: 1,
                activation: scenario.savedActivationIsActive ? 'on' : 'off',
                appearance: {...effectiveAppearance},
            });
            const savedStateBefore = JSON.stringify(savedState);
            const receiver = new globalThis.PreferenceReceiver.DocumentReceiver(
                recipient,
                () => authority,
                () => Date.now(),
                (_effect, resolvedAppearance, context) => {
                    const bundledFix = {
                        version: 'fixture-v1',
                        css: '.compatibility-banner { background: #f2a541 !important; color: #102030 !important; }',
                    };
                    const compatibilityFixesForURL = scenario.useBundledFix ? (address) => {
                        compatibilityLookups += 1;
                        return new URL(address).hostname === 'appearance.example' ? bundledFix : undefined;
                    } : undefined;
                    effect = globalThis.WebsiteRenderer.createAppearanceEffect({
                        document,
                        renderer: globalThis.DarkReader,
                        appearance: resolvedAppearance ?? effectiveAppearance,
                        url: context.url,
                        isCurrent: context.isCurrent,
                        compatibilityFixesForURL,
                    });
                    configuration = effect.configuration;
                    return effect;
                },
            );
            const deliveryAccepted = receiver.deliver({
                recipient,
                revision: 1,
                generation: 1,
                topDocument,
                topLevelURL: url,
                navigation: 0,
                policy: {
                    active: scenario.savedActivationIsActive,
                    useMyTheme: false,
                    preview: scenario.hasPreview,
                },
                editor: scenario.hasPreview ? authority.editor : undefined,
                appearance: savedState.appearance,
            });
            globalThis.__issue15AppearanceEvidence = {
                receiver, recipient, topDocument, url, authority, savedState, savedStateBefore,
            };
            if (scenario.disposeBeforeCapture) receiver.disconnect();
            const expectedStyle = scenario.expectedEffect;
            const rendererStable = await new Promise((resolve, reject) => {
                let attempts = 0;
                const deadline = performance.now() + 3000;
                const poll = () => {
                    const present = Boolean(document.querySelector('style.darkreader'));
                    if (present === expectedStyle) return resolve(true);
                    if (++attempts >= 120 || performance.now() >= deadline) {
                        return reject(new Error('Renderer output did not stabilize within three seconds'));
                    }
                    setTimeout(poll, 25);
                };
                poll();
            });
            // Windowless WebKit can defer animation frames; the timer lets capture proceed with settled DOM styles.
            await Promise.race([
                new Promise((resolve) => requestAnimationFrame(() => requestAnimationFrame(resolve))),
                new Promise((resolve) => setTimeout(resolve, 250)),
            ]);
            const contrast = (foreground, background) => {
                const luminance = (color) => {
                    const canvas = document.createElement('canvas');
                    canvas.width = canvas.height = 1;
                    const context = canvas.getContext('2d', {willReadFrequently: true});
                    context.fillStyle = color;
                    context.fillRect(0, 0, 1, 1);
                    const channels = Array.from(context.getImageData(0, 0, 1, 1).data).slice(0, 3).map((value) => {
                        const channel = value / 255;
                        return channel <= 0.04045 ? channel / 12.92 : ((channel + 0.055) / 1.055) ** 2.4;
                    });
                    return 0.2126 * channels[0] + 0.7152 * channels[1] + 0.0722 * channels[2];
                };
                const first = luminance(foreground);
                const second = luminance(background);
                return (Math.max(first, second) + 0.05) / (Math.min(first, second) + 0.05);
            };
            const copyStyle = getComputedStyle(document.querySelector('#article-copy'));
            const articleStyle = getComputedStyle(document.querySelector('section'));
            const linkStyle = getComputedStyle(document.querySelector('#sample-link'));
            const focusStyle = getComputedStyle(focusControl);
            const fixStyle = getComputedStyle(document.querySelector('#compatibility-banner'));
            const panelStyle = getComputedStyle(document.querySelector('#article-panel'));
            const inputStyle = getComputedStyle(document.querySelector('#sample-input'));
            const labeledImage = document.querySelector('#semantic-image');
            const labeledBackground = document.querySelector('#semantic-background');
            const svg = document.querySelector('#sample-svg');
            const chartImage = document.querySelector('#sample-chart');
            const decorativeImage = document.querySelector('#decorative-image');
            const navigation = document.querySelector('nav');
            const toggle = document.querySelector('#sample-toggle');
            const regions = Object.fromEntries(regionIDs.map((id) => {
                const element = document.getElementById(id);
                const rect = element.getBoundingClientRect();
                const style = getComputedStyle(element);
                return [id, {
                    x: rect.x, y: rect.y, width: rect.width, height: rect.height,
                    visible: style.display !== 'none' && style.visibility !== 'hidden' && Number(style.opacity) > 0,
                }];
            }));
            return JSON.stringify({
                compatibilityLookups,
                deliveryAccepted,
                eligibility,
                savedActivation: savedState.activation,
                savedStateUnchanged: JSON.stringify(savedState) === savedStateBefore,
                fixtureReady,
                documentHasFocus: document.hasFocus(),
                focusSelectorMatches: focusControl.matches(':focus'),
                rendererEnabled: globalThis.DarkReader.isEnabled(),
                rendererStylePresent: Boolean(document.querySelector('style.darkreader')),
                rendererStable,
                compatibilityVersion: configuration?.compatibilityVersion ?? null,
                themeBackground: configuration?.theme.darkSchemeBackgroundColor ?? null,
                themeText: configuration?.theme.darkSchemeTextColor ?? null,
                themeSaturation: configuration?.theme.saturation ?? null,
                appliedAppearance: effectiveAppearance,
                recoveryState,
                textContrast: contrast(copyStyle.color, articleStyle.backgroundColor),
                linkContrast: contrast(linkStyle.color, articleStyle.backgroundColor),
                focusContrast: contrast(focusStyle.outlineColor, articleStyle.backgroundColor),
                focusOutline: {style: focusStyle.outlineStyle, width: focusStyle.outlineWidth},
                boundary: {style: panelStyle.borderTopStyle, width: panelStyle.borderTopWidth},
                controlBoundary: {
                    style: inputStyle.borderTopStyle,
                    width: inputStyle.borderTopWidth,
                    contrast: contrast(inputStyle.borderTopColor, inputStyle.backgroundColor),
                },
                semantics: {
                    link: document.querySelector('#sample-link').tagName === 'A',
                    labeledImage: labeledImage.alt.length > 0,
                    labeledBackground: labeledBackground.getAttribute('role') === 'img' && labeledBackground.getAttribute('aria-label').length > 0,
                    svg: svg.getAttribute('role') === 'img' && svg.getAttribute('aria-label').length > 0,
                    chart: chartImage.getAttribute('role') === 'img' && chartImage.getAttribute('aria-label').length > 0,
                    decorativeImage: decorativeImage.alt === '' && decorativeImage.getAttribute('aria-hidden') === 'true',
                    navigation: navigation.getAttribute('aria-label').length > 0,
                    toggle: toggle.type === 'checkbox' && toggle.checked && toggle.labels.length === 1,
                    chartLabel: chartImage.getAttribute('role') === 'img' && chartImage.getAttribute('aria-label') === 'Three-column chart with values 12, 18, and 24',
                    focusedControl: document.activeElement === focusControl,
                },
                fixedBanner: {color: fixStyle.color, background: fixStyle.backgroundColor},
                regions,
            });
            """,
            purpose: "rendering scenario \(scenario.name)",
            arguments: ["appearance": appearance, "scenario": [
                "eligibility": scenario.eligibility.rawValue,
                "savedActivationIsActive": scenario.savedActivationIsActive,
                "hasPreview": scenario.hasPreview,
                "expectedEffect": scenario.expectedEffect,
                "useBundledFix": scenario.useBundledFix,
                "disposeBeforeCapture": scenario.disposeBeforeCapture,
                "nativeDark": scenario.nativeDark,
                "recoveryKind": scenario.recoveryKind ?? "",
            ], "regionIDs": Self.regionIDs]
        )
        guard let json = result as? String,
              let data = json.data(using: .utf8),
              let values = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            throw EvidenceError.message("The WebKit fixture did not return its rendered state")
        }
        let shouldBeEnabled = scenario.expectedEffect
        let expectedDeliveryAccepted = scenario.eligibility != .permissionDeniedPreview
        guard (values["rendererEnabled"] as? Bool) == shouldBeEnabled,
              (values["rendererStylePresent"] as? Bool) == shouldBeEnabled,
              (values["deliveryAccepted"] as? Bool) == expectedDeliveryAccepted,
              (values["savedStateUnchanged"] as? Bool) == true,
              (values["savedActivation"] as? String) == (scenario.savedActivationIsActive ? "on" : "off"),
              (values["rendererStable"] as? Bool) == true,
              let fixtureReady = values["fixtureReady"] as? [String: Bool],
              fixtureReady.values.allSatisfy({ $0 }),
              (values["compatibilityLookups"] as? Int) == (scenario.useBundledFix && scenario.expectedEffect ? 1 : 0)
        else {
            throw EvidenceError.message("\(scenario.name) did not meet its renderer readiness or fix-eligibility condition")
        }
        if scenario.useBundledFix && scenario.expectedEffect {
            guard values["compatibilityVersion"] as? String == "fixture-v1" else {
                throw EvidenceError.message("The bundled compatibility fixture was not selected")
            }
        }
        if let recoveryKind = scenario.recoveryKind {
            let expectedTheme = recoveryKind == "custom" ? "night" : "ocean"
            guard let recovery = values["recoveryState"] as? [String: Any],
                  recovery["theme"] as? String == expectedTheme,
                  recovery["backgroundSource"] as? String == "theme:\(expectedTheme)",
                  recovery["remainingLinkSource"] as? String == "page:/fixture",
                  recovery["remainingLink"] as? String == "#00ff00",
                  recovery["savedUnchanged"] as? Bool == true
            else {
                throw EvidenceError.message("\(scenario.name) did not preserve its broader and narrower values")
            }
        }
        if scenario.expectedEffect {
            let appliedAppearance = values["appliedAppearance"] as? [String: Any] ?? appearance
            let schemeColorsMatch: Bool
            if appliedAppearance["mode"] as? String == "adaptive" {
                schemeColorsMatch = values["themeBackground"] as? String == nil &&
                    values["themeText"] as? String == nil
            } else {
                schemeColorsMatch = values["themeBackground"] as? String == (appliedAppearance["background"] as? String) &&
                    values["themeText"] as? String == (appliedAppearance["text"] as? String)
            }
            guard schemeColorsMatch,
                  values["themeSaturation"] as? Double == appliedAppearance["saturation"] as? Double,
                  (values["textContrast"] as? Double ?? 0) > 4.5,
                  (values["linkContrast"] as? Double ?? 0) > 4.5,
                  (values["focusContrast"] as? Double ?? 0) >= 3,
                  let boundary = values["boundary"] as? [String: Any],
                  boundary["style"] as? String != "none",
                  boundary["width"] as? String == "1px",
                  let controlBoundary = values["controlBoundary"] as? [String: Any],
                  controlBoundary["style"] as? String == "solid",
                  controlBoundary["width"] as? String == "2px",
                  (controlBoundary["contrast"] as? Double ?? 0) >= 3,
                  let semantics = values["semantics"] as? [String: Bool],
                  semantics.values.allSatisfy({ $0 })
            else {
                throw EvidenceError.message("The applied appearance failed its color, contrast, boundary, focus, or semantics checks: \(values)")
            }
            if scenario.name == "appearance" {
                guard values["documentHasFocus"] as? Bool == true,
                      values["focusSelectorMatches"] as? Bool == true,
                      (values["focusContrast"] as? Double ?? 0) >= 3.0,
                      let focus = values["focusOutline"] as? [String: Any],
                      focus["style"] as? String != "none",
                      focus["width"] as? String != "0px"
                else {
                    throw EvidenceError.message("The appearance scenario did not render a focused outline: \(values)")
                }
            }
        }
        return values
    }

    private func dismissPreview(_ page: EvidencePage, scenario: Scenario) async throws -> [String: Any] {
        let value = try await page.evaluate(
            """
            const state = globalThis.__issue15AppearanceEvidence;
            const accepted = state.receiver.deliver({
                recipient: state.recipient,
                revision: 1,
                generation: 2,
                topDocument: state.topDocument,
                topLevelURL: state.url,
                navigation: 0,
                policy: {
                    active: state.savedState.activation === 'on',
                    useMyTheme: false,
                    preview: false,
                },
                appearance: state.savedState.appearance,
            });
            const deadline = performance.now() + 3000;
            while (document.querySelector('style.darkreader')) {
                if (performance.now() >= deadline) throw new Error('Renderer output remained after preview dismissal');
                await new Promise((resolve) => setTimeout(resolve, 25));
            }
            const result = {
                accepted,
                rendererEnabled: globalThis.DarkReader.isEnabled(),
                rendererStylePresent: Boolean(document.querySelector('style.darkreader')),
                savedActivation: state.savedState.activation,
                savedStateUnchanged: JSON.stringify(state.savedState) === state.savedStateBefore,
                nativeDark: window.matchMedia('(prefers-color-scheme: dark)').matches,
            };
            state.receiver.disconnect();
            return JSON.stringify(result);
            """,
            purpose: "dismissing eligible preview and checking saved state"
        )
        guard let json = value as? String,
              let data = json.data(using: .utf8),
              let state = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              state["accepted"] as? Bool == true,
              state["rendererEnabled"] as? Bool == false,
              state["rendererStylePresent"] as? Bool == false,
              (state["savedActivation"] as? String) == (scenario.savedActivationIsActive ? "on" : "off"),
              state["savedStateUnchanged"] as? Bool == true,
              state["nativeDark"] as? Bool == scenario.nativeDark
        else {
            throw EvidenceError.message("Preview dismissal did not restore output and preserve saved state")
        }
        return state
    }

    private func readRegions(_ page: EvidencePage) async throws -> [String: Region] {
        let value = try await page.evaluate(
            """
            return JSON.stringify(Object.fromEntries(regionIDs.map((id) => {
                const rect = document.getElementById(id).getBoundingClientRect();
                const element = document.getElementById(id);
                const style = getComputedStyle(element);
                return [id, {
                    x: rect.x, y: rect.y, width: rect.width, height: rect.height,
                    visible: style.display !== 'none' && style.visibility !== 'hidden' && Number(style.opacity) > 0,
                }];
            })));
            """,
            purpose: "reading fixture regions",
            arguments: ["regionIDs": Self.regionIDs]
        )
        guard let json = value as? String, let data = json.data(using: .utf8) else {
            throw EvidenceError.message("WebKit returned invalid region bounds")
        }
        return try JSONDecoder().decode([String: Region].self, from: data)
    }

    private func validateRegions(_ regions: [String: Region], image: PixelImage, scenario: Scenario) throws -> [String: Double] {
        guard image.width == Self.width, image.height == Self.height else {
            throw EvidenceError.message("The normalized snapshot has unexpected dimensions")
        }
        for id in Self.regionIDs {
            guard let region = regions[id], region.width > 0, region.height > 0,
                  region.visible == true,
                  region.x >= 0, region.y >= 0,
                  region.x + region.width <= Double(image.width),
                  region.y + region.height <= Double(image.height),
                  image.colorCount(in: region) >= 2
            else {
                throw EvidenceError.message("\(scenario.name) has an empty, clipped, or unrendered fixture region: \(id)")
            }
        }
        guard image.colorCount(in: regions["sample-chart"]!) >= 3,
              image.colorCount(in: regions["sample-video"]!) >= 3
        else {
            throw EvidenceError.message("The chart or video poster was not represented in the captured pixels")
        }

        // DOM bounds and the normalized 960 × 800 snapshot share the same pixel scale.
        guard let input = regions["sample-input"],
              let inputBorder = image.sample(x: input.x + input.width / 2, y: input.y + 1),
              let inputFill = image.sample(x: input.x + input.width / 2, y: input.y + 6)
        else {
            throw EvidenceError.message("\(scenario.name) did not capture the input boundary and fill pixels")
        }
        let inputBoundaryContrast = inputBorder.contrastRatio(to: inputFill)
        guard inputBoundaryContrast >= 3 else {
            throw EvidenceError.message("\(scenario.name) input-boundary pixel contrast fell below 3:1: \(inputBoundaryContrast)")
        }

        let chart = regions["sample-chart"]!
        // These are the centers of the three full-height bars, below the labels at the top.
        let seriesOffsets = [43.0, 130.0, 217.0]
        let seriesColors = try seriesOffsets.map { offset -> PixelColor in
            guard let color = image.sample(x: chart.x + offset, y: chart.y + 72) else {
                throw EvidenceError.message("\(scenario.name) did not capture every chart-series pixel")
            }
            return color
        }
        let seriesContrasts = [
            seriesColors[0].contrastRatio(to: seriesColors[1]),
            seriesColors[0].contrastRatio(to: seriesColors[2]),
            seriesColors[1].contrastRatio(to: seriesColors[2]),
        ]
        guard seriesContrasts.allSatisfy({ $0 >= 3 }) else {
            throw EvidenceError.message("\(scenario.name) chart-series pixel contrast fell below 3:1: \(seriesContrasts)")
        }
        let svgChart = regions["sample-svg"]!
        // These points stay inside each bar across the fixture's fixed viewport.
        let svgSeriesColors = try [48.0, 130.0, 212.0].map { offset -> PixelColor in
            guard let color = image.sample(x: svgChart.x + offset, y: svgChart.y + 72) else {
                throw EvidenceError.message("\(scenario.name) did not capture every inline SVG chart series")
            }
            return color
        }
        let svgSeriesContrasts = [
            svgSeriesColors[0].contrastRatio(to: svgSeriesColors[1]),
            svgSeriesColors[0].contrastRatio(to: svgSeriesColors[2]),
            svgSeriesColors[1].contrastRatio(to: svgSeriesColors[2]),
        ]
        guard svgSeriesContrasts.allSatisfy({ $0 >= 3 }) else {
            throw EvidenceError.message("\(scenario.name) inline SVG chart-series contrast fell below 3:1: \(svgSeriesContrasts)")
        }
        return [
            "inputBoundary": inputBoundaryContrast,
            "chartFirstToSecond": seriesContrasts[0],
            "chartFirstToThird": seriesContrasts[1],
            "chartSecondToThird": seriesContrasts[2],
            "svgChartFirstToSecond": svgSeriesContrasts[0],
            "svgChartFirstToThird": svgSeriesContrasts[1],
            "svgChartSecondToThird": svgSeriesContrasts[2],
        ]
    }

    private func compare(
        _ images: [String: PixelImage],
        regionsByScenario: [String: [String: Region]]
    ) throws -> [[String: Any]] {
        func difference(_ left: String, _ right: String, _ region: String? = nil) throws -> PixelDifference {
            guard let first = images[left], let second = images[right] else {
                throw EvidenceError.message("A comparison capture is missing: \(left), \(right)")
            }
            guard let selectedRegion = region.flatMap({ regionsByScenario[left]?[$0] }) else {
                if region != nil { throw EvidenceError.message("A comparison region is missing: \(region ?? "")") }
                return first.difference(from: second)
            }
            return first.difference(from: second, region: selectedRegion)
        }
        func record(_ name: String, _ left: String, _ right: String, _ region: String?, _ minimumMean: Double, _ minimumChanged: Double, _ maximumMean: Double, _ maximumChanged: Double) throws -> [String: Any] {
            let result = try difference(left, right, region)
            guard result.meanAbsoluteChannelDifference >= minimumMean,
                  result.changedPixelFraction >= minimumChanged,
                  result.meanAbsoluteChannelDifference <= maximumMean,
                  result.changedPixelFraction <= maximumChanged
            else {
                throw EvidenceError.message("\(name) exceeded its frozen pixel comparison tolerance")
            }
            return [
                "name": name,
                "left": left,
                "right": right,
                "region": region ?? "viewport",
                "tolerance": [
                    "minimumMeanAbsoluteChannelDifference": minimumMean,
                    "minimumChangedPixelFraction": minimumChanged,
                    "maximumMeanAbsoluteChannelDifference": maximumMean,
                    "maximumChangedPixelFraction": maximumChanged,
                ],
                "observed": [
                    "meanAbsoluteChannelDifference": result.meanAbsoluteChannelDifference,
                    "changedPixelFraction": result.changedPixelFraction,
                ],
            ]
        }

        var results: [[String: Any]] = []
        results.append(try record("appearance changes article rendering", "appearance", "baseline", "article-copy", 4, 0.10, 255, 1))
        results.append(try record("adaptive appearance uses renderer scheme colors", "adaptive-appearance", "appearance", "article-panel", 4, 0.10, 255, 1))
        for name in ["recovery-custom", "recovery-built-in"] {
            results.append(try record("\(name) resolves after owner removal", name, "baseline", "article-copy", 4, 0.10, 255, 1))
            results.append(try record("\(name) retains the narrower page link", name, "appearance", "sample-link", 4, 0.10, 255, 1))
        }
        results.append(try record("linked content-image dimming changes the content image", "image-dimming-on", "appearance", "semantic-image", 8, 0.15, 255, 1))
        results.append(try record("semantic background dimming changes the named content image", "image-dimming-on", "appearance", "semantic-background", 8, 0.15, 255, 1))
        for id in ["decorative-image", "navigation-icon", "ambiguous-background", "sample-video", "sample-chart", "sample-svg"] {
            results.append(try record("image dimming preserves \(id)", "image-dimming-on", "appearance", id, 0, 0, 2, 0.03))
        }
        results.append(try record("bundled compatibility fix has a visible effect", "compatibility-active", "appearance", "compatibility-banner", 8, 0.15, 255, 1))
        results.append(try record("saved-off preview visibly applies appearance", "preview-saved-off", "baseline", "article-copy", 4, 0.10, 255, 1))
        results.append(try record("native-dark preview visibly applies appearance", "preview-native-dark", "baseline", "article-copy", 4, 0.10, 255, 1))
        results.append(try record("saved-off preview dismissal restores the captured page", "preview-saved-off-dismissed", "preview-saved-off-before-preview", nil, 0, 0, 2, 0.03))
        results.append(try record("native-dark preview dismissal restores the captured page", "preview-native-dark-dismissed", "preview-native-dark-before-preview", nil, 0, 0, 2, 0.03))
        for id in ["permission-denied", "invalid-access", "unknown-access", "pause-everywhere"] {
            results.append(try record("\(id) blocks renderer output", id, "baseline", nil, 0, 0, 2, 0.03))
        }
        results.append(try record("disposed renderer restores the baseline", "restored", "baseline", nil, 0, 0, 2, 0.03))
        return results
    }

    private static func normalize(_ image: NSImage) throws -> PixelImage {
        var proposed = CGRect(origin: .zero, size: image.size)
        guard let source = image.cgImage(forProposedRect: &proposed, context: nil, hints: nil),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)
        else {
            throw EvidenceError.message("WebKit snapshot could not be converted to sRGB pixels")
        }
        let rowBytes = width * 4
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: rowBytes,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            throw EvidenceError.message("Could not allocate the normalized pixel buffer")
        }
        context.interpolationQuality = .high
        // Keep snapshot rows aligned with WebKit's top-origin region coordinates.
        context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = context.data, let normalized = context.makeImage() else {
            throw EvidenceError.message("Could not read the normalized pixel buffer")
        }
        let bytes = Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: height * rowBytes))
        return PixelImage(width: width, height: height, bytes: bytes, cgImage: normalized)
    }

    private static func savePNG(_ image: CGImage, at url: URL) throws {
        let representation = NSBitmapImageRep(cgImage: image)
        guard let data = representation.representation(using: .png, properties: [:]) else {
            throw EvidenceError.message("Could not encode a PNG evidence image")
        }
        try data.write(to: url, options: .atomic)
    }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func process(_ executable: String, _ arguments: [String], in directory: URL) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = [executable] + arguments
        process.currentDirectoryURL = directory
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0,
              let value = String(data: data, encoding: .utf8)
        else {
            throw EvidenceError.message("\(executable) \(arguments.joined(separator: " ")) failed")
        }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private extension AppearanceEvidence {
    static func discoverRoot() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .standardizedFileURL
    }
}

// LaunchServices supplies the active app context; async main services WebKit callbacks without a second AppKit run loop.
@main
private struct AppearanceEvidenceApp {
    @MainActor
    static func main() async {
        let evidenceRoot = AppearanceEvidence.discoverRoot()
        do {
            let evidence = try AppearanceEvidence(root: evidenceRoot)
            try await evidence.run()
        } catch {
            AppearanceEvidence.writeFailure(error, root: evidenceRoot)
            fputs("Appearance evidence failed: \(error)\n", stderr)
            exit(1)
        }
    }
}
