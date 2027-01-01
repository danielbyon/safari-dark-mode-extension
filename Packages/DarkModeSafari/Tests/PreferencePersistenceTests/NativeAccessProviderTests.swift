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

private func makeRequest(
    requestID: String = "A1B2C3D4-0000-4000-8000-000000000001",
    receiverID: String = "12345678-1234-4000-8000-000000000002"
) throws -> NativeAccessContext {
    try NativeAccessContext(
        requestID: XCTUnwrap(UUID(uuidString: requestID)),
        receiverID: XCTUnwrap(UUID(uuidString: receiverID))
    )
}

private let subscription = NativeAccessObservation.Outcome.active(
    route: .subscription,
    hasActiveTransaction: true,
    boundary: .finite(Date(timeIntervalSince1970: 1_800_000_000.25))
)

final class NativeAccessProviderTests: XCTestCase {
    private func resolve(
        _ outcome: NativeAccessObservation.Outcome,
        revision: UInt64,
        context: NativeAccessContext
    ) async throws -> NativeAccessRead {
        try await NativeAccessRead.resolve(context: context, using: ControlledAccessProvider {
            NativeAccessObservation(context: $0, revision: revision, outcome: outcome)
        })
    }

    private func assertPayload(
        _ read: NativeAccessRead,
        equals expected: [String: Any],
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let actual = try encoder.encode(read.result)
        let reference = try JSONSerialization.data(withJSONObject: expected, options: [.sortedKeys])
        XCTAssertEqual(actual, reference, file: file, line: line)
    }

    func testFiniteGrantKeepsOriginalDeadlineEvenIfItExpiresInTransit() async throws {
        let request = try makeRequest()
        let read = try await resolve(subscription, revision: 0, context: request)
        XCTAssertEqual(read.receiverID, request.receiverID)
        try assertPayload(read, equals: [
            "version": 3,
            "requestID": "a1b2c3d4-0000-4000-8000-000000000001",
            "revision": 0,
            "status": "valid",
            "evidence": ["validity": ["kind": "finite", "validUntil": 1_800_000_000_250]],
        ])
    }

    func testPermanentGrantAndSubsequentLossOfLastRoute() async throws {
        let request = try makeRequest()
        let grant = try await resolve(
            .active(route: .permanent, hasActiveTransaction: true, boundary: .nonExpiring),
            revision: 11,
            context: request
        )
        try assertPayload(grant, equals: [
            "version": 3,
            "requestID": "a1b2c3d4-0000-4000-8000-000000000001",
            "revision": 11,
            "status": "valid",
            "evidence": ["validity": ["kind": "nonExpiring"]],
        ])

        let next = try NativeAccessContext(
            requestID: XCTUnwrap(UUID(uuidString: "ABCDEF00-1234-4000-8000-000000000003")),
            receiverID: request.receiverID
        )
        let revoked = try await resolve(.inactive, revision: 12, context: next)
        try assertPayload(revoked, equals: [
            "version": 3,
            "requestID": "abcdef00-1234-4000-8000-000000000003",
            "revision": 12,
            "status": "inactive",
        ])
    }

    func testUnavailableAndRefreshingAreDistinctFromConfirmedInactivity() async throws {
        let outcomes: [(NativeAccessObservation.Outcome, String)] = [
            (.inactive, "inactive"),
            (.unknown, "unknown"),
            (.refreshing, "refreshing"),
        ]
        for (outcome, status) in outcomes {
            let read = try await resolve(outcome, revision: 9_007_199_254_740_991, context: makeRequest())
            try assertPayload(read, equals: [
                "version": 3,
                "requestID": "a1b2c3d4-0000-4000-8000-000000000001",
                "revision": 9_007_199_254_740_991,
                "status": status,
            ])
        }
    }

    func testRejectsEachMismatchedIdentifierIndependently() async throws {
        let request = try makeRequest()
        for other in [
            NativeAccessContext(requestID: request.receiverID, receiverID: request.receiverID),
            NativeAccessContext(requestID: request.requestID, receiverID: request.requestID),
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
            _ = try await resolve(subscription, revision: 9_007_199_254_740_992, context: makeRequest())
            XCTFail("Accepted a revision above Number.MAX_SAFE_INTEGER")
        } catch NativeAccessRead.Failure.unsafeRevision {}
    }

