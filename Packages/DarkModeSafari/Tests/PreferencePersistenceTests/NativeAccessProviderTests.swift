import Foundation
import XCTest

@testable import PreferencePersistence

/// Test inputs stop at the provider boundary. Production code correlates
/// each observation and builds the payload.
private struct ControlledAccessProvider: NativeAccessProvider {
    let observe: @Sendable (NativeAccessContext) throws -> NativeAccessObservation

    func read(_ context: NativeAccessContext) async throws -> NativeAccessObservation {
        try observe(context)
    }
}

private let request = NativeAccessContext(
    requestID: UUID(uuidString: "A1B2C3D4-0000-4000-8000-000000000001")!,
    receiverID: UUID(uuidString: "12345678-1234-4000-8000-000000000002")!
)

private let subscription = NativeAccessObservation.Outcome.active(
    route: .subscription, hasActiveTransaction: true,
    boundary: .finite(Date(timeIntervalSince1970: 1_800_000_000.25))
)

final class NativeAccessProviderTests: XCTestCase {
    private func resolve(
        _ outcome: NativeAccessObservation.Outcome,
        revision: UInt64,
        context: NativeAccessContext = request
    ) async throws -> NativeAccessRead {
        try await NativeAccessRead.resolve(context: context, using: ControlledAccessProvider {
            NativeAccessObservation(context: $0, revision: revision, outcome: outcome)
        })
    }

    private func payload(_ read: NativeAccessRead) throws -> NSDictionary {
        let data = try JSONEncoder().encode(read.result)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)
    }

    func testFiniteGrantKeepsOriginalDeadlineEvenIfItExpiresInTransit() async throws {
        let read = try await resolve(subscription, revision: 0)
        XCTAssertEqual(read.receiverID, request.receiverID)
        XCTAssertEqual(try payload(read), [
            "version": 3,
            "requestID": "a1b2c3d4-0000-4000-8000-000000000001",
            "revision": 0,
            "status": "valid",
            "evidence": ["validity": ["kind": "finite", "validUntil": 1_800_000_000_250]]
        ])
    }

    func testPermanentGrantAndSubsequentLossOfLastRoute() async throws {
        let grant = try await resolve(
            .active(route: .permanent, hasActiveTransaction: true, boundary: .nonExpiring), revision: 11
        )
        XCTAssertEqual(try payload(grant), [
            "version": 3,
            "requestID": "a1b2c3d4-0000-4000-8000-000000000001",
            "revision": 11,
            "status": "valid",
            "evidence": ["validity": ["kind": "nonExpiring"]]
        ])

        let next = NativeAccessContext(
            requestID: UUID(uuidString: "ABCDEF00-1234-4000-8000-000000000003")!,
            receiverID: request.receiverID
        )
        let revoked = try await resolve(.inactive, revision: 12, context: next)
        XCTAssertEqual(try payload(revoked), [
            "version": 3,
            "requestID": "abcdef00-1234-4000-8000-000000000003",
            "revision": 12,
            "status": "inactive"
        ])
    }

    func testUnavailableAndRefreshingAreDistinctFromConfirmedInactivity() async throws {
        let outcomes: [(NativeAccessObservation.Outcome, String)] = [
            (.inactive, "inactive"), (.unknown, "unknown"), (.refreshing, "refreshing")
        ]
        for (outcome, status) in outcomes {
            let read = try await resolve(outcome, revision: 9_007_199_254_740_991)
            XCTAssertEqual(try payload(read), [
                "version": 3,
                "requestID": "a1b2c3d4-0000-4000-8000-000000000001",
                "revision": 9_007_199_254_740_991,
                "status": status
            ])
        }
    }

    func testRejectsEachMismatchedIdentifierIndependently() async throws {
        for other in [
            NativeAccessContext(requestID: request.receiverID, receiverID: request.receiverID),
            NativeAccessContext(requestID: request.requestID, receiverID: request.requestID)
        ] {
            let provider = ControlledAccessProvider { _ in
                NativeAccessObservation(context: other, revision: 7, outcome: subscription)
            }
            do {
                _ = try await NativeAccessRead.resolve(context: request, using: provider)
                XCTFail("Accepted an observation for a different request or receiver")
            } catch NativeAccessRead.Failure.contextMismatch {}
        }
    }

    func testRejectsUnsafeRevisionInsteadOfRoundingIt() async throws {
        do {
            _ = try await resolve(subscription, revision: 9_007_199_254_740_992)
            XCTFail("Accepted a revision above Number.MAX_SAFE_INTEGER")
        } catch NativeAccessRead.Failure.unsafeRevision {}
    }

    func testRejectsUnsupportedGrantsAndNonfiniteMilliseconds() async throws {
        let invalid: [NativeAccessObservation.Outcome] = [
            .active(route: .permanent, hasActiveTransaction: false, boundary: .nonExpiring),
            .active(route: .subscription, hasActiveTransaction: true, boundary: .nonExpiring),
            .active(route: .permanent, hasActiveTransaction: true, boundary: .finite(.distantFuture)),
            .active(route: .subscription, hasActiveTransaction: false, boundary: .finite(.distantFuture)),
            .active(route: .subscription, hasActiveTransaction: true,
                    boundary: .finite(Date(timeIntervalSince1970: .greatestFiniteMagnitude))),
            .active(route: .subscription, hasActiveTransaction: true,
                    boundary: .finite(Date(timeIntervalSince1970: .nan)))
        ]
        for outcome in invalid {
            do {
                _ = try await resolve(outcome, revision: 3)
                XCTFail("Accepted unsupported evidence")
            } catch NativeAccessRead.Failure.invalidEvidence {}
        }
    }

    func testProviderFailureDoesNotBecomeAnAccessDecision() async throws {
        enum Failure: Error { case offline }
        let provider = ControlledAccessProvider { _ in throw Failure.offline }
        do {
            _ = try await NativeAccessRead.resolve(context: request, using: provider)
            XCTFail("Returned a result without an observation")
        } catch Failure.offline {}
    }

    func testRejectsGrantReturnedDespiteCancellationDuringRead() async throws {
        let provider = ControlledAccessProvider { context in
            withUnsafeCurrentTask { $0?.cancel() }
            return NativeAccessObservation(context: context, revision: 4, outcome: subscription)
        }
        let read = Task { try await NativeAccessRead.resolve(context: request, using: provider) }
        do {
            _ = try await read.value
            XCTFail("Published a grant after cancellation")
        } catch is CancellationError {}
    }
}
