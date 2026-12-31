import Foundation

/// The version 3 access payload. A receiver can use finite evidence only
/// before the original deadline, even if delivery took longer than expected.
public struct NativeAccessResult: Encodable, Sendable {
    /// The native access state at the reported revision.
    public enum Status: String, Encodable, Sendable {
        /// A verified route supplies evidence that the receiver must check.
        case valid
        /// The authority confirmed that no active route remains.
        case inactive
        /// The authority could not determine current access.
        case unknown
        /// A refresh is underway without usable evidence.
        case refreshing
    }

    /// The validity information a receiver needs to evaluate a grant.
    public struct Evidence: Encodable, Sendable {
        /// The deadline or explicit absence of a scheduled expiry.
        public enum Validity: Encodable, Sendable {
            /// The exclusive deadline in milliseconds since the Unix epoch.
            case finite(validUntilMilliseconds: Double)
            /// Permanent access that remains subject to revocation.
            case nonExpiring

            private enum CodingKeys: CodingKey {
                case kind
                case validUntil
            }

            /// Writes the validity kind and includes a deadline only for finite grants.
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

        /// The boundary verified for the effective route.
        public let validity: Validity
    }

    /// The wire format version for correlated access replies.
    public let version = 3
    /// The original request UUID in lowercase.
    public let requestID: String
    /// The native access revision used to order replies.
    public let revision: UInt64
    /// The outcome of the native read.
    public let status: Status
    /// Present only when the native authority reports valid access.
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
            guard hasActiveTransaction else {
                throw NativeAccessRead.Failure.invalidEvidence
            }

            status = .valid
            switch (route, boundary) {
            case let (.subscription, .finite(deadline)):
                let milliseconds = deadline.timeIntervalSince1970 * 1_000
                guard milliseconds.isFinite else {
                    throw NativeAccessRead.Failure.invalidEvidence
                }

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
