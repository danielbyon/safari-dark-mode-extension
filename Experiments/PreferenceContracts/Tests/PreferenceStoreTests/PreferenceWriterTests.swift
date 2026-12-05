import Darwin
import Foundation
import PreferenceStore
import XCTest

private struct WriterExit {
    let status: Int32
    let output: Data
    let error: Data

    func receipt() throws -> PreferenceSnapshot {
        XCTAssertEqual(status, 0, String(decoding: error, as: UTF8.self))
        return try JSONDecoder().decode(PreferenceSnapshot.self, from: output)
    }
}

private final class ChildWriter {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let errors = Pipe()
    private let stopped = DispatchSemaphore(value: 0)

    init(
        _ database: URL,
        _ operation: PreferenceOperation,
        mode: String? = nil,
        verifiedDomain: PreferenceScope? = nil
    ) throws {
        let products = Bundle(for: PreferenceWriterTests.self).bundleURL.deletingLastPathComponent()
        process.executableURL = products.appendingPathComponent("PreferenceWriter")
        process.arguments = [database.path] + [mode].compactMap { $0 }
        if let verifiedDomain {
            let verdict = try String(decoding: JSONEncoder().encode(verifiedDomain), as: UTF8.self)
            process.arguments = [database.path, "--verified-domain", verdict]
        }
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        process.terminationHandler = { [stopped] _ in stopped.signal() }
        try process.run()
        try input.fileHandleForWriting.write(contentsOf: JSONEncoder().encode(operation) + Data([10]))
    }

    deinit {
        if process.isRunning {
            kill(process.processIdentifier, SIGKILL)
            process.waitUntilExit()
        }
    }

    /// The writer emits H before COMMIT and B on an actual SQLITE_BUSY callback in the contender.
    func waitFor(_ event: UInt8) throws {
        var descriptor = pollfd(fd: errors.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0)
        guard poll(&descriptor, 1, 10_000) == 1,
              try errors.fileHandleForReading.read(upToCount: 1) == Data([event]) else {
            throw NSError(domain: "MissingWriterEvent", code: Int(event))
        }
    }

    func release() throws {
        try input.fileHandleForWriting.write(contentsOf: Data([10]))
    }

    func finish() throws -> WriterExit {
        try input.fileHandleForWriting.close()
        guard stopped.wait(timeout: .now() + 10) == .success else {
            throw NSError(domain: "WriterDidNotExit", code: Int(process.processIdentifier))
        }

        return WriterExit(
            status: process.terminationStatus,
            output: output.fileHandleForReading.readDataToEndOfFile(),
            error: errors.fileHandleForReading.readDataToEndOfFile()
        )
    }
}

final class PreferenceWriterTests: XCTestCase {
    func testWriterAcceptsOnlyTheDomainNamedByTheSeparateResolverVerdict() throws {
        let fixture = try StoreFixture()
        let plain = try PreferenceScope(kind: .domain, host: "preview-tools.org", psl: "tldts-7.6.4")
        let rooted = try PreferenceScope(kind: .domain, host: "preview-tools.org.", psl: "tldts-7.6.4")
        let edit = operation(["link": .string("teal")], at: rooted, expected: nil)
        for other in [nil, plain] {
            let denied = try ChildWriter(fixture.url, edit, verifiedDomain: other).finish()
            XCTAssertEqual(denied.status, 1)
            XCTAssertTrue(denied.output.isEmpty)
            XCTAssertEqual(
                try JSONSerialization.jsonObject(with: denied.error) as? [String: String],
                ["code": "unverifiedDomain"]
            )
        }
        let committed = try ChildWriter(fixture.url, edit, verifiedDomain: rooted).finish().receipt()
        XCTAssertEqual(committed.revision, 1)
        XCTAssertEqual(committed.scope, rooted)
        XCTAssertEqual(committed.operationID, edit.operationID)
    }

