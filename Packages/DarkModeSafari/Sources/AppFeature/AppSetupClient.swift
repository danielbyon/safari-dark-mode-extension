import ComposableArchitecture
import Foundation
import SafariServices

/// Reads local setup state and performs the Safari actions requested by the setup screen.
struct AppSetupClient: Sendable {
    enum ExtensionStatus: Equatable, Sendable {
        case unchecked
        case enabled
        case disabled
        case unknown
    }

    static let dismissalKey = "hasDismissedFirstRunSetup"

    var hasDismissedOnboarding: @Sendable () -> Bool
    var dismissOnboarding: @Sendable () -> Void
    var readExtensionStatus: @Sendable () async -> Bool?
    var openExtensionSettings: @Sendable () async -> Bool

    init(
        hasDismissedOnboarding: @escaping @Sendable () -> Bool,
        dismissOnboarding: @escaping @Sendable () -> Void,
        readExtensionStatus: @escaping @Sendable () async -> Bool?,
        openExtensionSettings: @escaping @Sendable () async -> Bool
    ) {
        self.hasDismissedOnboarding = hasDismissedOnboarding
        self.dismissOnboarding = dismissOnboarding
        self.readExtensionStatus = readExtensionStatus
        self.openExtensionSettings = openExtensionSettings
    }

    static let live = Self(
        hasDismissedOnboarding: {
            UserDefaults.standard.bool(forKey: dismissalKey)
        },
        dismissOnboarding: {
            UserDefaults.standard.set(true, forKey: dismissalKey)
        },
        readExtensionStatus: {
            await readSafariExtensionStatus()
        },
        openExtensionSettings: {
            await openSafariExtensionSettings()
        }
    )

    static let test = Self(
        hasDismissedOnboarding: { false },
        dismissOnboarding: {},
        readExtensionStatus: { nil },
        openExtensionSettings: { false }
    )

    /// Reads Safari's extension-wide enabled state. Safari does not report per-site grants here.
    private static func readSafariExtensionStatus() async -> Bool? {
        guard let identifier = extensionIdentifier() else { return nil }

        #if os(macOS)
        do {
            let state = try await SFSafariExtensionManager.stateOfSafariExtension(withIdentifier: identifier)
            return state.isEnabled
        } catch {
            return nil
        }
        #elseif os(iOS)
        if #available(iOS 26.2, *) {
            do {
                let state = try await SFSafariExtensionManager.stateOfExtension(withIdentifier: identifier)
                return state.isEnabled
            } catch {
                return nil
            }
        }
        return nil
        #else
        return nil
        #endif
    }

    private static func openSafariExtensionSettings() async -> Bool {
        guard let identifier = extensionIdentifier() else { return false }

        #if os(macOS)
        do {
            try await SFSafariApplication.showPreferencesForExtension(withIdentifier: identifier)
            return true
        } catch {
            return false
        }
        #elseif os(iOS)
        if #available(iOS 26.2, *) {
            do {
                try await SFSafariSettings.openExtensionsSettings(forIdentifiers: [identifier])
                return true
            } catch {
                return false
            }
        }
        return false
        #else
        return false
        #endif
    }

    private static func extensionIdentifier() -> String? {
        guard let applicationIdentifier = Bundle.main.bundleIdentifier, !applicationIdentifier.isEmpty else {
            return nil
        }
        return "\(applicationIdentifier).Extension"
    }
}

private enum AppSetupClientKey: DependencyKey {
    static let liveValue = AppSetupClient.live
    static let testValue = AppSetupClient.test
}

extension DependencyValues {
    var appSetupClient: AppSetupClient {
        get { self[AppSetupClientKey.self] }
        set { self[AppSetupClientKey.self] = newValue }
    }
}
