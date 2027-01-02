#if os(macOS)
import AppKit
import Foundation
import SnapshotTesting
import SwiftUI
import Testing
@testable import AppFeature

@MainActor
struct AppViewSnapshotTests {
    @Test
    func adaptiveSettingsAndLargeTextRecovery() {
        var readyState = AppFeature.State(
            hasStartedPauseRead: true,
            pauseSnapshot: PauseEverywhereSnapshot(isPaused: false, revision: 3, incarnation: "device"),
            hasStartedActivationRead: true,
            activationSnapshot: DeviceActivationSnapshot(mode: .followSystem, revision: 3, incarnation: "device")
        )
        readyState.hasDismissedOnboarding = true

        let compactHost = NSHostingView(rootView: AppView(pauseSession: session(initialState: readyState))
            .environment(\.horizontalSizeClass, .compact)
            .environment(\.dynamicTypeSize, .medium)
            .environment(\.colorScheme, .light)
            .environment(\.locale, Locale(identifier: "en")))
        compactHost.frame = NSRect(x: 0, y: 0, width: 390, height: 844)
        assertSnapshot(of: compactHost, as: .image, named: "compact-settings", record: .never)

        let regularHost = NSHostingView(rootView: AppView(pauseSession: session(initialState: readyState))
            .environment(\.horizontalSizeClass, .regular)
            .environment(\.dynamicTypeSize, .medium)
            .environment(\.colorScheme, .light)
            .environment(\.locale, Locale(identifier: "en")))
        regularHost.frame = NSRect(x: 0, y: 0, width: 820, height: 1_080)
        assertSnapshot(of: regularHost, as: .image, named: "regular-settings", record: .never)

        let macHost = NSHostingView(rootView: AppView(pauseSession: session(initialState: readyState))
            .environment(\.horizontalSizeClass, .regular)
            .environment(\.dynamicTypeSize, .medium)
            .environment(\.colorScheme, .light)
            .environment(\.locale, Locale(identifier: "en")))
        macHost.frame = NSRect(x: 0, y: 0, width: 1_180, height: 820)
        assertSnapshot(of: macHost, as: .image, named: "mac-settings", record: .never)

        var recoveryState = AppFeature.State(
            hasStartedPauseRead: true,
            pauseRequestFailure: .conflictReadbackFailed,
            hasStartedActivationRead: true,
            activationRequestFailure: .conflictReadbackFailed
        )
        recoveryState.hasDismissedOnboarding = true
        let recoveryHost = NSHostingView(rootView: AppView(pauseSession: session(initialState: recoveryState))
            .environment(\.horizontalSizeClass, .compact)
            .environment(\.dynamicTypeSize, .accessibility3)
            .environment(\.colorScheme, .light)
            .environment(\.locale, Locale(identifier: "en")))
        recoveryHost.frame = NSRect(x: 0, y: 0, width: 390, height: 844)
        assertSnapshot(of: recoveryHost, as: .image, named: "large-text-recovery", record: .never)
    }

    @Test
    @MainActor
    func setupAndRecoveryShowStatusAndPermissionGuidance() {
        var setupState = AppFeature.State()
        setupState.hasStartedPauseRead = true
        setupState.pauseSnapshot = PauseEverywhereSnapshot(
            isPaused: false,
            revision: 7,
            incarnation: "setup-snapshot"
        )
        setupState.hasStartedActivationRead = true
        setupState.activationSnapshot = DeviceActivationSnapshot(
            mode: .followSystem,
            revision: 7,
            incarnation: "setup-snapshot"
        )

        let setupHost = NSHostingView(
            rootView: AppView(pauseSession: session(initialState: setupState))
                .environment(\.horizontalSizeClass, .regular)
                .environment(\.colorScheme, .light)
        )
        setupHost.frame = NSRect(x: 0, y: 0, width: 820, height: 1_080)
        assertSnapshot(of: setupHost, as: .image, named: "setup-first-run", record: .never)

        var recoveryState = setupState
        recoveryState.safariExtensionStatus = .unknown
        recoveryState.safariSettingsHandoffFailed = true

        let recoveryHost = NSHostingView(
            rootView: AppView(pauseSession: session(initialState: recoveryState))
                .environment(\.horizontalSizeClass, .regular)
                .environment(\.colorScheme, .light)
        )
        recoveryHost.frame = NSRect(x: 0, y: 0, width: 820, height: 1_080)
        assertSnapshot(of: recoveryHost, as: .image, named: "setup-recovery-unknown", record: .never)
    }

