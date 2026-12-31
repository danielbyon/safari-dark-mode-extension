import Foundation

/// The version 3 access payload. A receiver can use finite evidence only
/// before the original deadline, even if delivery took longer than expected.
public struct NativeAccessResult: Encodable, Sendable {
    public enum Status: String, Encodable, Sendable {
        case valid
        case inactive
        case unknown
        case refreshing
    }

    public struct Evidence: Encodable, Sendable {
        public enum Validity: Encodable, Sendable {
            case finite(validUntilMilliseconds: Double)
            case nonExpiring

            private enum CodingKeys: CodingKey {
                case kind
                case validUntil
            }

            public func encode(to encoder: any Encoder) throws {
                var values = encoder.container(keyedBy: CodingKeys.self)
                switch self {
                case let .finite(milliseconds):
                    try values.encode("finite", forKey: .kind)
                    try values.encode(milliseconds, forKey: .validUntil)
                case .nonExpiring:
                    try values.encode("nonExpiring", forKey: .kind)
                }
            }
        }

        public let validity: Validity
    }

    public let version = 3
    public let requestID: String
    public let revision: UInt64
    public let status: Status
    public let evidence: Evidence?

    /// Projects the effective verified route without exposing transaction details.
    init(_ observation: NativeAccessObservation) throws {
        // JavaScript must be able to distinguish consecutive access revisions.
        guard observation.revision <= 9_007_199_254_740_991 else {
            throw NativeAccessRead.Failure.unsafeRevision
        }
        requestID = observation.context.requestID.uuidString.lowercased()
        revision = observation.revision
        switch observation.outcome {
        case let .active(route, hasActiveTransaction, boundary):
            guard hasActiveTransaction else { throw NativeAccessRead.Failure.invalidEvidence }
            status = .valid
            switch (route, boundary) {
            case let (.subscription, .finite(deadline)):
                let milliseconds = deadline.timeIntervalSince1970 * 1_000
                guard milliseconds.isFinite else { throw NativeAccessRead.Failure.invalidEvidence }
                evidence = Evidence(validity: .finite(validUntilMilliseconds: milliseconds))
            case (.permanent, .nonExpiring):
                evidence = Evidence(validity: .nonExpiring)
            default:
                throw NativeAccessRead.Failure.invalidEvidence
            }
        case .inactive:
            status = .inactive
            evidence = nil
        case .unknown:
            status = .unknown
            evidence = nil
        case .refreshing:
            status = .refreshing
            evidence = nil
        }
    }
}
