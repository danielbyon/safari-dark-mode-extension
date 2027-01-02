import ComposableArchitecture
import Foundation
import Testing
@testable import AppFeature

@MainActor
struct AppSetupFeatureTests {
    @Test
    func skipPersistsOnlyLocalOnboardingDismissal() async throws {
        let suiteName = "AppSetupFeatureTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let client = AppSetupClient(
            hasDismissedOnboarding: {
                UserDefaults(suiteName: suiteName)?.bool(forKey: AppSetupClient.dismissalKey) ?? false
            },
            dismissOnboarding: {
                UserDefaults(suiteName: suiteName)?.set(true, forKey: AppSetupClient.dismissalKey)
            },
            readExtensionStatus: { nil },
            openExtensionSettings: { false }
        )
        var initialState = AppFeature.State()
        initialState.hasStartedPauseRead = true
        initialState.pauseSnapshot = PauseEverywhereSnapshot(
            isPaused: false,
            revision: 7,
            incarnation: "skip-test"
        )
        initialState.hasStartedActivationRead = true
        initialState.activationSnapshot = DeviceActivationSnapshot(
            mode: .followSystem,
            revision: 7,
            incarnation: "skip-test"
        )
        let store = TestStore(initialState: initialState) {
            AppFeature()
                .dependency(\.appSetupClient, client)
        }

        #expect(!defaults.bool(forKey: AppSetupClient.dismissalKey))
        await store.send(.onboardingSkipped) {
            $0.hasDismissedOnboarding = true
        }

        #expect(defaults.bool(forKey: AppSetupClient.dismissalKey))
        #expect(client.hasDismissedOnboarding())
        #expect(store.state.activationSnapshot?.mode == .followSystem)
        #expect(store.state.pauseSnapshot?.isPaused == false)
        #expect(store.state.safariExtensionStatus == .unchecked)
    }

    @Test
    func statusCheckAndSettingsHandoffUseInjectedSeams() async {
        let client = AppSetupClient(
            hasDismissedOnboarding: { false },
            dismissOnboarding: {},
            readExtensionStatus: { nil },
            openExtensionSettings: { false }
        )
        let store = TestStore(initialState: AppFeature.State()) {
            AppFeature()
                .dependency(\.appSetupClient, client)
        }

        await store.send(.safariExtensionStatusCheckTapped) {
            $0.isCheckingSafariExtensionStatus = true
        }
        await store.receive(\.safariExtensionStatusCheckCompleted, nil) {
            $0.isCheckingSafariExtensionStatus = false
            $0.safariExtensionStatus = .unknown
        }

        await store.send(.safariSettingsTapped) {
            $0.isOpeningSafariSettings = true
            $0.safariSettingsHandoffFailed = false
        }
        await store.receive(\.safariSettingsHandoffCompleted, false) {
            $0.isOpeningSafariSettings = false
            $0.safariSettingsHandoffFailed = true
        }
    }

    @Test
    func enabledStatusSuccessfulHandoffAndDisabledStatusUseInjectedSeams() async {
        let client = AppSetupClient(
            hasDismissedOnboarding: { false },
            dismissOnboarding: {},
            readExtensionStatus: { true },
            openExtensionSettings: { true }
        )
        let store = TestStore(initialState: AppFeature.State()) {
            AppFeature()
                .dependency(\.appSetupClient, client)
        }

        await store.send(.safariExtensionStatusCheckTapped) {
            $0.isCheckingSafariExtensionStatus = true
        }
        await store.receive(\.safariExtensionStatusCheckCompleted, true) {
            $0.isCheckingSafariExtensionStatus = false
            $0.safariExtensionStatus = .enabled
        }
        await store.send(.safariSettingsTapped) {
            $0.isOpeningSafariSettings = true
            $0.safariSettingsHandoffFailed = false
        }
        await store.receive(\.safariSettingsHandoffCompleted, true) {
            $0.isOpeningSafariSettings = false
            $0.safariSettingsHandoffFailed = false
        }

        let disabledClient = AppSetupClient(
            hasDismissedOnboarding: { false },
            dismissOnboarding: {},
            readExtensionStatus: { false },
            openExtensionSettings: { false }
        )
        let disabledStore = TestStore(initialState: AppFeature.State()) {
            AppFeature()
                .dependency(\.appSetupClient, disabledClient)
        }
        await disabledStore.send(.safariExtensionStatusCheckTapped) {
            $0.isCheckingSafariExtensionStatus = true
        }
        await disabledStore.receive(\.safariExtensionStatusCheckCompleted, false) {
            $0.isCheckingSafariExtensionStatus = false
            $0.safariExtensionStatus = .disabled
        }
    }

    @Test
    func scheduledDefaultCanChangeToAnEditableActivationMode() async {
        let displayed = DeviceActivationSnapshot(mode: .schedule, revision: 7, incarnation: "device")
        let initialState = AppFeature.State(
            hasStartedPauseRead: true,
            pauseSnapshot: PauseEverywhereSnapshot(isPaused: false, revision: 7, incarnation: "device"),
            hasStartedActivationRead: true,
            activationSnapshot: displayed
        )
        let client = PauseEverywhereClient(
            isAvailable: true,
            load: {
                DeviceSettingsSnapshot(
                    version: 1,
                    operationID: nil,
                    revision: 7,
                    scope: .device,
                    incarnation: "device",
                    isPaused: false,
                    activationMode: .schedule
                )
            },
            savePause: { _, _, _, _ in throw DeviceSettingsClientError.unavailable },
            saveActivation: { mode, operationID, baseRevision, expectedIncarnation in
                DeviceSettingsSnapshot(
                    version: 1,
                    operationID: operationID,
                    revision: baseRevision + 1,
                    scope: .device,
                    incarnation: expectedIncarnation ?? "device",
                    isPaused: false,
                    activationMode: mode
                )
            }
        )
        let store = TestStore(initialState: initialState) {
            AppFeature()
                .dependency(\.pauseEverywhereClient, client)
                .dependency(\.uuid, .incrementing)
        }
        store.exhaustivity = .off

        await store.send(.defaultActivationChanged(.followSystem, displayed: displayed))
        await store.receive(\.activationRequestCompleted)

        #expect(store.state.activationSnapshot?.mode == .followSystem)
    }
}
