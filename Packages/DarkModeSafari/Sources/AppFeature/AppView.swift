import ComposableArchitecture
import Foundation
import SwiftUI

/// One app-owned preference session shared by the application's windows.
@preconcurrency
@MainActor
public final class PauseEverywhereSession {
    let preferenceStorageAvailable: Bool
    let store: StoreOf<AppFeature>

    /// Creates shared preference state and reads local setup dismissal for the application.
    public convenience init(preferenceClient: PauseEverywhereClient) {
        let setupClient = AppSetupClient.live
        var initialState = AppFeature.State()
        initialState.hasDismissedOnboarding = setupClient.hasDismissedOnboarding()
        self.init(
            preferenceClient: preferenceClient,
            setupClient: setupClient,
            initialState: initialState
        )
    }

    convenience init(preferenceClient: PauseEverywhereClient, initialState: AppFeature.State) {
        self.init(preferenceClient: preferenceClient, setupClient: .test, initialState: initialState)
    }

    init(
        preferenceClient: PauseEverywhereClient,
        setupClient: AppSetupClient,
        initialState: AppFeature.State
    ) {
        preferenceStorageAvailable = preferenceClient.isAvailable
        store = Store(initialState: initialState) {
            AppFeature()
                .dependency(\.pauseEverywhereClient, preferenceClient)
                .dependency(\.appSetupClient, setupClient)
        }
    }
}

private enum AppNavigationDestination: String, CaseIterable, Hashable, Identifiable {
    case settings
    case setup
    case applicationInformation

    var id: Self {
        self
    }

    var title: String {
        switch self {
        case .setup:
            AppFeatureStrings.setupAndRecovery
        case .settings:
            AppFeatureStrings.settings
        case .applicationInformation:
            AppFeatureStrings.applicationInformation
        }
    }

    var symbol: String {
        switch self {
        case .setup:
            "checklist"
        case .settings:
            "slider.horizontal.3"
        case .applicationInformation:
            "info.circle"
        }
    }
}

/// Shows app settings while keeping navigation local to each window.
public struct AppView: View {
    private let pauseSession: PauseEverywhereSession

    @Environment(\.horizontalSizeClass)
    private var horizontalSizeClass

    @State
    private var selection: AppNavigationDestination?

    private var store: StoreOf<AppFeature> {
        pauseSession.store
    }

    /// Creates a window backed by the app's shared preference session.
    public init(pauseSession: PauseEverywhereSession) {
        self.pauseSession = pauseSession
        _selection = State(
            initialValue: pauseSession.store.hasDismissedOnboarding ? .settings : .setup
        )
    }

