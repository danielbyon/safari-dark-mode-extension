import Foundation
import XCTest
@testable import StoreKitAccess

final class EntitlementLedgerTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testVerifiedRevocationSurvivesLaterRefreshFailure() async throws {
        let store = MemorySnapshotStore()
        let ledger = try EntitlementLedger(store: store)
        let first = try await ledger.beginRefresh()
        try await ledger.apply(.complete([entitlement("old")]), for: first, observedAt: now)
        let context = first.contextGeneration
        let newer = try await ledger.beginRefresh()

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
        let first = try await ledger.beginRefresh()
        try await ledger.apply(.complete([entitlement("old")]), for: first, observedAt: now)
        let newer = try await ledger.beginRefresh()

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
        let ticket = try await ledger.beginRefresh()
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
        let staleRead = try await ledger.beginRefresh()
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
        let oldRead = try await ledger.beginRefresh()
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
        let pending = try await ledger.beginRefresh()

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

    func testCommittedRevocationIsReloadedAfterInProcessPublicationInterruption() async throws {
        let store = MemorySnapshotStore()
        let ledger = try EntitlementLedger(store: store)
        let ticket = try await ledger.beginRefresh()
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
        let recovered = await ledger.state(at: now)
        XCTAssertEqual(recovered.status, .inactive)
        XCTAssertEqual(recovered.activeTransactionIDs, [])

        let restarted = try EntitlementLedger(store: store)
        let state = await restarted.state(at: now)
        XCTAssertEqual(state.status, .inactive)
        XCTAssertEqual(state.activeTransactionIDs, [])
        let snapshot = try store.load()
        XCTAssertEqual(snapshot?.retirements.map { $0.transactionID }, ["old"])
        XCTAssertEqual(snapshot?.retirements.map { $0.reason }, [.verifiedRevocation])
    }

    func testStaleEmptyReadCannotRemoveLaterVerifiedPurchase() async throws {
        let ledger = try EntitlementLedger(store: MemorySnapshotStore())
        let stale = try await ledger.beginRefresh()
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
        let stale = try await ledger.beginRefresh()
        let newer = try await ledger.beginRefresh()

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
        let older = try await ledger.beginRefresh()
        let newer = try await ledger.beginRefresh()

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
        let ticket = try await ledger.beginRefresh()
        try await ledger.apply(.complete([entitlement("annual", expiresAt: end)]), for: ticket, observedAt: now)
        let incomplete = try await ledger.beginRefresh()
        try await ledger.apply(.incomplete([]), for: incomplete, observedAt: now.addingTimeInterval(2))

        let beforeBoundary = await ledger.state(at: now.addingTimeInterval(9))
        let afterBoundary = await ledger.state(at: now.addingTimeInterval(11))
        XCTAssertEqual(beforeBoundary.status, .valid)
        XCTAssertEqual(afterBoundary.status, .unknown)
    }

    func testPermanentEvidenceUsesExplicitNonExpiringBoundary() async throws {
        let ledger = try EntitlementLedger(store: MemorySnapshotStore())
        let ticket = try await ledger.beginRefresh()
        try await ledger.apply(.complete([entitlement("permanent", route: .permanent)]), for: ticket, observedAt: now)

        let state = await ledger.state(at: now.addingTimeInterval(50 * 365 * 24 * 60 * 60))
        XCTAssertEqual(state.status, .valid)
        XCTAssertEqual(state.boundary, .nonExpiring)
    }

