import AppKit
import CoreGraphics
import Darwin
import Foundation
import WebKit

private enum BackgroundPixelTestError: Error, CustomStringConvertible {
    case message(String)

    var description: String {
        switch self {
        case let .message(value): value
        }
    }
}

private struct PixelSnapshot {
    let width: Int
    let height: Int
    let rgba: [UInt8]

    init(_ image: NSImage) throws {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw BackgroundPixelTestError.message("WebKit returned an image without a pixel buffer")
        }
        let imageWidth = cgImage.width
        let imageHeight = cgImage.height
        var bytes = [UInt8](repeating: 0, count: imageWidth * imageHeight * 4)
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.union(
            CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        )
        let rendered = bytes.withUnsafeMutableBytes { storage in
            guard let context = CGContext(
                data: storage.baseAddress,
                width: imageWidth,
                height: imageHeight,
                bitsPerComponent: 8,
                bytesPerRow: imageWidth * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: bitmapInfo.rawValue
            ) else {
                return false
            }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: imageWidth, height: imageHeight))
            return true
        }
        guard rendered else {
            throw BackgroundPixelTestError.message("Could not normalize the WebKit snapshot")
        }
        width = imageWidth
        height = imageHeight
        rgba = bytes
    }

    func changedPixels(from other: Self, in rect: CGRect, logicalSize: CGSize) throws -> Int {
        guard width == other.width, height == other.height else {
            throw BackgroundPixelTestError.message("The extension-off and extension-on snapshots have different dimensions")
        }
        let scaleX = CGFloat(width) / logicalSize.width
        let scaleY = CGFloat(height) / logicalSize.height
        let minX = max(0, Int(floor(rect.minX * scaleX)))
        let maxX = min(width, Int(ceil(rect.maxX * scaleX)))
        let minY = max(0, height - Int(ceil(rect.maxY * scaleY)))
        let maxY = min(height, height - Int(floor(rect.minY * scaleY)))
        var changed = 0
        for y in minY..<maxY {
            for x in minX..<maxX {
                let offset = (y * width + x) * 4
                if rgba[offset..<offset + 4].elementsEqual(other.rgba[offset..<offset + 4]) == false {
                    changed += 1
                }
            }
        }
        return changed
    }
}

/// Compares CSS background pixels in one WebKit page before and after the renderer starts.
@MainActor
private final class BackgroundPixelRegression: NSObject, WKNavigationDelegate {
    private let logicalSize = CGSize(width: 640, height: 480)
    private let isolatedWorld = WKContentWorld.world(name: "CSSBackgroundPreservation")
    private var webView: WKWebView!
    private var window: NSWindow!
    private var extensionOffSnapshot: PixelSnapshot?
    private var watchdog: DispatchWorkItem?
    private(set) var exitCode: Int32?

