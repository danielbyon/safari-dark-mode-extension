import Foundation
import PreferenceStore
import XCTest

final class PreferenceReceiptPrivacyTests: XCTestCase {
    func testRejectedOpaquePreconditionKeepsOnlyItsDigestAndReplaysAfterReopen() throws {
        let fixture = try StoreFixture()
        let store = try PreferenceStore.open(at: fixture.url)
        let storage = try HistoricalDatabase(fixture.url)
        let marker = "private-precondition-marker"
        let token = "https://private.example/pay?session=" + marker
        let request = operation(["link": .string("green")], expected: token)
        try assertStoreError(.targetChanged, store.apply(request))
        let reopened = try PreferenceStore.open(at: fixture.url)
        try assertStoreError(.targetChanged, reopened.apply(request))
        let changed = operation(["link": .string("green")], expected: token + "2", id: request.operationID)
        try assertStoreError(.operationIDReused, reopened.apply(changed))
        XCTAssertEqual(
            try storage.integer("SELECT count(*) FROM receipts WHERE request GLOB 'sha256:*' AND length(request)=71"),
            1
        )
        XCTAssertEqual(try reopened.read(.global).revision, 0)
        let files = try FileManager.default.contentsOfDirectory(at: fixture.directory, includingPropertiesForKeys: nil)
        for file in files {
            XCTAssertNil(try Data(contentsOf: file).range(of: Data(marker.utf8)), file.lastPathComponent)
        }
    }

    func testEarlierCanonicalJSONReceiptStillRequiresAnExactRequest() throws {
        let fixture = try StoreFixture()
        let store = try PreferenceStore.open(at: fixture.url)
        let original = operation(["link": .string("blue")])
        let saved = try store.apply(original)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let legacyBytes = try encoder.encode(original).map { String(format: "%02x", $0) }.joined()
        try HistoricalDatabase(fixture.url).execute("UPDATE receipts SET request=CAST(X'\(legacyBytes)' AS TEXT)")
        let reopened = try PreferenceStore.open(at: fixture.url)
        XCTAssertEqual(try reopened.apply(original), saved)
        let changed = operation(["link": .string("green")], id: original.operationID)
        try assertStoreError(.operationIDReused, reopened.apply(changed))
        XCTAssertEqual(try reopened.read(.global).revision, 1)
    }

    func testInvalidFirstAttemptsLeaveNoReceiptOrPageDataEvenWithAFutureBase() throws {
        let fixture = try StoreFixture()
        let store = try PreferenceStore.open(at: fixture.url)
        let storage = try HistoricalDatabase(fixture.url)
        let marker = "private-preference-probe"
        let address = "https://private.example/?q=" + marker
        let domain = try PreferenceScope(kind: .domain, host: "private.example", psl: "tldts-7.6.4")
        for base in [0, 7] {
            try assertStoreError(
                .invalidOperation,
                store.apply(operation(["visitedURL": .string(address)], base: base))
            )
            try assertStoreError(
                .invalidOperation,
                store.apply(operation(["brightness": .string(address)], base: base))
            )
            try assertStoreError(
                .invalidOperation,
                store.apply(operation(["link": .string(address)], base: base, action: .delete))
            )
            try assertStoreError(.invalidOperation, store.apply(operation([:], base: base)))
            try assertStoreError(
                .unsupportedVersion(2),
                store.apply(operation(["link": .string(address)], base: base, version: 2))
            )
            try assertStoreError(
                .unverifiedDomain,
                store.apply(operation(["link": .string(address)], at: domain, expected: nil, base: base))
            )
        }
        try assertStoreError(.invalidOperation, store.apply(operation(["link": .string(address)], base: -1)))
        let original = try JSONEncoder().encode(operation(["link": .string("red")]))
        var envelope = try XCTUnwrap(JSONSerialization.jsonObject(with: original) as? [String: Any])
        envelope["visitedURL"] = address
        let malformed = try JSONSerialization.data(withJSONObject: envelope)
        XCTAssertThrowsError(try store.apply(JSONDecoder().decode(PreferenceOperation.self, from: malformed)))
        XCTAssertEqual(try storage.integer("SELECT count(*) FROM receipts"), 0)
        XCTAssertEqual(try storage.integer("SELECT count(*) FROM preferences"), 0)
        XCTAssertEqual(try store.read(.global).revision, 0)
        let files = try FileManager.default.contentsOfDirectory(at: fixture.directory, includingPropertiesForKeys: nil)
        for file in files {
            XCTAssertNil(try Data(contentsOf: file).range(of: Data(marker.utf8)), file.lastPathComponent)
        }
    }

    func testAdmittedConflictsKeepTheirReceiptsAndRejectAChangedMalformedRetry() throws {
        let fixture = try StoreFixture()
        let store = try PreferenceStore.open(at: fixture.url)
        let storage = try HistoricalDatabase(fixture.url)
        _ = try store.apply(operation(["link": .string("blue")]))
        let failures: [(PreferenceOperation, PreferenceStoreError)] = [
            (operation(["link": .string("red")]), .staleFields(["link"])),
            (operation(["brightness": .number(70)], base: 2), .futureRevision),
            (operation(["theme": .string("ocean")], expected: nil, base: 1), .targetChanged),
        ]
        for (request, reason) in failures {
            try assertStoreError(reason, store.apply(request))
        }
        XCTAssertEqual(try storage.integer("SELECT count(*) FROM receipts"), 4)
        _ = try store.apply(operation(["brightness": .number(90)], base: 1))
        let reopened = try PreferenceStore.open(at: fixture.url)
        for (request, reason) in failures {
            try assertStoreError(reason, reopened.apply(request))
            let changed = operation(["visitedURL": .string("discard-this-marker")], id: request.operationID)
            try assertStoreError(.operationIDReused, reopened.apply(changed))
        }
        XCTAssertEqual(try storage.integer("SELECT count(*) FROM receipts"), 5)
        XCTAssertNil(try Data(contentsOf: fixture.url).range(of: Data("discard-this-marker".utf8)))
    }
}