    /// The adaptive settings interface for the current window.
    public var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                ForEach(AppNavigationDestination.allCases) { destination in
                    Label {
                        Text(verbatim: destination.title)
                    } icon: {
                        Image(systemName: destination.symbol)
                    }
                    .tag(destination)
                }
            }
            .listStyle(.sidebar)
            .navigationTitle(AppFeatureStrings.appTitle)
        } detail: {
            detailView
                .navigationTitle((selection ?? .settings).title)
        }
        .navigationSplitViewStyle(.balanced)
        .task {
            store.send(.task)
            store.send(.activationTask)
        }
    }

    @ViewBuilder
    private var detailView: some View {
        switch selection ?? .settings {
        case .setup:
            setupView
        case .settings:
            settingsView
        case .applicationInformation:
            applicationInformationView
        }
    }

    private var settingsView: some View {
        Form {
            if store.hasConsistentDeviceSettings {
                Section {
                    activationControl()
                } header: {
                    Text(verbatim: AppFeatureStrings.defaultActivation)
                }

                Section {
                    pauseControl
                } header: {
                    Text(verbatim: AppFeatureStrings.pauseEverywhere)
                }
            } else {
                let hasPauseFailure = store.pauseRequestFailure != nil
                let hasActivationFailure = store.activationRequestFailure != nil
                let recoveryTitle = hasPauseFailure && hasActivationFailure
                    ? AppFeatureStrings.deviceSettings
                    : hasPauseFailure
                        ? AppFeatureStrings.pauseEverywhere
                        : AppFeatureStrings.defaultActivation
                Section {
                    if hasPauseFailure && hasActivationFailure {
                        Text(verbatim: AppFeatureStrings.deviceSettingsUnavailable)
                            .font(.footnote)
                    } else if let failure = store.pauseRequestFailure {
                        Text(verbatim: failure.message)
                            .font(.footnote)
                    } else if let failure = store.activationRequestFailure {
                        Text(verbatim: failure.message)
                            .font(.footnote)
                    } else {
                        ProgressView(AppFeatureStrings.loadingDefaultActivation)
                            .font(.footnote)
                    }
                    if store.canRetryDeviceSettingsRead {
                        Button(AppFeatureStrings.retry) {
                            store.send(.retryActivationReadButtonTapped)
                        }
                        .disabled(store.isPauseRequestInFlight || store.isActivationRequestInFlight)
                    }
                } header: {
                    Text(verbatim: recoveryTitle)
                }
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private func activationControl() -> some View {
        if !pauseSession.preferenceStorageAvailable {
            Text(verbatim: AppFeatureStrings.sharedPreferencesUnavailable)
                .font(.footnote)
        } else if store.hasConsistentDeviceSettings, let displayed = store.activationSnapshot {
            switch displayed.mode {
            case .some(.schedule):
                LabeledContent {
                    Text(verbatim: DeviceActivationMode.schedule.title)
                } label: {
                    Text(verbatim: AppFeatureStrings.savedMode)
                }
                Text(verbatim: AppFeatureStrings.schedulePreserved)
                    .font(.footnote)
                activationMenu(title: AppFeatureStrings.changeDefaultActivation, displayed: displayed)
            case let .some(mode):
                activationPicker(mode: mode, displayed: displayed)
            case nil:
                LabeledContent {
                    Text(verbatim: AppFeatureStrings.notSet)
                } label: {
                    Text(verbatim: AppFeatureStrings.savedMode)
                }
                activationMenu(title: AppFeatureStrings.chooseDefaultActivation, displayed: displayed)
            }

            if store.isActivationRequestInFlight {
                ProgressView()
                    .controlSize(.small)
            }
            if let failure = store.activationRequestFailure {
                Text(verbatim: failure.message)
                    .font(.footnote)
            }
        } else if store.isActivationRequestInFlight {
            ProgressView(AppFeatureStrings.loadingDefaultActivation)
                .font(.footnote)
        } else if store.canRetryDeviceSettingsRead {
            if let failure = store.pauseRequestFailure {
                Text(verbatim: failure.message)
                    .font(.footnote)
            } else if let failure = store.activationRequestFailure {
                Text(verbatim: failure.message)
                    .font(.footnote)
            }
            Button(AppFeatureStrings.retry) {
                store.send(.retryActivationReadButtonTapped)
            }
            .disabled(store.isPauseRequestInFlight)
        } else if let failure = store.activationRequestFailure {
            Text(verbatim: failure.message)
                .font(.footnote)
        } else {
            ProgressView(AppFeatureStrings.loadingDefaultActivation)
                .font(.footnote)
        }
    }

    @ViewBuilder
    private func activationPicker(mode: DeviceActivationMode, displayed: DeviceActivationSnapshot) -> some View {
        if horizontalSizeClass == .compact {
            activationMenu(title: mode.title, displayed: displayed)
                .accessibilityLabel(Text(verbatim: AppFeatureStrings.defaultActivation))
                .accessibilityValue(Text(verbatim: mode.title))
        } else {
            Picker(
                AppFeatureStrings.defaultActivation,
                selection: Binding(
                    get: { mode },
                    set: { store.send(.defaultActivationChanged($0, displayed: displayed)) }
                )
            ) {
                ForEach(DeviceActivationMode.editableModes) { choice in
                    Text(verbatim: choice.title)
                        .tag(choice)
                }
            }
            .pickerStyle(.segmented)
            .disabled(store.isActivationRequestInFlight || store.isPauseRequestInFlight)
        }
    }

    private func activationMenu(title: String, displayed: DeviceActivationSnapshot) -> some View {
        Menu {
            ForEach(DeviceActivationMode.editableModes) { mode in
                Button {
                    store.send(.defaultActivationChanged(mode, displayed: displayed))
                } label: {
                    Text(verbatim: mode.title)
                }
            }
        } label: {
            Label {
                Text(verbatim: title)
            } icon: {
                Image(systemName: "chevron.up.chevron.down")
            }
        }
        .disabled(store.isActivationRequestInFlight || store.isPauseRequestInFlight)
    }

    @ViewBuilder
    private var pauseControl: some View {
        if !pauseSession.preferenceStorageAvailable {
            Text(verbatim: AppFeatureStrings.sharedPreferencesUnavailable)
                .font(.footnote)
        } else if store.hasConsistentDeviceSettings, let displayed = store.pauseSnapshot {
            Toggle(isOn: Binding(
                get: { displayed.isPaused },
                set: { store.send(.pauseEverywhereChanged($0, displayed: displayed)) }
            )) {
                Text(verbatim: AppFeatureStrings.pauseEverywhere)
            }
            .disabled(
                store.isPauseRequestInFlight || store.isActivationRequestInFlight ||
                    store.pauseRequestFailure == .conflictReadbackFailed
            )
            if let failure = store.pauseRequestFailure {
                Text(verbatim: failure.message)
                    .font(.footnote)
            }
        } else if let failure = store.pauseRequestFailure, !store.canRetryDeviceSettingsRead {
            Text(verbatim: failure.message)
                .font(.footnote)
        } else if store.canRetryDeviceSettingsRead {
            EmptyView()
        } else {
            ProgressView(AppFeatureStrings.loadingPauseEverywhere)
                .font(.footnote)
        }
    }

    private var setupView: some View {
        Form {
            Section {
                Text(verbatim: AppFeatureStrings.setupIntroduction)
                activationControl()
            } header: {
                Text(verbatim: AppFeatureStrings.defaultActivation)
            }

            Section {
                Text(verbatim: safariExtensionStatusDescription)
                    .font(.footnote)
                safariExtensionActions
                if store.safariSettingsHandoffFailed {
                    Text(verbatim: AppFeatureStrings.safariSettingsHandoffFailed)
                        .font(.footnote)
                }
                Text(verbatim: AppFeatureStrings.websiteAccessGuidance)
                    .font(.footnote)
            } header: {
                Text(verbatim: AppFeatureStrings.safariExtensionAccess)
            }

            Section {
                Button(AppFeatureStrings.skipForNow) {
                    store.send(.onboardingSkipped)
                    selection = .settings
                }
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private var safariExtensionActions: some View {
        #if os(macOS)
        safariExtensionButtons
        #elseif os(iOS)
        if #available(iOS 26.2, *) {
            safariExtensionButtons
        } else if #available(iOS 18, *) {
            Text(verbatim: AppFeatureStrings.manualSafariSetupIOS18AndLater)
                .font(.footnote)
        } else {
            Text(verbatim: AppFeatureStrings.manualSafariSetupIOS17)
                .font(.footnote)
        }
        #endif
    }

    @ViewBuilder
    private var safariExtensionButtons: some View {
        Button(AppFeatureStrings.checkSafariStatus) {
            store.send(.safariExtensionStatusCheckTapped)
        }
        .disabled(store.isCheckingSafariExtensionStatus || store.isOpeningSafariSettings)

        Button(AppFeatureStrings.openSafariSettings) {
            store.send(.safariSettingsTapped)
        }
        .disabled(store.isOpeningSafariSettings || store.isCheckingSafariExtensionStatus)

        if store.isCheckingSafariExtensionStatus || store.isOpeningSafariSettings {
            ProgressView()
                .controlSize(.small)
        }
    }

    private var safariExtensionStatusDescription: String {
        #if os(iOS)
        if #unavailable(iOS 26.2) {
            return AppFeatureStrings.extensionStatusUnknown
        }
        #endif

        return switch store.safariExtensionStatus {
        case .unchecked:
            AppFeatureStrings.extensionStatusNotChecked
        case .enabled:
            AppFeatureStrings.extensionStatusEnabled
        case .disabled:
            AppFeatureStrings.extensionStatusDisabled
        case .unknown:
            AppFeatureStrings.extensionStatusUnknown
        }
    }

    private var applicationInformationView: some View {
        Form {
            Section {
                if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                    LabeledContent {
                        Text(verbatim: version)
                    } label: {
                        Text(verbatim: AppFeatureStrings.version)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}
