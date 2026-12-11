import Foundation
import NativePreferences
import SwiftUI

@main
struct AppearanceSampleApp: App {
    var body: some Scene {
        WindowGroup {
            AppearanceSampleHost()
        }
    }
}

@MainActor
private struct AppearanceSampleHost: View {
    @State
    private var sample: PreferenceSampleView?
    @State
    private var failure: String?
    @State
    private var retry = 0

    var body: some View {
        Group {
            if let sample {
                sample
            } else if let failure {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Could not open the appearance sample").font(.headline)
                    Text(failure).textSelection(.enabled)
                    Button("Retry") { retry += 1 }
                }
                .padding()
            } else {
                ProgressView("Opening the appearance sample")
            }
        }
        .task(id: retry) { await openSample() }
    }

    private func openSample() async {
        do {
            let environment = ProcessInfo.processInfo.environment
            let database = try Self.databaseURL(environment: environment)
            let resolverURL = URL(fileURLWithPath: environment["PREFERENCE_RESOLVER_PATH"] ?? Self.defaultResolverPath)
            let resolverBytes = try Data(contentsOf: resolverURL)
            let rendererDirectory = URL(
                fileURLWithPath: environment["PREFERENCE_RENDERER_PATH"] ?? Self.defaultRendererDirectory,
                isDirectory: true
            )
            let rendererScripts = try Self.rendererScriptPaths.map {
                try Data(contentsOf: rendererDirectory.appendingPathComponent($0))
            }
            let inlineStyleBridge = try Data(
                contentsOf: rendererDirectory.appendingPathComponent("main-world/inline-style-bridge.js")
            )
            sample = try await PreferenceSampleView.open(
                address: environment["PREFERENCE_SAMPLE_URL"] ?? "https://example.com/appearance-sample",
                database: database,
                resolverBytes: resolverBytes,
                rendererScripts: rendererScripts,
                inlineStyleBridgeBytes: inlineStyleBridge
            )
            failure = nil
        } catch {
            failure = String(describing: error)
        }
    }

    private static func databaseURL(environment: [String: String]) throws -> URL {
        if let path = environment["PREFERENCE_STORE_PATH"], !path.isEmpty {
            return URL(fileURLWithPath: path)
        }
        guard let applicationSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first else {
            throw CocoaError(.fileNoSuchFile)
        }
        let directory = applicationSupport.appendingPathComponent("PreferenceContractsAppearanceSample", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("preferences.sqlite")
    }

    private static var defaultResolverPath: String {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Web/dist/resolver.js")
            .path
    }

    private static var defaultRendererDirectory: String {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("WebsiteRenderer/.build", isDirectory: true)
            .path
    }

    private static let rendererScriptPaths = [
        "vendor/darkreader.js",
        "isolated/inline-style-lease.mjs",
        "isolated/applied-effect.mjs",
        "isolated/appearance-renderer.mjs",
    ]
}
