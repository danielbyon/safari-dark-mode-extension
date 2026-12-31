import Foundation

/// Identifies one read for one receiver. The browser must still check that the
/// receiver belongs to the current document before it delivers the result.
public struct NativeAccessContext: Equatable, Sendable {
    /// A fresh identifier for each read, echoed in the wire result.
    public let requestID: UUID
    /// The receiver awaiting this reply.
    public let receiverID: UUID

    /// Pairs the caller’s request with its intended receiver.
    public init(requestID: UUID, receiverID: UUID) {
        self.requestID = requestID
        self.receiverID = receiverID
    }
}

/// A snapshot from the native authority. The provider resolves overlapping
/// routes and revocations before reporting the remaining access, if any.
public struct NativeAccessObservation: Sendable {
    /// The verified purchase that supplies the effective grant.
    public enum Route: Sendable {
        /// Access ends at the subscription or grace-period deadline.
        case subscription
        /// Access has no scheduled expiry but can be revoked.
        case permanent
    }

    /// The limit supplied by the native authority.
    public enum Boundary: Sendable {
        /// The first instant at which this grant no longer applies.
        case finite(Date)
        /// A permanent grant with no scheduled end.
        case nonExpiring
    }

    /// The provider’s decision at a single access revision.
    public enum Outcome: Sendable {
        /// The provider has verified this route in the current account context.
        case active(route: Route, hasActiveTransaction: Bool, boundary: Boundary)
        /// A complete read or a confirmed loss of the last route established inactivity.
        case inactive
        /// The provider cannot establish current access.
        case unknown
        /// A refresh is in progress without usable evidence.
        case refreshing
    }

    /// The request and receiver that produced this observation.
    public let context: NativeAccessContext
    /// Native access revisions advance independently of preference revisions.
    public let revision: UInt64
    /// The effective state after the provider evaluates all routes.
    public let outcome: Outcome

    /// Binds the provider’s decision to the read and its native revision.
    public init(context: NativeAccessContext, revision: UInt64, outcome: Outcome) {
        self.context = context
        self.revision = revision
        self.outcome = outcome
    }
}

/// Supplies verified native state. After a restart, persisted grants alone
/// cannot establish active access. A failed read must not invent a revision.
public protocol NativeAccessProvider: Sendable {
    /// Returns the observation for this read or throws if none is available.
    func read(_ context: NativeAccessContext) async throws -> NativeAccessObservation
}

/// Keeps receiver correlation local to the caller. Only the result goes on the wire.
public struct NativeAccessRead: Sendable {
    /// Reasons a completed observation cannot produce a reply.
    public enum Failure: Error {
        /// The provider returned another request’s or receiver’s observation.
        case contextMismatch
        /// The revision exceeds JavaScript’s safe integer range.
        case unsafeRevision
        /// The grant lacks transaction support or a usable boundary for its route.
        case invalidEvidence
    }

    /// The receiver whose identifier matched the observation.
    public let receiverID: UUID
    /// The checked payload for this request.
    public let result: NativeAccessResult

    private init(receiverID: UUID, result: NativeAccessResult) {
        self.receiverID = receiverID
        self.result = result
    }

    /// Checks the reply against this invocation. The caller owns request
    /// supersession and revision ordering across reads.
    public static func resolve(
        context: NativeAccessContext,
        using provider: any NativeAccessProvider
    ) async throws -> Self {
        try Task.checkCancellation()
        let observation = try await provider.read(context)
        try Task.checkCancellation()
        guard observation.context == context else {
            throw Failure.contextMismatch
        }

        return try Self(receiverID: context.receiverID, result: NativeAccessResult(observation))
    }
}