    func testRejectsUnsupportedGrantsAndNonfiniteMilliseconds() async throws {
        let invalid: [NativeAccessObservation.Outcome] = [
            .active(route: .permanent, hasActiveTransaction: false, boundary: .nonExpiring),
            .active(route: .subscription, hasActiveTransaction: true, boundary: .nonExpiring),
            .active(route: .permanent, hasActiveTransaction: true, boundary: .finite(.distantFuture)),
            .active(route: .subscription, hasActiveTransaction: false, boundary: .finite(.distantFuture)),
            .active(
                route: .subscription,
                hasActiveTransaction: true,
                boundary: .finite(Date(timeIntervalSince1970: .greatestFiniteMagnitude))
            ),
            .active(
                route: .subscription,
                hasActiveTransaction: true,
                boundary: .finite(Date(timeIntervalSince1970: .nan))
            ),
        ]
        for outcome in invalid {
            do {
                _ = try await resolve(outcome, revision: 3, context: makeRequest())
                XCTFail("Accepted unsupported evidence")
            } catch NativeAccessRead.Failure.invalidEvidence {}
        }
    }

    func testProviderFailureDoesNotBecomeAnAccessDecision() async throws {
        enum Failure: Error { case offline }
        let provider = ControlledAccessProvider { _ in throw Failure.offline }
        do {
            _ = try await NativeAccessRead.resolve(context: makeRequest(), using: provider)
            XCTFail("Returned a result without an observation")
        } catch Failure.offline {}
    }

    func testRejectsGrantReturnedDespiteCancellationDuringRead() async throws {
        let provider = ControlledAccessProvider { context in
            withUnsafeCurrentTask { $0?.cancel() }
            return NativeAccessObservation(context: context, revision: 4, outcome: subscription)
        }
        let request = try makeRequest()
        let read = Task { try await NativeAccessRead.resolve(context: request, using: provider) }
        do {
            _ = try await read.value
            XCTFail("Published a grant after cancellation")
        } catch is CancellationError {}
    }

    #if DEBUG
    func testDispatcherDevelopmentAccessReadCorrelatesReceiverAndProviderLifecycle() async throws {
        let receiverID = try XCTUnwrap(UUID(uuidString: "12345678-1234-4000-8000-000000000002"))
        let provider = DevelopmentNativeAccessProvider(initialScenario: .active)
        let firstRequest = ExtensionMessageRequest(
            requestID: "A1B2C3D4-0000-4000-8000-000000000001",
            operation: "access"
        )

        let first = await ExtensionMessageDispatcher.readDevelopmentAccess(
            firstRequest,
            receiverID: receiverID,
            using: provider
        )
        XCTAssertEqual(first?.receiverID, receiverID)
        XCTAssertEqual(first?.result.status, .valid)
        XCTAssertEqual(first?.result.revision, 0)

        try await provider.selectScenario(.revoked)
        let secondRequest = ExtensionMessageRequest(
            requestID: "ABCDEF00-1234-4000-8000-000000000003",
            operation: "access"
        )
        let second = await ExtensionMessageDispatcher.readDevelopmentAccess(
            secondRequest,
            receiverID: receiverID,
            using: provider
        )
        XCTAssertEqual(second?.receiverID, receiverID)
        XCTAssertEqual(second?.result.status, .inactive)
        XCTAssertEqual(second?.result.revision, 1)
    }

    func testDispatcherDevelopmentAccessReadRejectsInvalidOrMismatchedContext() async throws {
        let receiverID = try XCTUnwrap(UUID(uuidString: "12345678-1234-4000-8000-000000000002"))
        let provider = DevelopmentNativeAccessProvider(initialScenario: .active)
        let invalidRequest = ExtensionMessageRequest(requestID: "not-a-uuid", operation: "access")
        let invalidRead = await ExtensionMessageDispatcher.readDevelopmentAccess(
            invalidRequest,
            receiverID: receiverID,
            using: provider
        )
        XCTAssertNil(invalidRead)

        let request = ExtensionMessageRequest(
            requestID: "A1B2C3D4-0000-4000-8000-000000000001",
            operation: "access"
        )
        let wrongReceiver = try XCTUnwrap(UUID(uuidString: "87654321-4321-4000-8000-000000000004"))
        let mismatchedProvider = ControlledAccessProvider { context in
            NativeAccessObservation(
                context: NativeAccessContext(requestID: context.requestID, receiverID: wrongReceiver),
                revision: 0,
                outcome: subscription
            )
        }
        let mismatchedRead = await ExtensionMessageDispatcher.readDevelopmentAccess(
            request,
            receiverID: receiverID,
            using: mismatchedProvider
        )
        XCTAssertNil(mismatchedRead)
    }