    private func session(initialState: AppFeature.State) -> PauseEverywhereSession {
        let client = PauseEverywhereClient(
            isAvailable: true,
            load: {
                DeviceSettingsSnapshot(
                    version: 1,
                    operationID: nil,
                    revision: 3,
                    scope: .device,
                    incarnation: "device",
                    isPaused: false,
                    activationMode: .followSystem
                )
            },
            savePause: { isPaused, operationID, revision, incarnation in
                DeviceSettingsSnapshot(
                    version: 1,
                    operationID: operationID,
                    revision: revision + 1,
                    scope: .device,
                    incarnation: incarnation ?? "device",
                    isPaused: isPaused,
                    activationMode: .followSystem
                )
            },
            saveActivation: { mode, operationID, revision, incarnation in
                DeviceSettingsSnapshot(
                    version: 1,
                    operationID: operationID,
                    revision: revision + 1,
                    scope: .device,
                    incarnation: incarnation ?? "device",
                    isPaused: false,
                    activationMode: mode
                )
            }
        )
        return PauseEverywhereSession(preferenceClient: client, initialState: initialState)
    }
}
#endif

#if os(iOS)
import SnapshotTesting
import SwiftUI
import Testing
import UIKit
@testable import AppFeature

@MainActor
struct AppViewSimulatorSnapshotTests {
    @Test
    func settingsFitPhoneAndPadNavigationHosts() {
        let snapshot = DeviceSettingsSnapshot(
            version: 1,
            operationID: nil,
            revision: 3,
            scope: .device,
            incarnation: "device",
            isPaused: false,
            activationMode: .followSystem
        )
        // These snapshots exercise Settings after onboarding has been dismissed.
        var initialState = AppFeature.State(
            hasStartedPauseRead: true,
            pauseSnapshot: snapshot.pauseSnapshot,
            hasStartedActivationRead: true,
            activationSnapshot: snapshot.activationSnapshot
        )
        initialState.hasDismissedOnboarding = true
        let session = PauseEverywhereSession(preferenceClient: PauseEverywhereClient(
            isAvailable: true,
            load: { snapshot },
            savePause: { value, id, revision, incarnation in
                DeviceSettingsSnapshot(
                    version: 1,
                    operationID: id,
                    revision: revision + 1,
                    scope: .device,
                    incarnation: incarnation ?? "device",
                    isPaused: value,
                    activationMode: .followSystem
                )
            },
            saveActivation: { mode, id, revision, incarnation in
                DeviceSettingsSnapshot(
                    version: 1,
                    operationID: id,
                    revision: revision + 1,
                    scope: .device,
                    incarnation: incarnation ?? "device",
                    isPaused: false,
                    activationMode: mode
                )
            }
        ), initialState: initialState)

        let phoneTraits = UITraitCollection { traits in
            traits.userInterfaceIdiom = .phone
            traits.displayScale = 3
            traits.userInterfaceStyle = .light
        }
        let padTraits = UITraitCollection { traits in
            traits.userInterfaceIdiom = .pad
            traits.displayScale = 2
            traits.userInterfaceStyle = .light
        }

        let phone = UIHostingController(rootView: AppView(pauseSession: session)
            .environment(\.horizontalSizeClass, .compact)
            .environment(\.dynamicTypeSize, .medium)
            .environment(\.colorScheme, .light)
            .environment(\.locale, Locale(identifier: "en")))
        phone.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        let pad = UIHostingController(rootView: AppView(pauseSession: session)
            .environment(\.horizontalSizeClass, .regular)
            .environment(\.dynamicTypeSize, .medium)
            .environment(\.colorScheme, .light)
            .environment(\.locale, Locale(identifier: "en")))
        pad.view.frame = CGRect(x: 0, y: 0, width: 1_024, height: 1_366)

        // Native view rendering follows the simulator idiom, so each run checks its matching host.
        switch UIDevice.current.userInterfaceIdiom {
        case .phone:
            assertSnapshot(
                of: phone.view,
                as: .image(traits: phoneTraits),
                named: "iphone-settings",
                record: .never
            )
        case .pad:
            assertSnapshot(
                of: pad.view,
                as: .image(traits: padTraits),
                named: "ipad-settings",
                record: .never
            )
        default:
            Issue.record("Settings snapshots support iPhone and iPad simulators only.")
        }
    }
}
#endif
