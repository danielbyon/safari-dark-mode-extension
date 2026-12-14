import ComposableArchitecture

@Reducer
struct AppFeature {
    @ObservableState
    struct State: Equatable {
        var isAppInformationExpanded = false
    }

    enum Action {
        case appInformationExpansionChanged(Bool)
    }

    var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case let .appInformationExpansionChanged(expanded):
                state.isAppInformationExpanded = expanded
                return .none
            }
        }
    }
}