    func testDeathBeforeCommitLeavesNoFieldsRevisionOrReceipt() throws {
        let fixture = try StoreFixture()
        let original = operation(["link": .string("blue"), "brightness": .number(85)])
        let crash = try ChildWriter(fixture.url, original, mode: "--exit-before-commit").finish()
        XCTAssertEqual(crash.status, 71)
        XCTAssertTrue(crash.output.isEmpty)
        let reader = try PreferenceStore.open(at: fixture.url)
        let before = try reader.read(.global)
        XCTAssertEqual(before.revision, 0)
        XCTAssertEqual(before.fields, [:])
        XCTAssertEqual(try HistoricalDatabase(fixture.url).integer("SELECT count(*) FROM receipts"), 0)
        let receipt = try ChildWriter(fixture.url, original).finish().receipt()
        XCTAssertEqual(receipt.revision, 1)
        XCTAssertEqual(receipt.operationID, original.operationID)
        XCTAssertEqual(receipt.fields, original.edits)
        try assertLatestRead(reader.read(.global), matches: receipt)
    }

    func testDeathAfterCommitBeforeAcknowledgementReplaysOnlyTheOriginalReceipt() throws {
        let fixture = try StoreFixture()
        let original = operation(["link": .string("blue")])
        let crash = try ChildWriter(fixture.url, original, mode: "--exit-after-commit").finish()
        XCTAssertEqual(crash.status, 72)
        XCTAssertTrue(crash.output.isEmpty)
        let reader = try PreferenceStore.open(at: fixture.url)
        XCTAssertEqual(try reader.read(.global).fields, ["link": .string("blue")])
        let later = try reader.apply(operation(["link": .string("green")], base: 1))
        let replay = try ChildWriter(fixture.url, original).finish().receipt()
        XCTAssertEqual(replay.version, 1)
        XCTAssertEqual(replay.operationID, original.operationID)
        XCTAssertEqual(replay.revision, 1)
        XCTAssertEqual(replay.fields, ["link": .string("blue")])
        try assertLatestRead(reader.read(.global), matches: later)
    }

    func testContendingProcessesSerializeBeforeCheckingForAStaleField() throws {
        let fixture = try StoreFixture()
        let reader = try PreferenceStore.open(at: fixture.url)
        let first = try ChildWriter(fixture.url, operation(["link": .string("blue")]), mode: "--hold-before-commit")
        try first.waitFor(72)
        let second = try ChildWriter(
            fixture.url,
            operation(["link": .string("red"), "theme": .string("Ocean")]),
            mode: "--observe-contention"
        )
        try second.waitFor(66)
        XCTAssertEqual(try reader.read(.global).revision, 0)
        try first.release()
        let committed = try first.finish().receipt()
        try second.release()
        let rejected = try second.finish()
        XCTAssertEqual(rejected.status, 1)
        XCTAssertTrue(rejected.output.isEmpty)
        let error = try JSONSerialization.jsonObject(with: rejected.error) as? [String: String]
        XCTAssertEqual(error?["code"], "staleFields")
        try assertLatestRead(reader.read(.global), matches: committed)
    }

    func testContendingProcessesRebaseIndependentEditsFromTheSameRevision() throws {
        let fixture = try StoreFixture()
        let first = try ChildWriter(fixture.url, operation(["link": .string("blue")]), mode: "--hold-before-commit")
        try first.waitFor(72)
        let second = try ChildWriter(fixture.url, operation(["brightness": .number(84)]), mode: "--observe-contention")
        try second.waitFor(66)
        try first.release()
        XCTAssertEqual(try first.finish().receipt().revision, 1)
        try second.release()
        let rebased = try second.finish().receipt()
        XCTAssertEqual(rebased.revision, 2)
        XCTAssertEqual(rebased.fields, ["link": .string("blue"), "brightness": .number(84)])
        try assertLatestRead(PreferenceStore.open(at: fixture.url).read(.global), matches: rebased)
    }

    func testTwoProcessesSubmittingTheSameCreationReceiveOneIncarnationAndRevision() throws {
        let fixture = try StoreFixture()
        let page = try PreferenceScope(kind: .page, host: "example.com", path: "/docs")
        let create = operation(["link": .string("blue")], at: page, expected: nil)
        let first = try ChildWriter(fixture.url, create, mode: "--hold-before-commit")
        try first.waitFor(72)
        let duplicate = try ChildWriter(fixture.url, create, mode: "--observe-contention")
        try duplicate.waitFor(66)
        try first.release()
        let saved = try first.finish().receipt()
        try duplicate.release()
        XCTAssertEqual(try duplicate.finish().receipt(), saved)
        XCTAssertNotNil(saved.incarnation)
        XCTAssertEqual(saved.revision, 1)
        XCTAssertEqual(try HistoricalDatabase(fixture.url).integer("SELECT count(*) FROM receipts"), 1)
    }
}
