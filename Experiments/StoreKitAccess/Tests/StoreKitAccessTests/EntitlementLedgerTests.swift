import Foundation
import XCTest
@testable import StoreKitAccess

final class EntitlementLedgerTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testVerifiedRevocationSurvivesLaterRefreshFailure() async throws {
        let store = MemorySnapshotStore()
        let ledger = try EntitlementLedger(store: store)
        let first = await ledger.beginRefresh()
        try await ledger.apply(.complete([entitlement("old")]), for: first, observedAt: now)
        let context = first.contextGeneration
        let newer = await ledger.beginRefresh()

        try await ledger.recordVerifiedRevocation(
            transactionID: "old",
            contextGeneration: context,
            observedAt: now
        )
        try await ledger.apply(.unavailable, for: newer, observedAt: now)

        let state = await ledger.state(at: now)
        XCTAssertEqual(state.status, .unknown)
        XCTAssertEqual(state.activeTransactionIDs, [])
    }

    func testVerifiedRevocationSurvivesLaterIncompleteRefresh() async throws {
        let ledger = try EntitlementLedger(store: MemorySnapshotStore())
        let first = await ledger.beginRefresh()
        try await ledger.apply(.complete([entitlement("old")]), for: first, observedAt: now)
        let newer = await ledger.beginRefresh()

        try await ledger.recordVerifiedRevocation(
            transactionID: "old",
            contextGeneration: first.contextGeneration,
            observedAt: now
        )
        try await ledger.apply(.incomplete([]), for: newer, observedAt: now)

        let state = await ledger.state(at: now)
        XCTAssertEqual(state.status, .unknown)
    }

    func testRevokingOneTransactionPreservesAnotherActiveEntitlement() async throws {
        let ledger = try EntitlementLedger(store: MemorySnapshotStore())
        let ticket = await ledger.beginRefresh()
        try await ledger.apply(
            .complete([entitlement("individual"), entitlement("family", route: .familyAnnual)]),
            for: ticket,
            observedAt: now
        )

        try await ledger.recordVerifiedRevocation(
            transactionID: "individual",
            contextGeneration: ticket.contextGeneration,
            observedAt: now
        )

        let state = await ledger.state(at: now)
        XCTAssertEqual(state.status, .valid)
        XCTAssertEqual(state.activeTransactionIDs, ["family"])
        XCTAssertEqual(state.activeRoutes, [.familyAnnual])
    }

    func testDelayedPositiveCannotRestoreRevokedTransaction() async throws {
        let ledger = try EntitlementLedger(store: MemorySnapshotStore())
        let staleRead = await ledger.beginRefresh()
        try await ledger.recordVerifiedRevocation(
            transactionID: "old",
            contextGeneration: staleRead.contextGeneration,
            observedAt: now
        )

        try await ledger.apply(.complete([entitlement("old")]), for: staleRead, observedAt: now)

        let state = await ledger.state(at: now)
        XCTAssertEqual(state.status, .inactive)
        XCTAssertEqual(state.activeTransactionIDs, [])
    }

    func testDelayedRevocationOnlyRemovesItsTransaction() async throws {
        let ledger = try EntitlementLedger(store: MemorySnapshotStore())
        let oldRead = await ledger.beginRefresh()
        let context = oldRead.contextGeneration
        try await ledger.apply(.complete([entitlement("old")]), for: oldRead, observedAt: now)
        try await ledger.applyVerifiedUpdate(entitlement("new"), contextGeneration: context, observedAt: now)

        try await ledger.recordVerifiedRevocation(
            transactionID: "old",
            contextGeneration: context,
            observedAt: now
        )

        let state = await ledger.state(at: now)
        XCTAssertEqual(state.status, .valid)
        XCTAssertEqual(state.activeTransactionIDs, ["new"])
    }

    func testRetiredContextCannotPublishPendingRead() async throws {
        let ledger = try EntitlementLedger(store: MemorySnapshotStore())
        let pending = await ledger.beginRefresh()

        let newContext = try await ledger.advanceAccountContext()
        let disposition = try await ledger.apply(
            .complete([entitlement("retired")]),
            for: pending,
            observedAt: now
        )

        XCTAssertEqual(disposition, .ignoredRetiredContext)
        XCTAssertGreaterThan(newContext, pending.contextGeneration)
        let state = await ledger.state(at: now)
        XCTAssertEqual(state.status, .unknown)
    }

    func testCommittedRevocationSurvivesInterruptionBeforeMemoryPublication() async throws {
        let store = MemorySnapshotStore()
        let ledger = try EntitlementLedger(store: store)
        let ticket = await ledger.beginRefresh()
        try await ledger.apply(.complete([entitlement("old")]), for: ticket, observedAt: now)
        store.failAfterNextCommit()

        do {
            try await ledger.recordVerifiedRevocation(
                transactionID: "old",
                contextGeneration: ticket.contextGeneration,
                observedAt: now
            )
            XCTFail("The simulated interruption should stop the in-memory publication.")
        } catch {
            XCTAssertEqual(error as? MemorySnapshotStore.Failure, .afterCommit)
        }
        let uncertain = await ledger.state(at: now)
        XCTAssertEqual(uncertain.status, .unknown)

        let restarted = try EntitlementLedger(store: store)
        let state = await restarted.state(at: now)
        XCTAssertEqual(state.status, .inactive)
        XCTAssertEqual(state.activeTransactionIDs, [])
        let snapshot = try store.load()
        XCTAssertEqual(snapshot?.tombstones.map(\.transactionID), ["old"])
    }

    func testStaleEmptyReadCannotRemoveLaterVerifiedPurchase() async throws {
        let ledger = try EntitlementLedger(store: MemorySnapshotStore())
        let stale = await ledger.beginRefresh()
        try await ledger.applyVerifiedUpdate(
            entitlement("new"),
            contextGeneration: stale.contextGeneration,
            observedAt: now
        )

        try await ledger.apply(.complete([]), for: stale, observedAt: now)

        let state = await ledger.state(at: now)
        XCTAssertEqual(state.status, .valid)
        XCTAssertEqual(state.activeTransactionIDs, ["new"])
    }

    func testStalePositiveReadCannotRestoreAfterNewerCompleteEmptyRead() async throws {
        let ledger = try EntitlementLedger(store: MemorySnapshotStore())
        let stale = await ledger.beginRefresh()
        let newer = await ledger.beginRefresh()

        try await ledger.apply(.complete([]), for: newer, observedAt: now)
        let disposition = try await ledger.apply(
            .complete([entitlement("stale")]),
            for: stale,
            observedAt: now
        )

        XCTAssertEqual(disposition, .ignoredSupersededAttempt)
        let state = await ledger.state(at: now)
        XCTAssertEqual(state.status, .inactive)
        XCTAssertTrue(state.activeTransactionIDs.isEmpty)
    }

    func testNewerEmptyReadRemovesOlderPositiveReadAppliedWhileInFlight() async throws {
        let ledger = try EntitlementLedger(store: MemorySnapshotStore())
        let older = await ledger.beginRefresh()
        let newer = await ledger.beginRefresh()

        let olderDisposition = try await ledger.apply(
            .complete([entitlement("older", route: .permanent)]),
            for: older,
            observedAt: now
        )
        XCTAssertEqual(olderDisposition, .applied)

        let newerDisposition = try await ledger.apply(.complete([]), for: newer, observedAt: now)
        XCTAssertEqual(newerDisposition, .applied)
        let state = await ledger.state(at: now)

        XCTAssertEqual(state.status, .inactive)
        XCTAssertTrue(state.activeTransactionIDs.isEmpty)
    }

    func testIncompleteReadPreservesVerifiedEvidenceOnlyThroughOriginalBoundary() async throws {
        let ledger = try EntitlementLedger(store: MemorySnapshotStore())
        let end = now.addingTimeInterval(10)
        let ticket = await ledger.beginRefresh()
        try await ledger.apply(.complete([entitlement("annual", expiresAt: end)]), for: ticket, observedAt: now)
        let incomplete = await ledger.beginRefresh()
        try await ledger.apply(.incomplete([]), for: incomplete, observedAt: now.addingTimeInterval(2))

        let beforeBoundary = await ledger.state(at: now.addingTimeInterval(9))
        let afterBoundary = await ledger.state(at: now.addingTimeInterval(11))
        XCTAssertEqual(beforeBoundary.status, .valid)
        XCTAssertEqual(afterBoundary.status, .unknown)
    }

    func testPermanentEvidenceUsesExplicitNonExpiringBoundary() async throws {
        let ledger = try EntitlementLedger(store: MemorySnapshotStore())
        let ticket = await ledger.beginRefresh()
        try await ledger.apply(.complete([entitlement("permanent", route: .permanent)]), for: ticket, observedAt: now)

        let state = await ledger.state(at: now.addingTimeInterval(50 * 365 * 24 * 60 * 60))
        XCTAssertEqual(state.status, .valid)
        XCTAssertEqual(state.boundary, .nonExpiring)
    }

    func testVerifiedGracePeriodUsesStoreKitBoundary() async throws {
        let ledger = try EntitlementLedger(store: MemorySnapshotStore())
        let graceEnd = now.addingTimeInterval(20)
        let ticket = await ledger.beginRefresh()
        try await ledger.apply(
            .complete([entitlement("grace", expiresAt: now.addingTimeInterval(-1), graceEndsAt: graceEnd)]),
            for: ticket,
            observedAt: now
        )

        let duringGrace = await ledger.state(at: now.addingTimeInterval(19))
        let afterGrace = await ledger.state(at: now.addingTimeInterval(21))
        XCTAssertEqual(duringGrace.status, .valid)
        XCTAssertEqual(duringGrace.boundary, .finite(graceEnd))
        XCTAssertEqual(afterGrace.status, .inactive)
    }

    func testFamilySharedEvidenceIsRecognizedAsExistingAccess() async throws {
        let ledger = try EntitlementLedger(store: MemorySnapshotStore())
        let ticket = await ledger.beginRefresh()
        try await ledger.apply(
            .complete([entitlement("shared", route: .familyAnnual, ownership: .familyShared)]),
            for: ticket,
            observedAt: now
        )

        let state = await ledger.state(at: now)
        XCTAssertEqual(state.status, .valid)
        XCTAssertEqual(state.familySharedTransactionIDs, ["shared"])
    }

    func testFamilySharedPermanentPurchaseIsValidEvidence() async throws {
        let ledger = try EntitlementLedger(store: MemorySnapshotStore())
        let ticket = await ledger.beginRefresh()
        let permanent = VerifiedEntitlement(
            transactionID: "shared-permanent",
            productID: PurchaseRoute.permanent.productID,
            route: .permanent,
            ownership: .familyShared,
            expirationDate: nil,
            gracePeriodExpirationDate: nil
        )
        try await ledger.apply(.complete([permanent]), for: ticket, observedAt: now)

        let state = await ledger.state(at: now)
        XCTAssertEqual(state.status, .valid)
        XCTAssertEqual(state.familySharedTransactionIDs, ["shared-permanent"])
        XCTAssertEqual(state.boundary, .nonExpiring)
    }

    func testPurchaseOffersRespectUnknownExistingSharedPermanentAndPlanAccess() {
        let unknown = AccessState(
            status: .unknown,
            activeTransactionIDs: [],
            familySharedTransactionIDs: [],
            activeRoutes: [],
            boundary: nil
        )
        XCTAssertFalse(PurchaseRoute.allCases.contains { PurchaseOfferPolicy.allows($0, given: unknown) })

        let inactive = AccessState(
            status: .inactive,
            activeTransactionIDs: [],
            familySharedTransactionIDs: [],
            activeRoutes: [],
            boundary: nil
        )
        XCTAssertTrue(PurchaseRoute.allCases.allSatisfy { PurchaseOfferPolicy.allows($0, given: inactive) })

        let individual = AccessState(
            status: .valid,
            activeTransactionIDs: ["individual"],
            familySharedTransactionIDs: [],
            activeRoutes: [.individualAnnual],
            boundary: .finite(now.addingTimeInterval(60))
        )
        XCTAssertTrue(individual.hasAccess)
        XCTAssertFalse(PurchaseOfferPolicy.allows(.individualAnnual, given: individual))
        XCTAssertTrue(PurchaseOfferPolicy.allows(.familyAnnual, given: individual))
        XCTAssertTrue(PurchaseOfferPolicy.allows(.permanent, given: individual))

        let shared = AccessState(
            status: .valid,
            activeTransactionIDs: ["shared"],
            familySharedTransactionIDs: ["shared"],
            activeRoutes: [.familyAnnual],
            boundary: .finite(now.addingTimeInterval(60))
        )
        XCTAssertFalse(PurchaseRoute.allCases.contains { PurchaseOfferPolicy.allows($0, given: shared) })

        let permanent = AccessState(
            status: .valid,
            activeTransactionIDs: ["permanent"],
            familySharedTransactionIDs: [],
            activeRoutes: [.permanent],
            boundary: .nonExpiring
        )
        XCTAssertFalse(PurchaseRoute.allCases.contains { PurchaseOfferPolicy.allows($0, given: permanent) })
    }

    func testVerifiedUpdateFromRetiredContextIsIgnored() async throws {
        let ledger = try EntitlementLedger(store: MemorySnapshotStore())
        let oldContext = await ledger.beginRefresh()
        _ = try await ledger.advanceAccountContext()

        let result = try await ledger.applyVerifiedUpdate(
            entitlement("retired-update"),
            contextGeneration: oldContext.contextGeneration,
            observedAt: now
        )

        XCTAssertEqual(result, .ignoredRetiredContext)
        let state = await ledger.state(at: now)
        XCTAssertEqual(state.status, .unknown)
        XCTAssertTrue(state.activeTransactionIDs.isEmpty)
    }

    func testMalformedCompleteReadDoesNotEraseVerifiedEvidence() async throws {
        let ledger = try EntitlementLedger(store: MemorySnapshotStore())
        let boundary = now.addingTimeInterval(30)
        let first = await ledger.beginRefresh()
        try await ledger.apply(.complete([entitlement("known", expiresAt: boundary)]), for: first, observedAt: now)
        let next = await ledger.beginRefresh()
        let malformed = VerifiedEntitlement(
            transactionID: "missing-expiry",
            productID: PurchaseRoute.individualAnnual.productID,
            route: .individualAnnual,
            ownership: .purchased,
            expirationDate: nil,
            gracePeriodExpirationDate: nil
        )

        _ = try await ledger.apply(.complete([malformed]), for: next, observedAt: now)

        let state = await ledger.state(at: now.addingTimeInterval(10))
        XCTAssertEqual(state.status, .valid)
        XCTAssertEqual(state.activeTransactionIDs, ["known"])
        XCTAssertEqual(state.boundary, .finite(boundary))
    }

    func testFileStoreReopensTheCommittedRevocation() async throws {
        let directory = FileManager.default
            .temporaryDirectory
            .appendingPathComponent("StoreKitAccess-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try FileLedgerSnapshotStore(url: directory.appendingPathComponent("ledger.json"))
        let ledger = try EntitlementLedger(store: store)
        let ticket = await ledger.beginRefresh()
        try await ledger.apply(.complete([entitlement("old")]), for: ticket, observedAt: now)
        try await ledger.recordVerifiedRevocation(
            transactionID: "old",
            contextGeneration: ticket.contextGeneration,
            observedAt: now
        )

        let restarted = try EntitlementLedger(store: store)
        let state = await restarted.state(at: now)
        XCTAssertEqual(state.status, .inactive)
        XCTAssertEqual(state.activeTransactionIDs, [])
    }

    func testRestartRequiresFreshStoreKitEvidenceForPersistedPositiveRows() async throws {
        let directory = FileManager.default
            .temporaryDirectory
            .appendingPathComponent("StoreKitAccess-Restart-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try FileLedgerSnapshotStore(url: directory.appendingPathComponent("ledger.json"))
        let original = try EntitlementLedger(store: store)
        let initialRead = await original.beginRefresh()
        try await original.apply(
            .complete([
                entitlement("permanent", route: .permanent),
                entitlement("subscription", route: .familyAnnual),
            ]),
            for: initialRead,
            observedAt: now
        )

        let recreated = try EntitlementLedger(store: store)
        let beforeStoreKitRead = await recreated.state(at: now)
        XCTAssertEqual(beforeStoreKitRead.status, .unknown)
        XCTAssertTrue(beforeStoreKitRead.activeRoutes.isEmpty)

        let replayContext = await recreated.currentContextGeneration()
        try await recreated.applyVerifiedUpdate(
            entitlement("permanent", route: .permanent),
            contextGeneration: replayContext,
            observedAt: now
        )
        let afterMatchingUpdate = await recreated.state(at: now)
        XCTAssertEqual(afterMatchingUpdate.status, .unknown)
        XCTAssertTrue(afterMatchingUpdate.activeRoutes.isEmpty)

        let partialRead = await recreated.beginRefresh()
        try await recreated.apply(
            .incomplete([entitlement("subscription", route: .familyAnnual)]),
            for: partialRead,
            observedAt: now
        )
        let afterPartialRead = await recreated.state(at: now)
        XCTAssertEqual(afterPartialRead.activeRoutes, [.familyAnnual])
        XCTAssertFalse(afterPartialRead.activeRoutes.contains(.permanent))

        let completeRead = await recreated.beginRefresh()
        try await recreated.apply(
            .complete([
                entitlement("permanent", route: .permanent),
                entitlement("subscription", route: .familyAnnual),
            ]),
            for: completeRead,
            observedAt: now
        )
        let afterCompleteRead = await recreated.state(at: now)
        XCTAssertEqual(afterCompleteRead.activeRoutes, [.familyAnnual, .permanent])
        XCTAssertEqual(afterCompleteRead.boundary, .nonExpiring)
    }

    func testRecreatedServiceRequiresCurrentEntitlementsBeforeUsingPersistedInactiveState() async throws {
        let directory = FileManager.default
            .temporaryDirectory
            .appendingPathComponent("StoreKitAccess-InactiveRestart-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try FileLedgerSnapshotStore(url: directory.appendingPathComponent("ledger.json"))
        let original = try EntitlementLedger(store: store)
        let initialRead = await original.beginRefresh()
        try await original.apply(.complete([]), for: initialRead, observedAt: now)

        let restartedLedger = try EntitlementLedger(store: store)
        let storeKitEvidence = entitlement("purchased-while-stopped", route: .permanent)
        let service = StoreKitAccessService(
            ledger: restartedLedger,
            currentEntitlementsAction: { _ in
                CurrentEntitlementsRead(
                    entitlements: [storeKitEvidence],
                    revokedTransactionIDs: [],
                    isComplete: true
                )
            }
        )

        let cachedState = await service.accessState(at: now)
        XCTAssertEqual(cachedState.status, .unknown)

        let outcome = try await service.purchase(.permanent)
        guard case let .alreadyEntitled(state) = outcome else {
            XCTFail("A current StoreKit entitlement must be recognized before starting another purchase.")
            return
        }

        XCTAssertEqual(state.activeRoutes, [.permanent])
    }

    func testRecreatedServiceFailsClosedWhenCurrentEntitlementsAreUnavailable() async throws {
        let directory = FileManager.default
            .temporaryDirectory
            .appendingPathComponent("StoreKitAccess-UnavailableRestart-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try FileLedgerSnapshotStore(url: directory.appendingPathComponent("ledger.json"))
        let original = try EntitlementLedger(store: store)
        let initialRead = await original.beginRefresh()
        try await original.apply(
            .complete([entitlement("permanent", route: .permanent)]),
            for: initialRead,
            observedAt: now
        )

        let restartedLedger = try EntitlementLedger(store: store)
        let service = StoreKitAccessService(
            ledger: restartedLedger,
            currentEntitlementsAction: { _ in
                CurrentEntitlementsRead(entitlements: [], revokedTransactionIDs: [], isComplete: false)
            }
        )

        let outcome = try await service.purchase(.permanent)
        XCTAssertEqual(outcome, .accessUnknown)
        let state = await service.accessState(at: now)
        XCTAssertEqual(state.status, .unknown)
        XCTAssertTrue(state.activeRoutes.isEmpty)
    }

    func testPurchasePreflightRejectsEvidenceReadBeforeAccountContextChange() async throws {
        let directory = FileManager.default
            .temporaryDirectory
            .appendingPathComponent("StoreKitAccess-Preflight-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let ledger = try EntitlementLedger(
            store: FileLedgerSnapshotStore(url: directory.appendingPathComponent("ledger.json"))
        )
        let initialRead = await ledger.beginRefresh()
        try await ledger.apply(
            .complete([entitlement("permanent", route: .permanent)]),
            for: initialRead,
            observedAt: now
        )

        let gate = PreflightGate()
        let storeKitEvidence = entitlement("permanent", route: .permanent)
        let service = StoreKitAccessService(
            ledger: ledger,
            currentEntitlementsAction: { _ in
                CurrentEntitlementsRead(
                    entitlements: [storeKitEvidence],
                    revokedTransactionIDs: [],
                    isComplete: true
                )
            }
        )
        addTeardownBlock {
            await gate.release()
            await service.stopTransactionUpdates()
        }
        let purchase = Task {
            try await service.purchase(.permanent, afterPreflightStateRead: { _ in
                await gate.pause()
            })
        }

        let didReachGate = await gate.waitForEntry(timeout: 10)
        XCTAssertTrue(didReachGate)
        _ = try await service.accountContextDidChange()
        await gate.release()

        let outcome = try await purchase.value
        XCTAssertEqual(outcome, .accessUnknown)
    }

    func testPurchasePreflightRejectsSameContextEntitlementArrivingDuringProductLookup() async throws {
        let ledger = try EntitlementLedger(store: MemorySnapshotStore())
        let contextGeneration = await ledger.currentContextGeneration()
        let lookupGate = PreflightGate()
        let purchaseCounter = PurchaseInvocationCounter()
        let service = StoreKitAccessService(
            ledger: ledger,
            purchaseAction: { _ in
                await purchaseCounter.record()
                return .userCancelled
            },
            productLookupAction: { _ in
                await lookupGate.pause()
                return []
            },
            currentEntitlementsAction: { _ in
                CurrentEntitlementsRead(entitlements: [], revokedTransactionIDs: [], isComplete: true)
            }
        )
        addTeardownBlock {
            await lookupGate.release()
            await service.stopTransactionUpdates()
        }

        let purchase = Task {
            try await service.purchase(.permanent)
        }
        let lookupStarted = await lookupGate.waitForEntry(timeout: 10)
        XCTAssertTrue(lookupStarted)

        try await ledger.applyVerifiedUpdate(
            entitlement("same-context", route: .permanent),
            contextGeneration: contextGeneration,
            observedAt: now
        )
        await lookupGate.release()

        let outcome = try await purchase.value
        let purchaseCount = await purchaseCounter.value()
        XCTAssertEqual(outcome, .accessUnknown)
        XCTAssertEqual(purchaseCount, 0)
    }

    func testVerifiedPurchaseResultIsRejectedAfterAccountContextChanges() async throws {
        let ledger = try EntitlementLedger(store: MemorySnapshotStore())
        let service = StoreKitAccessService(
            ledger: ledger,
            currentEntitlementsAction: { _ in
                CurrentEntitlementsRead(entitlements: [], revokedTransactionIDs: [], isComplete: true)
            }
        )
        guard let purchaseContext = await service.capturePurchaseContext() else {
            XCTFail("The initial account context should be capturable.")
            return
        }

        _ = try await service.accountContextDidChange()
        let outcome = try await service.applyVerifiedPurchase(
            entitlement("delayed-permanent", route: .permanent),
            context: purchaseContext
        )

        XCTAssertEqual(outcome, .verificationFailed)
        let state = await service.accessState(at: now)
        XCTAssertFalse(state.activeRoutes.contains(.permanent))
    }

    func testCompleteEmptyReadConfirmsInactive() async throws {
        let ledger = try EntitlementLedger(store: MemorySnapshotStore())
        let ticket = await ledger.beginRefresh()
        try await ledger.apply(.complete([]), for: ticket, observedAt: now)

        let state = await ledger.state(at: now)
        XCTAssertEqual(state.status, .inactive)
    }

    private func entitlement(
        _ id: String,
        route: PurchaseRoute = .individualAnnual,
        expiresAt: Date? = nil,
        graceEndsAt: Date? = nil,
        ownership: TransactionOwnership = .purchased
    ) -> VerifiedEntitlement {
        VerifiedEntitlement(
            transactionID: id,
            productID: route.productID,
            route: route,
            ownership: ownership,
            expirationDate: route.isSubscription ? (expiresAt ?? now.addingTimeInterval(60)) : nil,
            gracePeriodExpirationDate: graceEndsAt
        )
    }
}

private actor PreflightGate {
    private var hasEntered = false
    private var isReleased = false
    private var continuation: CheckedContinuation<Void, Never>?

    func pause() async {
        hasEntered = true
        guard !isReleased else {
            return
        }

        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if isReleased {
                    continuation.resume()
                } else {
                    self.continuation = continuation
                }
            }
        } onCancel: {
            Task { await self.release() }
        }
    }

    func waitForEntry(timeout: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !hasEntered && Date() < deadline {
            try? await Task.sleep(nanoseconds: 25_000_000)
        }
        return hasEntered
    }

    func release() {
        isReleased = true
        continuation?.resume()
        continuation = nil
    }
}

private actor PurchaseInvocationCounter {
    private var count = 0

    func record() {
        count += 1
    }

    func value() -> Int {
        count
    }
}

private final class MemorySnapshotStore: LedgerSnapshotStore, @unchecked Sendable {
    enum Failure: Error, Equatable {
        case afterCommit
    }

    private let lock = NSLock()
    private var snapshot: PersistedLedgerSnapshot?
    private var shouldThrowAfterNextCommit = false

    func failAfterNextCommit() {
        lock.lock()
        defer { lock.unlock() }
        shouldThrowAfterNextCommit = true
    }

    func load() throws -> PersistedLedgerSnapshot? {
        lock.lock()
        defer { lock.unlock() }
        return snapshot
    }

    func saveAtomically(_ snapshot: PersistedLedgerSnapshot) throws {
        lock.lock()
        defer { lock.unlock() }
        self.snapshot = snapshot
        if shouldThrowAfterNextCommit {
            shouldThrowAfterNextCommit = false
            throw Failure.afterCommit
        }
    }
}
