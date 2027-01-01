#if DEBUG
import Foundation

/// Supplies fixed access scenarios for development builds.
/// It exercises the v3 resolver without querying a purchase store.
public actor DevelopmentNativeAccessProvider: NativeAccessProvider {
    /// Controlled access states for native receiver development.
    public enum Scenario: Equatable, Sendable {
        /// Reports an active subscription with a stable future deadline.
        case active
        /// Reports no active access route.
        case inactive
        /// Reports that the last active route was revoked.
        case revoked
        /// Reports a subscription whose deadline has passed.
        case expired
        /// Fails the read without returning an observation.
        case unavailable
    }

    /// Reasons the development provider cannot return the selected state.
    public enum Failure: Error, Equatable, Sendable {
        /// No observation is available for the selected scenario.
        case unavailable
        /// Advancing the revision would exceed JavaScript's exact integer range.
        case revisionExhausted
    }

    private static let maximumSafeRevision: UInt64 = 9_007_199_254_740_991
    // 2100-01-01T00:00:00Z remains a deterministic future boundary.
    private static let activeSubscriptionDeadline = Date(timeIntervalSince1970: 4_102_444_800)
    // 2000-01-01T00:00:00Z is always an expired boundary for current receivers.
    private static let expiredSubscriptionDeadline = Date(timeIntervalSince1970: 946_684_800)

    private var scenario: Scenario
    private var revision: UInt64 = 0

    /// Creates a provider for the selected scenario. Reads default to unavailable.
    public init(initialScenario: Scenario = .unavailable) {
        scenario = initialScenario
    }

    /// Changes the next read and advances the revision when the state changes.
    public func selectScenario(_ nextScenario: Scenario) throws {
        guard scenario != nextScenario else {
            return
        }
        guard revision < Self.maximumSafeRevision else {
            throw Failure.revisionExhausted
        }

        revision += 1
        scenario = nextScenario
    }

    /// Returns the selected observation or throws when no read is available.
    public func read(_ context: NativeAccessContext) async throws -> NativeAccessObservation {
        let outcome: NativeAccessObservation.Outcome
        switch scenario {
        case .active:
            outcome = .active(
                route: .subscription,
                hasActiveTransaction: true,
                boundary: .finite(Self.activeSubscriptionDeadline)
            )
        case .inactive,
             .revoked:
            outcome = .inactive
        case .expired:
            outcome = .active(
                route: .subscription,
                hasActiveTransaction: true,
                boundary: .finite(Self.expiredSubscriptionDeadline)
            )
        case .unavailable:
            throw Failure.unavailable
        }

        return NativeAccessObservation(context: context, revision: revision, outcome: outcome)
    }
}
#endif