    func start() throws {
        // Drive both callback orders on the real AppKit loop without depending on WebKit timing.
        let scenario = CommandLine.arguments.dropFirst().first
        let timeout = BackgroundPixelTestError.message("WebKit did not finish the focused capture")
        switch scenario {
        case "--success-then-timeout":
            DispatchQueue.main.async {
                self.finish(.success(()))
                self.finish(.failure(timeout))
            }
        case "--timeout-then-success":
            break // Leave the capture pending until the real watchdog fires.
        case nil:
            try loadFixture()
        default:
            throw BackgroundPixelTestError.message("Unknown capture scenario")
        }
        let watchdog = DispatchWorkItem { [weak self] in
            self?.finish(.failure(timeout))
            if scenario == "--timeout-then-success" {
                self?.finish(.success(()))
            }
        }
        self.watchdog = watchdog
        DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: watchdog)
    }

    private func loadFixture() throws {
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let controller = WKUserContentController()
        let bridge = try read("main-world/inline-style-bridge.js", from: root)
        controller.addUserScript(WKUserScript(
            source: bridge,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true,
            in: .page
        ))
        for path in [
            ".build/vendor/darkreader.js",
            "src/inline-style-lease.mjs",
            "src/applied-effect.mjs",
            "src/appearance-renderer.mjs",
        ] {
            controller.addUserScript(WKUserScript(
                source: try read(path, from: root),
                injectionTime: .atDocumentEnd,
                forMainFrameOnly: true,
                in: isolatedWorld
            ))
        }

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController = controller
        webView = WKWebView(frame: CGRect(origin: .zero, size: logicalSize), configuration: configuration)
        webView.navigationDelegate = self
        window = NSWindow(
            contentRect: CGRect(origin: .zero, size: logicalSize),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.alphaValue = 0.01
        window.contentView = webView
        window.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)

        webView.loadHTMLString(fixtureHTML(), baseURL: URL(string: "https://appearance-regression.invalid/"))
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        prepareFixture { [weak self] result in
            guard let self else { return }
            switch result {
            case .success:
                self.capture { [weak self] captureResult in
                    guard let self else { return }
                    switch captureResult {
                    case let .success(image):
                        self.extensionOffSnapshot = image
                        self.startRenderer()
                    case let .failure(error):
                        self.finish(.failure(error))
                    }
                }
            case let .failure(error):
                self.finish(.failure(error))
            }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finish(.failure(error))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finish(.failure(error))
    }

    private func prepareFixture(completion: @escaping (Result<Void, Error>) -> Void) {
        webView.callAsyncJavaScript(
            """
            await Promise.all([lightURL, ambiguousURL].map((src) => new Promise((resolve, reject) => {
                const image = new Image();
                image.onload = resolve;
                image.onerror = () => reject(new Error("Fixture image failed to decode"));
                image.src = src;
            })));
            await new Promise((resolve) => requestAnimationFrame(() => requestAnimationFrame(resolve)));
            return true;
            """,
            arguments: ["lightURL": lightImageURL(), "ambiguousURL": ambiguousImageURL()],
            in: nil,
            in: isolatedWorld
        ) { result in
            switch result {
            case .success:
                completion(.success(()))
            case let .failure(error):
                completion(.failure(error))
            }
        }
    }

    private func startRenderer() {
        webView.callAsyncJavaScript(
            """
            globalThis.__backgroundPreservationEffect = WebsiteRenderer.createAppearanceEffect({
                document,
                renderer: DarkReader,
                appearance: {
                    mode: "palette",
                    theme: "graphite",
                    background: "#202124",
                    text: "#f1f3f4",
                    link: "#8ab4f8",
                    brightness: 100,
                    contrast: 100,
                    saturation: 100,
                    warmth: 0,
                    imageDimming: 0,
                },
                isCurrent: () => true,
            });
            let frames = 0;
            while (!document.body.hasAttribute("data-darkreader-inline-bgimage") && frames < 300) {
                await new Promise((resolve) => requestAnimationFrame(resolve));
                frames += 1;
            }
            if (!document.body.hasAttribute("data-darkreader-inline-bgimage")) {
                throw new Error("The maintained renderer did not process the body background image");
            }
            await new Promise((resolve) => requestAnimationFrame(() => requestAnimationFrame(resolve)));
            return true;
            """,
            arguments: [:],
            in: nil,
            in: isolatedWorld
        ) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success:
                self.capture { [weak self] captureResult in
                    guard let self else { return }
                    switch captureResult {
                    case let .success(image):
                        self.disposeRenderer { disposalResult in
                            switch disposalResult {
                            case .success:
                                self.compare(extensionOn: image)
                            case let .failure(error):
                                self.finish(.failure(error))
                            }
                        }
                    case let .failure(error):
                        self.finish(.failure(error))
                    }
                }
            case let .failure(error):
                self.finish(.failure(error))
            }
        }
    }

    private func disposeRenderer(completion: @escaping (Result<Void, Error>) -> Void) {
        webView.callAsyncJavaScript(
            """
            const effect = globalThis.__backgroundPreservationEffect;
            if (!effect) throw new Error("The appearance effect is missing during cleanup");
            effect.dispose();
            delete globalThis.__backgroundPreservationEffect;
            return true;
            """,
            arguments: [:],
            in: nil,
            in: isolatedWorld
        ) { result in
            switch result {
            case .success:
                completion(.success(()))
            case let .failure(error):
                completion(.failure(error))
            }
        }
    }

    private func capture(completion: @escaping (Result<PixelSnapshot, Error>) -> Void) {
        let configuration = WKSnapshotConfiguration()
        configuration.snapshotWidth = NSNumber(value: Int(logicalSize.width))
        webView.takeSnapshot(with: configuration) { image, error in
            if let error {
                completion(.failure(error))
            } else if let image {
                do {
                    completion(.success(try PixelSnapshot(image)))
                } catch {
                    completion(.failure(error))
                }
            } else {
                completion(.failure(BackgroundPixelTestError.message("WebKit returned no snapshot")))
            }
        }
    }

    private func compare(extensionOn: PixelSnapshot) {
        do {
            guard let extensionOffSnapshot else {
                throw BackgroundPixelTestError.message("The extension-off snapshot is missing")
            }
            let lightChanged = try extensionOffSnapshot.changedPixels(
                from: extensionOn,
                in: CGRect(x: 12, y: 12, width: 180, height: 150),
                logicalSize: logicalSize
            )
            let ambiguousChanged = try extensionOffSnapshot.changedPixels(
                from: extensionOn,
                in: CGRect(x: 220, y: 180, width: 200, height: 120),
                logicalSize: logicalSize
            )
            print("light-css-content-image: changed-pixels=\(lightChanged)")
            print("ambiguous-css-background: changed-pixels=\(ambiguousChanged)")
            guard lightChanged == 0, ambiguousChanged == 0 else {
                throw BackgroundPixelTestError.message("Image dimming at zero changed CSS background pixels")
            }
            finish(.success(()))
        } catch {
            finish(.failure(error))
        }
    }

    private func finish(_ result: Result<Void, Error>) {
        // Window teardown can reenter the delegate while another callback is already queued.
        guard exitCode == nil else { return }
        watchdog?.cancel()
        watchdog = nil
        switch result {
        case .success:
            print("appearance-background-preservation: PASS")
            exitCode = 0
        case let .failure(error):
            fputs("appearance-background-preservation: FAIL: \(error)\n", stderr)
            exitCode = 1
        }
        window?.close()
        let application = NSApplication.shared
        application.stop(nil)
        // AppKit checks the stop request after processing an event. The last window is closed.
        if let wake = NSEvent.otherEvent(
            with: .applicationDefined, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0,
            context: nil, subtype: 0, data1: 0, data2: 0
        ) {
            application.postEvent(wake, atStart: true)
        }
    }

    private func read(_ relativePath: String, from root: URL) throws -> String {
        try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
    }

    private func lightImageURL() -> String {
        let svg = """
        <svg xmlns="http://www.w3.org/2000/svg" width="640" height="480">
          <rect width="640" height="480" fill="#f3f0e6"/>
          <path d="M0 360Q160 280 320 360T640 350V480H0Z" fill="#b6d3df"/>
          <circle cx="490" cy="110" r="48" fill="#fff9de"/>
          <path d="M80 270L190 130 300 270Z" fill="#657b85"/>
        </svg>
        """
        return "data:image/svg+xml;base64,\(Data(svg.utf8).base64EncodedString())"
    }

    private func ambiguousImageURL() -> String {
        let svg = """
        <svg xmlns="http://www.w3.org/2000/svg" width="200" height="120">
          <rect width="100" height="120" fill="#202020"/>
          <rect x="100" width="100" height="120" fill="#e0e0e0"/>
          <path d="M0 60H200M100 0V120" stroke="#888888" stroke-width="8"/>
        </svg>
        """
        return "data:image/svg+xml;base64,\(Data(svg.utf8).base64EncodedString())"
    }

    private func fixtureHTML() -> String {
        """
        <!doctype html>
        <html><head><meta charset="utf-8"><style>
          html, body { width: 640px; height: 480px; margin: 0; padding: 0; background-color: #ffffff; }
          #ambiguous-background {
            position: absolute; left: 220px; top: 180px; width: 200px; height: 120px;
            background-image: url("\(ambiguousImageURL())"); background-size: 100% 100%; background-repeat: no-repeat;
          }
        </style></head>
        <body style="background-image: url('\(lightImageURL())'); background-size: 640px 480px; background-repeat: no-repeat;">
          <div id="ambiguous-background"></div>
        </body></html>
        """
    }
}

@main
private struct AppearanceBackgroundPreservationTest {
    @MainActor
    static func main() {
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        let regression = BackgroundPixelRegression()
        do {
            try regression.start()
        } catch {
            fputs("appearance-background-preservation: FAIL: \(error)\n", stderr)
            exit(1)
        }
        application.run()
        exit(regression.exitCode ?? 1)
    }
}
