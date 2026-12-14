import ComposableArchitecture
import Testing
@testable import AppFeature

@MainActor
struct AppFeatureTests {
    @Test
    func informationStartsCollapsed() {
        #expect(!AppFeature.State().isAppInformationExpanded)
    }

    @Test
    func expandingAndCollapsingInformation() async {
        let store = TestStore(initialState: AppFeature.State()) {
            AppFeature()
        }

        await store.send(.appInformationExpansionChanged(true)) {
            $0.isAppInformationExpanded = true
        }
        await store.send(.appInformationExpansionChanged(true))
        await store.send(.appInformationExpansionChanged(false)) {
            $0.isAppInformationExpanded = false
        }
        await store.finish()
    }
}
