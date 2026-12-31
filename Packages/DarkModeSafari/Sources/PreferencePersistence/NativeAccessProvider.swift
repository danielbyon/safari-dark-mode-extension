import Foundation

/// Identifies one read for one receiver. The browser must still check that the
/// receiver belongs to the current document before it delivers the result.
public struct NativeAccessContext: Equatable, Sendable {
    public let requestID: UUID
    public let receiverID: UUID

    public init(requestID: UUID, receiverID: UUID) {
        self.requestID = requestID
        self.receiverID = receiverID
    }
}

/// A snapshot from the native authority. The provider resolves overlapping
/// routes and revocations before reporting the remaining access, if any.
public struct NativeAccessObservation: Sendable {
    public enum Route: Sendable {
        case subscription
        case permanent
    }

    public enum Boundary: Sendable {
        case finite(Date)
        case nonExpiring
    }

    public enum Outcome: Sendable {
        /// The provider has verified this route in the current account context.
        case active(route: Route, hasActiveTransaction: Bool, boundary: Boundary)
        /// A complete read or a confirmed loss of the last route established inactivity.
        case inactive
        case unknown
        case refreshing
    }

    public let context: NativeAccessContext
    /// Native access revisions advance independently of preference revisions.
    public let revision: UInt64
    public let outcome: Outcome

    public init(context: NativeAccessContext, revision: UInt64, outcome: Outcome) {
        self.context = context
        self.revision = revision
        self.outcome = outcome
    }
}

/// Supplies verified native state. After a restart, persisted grants alone
/// cannot establish active access. A failed read must not invent a revision.
public protocol NativeAccessProvider: Sendable {
    func read(_ context: NativeAccessContext) async throws -> NativeAccessObservation
}

/// Keeps receiver correlation local to the caller. Only the result goes on the wire.
public struct NativeAccessRead: Sendable {
    public enum Failure: Error {
        case contextMismatch
        case unsafeRevision
        case invalidEvidence
    }

    public let receiverID: UUID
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
        guard observation.context == context else { throw Failure.contextMismatch }
        return try Self(receiverID: context.receiverID, result: NativeAccessResult(observation))
    }
}
