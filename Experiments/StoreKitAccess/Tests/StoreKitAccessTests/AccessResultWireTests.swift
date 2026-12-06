import Foundation
import XCTest
@testable import StoreKitAccess

private let wireRequestID = UUID(uuid: (0, 0, 0, 0, 0, 0, 64, 0, 128, 0, 0, 0, 0, 0, 0, 1))

final class AccessResultWireTests: XCTestCase {
    func testPermanentAccessEncodesVersionedNonExpiringEvidenceWithoutTransactionIDs() throws {
        let transactionID = "private-transaction-id"
        let state = AccessState(
            status: .valid,
            activeTransactionIDs: [transactionID],
            familySharedTransactionIDs: [],
            activeRoutes: [.permanent],
            boundary: .nonExpiring
        )
        let message = try XCTUnwrap(NativeAccessResult(requestID: wireRequestID, revision: 12, state: state))
        let data = try JSONEncoder().encode(message)
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let evidence = try XCTUnwrap(payload["evidence"] as? [String: Any])
        let validity = try XCTUnwrap(evidence["validity"] as? [String: Any])

        XCTAssertEqual(payload["version"] as? Int, 3)
        XCTAssertEqual(payload["requestID"] as? String, wireRequestID.uuidString.lowercased())
        XCTAssertEqual(payload["revision"] as? Int, 12)
        XCTAssertEqual(payload["status"] as? String, "valid")
        XCTAssertEqual(validity["kind"] as? String, "nonExpiring")
        XCTAssertNil(validity["validUntil"])
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains(transactionID))
    }

    func testFiniteAccessEncodesEpochMillisecondsInTheVersionedValidity() throws {
        let boundary = Date(timeIntervalSince1970: 1_700_000_000.125)
        let state = AccessState(
            status: .valid,
            activeTransactionIDs: ["subscription-transaction"],
            familySharedTransactionIDs: [],
            activeRoutes: [.individualAnnual],
            boundary: .finite(boundary)
        )
        let message = try XCTUnwrap(NativeAccessResult(requestID: wireRequestID, revision: 3, state: state))
        let data = try JSONEncoder().encode(message)
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let evidence = try XCTUnwrap(payload["evidence"] as? [String: Any])
        let validity = try XCTUnwrap(evidence["validity"] as? [String: Any])

        XCTAssertEqual(payload["version"] as? Int, 3)
        XCTAssertEqual(payload["requestID"] as? String, wireRequestID.uuidString.lowercased())
        XCTAssertEqual(validity["kind"] as? String, "finite")
        XCTAssertEqual(validity["validUntil"] as? Double, boundary.timeIntervalSince1970 * 1_000)
    }

    func testValidAccessWithoutBoundaryCannotProduceWireEvidence() {
        let state = AccessState(
            status: .valid,
            activeTransactionIDs: ["missing-boundary"],
            familySharedTransactionIDs: [],
            activeRoutes: [.permanent],
            boundary: nil
        )

        XCTAssertNil(NativeAccessResult(requestID: wireRequestID, revision: 1, state: state))
    }

    func testNonExpiringEvidenceRequiresAnActivePermanentRoute() {
        let state = AccessState(
            status: .valid,
            activeTransactionIDs: ["subscription-transaction"],
            familySharedTransactionIDs: [],
            activeRoutes: [.individualAnnual],
            boundary: .nonExpiring
        )

        XCTAssertNil(NativeAccessResult(requestID: wireRequestID, revision: 2, state: state))
    }

    func testNonExpiringEvidenceRequiresAnActiveTransaction() {
        let state = AccessState(
            status: .valid,
            activeTransactionIDs: [],
            familySharedTransactionIDs: [],
            activeRoutes: [.permanent],
            boundary: .nonExpiring
        )

        XCTAssertNil(NativeAccessResult(requestID: wireRequestID, revision: 3, state: state))
    }

    func testNonValidAccessDoesNotPublishEvidence() throws {
        let state = AccessState(
            status: .unknown,
            activeTransactionIDs: [],
            familySharedTransactionIDs: [],
            activeRoutes: [],
            boundary: nil
        )
        let message = try XCTUnwrap(NativeAccessResult(requestID: wireRequestID, revision: 7, state: state))
        let data = try JSONEncoder().encode(message)
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        XCTAssertEqual(payload["status"] as? String, "unknown")
        XCTAssertNil(payload["evidence"])
    }
}