    func testVerifiedGracePeriodUsesStoreKitBoundary() async throws {
        let ledger = try EntitlementLedger(store: MemorySnapshotStore())
        let graceEnd = now.addingTimeInterval(20)
        let ticket = try await ledger.beginRefresh()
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
        let ticket = try await ledger.beginRefresh()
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
        let ticket = try await ledger.beginRefresh()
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
        let oldContext = try await ledger.beginRefresh()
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
        let first = try await ledger.beginRefresh()
        try await ledger.apply(.complete([entitlement("known", expiresAt: boundary)]), for: first, observedAt: now)
        let next = try await ledger.beginRefresh()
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
        let ticket = try await ledger.beginRefresh()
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

    func testLegacyTombstoneMigrationStaysQuarantinedUntilCurrentRead() async throws {
        struct LegacySnapshot: Encodable {
            let schemaVersion: Int
            let revision: UInt64
            let contextGeneration: UInt64
            let latestCompletedAttemptGeneration: UInt64
            let lastReadWasComplete: Bool
            let entitlements: [StoredEntitlement]
            let tombstones: [RevocationTombstone]
        }

        let directory = FileManager.default
            .temporaryDirectory
            .appendingPathComponent("StoreKitAccess-Legacy-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("ledger.json")
        let evidence = entitlement("legacy-positive")
        let oldSnapshot = LegacySnapshot(
            schemaVersion: 1,
            revision: 3,
            contextGeneration: 0,
            latestCompletedAttemptGeneration: 120,
            lastReadWasComplete: true,
            entitlements: [StoredEntitlement(
                contextGeneration: 0,
                transaction: evidence,
                mutationRevision: 2,
                readAttemptGeneration: 2
            )],
            tombstones: [RevocationTombstone(contextGeneration: 0, transactionID: "legacy-positive")]
        )
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(oldSnapshot).write(to: url)

        let store = try FileLedgerSnapshotStore(url: url)
        let ledger = try EntitlementLedger(store: store)
        let migrated = try XCTUnwrap(store.load())
        XCTAssertEqual(migrated.schemaVersion, 2)
        XCTAssertEqual(migrated.latestCompletedAttemptGeneration, migrated.revision)
        XCTAssertEqual(migrated.retirements.map(\.reason), [.legacyUnknown])

        let contextGeneration = await ledger.currentContextGeneration()
        try await ledger.applyVerifiedUpdate(
            evidence,
            contextGeneration: contextGeneration,
            observedAt: now
        )
        let afterUpdate = await ledger.state(at: now)
        XCTAssertFalse(afterUpdate.activeRoutes.contains(.individualAnnual))

        let currentRead = try await ledger.beginRefresh()
        try await ledger.apply(.complete([evidence]), for: currentRead, observedAt: now)
        let recovered = await ledger.state(at: now)
        XCTAssertEqual(recovered.status, .valid)
        XCTAssertEqual(recovered.activeRoutes, [.individualAnnual])
        let persistedJSON = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(persistedJSON.contains("\"schemaVersion\":2"))
        XCTAssertTrue(persistedJSON.contains("\"retirements\""))
    }

    func testRestartRequiresFreshStoreKitEvidenceForPersistedPositiveRows() async throws {
        let directory = FileManager.default
            .temporaryDirectory
            .appendingPathComponent("StoreKitAccess-Restart-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try FileLedgerSnapshotStore(url: directory.appendingPathComponent("ledger.json"))
        let original = try EntitlementLedger(store: store)
        let initialRead = try await original.beginRefresh()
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

        let partialRead = try await recreated.beginRefresh()
        try await recreated.apply(
            .incomplete([entitlement("subscription", route: .familyAnnual)]),
            for: partialRead,
            observedAt: now
        )
        let afterPartialRead = await recreated.state(at: now)
        XCTAssertEqual(afterPartialRead.activeRoutes, [.familyAnnual])
        XCTAssertFalse(afterPartialRead.activeRoutes.contains(.permanent))

        let completeRead = try await recreated.beginRefresh()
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
        let initialRead = try await original.beginRefresh()
        try await original.apply(.complete([]), for: initialRead, observedAt: now)

        let restartedLedger = try EntitlementLedger(store: store)
        let storeKitEvidence = entitlement("purchased-while-stopped", route: .permanent)
        let service = StoreKitAccessService(
            ledger: restartedLedger,
            adapter: testAdapter(currentEntitlementsAction: { _ in
                CurrentEntitlementsRead(
                    entitlements: [storeKitEvidence],
                    revokedTransactionIDs: [],
                    isComplete: true
                )
            })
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
        let initialRead = try await original.beginRefresh()
        try await original.apply(
            .complete([entitlement("permanent", route: .permanent)]),
            for: initialRead,
            observedAt: now
        )

        let restartedLedger = try EntitlementLedger(store: store)
        let service = StoreKitAccessService(
            ledger: restartedLedger,
            adapter: testAdapter(currentEntitlementsAction: { _ in
                CurrentEntitlementsRead(
                    entitlements: [],
                    revokedTransactionIDs: [],
                    isComplete: false,
                    isAvailable: false
                )
            })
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
        let initialRead = try await ledger.beginRefresh()
        try await ledger.apply(
            .complete([entitlement("permanent", route: .permanent)]),
            for: initialRead,
            observedAt: now
        )

        let gate = PreflightGate()
        let storeKitEvidence = entitlement("permanent", route: .permanent)
        let service = StoreKitAccessService(
            ledger: ledger,
            adapter: testAdapter(currentEntitlementsAction: { _ in
                CurrentEntitlementsRead(
                    entitlements: [storeKitEvidence],
                    revokedTransactionIDs: [],
                    isComplete: true
                )
            })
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
        let delayedProduct = product(.permanent, purchaseAction: {
            await purchaseCounter.record()
            return .cancelled
        })
        let service = StoreKitAccessService(
            ledger: ledger,
            adapter: testAdapter(
                productLookupAction: { _ in
                    await lookupGate.pause()
                    return [delayedProduct]
                },
                currentEntitlementsAction: { _ in
                    CurrentEntitlementsRead(entitlements: [], revokedTransactionIDs: [], isComplete: true)
                }
            )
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
            adapter: testAdapter(currentEntitlementsAction: { _ in
                CurrentEntitlementsRead(entitlements: [], revokedTransactionIDs: [], isComplete: true)
            })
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

    func testPurchaseOutcomesAreInterpretedAtTheStoreKitAdapterBoundary() async throws {
        for (name, purchaseResult, expected) in [
            ("pending", StoreKitPurchaseResult.pending, StoreKitPurchaseOutcome.pending),
            ("cancelled", StoreKitPurchaseResult.cancelled, StoreKitPurchaseOutcome.cancelled),
            ("unverified", StoreKitPurchaseResult.unverified, StoreKitPurchaseOutcome.verificationFailed),
        ] {
            let ledger = try EntitlementLedger(store: MemorySnapshotStore())
            let productRecord = product(.permanent, result: purchaseResult)
            let service = StoreKitAccessService(
                ledger: ledger,
                adapter: testAdapter(productLookupAction: { _ in
                    [productRecord]
                })
            )

            let outcome = try await service.purchase(.permanent)
            XCTAssertEqual(outcome, expected, "Unexpected result for \(name).")
        }

        let ledger = try EntitlementLedger(store: MemorySnapshotStore())
        let finished = PurchaseFinishCounter()
        let purchasedEvidence = entitlement("adapter-purchase", route: .permanent)
        let purchasedProduct = product(.permanent, result: .verified(StoreKitPurchaseTransaction(
            disposition: .entitlement(purchasedEvidence),
            finishAction: { await finished.record() }
        )))
        let service = StoreKitAccessService(
            ledger: ledger,
            adapter: testAdapter(productLookupAction: { _ in
                [purchasedProduct]
            })
        )

        let outcome = try await service.purchase(.permanent)
        guard case let .purchased(state) = outcome else {
            XCTFail("A verified adapter result must publish access: \(outcome).")
            return
        }

        XCTAssertTrue(state.activeRoutes.contains(.permanent))
        let finishCount = await finished.value()
        XCTAssertEqual(finishCount, 1)

        let mismatchedRouteLedger = try EntitlementLedger(store: MemorySnapshotStore())
        let mismatchedRouteEvidence = entitlement("wrong-route", route: .familyAnnual)
        let mismatchedRouteProduct = product(.permanent, result: .verified(StoreKitPurchaseTransaction(
            disposition: .entitlement(mismatchedRouteEvidence),
            finishAction: {}
        )))
        let mismatchedRouteService = StoreKitAccessService(
            ledger: mismatchedRouteLedger,
            adapter: testAdapter(productLookupAction: { _ in [mismatchedRouteProduct] })
        )
        let mismatchedRouteOutcome = try await mismatchedRouteService.purchase(.permanent)
        XCTAssertEqual(mismatchedRouteOutcome, .verificationFailed)
        let mismatchedRouteState = await mismatchedRouteService.accessState(at: now)
        XCTAssertFalse(mismatchedRouteState.activeRoutes.contains(.familyAnnual))
    }

    func testUninterpretableTransactionUpdatesRequireFreshCurrentEvidence() async throws {
        for update in [StoreKitTransactionUpdate.unverified] {
            let readSequence = CurrentEntitlementsReadSequence([
                CurrentEntitlementsRead(
                    entitlements: [entitlement("confirmed-permanent", route: .permanent)],
                    revokedTransactionIDs: [],
                    isComplete: true
                ),
                CurrentEntitlementsRead(
                    entitlements: [],
                    revokedTransactionIDs: [],
                    isComplete: false,
                    isAvailable: false
                ),
            ])
            let ledger = try EntitlementLedger(store: MemorySnapshotStore())
            let service = StoreKitAccessService(
                ledger: ledger,
                adapter: StoreKitAccessAdapter(
                    productLookupAction: { _ in [] },
                    currentEntitlementsAction: { _ in await readSequence.next() }
                )
            )

            let confirmed = await service.refresh()
            XCTAssertTrue(confirmed.activeRoutes.contains(.permanent))
            let contextGeneration = await ledger.currentContextGeneration()

            await service.process(update, contextGeneration: contextGeneration)

            let afterUnavailableRead = await service.accessState(at: now)
            XCTAssertEqual(afterUnavailableRead.status, .unknown)
            XCTAssertFalse(afterUnavailableRead.activeRoutes.contains(.permanent))
        }

        let finishCounter = PurchaseFinishCounter()
        let unsupportedReadSequence = CurrentEntitlementsReadSequence([
            CurrentEntitlementsRead(
                entitlements: [entitlement("confirmed-permanent", route: .permanent)],
                revokedTransactionIDs: [],
                isComplete: true
            ),
            CurrentEntitlementsRead(
                entitlements: [],
                revokedTransactionIDs: [],
                isComplete: false,
                isAvailable: false
            ),
        ])
        let unsupportedLedger = try EntitlementLedger(store: MemorySnapshotStore())
        let unsupportedService = StoreKitAccessService(
            ledger: unsupportedLedger,
            adapter: StoreKitAccessAdapter(
                productLookupAction: { _ in [] },
                currentEntitlementsAction: { _ in await unsupportedReadSequence.next() }
            )
        )
        let unsupportedInitial = await unsupportedService.refresh()
        XCTAssertTrue(unsupportedInitial.activeRoutes.contains(.permanent))
        let unsupportedContextGeneration = await unsupportedLedger.currentContextGeneration()

        await unsupportedService.process(
            .unsupported(finishAction: { await finishCounter.record() }),
            contextGeneration: unsupportedContextGeneration
        )

        let unsupportedState = await unsupportedService.accessState(at: now)
        XCTAssertEqual(unsupportedState.status, .unknown)
        let finishCount = await finishCounter.value()
        XCTAssertEqual(finishCount, 1)
    }

    func testMissingAndMismatchedProductsDoNotStartPurchase() async throws {
        let missingLedger = try EntitlementLedger(store: MemorySnapshotStore())
        let missingService = StoreKitAccessService(
            ledger: missingLedger,
            adapter: testAdapter()
        )
        do {
            _ = try await missingService.purchase(.permanent)
            XCTFail("A missing product must fail the request.")
        } catch let error as StoreKitAccessError {
            guard case .productUnavailable(PurchaseRoute.permanent.productID) = error else {
                XCTFail("Unexpected error for a missing product: \(error).")
                return
            }
        }

        let purchaseCounter = PurchaseInvocationCounter()
        let mismatchLedger = try EntitlementLedger(store: MemorySnapshotStore())
        let mismatchedProduct = product(.permanent, kind: .autoRenewable, purchaseAction: {
            await purchaseCounter.record()
            return .cancelled
        })
        let mismatchService = StoreKitAccessService(
            ledger: mismatchLedger,
            adapter: testAdapter(productLookupAction: { _ in
                [mismatchedProduct]
            })
        )
        do {
            _ = try await mismatchService.purchase(.permanent)
            XCTFail("A product type mismatch must fail the request.")
        } catch let error as StoreKitAccessError {
            guard case .productTypeMismatch(PurchaseRoute.permanent.productID) = error else {
                XCTFail("Unexpected error for a product type mismatch: \(error).")
                return
            }
        }

        let purchaseCount = await purchaseCounter.value()
        XCTAssertEqual(purchaseCount, 0)

        let wrongIdentifier = product(
            .permanent,
            productID: PurchaseRoute.familyAnnual.productID
        )
        let wrongIdentifierService = try StoreKitAccessService(
            ledger: EntitlementLedger(store: MemorySnapshotStore()),
            adapter: testAdapter(productLookupAction: { _ in [wrongIdentifier] })
        )
        do {
            _ = try await wrongIdentifierService.purchase(.permanent)
            XCTFail("A product identifier mismatch must fail the request.")
        } catch let error as StoreKitAccessError {
            guard case .productIdentifierMismatch(PurchaseRoute.permanent.productID) = error else {
                XCTFail("Unexpected error for an identifier mismatch: \(error).")
                return
            }
        }
    }

    func testPurchaseResultFromRetiredAccountContextIsFinishedAndRejected() async throws {
        let ledger = try EntitlementLedger(store: MemorySnapshotStore())
        let gate = PreflightGate()
        let finished = PurchaseFinishCounter()
        let evidence = entitlement("late-adapter-purchase", route: .permanent)
        let delayedProduct = product(.permanent, purchaseAction: {
            await gate.pause()
            return .verified(StoreKitPurchaseTransaction(
                disposition: .entitlement(evidence),
                finishAction: { await finished.record() }
            ))
        })
        let service = StoreKitAccessService(
            ledger: ledger,
            adapter: testAdapter(productLookupAction: { _ in
                [delayedProduct]
            })
        )
        addTeardownBlock {
            await gate.release()
            await service.stopTransactionUpdates()
        }

        let purchase = Task { try await service.purchase(.permanent) }
        let purchaseStarted = await gate.waitForEntry(timeout: 10)
        XCTAssertTrue(purchaseStarted)
        _ = try await service.accountContextDidChange()
        await gate.release()

        let outcome = try await purchase.value
        let finishCount = await finished.value()
        XCTAssertEqual(outcome, .verificationFailed)
        XCTAssertEqual(finishCount, 1)
        let state = await service.accessState(at: now)
        XCTAssertFalse(state.activeRoutes.contains(.permanent))
    }

    func testCompleteReadOmissionDoesNotRecordVerifiedRevocation() async throws {
        let store = MemorySnapshotStore()
        let ledger = try EntitlementLedger(store: store)
        let initial = try await ledger.beginRefresh()
        try await ledger.apply(.complete([entitlement("omitted")]), for: initial, observedAt: now)
        let reconciliation = try await ledger.beginRefresh()

        try await ledger.apply(.complete([]), for: reconciliation, observedAt: now)

        let persisted = try XCTUnwrap(store.load())
        XCTAssertEqual(persisted.retirements.map { $0.reason }, [.completeReadOmission])
        let state = await ledger.state(at: now)
        XCTAssertEqual(state.status, .inactive)
    }

    func testVerifiedTransactionUpdateCanRestoreEvidenceAfterReadOmission() async throws {
        let store = MemorySnapshotStore()
        let ledger = try EntitlementLedger(store: store)
        let evidence = entitlement("omitted-then-updated")
        let initial = try await ledger.beginRefresh()
        try await ledger.apply(.complete([evidence]), for: initial, observedAt: now)
        let omission = try await ledger.beginRefresh()
        try await ledger.apply(.complete([]), for: omission, observedAt: now)

        let update = try await ledger.applyVerifiedUpdate(
            evidence,
            contextGeneration: initial.contextGeneration,
            observedAt: now
        )

        XCTAssertEqual(update, .applied)
        let state = await ledger.state(at: now)
        XCTAssertEqual(state.status, .valid)
        XCTAssertTrue(try XCTUnwrap(store.load()).retirements.isEmpty)
    }

    func testIndependentLedgerInstancesDoNotLoseFileBackedUpdates() async throws {
        let url = FileManager.default
            .temporaryDirectory
            .appendingPathComponent("StoreKitAccess-ledger-\(UUID().uuidString).json")
        defer {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: url.appendingPathExtension("lock"))
        }

        let firstStore = try FileLedgerSnapshotStore(url: url)
        let secondStore = try FileLedgerSnapshotStore(url: url)
        let first = try EntitlementLedger(store: firstStore)
        let second = try EntitlementLedger(store: secondStore)
        let firstTicket = try await first.beginRefresh()
        let secondTicket = try await second.beginRefresh()

        try await first.applyVerifiedUpdate(
            entitlement("first-process"),
            contextGeneration: firstTicket.contextGeneration,
            observedAt: now
        )
        try await second.applyVerifiedUpdate(
            entitlement("second-process"),
            contextGeneration: secondTicket.contextGeneration,
            observedAt: now
        )

        let persisted = try XCTUnwrap(firstStore.load())
        XCTAssertEqual(
            Set(persisted.entitlements.map { $0.transaction.transactionID }),
            ["first-process", "second-process"]
        )
    }

    func testIndependentLedgersUseSharedReadOrdering() async throws {
        let url = FileManager.default
            .temporaryDirectory
            .appendingPathComponent("StoreKitAccess-order-\(UUID().uuidString).json")
        defer {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: url.appendingPathExtension("lock"))
        }

        let first = try EntitlementLedger(store: FileLedgerSnapshotStore(url: url))
        let second = try EntitlementLedger(store: FileLedgerSnapshotStore(url: url))
        let older = try await first.beginRefresh()
        let newer = try await second.beginRefresh()
        XCTAssertLessThan(older.attemptGeneration, newer.attemptGeneration)

        try await second.apply(.complete([]), for: newer, observedAt: now)
        let disposition = try await first.apply(
            .complete([entitlement("stale")]),
            for: older,
            observedAt: now
        )

        XCTAssertEqual(disposition, .ignoredSupersededAttempt)
        let firstState = await first.state(at: now)
        XCTAssertEqual(firstState.status, .inactive)
    }

    func testCrossProcessFileLedgerPreservesUpdatesAndReadOrdering() async throws {
        let childEnvironment = ProcessInfo.processInfo.environment
        if childEnvironment["STOREKIT_LEDGER_PROCESS_MODE"] == "writer" {
            let path = try XCTUnwrap(
                childEnvironment["STOREKIT_LEDGER_PROCESS_URL"],
                "The child process needs the shared ledger path."
            )

            let ledger = try EntitlementLedger(
                store: FileLedgerSnapshotStore(url: URL(fileURLWithPath: path))
            )
            let ticket = try await ledger.beginRefresh()
            try await ledger.apply(
                .complete([entitlement("child-process")]),
                for: ticket,
                observedAt: now
            )
            return
        }

        let directory = FileManager.default
            .temporaryDirectory
            .appendingPathComponent("StoreKitAccess-CrossProcess-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("ledger.json")
        let ledger = try EntitlementLedger(store: FileLedgerSnapshotStore(url: url))
        let olderTicket = try await ledger.beginRefresh()

        let testBundle = Bundle(for: Self.self)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = [
            "xctest",
            "-XCTest",
            "EntitlementLedgerTests/testCrossProcessFileLedgerPreservesUpdatesAndReadOrdering",
            testBundle.bundleURL.path,
        ]
        var environment = childEnvironment
        environment["STOREKIT_LEDGER_PROCESS_MODE"] = "writer"
        environment["STOREKIT_LEDGER_PROCESS_URL"] = url.path
        process.environment = environment
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)

        let contextGeneration = await ledger.currentContextGeneration()
        try await ledger.applyVerifiedUpdate(
            entitlement("parent-process"),
            contextGeneration: contextGeneration,
            observedAt: now
        )
        let staleDisposition = try await ledger.apply(.complete([]), for: olderTicket, observedAt: now)
        XCTAssertEqual(staleDisposition, .ignoredSupersededAttempt)

        let currentTicket = try await ledger.beginRefresh()
        try await ledger.apply(
            .complete([
                entitlement("child-process"),
                entitlement("parent-process"),
            ]),
            for: currentTicket,
            observedAt: now
        )
        let state = await ledger.state(at: now)
        XCTAssertEqual(state.activeTransactionIDs, ["child-process", "parent-process"])
    }

    func testCrossProcessPositiveEvidenceRequiresCurrentReadAndContextRetirementPropagates() async throws {
        let url = FileManager.default
            .temporaryDirectory
            .appendingPathComponent("StoreKitAccess-context-\(UUID().uuidString).json")
        defer {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: url.appendingPathExtension("lock"))
        }

        let first = try EntitlementLedger(store: FileLedgerSnapshotStore(url: url))
        let second = try EntitlementLedger(store: FileLedgerSnapshotStore(url: url))
        let firstRead = try await first.beginRefresh()
        try await first.apply(.complete([entitlement("permanent", route: .permanent)]), for: firstRead, observedAt: now)

        let quarantinedState = await second.state(at: now)
        XCTAssertEqual(quarantinedState.status, .unknown)
        let currentRead = try await second.beginRefresh()
        try await second.apply(
            .complete([entitlement("permanent", route: .permanent)]),
            for: currentRead,
            observedAt: now
        )
        let confirmedState = await second.state(at: now)
        XCTAssertEqual(confirmedState.status, .valid)

        let retiredGeneration = try await first.advanceAccountContext()
        let observedGeneration = await second.currentContextGeneration()
        XCTAssertEqual(observedGeneration, retiredGeneration)
        let retiredState = await second.state(at: now)
        XCTAssertEqual(retiredState.status, .unknown)
    }

    func testCompleteEmptyReadConfirmsInactive() async throws {
        let ledger = try EntitlementLedger(store: MemorySnapshotStore())
        let ticket = try await ledger.beginRefresh()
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

    private func product(
        _ route: PurchaseRoute,
        productID: String? = nil,
        kind: StoreKitProductKind? = nil,
        result: StoreKitPurchaseResult = .cancelled,
        purchaseAction: (@Sendable () async throws -> StoreKitPurchaseResult)? = nil
    ) -> StoreKitProductRecord {
        StoreKitProductRecord(
            productID: productID ?? route.productID,
            kind: kind ?? (route.isSubscription ? .autoRenewable : .nonConsumable),
            displayName: route.rawValue,
            displayPrice: "$1.00",
            subscriptionGroupID: route.isSubscription ? "group" : nil,
            isFamilyShareable: route != .individualAnnual,
            isEligibleForIntroOffer: route.isSubscription,
            purchaseAction: purchaseAction ?? { result }
        )
    }

    private func testAdapter(
        productLookupAction: @escaping StoreKitAccessAdapter.ProductLookupAction = { _ in [] },
        currentEntitlementsAction: @escaping StoreKitAccessAdapter.CurrentEntitlementsAction = { _ in
            CurrentEntitlementsRead(entitlements: [], revokedTransactionIDs: [], isComplete: true)
        }
    ) -> StoreKitAccessAdapter {
        StoreKitAccessAdapter(
            productLookupAction: productLookupAction,
            currentEntitlementsAction: currentEntitlementsAction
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

private actor PurchaseFinishCounter {
    private var count = 0

    func record() {
        count += 1
    }

    func value() -> Int {
        count
    }
}

private actor CurrentEntitlementsReadSequence {
    private var reads: [CurrentEntitlementsRead]

    init(_ reads: [CurrentEntitlementsRead]) {
        self.reads = reads
    }

    func next() -> CurrentEntitlementsRead {
        guard !reads.isEmpty else {
            return CurrentEntitlementsRead(
                entitlements: [],
                revokedTransactionIDs: [],
                isComplete: false,
                isAvailable: false
            )
        }

        return reads.removeFirst()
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

    func updateAtomically<Result>(
        _ update: (PersistedLedgerSnapshot?) throws -> (PersistedLedgerSnapshot, Result)
    ) throws -> (previous: PersistedLedgerSnapshot?, next: PersistedLedgerSnapshot, result: Result) {
        lock.lock()
        defer { lock.unlock() }
        let previous = snapshot
        let (next, result) = try update(previous)
        snapshot = next
        if shouldThrowAfterNextCommit {
            shouldThrowAfterNextCommit = false
            throw Failure.afterCommit
        }
        return (previous: previous, next: next, result: result)
    }
}
