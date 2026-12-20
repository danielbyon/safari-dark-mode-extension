import AppFeature
import Foundation
import PreferencePersistence
import SwiftUI

@main
struct DarkModeSafariApp: App {
    private let preferenceClient: PauseEverywhereClient

    init() {
        let groupIdentifier = Bundle.main.object(forInfoDictionaryKey: "AppGroupIdentifier") as? String ?? ""
        if let preferenceStore = try? AppGroupPreferenceStore.open(groupIdentifier: groupIdentifier) {
            self.preferenceClient = PauseEverywhereClient(store: preferenceStore)
        } else {
            self.preferenceClient = .unavailable
        }
    }

    var body: some Scene {
        WindowGroup {
            AppView(preferenceClient: preferenceClient)
        }
    }
}
