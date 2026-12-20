import Foundation
import SafariServices
import XCTest
@testable import PreferencePersistence

private struct TestNativeAccessAuthority: NativeAccessAuthority {
    let value: String
    func accessResult() -> String {
        value
    }
}

/// Exercises the Safari message envelope without installing or activating an extension handler.
private enum SafariMessageFixture {
    static func exchange(_ payload: [String: Any], dispatcher: ExtensionMessageDispatcher) throws -> [String: Any] {
        let request = NSExtensionItem()
        request.userInfo = [SFExtensionMessageKey: payload]
        let received = try XCTUnwrap(request.userInfo?[SFExtensionMessageKey] as? [String: Any])
        let requestData = try JSONSerialization.data(withJSONObject: received)
        let decoded = try JSONDecoder().decode(ExtensionMessageRequest.self, from: requestData)
        let responseData = try JSONEncoder().encode(dispatcher.dispatch(decoded))
        let responsePayload = try XCTUnwrap(JSONSerialization.jsonObject(with: responseData) as? [String: Any])
        let response = NSExtensionItem()
        response.userInfo = [SFExtensionMessageKey: responsePayload]
        return try XCTUnwrap(response.userInfo?[SFExtensionMessageKey] as? [String: Any])
    }
}

final class ExtensionMessageContractTests: XCTestCase {
    private func requestData(_ object: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: object)
    }

    private func response(_ object: Any) throws -> ExtensionMessageResponse {
        let dictionary = try XCTUnwrap(object as? [String: Any])
        return try JSONDecoder().decode(ExtensionMessageResponse.self, from: requestData(dictionary))
    }

    func testSharedResponseVectorsMatchSwiftCodableSnapshotShape() throws {
        let url = try XCTUnwrap(Bundle.module.url(
            forResource: "preference-contract-vectors",
            withExtension: "json",
            subdirectory: "Fixtures"
        ))
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let messages = try XCTUnwrap(root["messages"] as? [String: Any])
        let cases = try XCTUnwrap(messages["responseValidation"] as? [String: [String: Any]])

        for (name, vector) in cases {
            let wireResponse = try XCTUnwrap(vector["response"])
            let isValid = try XCTUnwrap(vector["valid"] as? Bool)
            if isValid {
                let decoded = try response(wireResponse)
                let responseObject = try XCTUnwrap(wireResponse as? [String: Any])
                let snapshotObject = try XCTUnwrap(responseObject["snapshot"] as? [String: Any])
                let scopeObject = try XCTUnwrap(snapshotObject["scope"] as? [String: Any])
                let fieldsObject = try XCTUnwrap(snapshotObject["fields"] as? [String: Any])
                let expectedScope = try JSONDecoder().decode(
                    PreferenceScope.self,
                    from: requestData(scopeObject)
                )
                let expectedFields = try JSONDecoder().decode(
                    [String: PreferenceValue].self,
                    from: requestData(fieldsObject)
                )
                let snapshot = try XCTUnwrap(decoded.snapshot, name)
                XCTAssertEqual(decoded.status, "success", name)
                XCTAssertEqual(snapshot.version, snapshotObject["version"] as? Int, name)
                XCTAssertEqual(snapshot.revision, snapshotObject["revision"] as? Int, name)
                XCTAssertEqual(snapshot.scope, expectedScope, name)
                XCTAssertEqual(snapshot.fields, expectedFields, name)
                XCTAssertEqual(snapshot.operationID, snapshotObject["operationID"] as? String, name)
                XCTAssertEqual(snapshot.incarnation, snapshotObject["incarnation"] as? String, name)
            } else {
                XCTAssertThrowsError(try response(wireResponse), name)
            }
        }
    }

    func testSharedVectorsPreserveVersionCorrelationAndNativeAccessFailure() throws {
        let url = try XCTUnwrap(Bundle.module.url(
            forResource: "preference-contract-vectors",
            withExtension: "json",
            subdirectory: "Fixtures"
        ))
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let vectors = try XCTUnwrap(root["messages"] as? [String: Any])
        let fixture = try DatabaseFixture()
        defer { try? fixture.remove() }
        let store = try fixture.openStore()
        let dispatcher = ExtensionMessageDispatcher(preferences: store, authority: UnavailableNativeAccessAuthority())
        let access = try XCTUnwrap(vectors["access"] as? [String: Any])
        let accessRequest = try JSONDecoder().decode(ExtensionMessageRequest.self, from: requestData([
            "version": XCTUnwrap(vectors["version"]),
            "requestID": XCTUnwrap(access["requestID"]),
            "operation": XCTUnwrap(access["operation"]),
        ]))
        let accessReply = dispatcher.dispatch(accessRequest)
        XCTAssertEqual(accessReply, try response(XCTUnwrap(access["expectedResponse"])))
        XCTAssertEqual(accessReply.requestID, accessRequest.requestID)
        XCTAssertEqual(accessReply.error, vectors["accessUnavailable"] as? String)

        let applyVector = try XCTUnwrap(vectors["apply"] as? [String: Any])
        let applyPayload = try [
            "version": XCTUnwrap(vectors["version"]),
            "requestID": XCTUnwrap(applyVector["requestID"]),
            "operation": XCTUnwrap(applyVector["operation"]),
            "preference": XCTUnwrap(applyVector["preference"]),
        ]
        let applyRequest = try JSONDecoder().decode(ExtensionMessageRequest.self, from: requestData(applyPayload))
        let applyReply = dispatcher.dispatch(applyRequest)
        XCTAssertEqual(applyReply, try response(XCTUnwrap(applyVector["expectedResponse"])))
        XCTAssertEqual(applyReply.requestID, applyVector["requestID"] as? String)
        XCTAssertEqual(applyReply.status, "success")
        XCTAssertEqual(applyReply.snapshot?.revision, applyVector["expectedRevision"] as? Int)
        XCTAssertEqual(applyReply.snapshot?.incarnation, applyVector["expectedIncarnation"] as? String)
        XCTAssertEqual(applyReply.snapshot?.operationID, applyRequest.preference?.operationID)

        let unsupported = try XCTUnwrap(vectors["unsupportedVersion"] as? [String: Any])
        let request = try JSONDecoder().decode(
            ExtensionMessageRequest.self,
            from: requestData(unsupported.filter { !["expectedError", "expectedResponse"].contains($0.key) })
        )
        let unsupportedReply = dispatcher.dispatch(request)
        XCTAssertEqual(unsupportedReply, try response(XCTUnwrap(unsupported["expectedResponse"])))

        let unknownOperation = try XCTUnwrap(vectors["unsupportedOperation"] as? [String: Any])
        let unknownPayload = unknownOperation.filter { !["expectedError", "expectedResponse"].contains($0.key) }
        let unknownRequest = try JSONDecoder().decode(ExtensionMessageRequest.self, from: requestData(unknownPayload))
        XCTAssertEqual(
            dispatcher.dispatch(unknownRequest),
            try response(XCTUnwrap(unknownOperation["expectedResponse"]))
        )
        let malformedPayloads = try XCTUnwrap(vectors["malformedPayloads"] as? [String: [String: Any]])
        let versionPrecedence = try XCTUnwrap(malformedPayloads["unsupportedVersionUnknownOperation"])
        let versionRequest = try JSONDecoder().decode(
            ExtensionMessageRequest.self,
            from: requestData(versionPrecedence.filter { !["expectedError", "expectedResponse"].contains($0.key) })
        )
        XCTAssertEqual(
            dispatcher.dispatch(versionRequest),
            try response(XCTUnwrap(versionPrecedence["expectedResponse"]))
        )

        let wrongScope = try XCTUnwrap(malformedPayloads["readWrongScopeType"])
        XCTAssertThrowsError(try JSONDecoder().decode(
            ExtensionMessageRequest.self,
            from: requestData(wrongScope.filter { $0.key != "expectedError" })
        ))
        let wrongPreference = try XCTUnwrap(malformedPayloads["applyWrongPreferenceShape"])
        XCTAssertThrowsError(try JSONDecoder().decode(
            ExtensionMessageRequest.self,
            from: requestData(wrongPreference.filter { $0.key != "expectedError" })
        ))
        for (name, vector) in malformedPayloads
            where name != "unsupportedVersionUnknownOperation" && name != "invalidVersionType" {
            let payload = vector.filter { !["expectedError", "expectedResponse"].contains($0.key) }
            if vector["expectedResponse"] != nil {
                let decodedRequest = try JSONDecoder().decode(ExtensionMessageRequest.self, from: requestData(payload))
                XCTAssertEqual(
                    dispatcher.dispatch(decodedRequest),
                    try response(XCTUnwrap(vector["expectedResponse"])),
                    name
                )
            } else {
                XCTAssertThrowsError(
                    try JSONDecoder().decode(ExtensionMessageRequest.self, from: requestData(payload)),
                    name
                )
            }
        }
        XCTAssertEqual(try store.read(.global).revision, applyVector["expectedRevision"] as? Int)
    }

    func testSemanticPreferenceFailuresUseNativeCodesWithoutMutation() throws {
        let url = try XCTUnwrap(Bundle.module.url(
            forResource: "preference-contract-vectors",
            withExtension: "json",
            subdirectory: "Fixtures"
        ))
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let messages = try XCTUnwrap(root["messages"] as? [String: Any])
        let cases = try XCTUnwrap(messages["semanticPreferenceFailures"] as? [String: [String: Any]])
        let fixture = try DatabaseFixture()
        defer { try? fixture.remove() }
        let store = try fixture.openStore()
        let dispatcher = ExtensionMessageDispatcher(preferences: store)

        for (name, vector) in cases {
            let payload = vector.filter { !["expectedError", "expectedResponse"].contains($0.key) }
            let request = try JSONDecoder().decode(ExtensionMessageRequest.self, from: requestData(payload))
            let operation = try XCTUnwrap(request.preference)
            let reply = dispatcher.dispatch(request)
            XCTAssertEqual(reply, try response(XCTUnwrap(vector["expectedResponse"])), name)
            XCTAssertEqual(reply.error, vector["expectedError"] as? String, name)
            XCTAssertEqual(try store.read(operation.target.scope).revision, 0, name)
            XCTAssertNil(try store.read(operation.target.scope).incarnation, name)
        }
    }

    func testAdmittedStoreEnforcesIncarnationRevisionReplayReceiptAndNoMutationOnRejection() throws {
        let vectorsURL = try XCTUnwrap(Bundle.module.url(
            forResource: "preference-contract-vectors",
            withExtension: "json",
            subdirectory: "Fixtures"
        ))
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: vectorsURL)) as? [String: Any])
        let messageVectors = try XCTUnwrap(root["messages"] as? [String: Any])
        let invariantVectors = try XCTUnwrap(messageVectors["invariants"] as? [String: [String: Any]])
        let fixture = try DatabaseFixture()
        defer { try? fixture.remove() }
        let store = try fixture.openStore()
        var dispatcher = ExtensionMessageDispatcher(preferences: store)

        func request(_ vector: [String: Any]) throws -> ExtensionMessageRequest {
            try JSONDecoder().decode(ExtensionMessageRequest.self, from: requestData([
                "version": 1,
                "requestID": XCTUnwrap(vector["requestID"]),
                "operation": XCTUnwrap(vector["operation"]),
                "preference": XCTUnwrap(vector["preference"]),
            ]))
        }
        func expectedResponse(_ vector: [String: Any]) throws -> ExtensionMessageResponse {
            let object = try XCTUnwrap(vector["expectedResponse"] as? [String: Any])
            return try JSONDecoder().decode(ExtensionMessageResponse.self, from: requestData(object))
        }

        let createVector = try XCTUnwrap(invariantVectors["create"])
        let createRequest = try request(createVector)
        let firstOperation = try XCTUnwrap(createRequest.preference)
        let scope = firstOperation.target.scope
        let initial = dispatcher.dispatch(.init(requestID: "read-0", operation: "read", scope: scope))
        XCTAssertEqual(initial.snapshot?.revision, 0)
        XCTAssertNil(initial.snapshot?.incarnation)

        let first = dispatcher.dispatch(createRequest)
        XCTAssertEqual(first, try expectedResponse(createVector))
        XCTAssertEqual(first.requestID, createVector["requestID"] as? String)
        XCTAssertEqual(first.snapshot?.revision, createVector["expectedRevision"] as? Int)
        XCTAssertEqual(first.snapshot?.incarnation, createVector["expectedIncarnation"] as? String)
        XCTAssertEqual(first.snapshot?.operationID, firstOperation.operationID)

        let reopenedStore = try fixture.openStore()
        dispatcher = ExtensionMessageDispatcher(preferences: reopenedStore)
        let replayVector = try XCTUnwrap(invariantVectors["replay"])
        let replay = try dispatcher.dispatch(request(replayVector))
        XCTAssertEqual(replay, try expectedResponse(replayVector))
        XCTAssertEqual(replay.requestID, replayVector["requestID"] as? String)
        XCTAssertEqual(replay.snapshot?.operationID, replayVector["expectedOperationID"] as? String)
        XCTAssertEqual(replay.snapshot?.revision, replayVector["expectedRevision"] as? Int)
        XCTAssertEqual(try store.read(scope).fields, ["link": .string("blue")])

        let reusedVector = try XCTUnwrap(invariantVectors["reusedID"])
        let reuseRejected = try dispatcher.dispatch(request(reusedVector))
        XCTAssertEqual(reuseRejected, try expectedResponse(reusedVector))
        XCTAssertEqual(reuseRejected.requestID, reusedVector["requestID"] as? String)
        XCTAssertEqual(reuseRejected.error, reusedVector["expectedError"] as? String)
        XCTAssertEqual(try store.read(scope).revision, reusedVector["unchangedRevision"] as? Int)
        XCTAssertEqual(try store.read(scope).fields, ["link": .string("blue")])

        let staleVector = try XCTUnwrap(invariantVectors["staleIncarnation"])
        let rejected = try dispatcher.dispatch(request(staleVector))
        XCTAssertEqual(rejected, try expectedResponse(staleVector))
        XCTAssertEqual(rejected.requestID, staleVector["requestID"] as? String)
        XCTAssertEqual(rejected.error, staleVector["expectedError"] as? String)
        let after = try store.read(scope)
        XCTAssertEqual(after.revision, staleVector["unchangedRevision"] as? Int)
        XCTAssertEqual(after.incarnation, firstOperation.operationID)
        XCTAssertEqual(after.fields, ["link": .string("blue")])

        let futureVector = try XCTUnwrap(invariantVectors["futureRevision"])
        let futureReply = try dispatcher.dispatch(request(futureVector))
        XCTAssertEqual(futureReply, try expectedResponse(futureVector))
        XCTAssertEqual(futureReply.requestID, futureVector["requestID"] as? String)
        XCTAssertEqual(futureReply.error, futureVector["expectedError"] as? String)
        XCTAssertEqual(try store.read(scope), after)
    }

    func testInvalidCanonicalScopeAndMalformedRequestsNeverReachMutation() throws {
        let fixture = try DatabaseFixture()
        defer { try? fixture.remove() }
        let store = try fixture.openStore()
        let dispatcher = ExtensionMessageDispatcher(preferences: store)
        let vectorsURL = try XCTUnwrap(Bundle.module.url(
            forResource: "preference-contract-vectors",
            withExtension: "json",
            subdirectory: "Fixtures"
        ))
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: vectorsURL)) as? [String: Any])
        let messages = try XCTUnwrap(root["messages"] as? [String: Any])
        let invalidScope = try XCTUnwrap(messages["invalidScope"] as? [String: Any])
        XCTAssertThrowsError(try JSONDecoder().decode(
            ExtensionMessageRequest.self,
            from: requestData(invalidScope.filter { !["expectedError", "expectedResponse"].contains($0.key) })
        ))
        XCTAssertEqual(
            dispatcher.dispatch(.init(requestID: "bad-shape", operation: "apply", scope: .global)).error,
            "invalid-request"
        )
        XCTAssertEqual(try store.read(.global).revision, 0)
    }

    func testSafariExtensionMessageKeyFixtureRoundTripsRequestAndCorrelatedReply() throws {
        let fixture = try DatabaseFixture()
        defer { try? fixture.remove() }
        let store = try fixture.openStore()
        let dispatcher = ExtensionMessageDispatcher(
            preferences: store,
            authority: TestNativeAccessAuthority(value: "access-denied")
        )
        let reply = try SafariMessageFixture.exchange(
            ["version": 1, "requestID": "safari-access-1", "operation": "access"],
            dispatcher: dispatcher
        )
        XCTAssertEqual(reply["requestID"] as? String, "safari-access-1")
        XCTAssertEqual(reply["status"] as? String, "failure")
        XCTAssertEqual(reply["error"] as? String, "access-denied")
        XCTAssertEqual(try store.read(.global).revision, 0)
    }

    func testSafariNativeMessageAdmissionAllowsOnlyAccessOrDevicePauseRead() {
        let admitted = [
            ExtensionMessageRequest(requestID: "pause-read", operation: "read", scope: .device),
            ExtensionMessageRequest(requestID: "access-check", operation: "access"),
        ]
        for request in admitted {
            XCTAssertTrue(SafariNativeMessageAdmission.allows(request), request.requestID)
        }

        let denied = [
            ExtensionMessageRequest(requestID: "write", operation: "apply", scope: .device),
            ExtensionMessageRequest(requestID: "global-read", operation: "read", scope: .global),
            ExtensionMessageRequest(requestID: "read-with-preference", operation: "read", scope: .device,
                                    preference: .init(
                                        operationID: "60000000-0000-4000-8000-000000000044",
                                        baseRevision: 0,
                                        target: .init(scope: .device, expected: nil),
                                        action: .edit,
                                        edits: ["paused": .bool(true)]
                                    )),
            ExtensionMessageRequest(requestID: "unknown", operation: "relay"),
            ExtensionMessageRequest(requestID: "future-version", operation: "read", scope: .device, version: 2),
            ExtensionMessageRequest(requestID: "", operation: "read", scope: .device),
        ]
        for request in denied {
            XCTAssertFalse(SafariNativeMessageAdmission.allows(request), request.requestID)
        }
    }

    func testMessageEncodingIsStableAndContainsVersionAndCorrelation() throws {
        let request = ExtensionMessageRequest(requestID: "request-5", operation: "access")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        XCTAssertEqual(
            try String(decoding: encoder.encode(request), as: UTF8.self),
            "{\"operation\":\"access\",\"requestID\":\"request-5\",\"version\":1}"
        )
    }
}