    func testDispatcherDevelopmentAccessReadKeepsUnavailableDefaultFailClosed() async throws {
        let request = ExtensionMessageRequest(
            requestID: "A1B2C3D4-0000-4000-8000-000000000001",
            operation: "access"
        )
        let receiverID = try XCTUnwrap(UUID(uuidString: "12345678-1234-4000-8000-000000000002"))
        let provider = DevelopmentNativeAccessProvider()

        let read = await ExtensionMessageDispatcher.readDevelopmentAccess(
            request,
            receiverID: receiverID,
            using: provider
        )
        XCTAssertNil(read)
    }

    func testDevelopmentProviderCorrelatesDistinctRequestsWithStableEvidence() async throws {
        let provider = DevelopmentNativeAccessProvider(initialScenario: .active)
        let firstContext = try makeRequest()
        let secondContext = try makeRequest(
            requestID: "ABCDEF00-1234-4000-8000-000000000003",
            receiverID: "87654321-4321-4000-8000-000000000004"
        )

        let first = try await NativeAccessRead.resolve(context: firstContext, using: provider)
        try await provider.selectScenario(.active)
        let second = try await NativeAccessRead.resolve(context: secondContext, using: provider)

        XCTAssertEqual(first.receiverID, firstContext.receiverID)
        XCTAssertEqual(second.receiverID, secondContext.receiverID)
        try assertPayload(first, equals: [
            "version": 3,
            "requestID": "a1b2c3d4-0000-4000-8000-000000000001",
            "revision": 0,
            "status": "valid",
            "evidence": ["validity": ["kind": "finite", "validUntil": 4_102_444_800_000]],
        ])
        try assertPayload(second, equals: [
            "version": 3,
            "requestID": "abcdef00-1234-4000-8000-000000000003",
            "revision": 0,
            "status": "valid",
            "evidence": ["validity": ["kind": "finite", "validUntil": 4_102_444_800_000]],
        ])
    }

    func testDevelopmentProviderReportsInactiveAndRevokedWithoutEvidence() async throws {
        let inactiveProvider = DevelopmentNativeAccessProvider(initialScenario: .inactive)
        let inactiveContext = try makeRequest()
        let inactive = try await NativeAccessRead.resolve(context: inactiveContext, using: inactiveProvider)
        try assertPayload(inactive, equals: [
            "version": 3,
            "requestID": "a1b2c3d4-0000-4000-8000-000000000001",
            "revision": 0,
            "status": "inactive",
        ])

        let revocationProvider = DevelopmentNativeAccessProvider(initialScenario: .active)
        _ = try await NativeAccessRead.resolve(context: inactiveContext, using: revocationProvider)
        try await revocationProvider.selectScenario(.revoked)
        let revokedContext = try makeRequest(
            requestID: "ABCDEF00-1234-4000-8000-000000000005",
            receiverID: "87654321-4321-4000-8000-000000000006"
        )
        let revoked = try await NativeAccessRead.resolve(context: revokedContext, using: revocationProvider)
        try assertPayload(revoked, equals: [
            "version": 3,
            "requestID": "abcdef00-1234-4000-8000-000000000005",
            "revision": 1,
            "status": "inactive",
        ])
    }

    func testDevelopmentProviderPreservesExpiredFiniteDeadline() async throws {
        let provider = DevelopmentNativeAccessProvider(initialScenario: .expired)
        let context = try makeRequest()
        let read = try await NativeAccessRead.resolve(context: context, using: provider)

        try assertPayload(read, equals: [
            "version": 3,
            "requestID": "a1b2c3d4-0000-4000-8000-000000000001",
            "revision": 0,
            "status": "valid",
            "evidence": ["validity": ["kind": "finite", "validUntil": 946_684_800_000]],
        ])
    }

    func testDevelopmentProviderUnavailableThrowsWithoutProducingAResult() async throws {
        let provider = DevelopmentNativeAccessProvider(initialScenario: .unavailable)
        do {
            _ = try await NativeAccessRead.resolve(context: makeRequest(), using: provider)
            XCTFail("Returned a result without an available observation")
        } catch DevelopmentNativeAccessProvider.Failure.unavailable {}
    }
    #endif
}
