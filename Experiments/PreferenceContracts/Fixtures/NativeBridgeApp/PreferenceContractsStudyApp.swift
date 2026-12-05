import AppKit
import BridgeControls
import Foundation
import OSLog
import SwiftUI

/// Launches the bridge controls in a single, system-managed macOS window.
@main
struct PreferenceContractsStudyApp: App {
    var body: some Scene {
        WindowGroup("Preference Contracts Study") {
            NativeBridgeControlWindow()
                .frame(minWidth: 520, minHeight: 240, alignment: .topLeading)
        }
    }
}

private struct NativeBridgeControlWindow: View {
    @State private var launchStatus = "launch-status=pending"

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            BridgeControlView(group: "HSX7X97PF8.PreferenceContractsStudy")
            Text(launchStatus)
                .font(.caption)
                .textSelection(.enabled)
                .accessibilityIdentifier("launch-status")
        }
        .background(
            WindowPresentationProbe { statusLine in
                launchStatus = statusLine
            }
        )
    }
}

/// Records window presentation in the app's sandbox, separate from shared preferences.
@MainActor
private enum LaunchStatusRecorder {
    private static let launchID = UUID().uuidString
    private static let logger = Logger(
        subsystem: "com.danielbyon.PreferenceContractsStudy",
        category: "Launch"
    )

    @discardableResult
    static func record(stage: String, window: NSWindow?) -> Bool {
        let snapshot = WindowPresentationSnapshot(window: window)
        let object: [String: Any] = [
            "launchID": launchID,
            "stage": stage,
            "recordedAt": ISO8601DateFormatter().string(from: Date()),
            "processID": snapshot.processID,
            "bundleIdentifier": snapshot.bundleIdentifier,
            "windowTitle": snapshot.windowTitle,
            "windowVisible": snapshot.windowVisible,
            "windowKey": snapshot.windowKey,
            "appActive": snapshot.appActive,
            "activationPolicy": snapshot.activationPolicy
        ]

        do {
            let supportDirectory = try FileManager.default.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
            let directory = supportDirectory.appendingPathComponent(
                "PreferenceContractsStudy",
                isDirectory: true
            )
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
            let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
            try data.write(to: directory.appendingPathComponent("launch-status.json"), options: .atomic)
            logger.info(
                "stage=\(stage, privacy: .public) pid=\(snapshot.processID, privacy: .public) window-visible=\(snapshot.windowVisible, privacy: .public)"
            )
            return true
        } catch {
            logger.error("Could not write launch status: \(String(describing: error), privacy: .public)")
            return false
        }
    }
}

private struct WindowPresentationSnapshot {
    let processID: Int
    let bundleIdentifier: String
    let windowTitle: String
    let windowVisible: Bool
    let windowKey: Bool
    let appActive: Bool
    let activationPolicy: String

    init(window: NSWindow?) {
        processID = Int(ProcessInfo.processInfo.processIdentifier)
        bundleIdentifier = Bundle.main.bundleIdentifier ?? ""
        windowTitle = window?.title ?? ""
        windowVisible = window?.isVisible ?? false
        windowKey = window?.isKeyWindow ?? false
        appActive = NSApp.isActive
        switch NSApp.activationPolicy() {
        case .regular:
            activationPolicy = "regular"
        case .accessory:
            activationPolicy = "accessory"
        case .prohibited:
            activationPolicy = "prohibited"
        @unknown default:
            activationPolicy = "unknown"
        }
    }

    var statusLine: String {
        "launch-status pid=\(processID) window-visible=\(windowVisible) window-key=\(windowKey) app-active=\(appActive) activation-policy=\(activationPolicy)"
    }
}

/// Observes the `NSWindow` attached to the SwiftUI scene and records its visibility.
private struct WindowPresentationProbe: NSViewRepresentable {
    let onChange: (String) -> Void

    func makeNSView(context: Context) -> WindowPresentationObservationView {
        WindowPresentationObservationView(onChange: onChange)
    }

    func updateNSView(_ view: WindowPresentationObservationView, context: Context) {
        view.onChange = onChange
    }
}

@MainActor
private final class WindowPresentationObservationView: NSView {
    var onChange: (String) -> Void
    private var observers: [NSObjectProtocol] = []

    init(onChange: @escaping (String) -> Void) {
        self.onChange = onChange
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is unavailable")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        removeObservers()

        if let window {
            observe(NSWindow.didBecomeKeyNotification, object: window)
            observe(NSWindow.didBecomeMainNotification, object: window)
            observe(NSApplication.didBecomeActiveNotification, object: NSApp)
        }

        Task { @MainActor [weak self] in
            self?.recordCurrentState()
        }
    }

    private func observe(_ name: Notification.Name, object: Any?) {
        let observer = NotificationCenter.default.addObserver(
            forName: name,
            object: object,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.recordCurrentState()
            }
        }
        observers.append(observer)
    }

    private func removeObservers() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
    }

    private func recordCurrentState() {
        let snapshot = WindowPresentationSnapshot(window: window)
        let stage: String
        if window == nil {
            stage = "window-not-attached"
        } else if snapshot.windowVisible {
            stage = "window-visible"
        } else {
            stage = "window-attached"
        }
        let statusFileWritten = LaunchStatusRecorder.record(stage: stage, window: window)
        let status = statusFileWritten
            ? snapshot.statusLine + " status-file=written"
            : snapshot.statusLine + " status-file=error"
        onChange(status)
    }
}
