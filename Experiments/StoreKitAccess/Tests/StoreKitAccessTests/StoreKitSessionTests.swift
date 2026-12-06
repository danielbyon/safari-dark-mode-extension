#if os(macOS)
import AppKit
import Foundation
import StoreKit
import StoreKitTest
import XCTest
@testable import StoreKitAccess

/// Runs local StoreKit transactions in one app-hosted test session.
final class StoreKitSessionTests: XCTestCase {
    func testLocalConfigurationDescribesAcceptedCatalog() throws {
        let configurationURL = try storeKitConfigurationURL()
        let data = try Data(contentsOf: configurationURL)
        let configuration = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        let groups = try XCTUnwrap(configuration["subscriptionGroups"] as? [[String: Any]])
        XCTAssertEqual(groups.count, 1)
        let subscriptions = try XCTUnwrap(groups.first?["subscriptions"] as? [[String: Any]])
        XCTAssertEqual(subscriptions.count, 2)
        XCTAssertTrue(subscriptions.allSatisfy { $0["recurringSubscriptionPeriod"] as? String == "P1Y" })
        XCTAssertTrue(subscriptions.allSatisfy {
            (($0["introductoryOffer"] as? [String: Any])?["subscriptionPeriod"] as? String) == "P1W"
        })
        XCTAssertEqual(subscriptions.map { $0["displayPrice"] as? String }, ["1.99", "3.99"])
        XCTAssertEqual(subscriptions.map { $0["familyShareable"] as? Bool }, [false, true])
        let permanentProducts = try XCTUnwrap(configuration["products"] as? [[String: Any]])
        XCTAssertEqual(permanentProducts.count, 1)
        XCTAssertEqual(permanentProducts.first?["displayPrice"] as? String, "6.99")
        XCTAssertEqual(permanentProducts.first?["familyShareable"] as? Bool, true)
    }

    /// Separates StoreKitTest transaction creation from the app's purchase flow.
    func testDirectStoreKitTransactionControlAgainstAppPurchase() async throws {
        #if SWIFT_PACKAGE
        guard Bundle.main.bundleIdentifier != "com.apple.dt.xctest.tool" else {
            throw XCTSkip("SKTestSession needs an app-hosted XCTest context.")
        }

        #endif

        let session = try makeStoreKitSession()
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = true
        session.locale = Locale(identifier: "en_US")
        session.timeRate = .realTime
        defer {
            session.clearTransactions()
            session.resetToDefaultState()
        }

        let productID = PurchaseRoute.individualAnnual.productID
        let configurationURL = try storeKitConfigurationURL()
        let hostContext = await activateTestHostAndDescribe()
        var directControlProductID: String?
        var directControlTransactionID: String?
        var directControlFailure: String?
        if #available(macOS 14.0, *) {
            do {
                let transaction = try await session.buyProduct(identifier: productID, options: [])
                directControlProductID = transaction.productID
                directControlTransactionID = String(transaction.id)
            } catch {
                directControlFailure = String(reflecting: error)
            }
        } else {
            do {
                try session.buyProduct(productIdentifier: productID)
                directControlProductID = productID
            } catch {
                directControlFailure = String(reflecting: error)
            }
        }
        let directSessionRecordedTransaction = session.allTransactions().contains {
            $0.productIdentifier == productID
        }
        var directCurrentEntitlementID: String?
        for await result in StoreKit.Transaction.currentEntitlements {
            guard case let .verified(transaction) = result,
                  transaction.productID == productID,
                  transaction.revocationDate == nil else {
                continue
            }

            directCurrentEntitlementID = String(transaction.id)
        }

        let directControlSucceeded = directControlProductID == productID &&
            directSessionRecordedTransaction &&
            directCurrentEntitlementID != nil &&
            (directControlTransactionID == nil || directCurrentEntitlementID == directControlTransactionID)
        let directControlEvidence = XCTAttachment(string: """
        configuration=\(configurationURL.path)
        host=\(hostContext)
        dialogsDisabled=\(session.disableDialogs)
        productID=\(productID)
        directControlFailure=\(directControlFailure ?? "<none>")
        directControlTransactionID=\(directControlTransactionID ?? "<none>")
        allTransactionsContainsProduct=\(directSessionRecordedTransaction)
        currentEntitlementsVerifiedTransactionID=\(directCurrentEntitlementID ?? "<none>")
        directControlSucceeded=\(directControlSucceeded)
        """)
        directControlEvidence.name = "StoreKitTest direct transaction control"
        directControlEvidence.lifetime = .keepAlways
        add(directControlEvidence)

        session.clearTransactions()
        let noStoredDirectTransactions = !session.allTransactions().contains {
            $0.productIdentifier == productID
        }

        let temporaryDirectory = FileManager.default
            .temporaryDirectory
            .appendingPathComponent("StoreKitPurchaseControl-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }
        let ledger = try EntitlementLedger(
            store: FileLedgerSnapshotStore(url: temporaryDirectory.appendingPathComponent("ledger.json"))
        )
        let purchaseCall = PurchaseCallObservation()
        let service = StoreKitAccessService(
            ledger: ledger,
            adapter: StoreKitPlatformAdapter.live(purchaseAction: { product in
                await purchaseCall.recordStarted(product.id)
                do {
                    let result = try await product.purchase()
                    await purchaseCall.recordReturned(product.id)
                    return result
                } catch {
                    await purchaseCall.recordFailed(product.id, error: String(reflecting: error))
                    throw error
                }
            })
        )
        await service.startTransactionUpdates()
        addTeardownBlock {
            await service.stopTransactionUpdates()
        }
        let clearedState = await service.refresh()
        let purchaseHostContext = await activateTestHostAndDescribe()
        let appPurchase = await purchaseWithinDeadline(.individualAnnual, using: service)
        let purchaseCallState = await purchaseCall.snapshot()
        let purchaseEvidence = XCTAttachment(string: """
        configuration=\(configurationURL.path)
        hostBeforePurchase=\(purchaseHostContext)
        purchaseAPI=Product.purchase()
        productID=\(productID)
        stateAfterDirectTransactionClear=\(clearedState.status)
        noStoredDirectTransactions=\(noStoredDirectTransactions)
        appPurchaseOutcome=\(appPurchase)
        productPurchaseStartedFor=\(purchaseCallState.startedProductID ?? "<not reached>")
        productPurchaseReturnedFor=\(purchaseCallState.returnedProductID ?? "<no>")
        productPurchaseFailure=\(purchaseCallState.failure ?? "<none>")
        """)
        purchaseEvidence.name = "Product.purchase path observation"
        purchaseEvidence.lifetime = .keepAlways
        add(purchaseEvidence)

        XCTAssertTrue(
            directControlSucceeded,
            "The StoreKitTest control did not produce a matching verified entitlement: " +
                (directControlFailure ?? "transaction evidence was incomplete.")
        )
        XCTAssertTrue(noStoredDirectTransactions)
        guard case let .finished(.purchased(state)) = appPurchase else {
            XCTFail("The app's Product.purchase path did not return verified access: \(appPurchase).")
            return
        }

        XCTAssertTrue(state.activeRoutes.contains(.individualAnnual))
        XCTAssertEqual(purchaseCallState.startedProductID, productID)
        XCTAssertEqual(purchaseCallState.returnedProductID, productID)
    }

    /// Recreates the access service inside one app-hosted test process.
    func testCurrentEntitlementsRestoreAccessAfterServiceRecreation() async throws {
        #if SWIFT_PACKAGE
        guard Bundle.main.bundleIdentifier != "com.apple.dt.xctest.tool" else {
            throw XCTSkip("SKTestSession needs an app-hosted XCTest context.")
        }

        #endif
        let session = try makeStoreKitSession()
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = true
        session.locale = Locale(identifier: "en_US")
        session.timeRate = .realTime
        defer {
            session.clearTransactions()
            session.resetToDefaultState()
        }

        let directory = FileManager.default
            .temporaryDirectory
            .appendingPathComponent("StoreKitServiceRecreation-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let snapshotURL = directory.appendingPathComponent("ledger.json")

        for route in [PurchaseRoute.individualAnnual, .permanent] {
            if #available(macOS 14.0, *) {
                let transaction = try await session.buyProduct(identifier: route.productID, options: [])
                XCTAssertEqual(transaction.productID, route.productID)
            } else {
                try session.buyProduct(productIdentifier: route.productID)
            }
            assertTransactionRecorded(route.productID, in: session)
        }

        let originalService = try StoreKitAccessService(snapshotURL: snapshotURL)
        await originalService.startTransactionUpdates()
        addTeardownBlock {
            await originalService.stopTransactionUpdates()
        }
        let seededState = await originalService.refresh()
        XCTAssertEqual(seededState.activeRoutes, [.individualAnnual, .permanent])

        var currentProductIDs: Set<String> = []
        var currentTransactions: [StoreKit.Transaction] = []
        for await result in StoreKit.Transaction.currentEntitlements {
            guard case let .verified(transaction) = result else {
                XCTFail("StoreKit current entitlements must contain verified transactions.")
                continue
            }

            XCTAssertNil(transaction.revocationDate)
            currentProductIDs.insert(transaction.productID)
            currentTransactions.append(transaction)
        }

        XCTAssertEqual(
            currentProductIDs,
            Set([PurchaseRoute.individualAnnual.productID, PurchaseRoute.permanent.productID])
        )
        let subscription = try XCTUnwrap(
            currentTransactions.first { $0.productID == PurchaseRoute.individualAnnual.productID }
        )
        XCTAssertGreaterThan(subscription.expirationDate ?? .distantPast, Date())
        let permanent = try XCTUnwrap(
            currentTransactions.first { $0.productID == PurchaseRoute.permanent.productID }
        )
        XCTAssertNil(permanent.expirationDate)

        let recreatedService = try StoreKitAccessService(snapshotURL: snapshotURL)
        let beforeStoreKitRead = await recreatedService.accessState()
        XCTAssertEqual(beforeStoreKitRead.status, .unknown)
        XCTAssertTrue(beforeStoreKitRead.activeRoutes.isEmpty)

        let recreatedState = await recreatedService.refresh()
        XCTAssertEqual(recreatedState.activeRoutes, [.individualAnnual, .permanent])
        XCTAssertEqual(recreatedState.boundary, .nonExpiring)
    }

    func testPurchaseCannotPublishAfterAccountContextChangesDuringStoreKit() async throws {
        #if SWIFT_PACKAGE
        guard Bundle.main.bundleIdentifier != "com.apple.dt.xctest.tool" else {
            throw XCTSkip("SKTestSession needs an app-hosted XCTest context.")
        }

        #endif

        let session = try makeStoreKitSession()
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = true
        session.locale = Locale(identifier: "en_US")
        session.timeRate = .realTime
        defer {
            session.clearTransactions()
            session.resetToDefaultState()
        }

        let temporaryDirectory = FileManager.default
            .temporaryDirectory
            .appendingPathComponent("StoreKitPurchaseContext-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }
        let ledger = try EntitlementLedger(
            store: FileLedgerSnapshotStore(url: temporaryDirectory.appendingPathComponent("ledger.json"))
        )
        let gate = PurchaseGate()
        let service = StoreKitAccessService(
            ledger: ledger,
            adapter: StoreKitPlatformAdapter.live(purchaseAction: { product in
                let result = try await Self.purchaseUsingAppKitConfirmation(product)
                await gate.waitUntilReleased()
                return result
            })
        )
        defer { Task { await gate.release() } }
        let initialState = await service.refresh()
        XCTAssertEqual(initialState.status, .inactive)
        await service.startTransactionUpdates()
        addTeardownBlock {
            await service.stopTransactionUpdates()
        }

        let purchase = Task {
            do {
                let result = try await service.purchase(.individualAnnual)
                await gate.markFinished()
                return result
            } catch {
                await gate.markFinished()
                throw error
            }
        }
        let phase = await gate.waitForTransactionReturn(timeout: 15)
        if phase == .finished {
            do {
                let outcome = try await purchase.value
                XCTFail("The purchase completed before the returned transaction reached the test gate: \(outcome).")
            } catch {
                XCTFail("The purchase failed before the returned transaction reached the test gate: \(error)")
            }
            return
        }
        guard phase == .started else {
            purchase.cancel()
            await gate.release()
            XCTFail("StoreKit did not return a transaction to the controlled test gate.")
            return
        }

        _ = try await service.accountContextDidChange()
        await gate.release()

        guard case .verificationFailed = try await purchase.value else {
            XCTFail("A purchase started in a retired account context must not publish access.")
            return
        }

        let state = await ledger.state(at: Date())
        XCTAssertFalse(state.activeRoutes.contains(.individualAnnual))
    }

    func testLocalProductsTrialEligibilityPurchasePlanChangePermanentAndRestore() async throws {
        #if SWIFT_PACKAGE
        guard Bundle.main.bundleIdentifier != "com.apple.dt.xctest.tool" else {
            throw XCTSkip(
                "SKTestSession needs an app-hosted XCTest context; this SwiftPM runner uses com.apple.dt.xctest.tool."
            )
        }

        #endif
        let session = try makeStoreKitSession()
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = true
        session.locale = Locale(identifier: "en_US")
        session.timeRate = .realTime
        defer {
            session.clearTransactions()
            session.resetToDefaultState()
        }

        let temporaryDirectory = FileManager.default
            .temporaryDirectory
            .appendingPathComponent("StoreKitSession-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }
        let ledger = try EntitlementLedger(
            store: FileLedgerSnapshotStore(url: temporaryDirectory.appendingPathComponent("ledger.json"))
        )
        let service = StoreKitAccessService(
            ledger: ledger,
            adapter: StoreKitPlatformAdapter.live(purchaseAction: { product in
                try await Self.purchaseUsingAppKitConfirmation(product)
            })
        )
        await service.startTransactionUpdates()
        addTeardownBlock {
            await service.stopTransactionUpdates()
        }

        let emptyState = await service.refresh()
        XCTAssertEqual(emptyState.status, .inactive)
        let offers = try await service.productOffers()
        XCTAssertEqual(offers.count, 3)
        let initialOffers = Dictionary(uniqueKeysWithValues: offers.map { ($0.route, $0) })
        XCTAssertEqual(
            initialOffers[.individualAnnual]?.subscriptionGroupID,
            initialOffers[.familyAnnual]?.subscriptionGroupID
        )
        XCTAssertTrue(initialOffers[.individualAnnual]?.isEligibleForIntroOffer == true)
        XCTAssertTrue(initialOffers[.familyAnnual]?.isEligibleForIntroOffer == true)
        XCTAssertFalse(initialOffers[.individualAnnual]?.isFamilyShareable ?? true)
        XCTAssertTrue(initialOffers[.familyAnnual]?.isFamilyShareable == true)
        XCTAssertTrue(initialOffers[.permanent]?.isFamilyShareable == true)
        XCTAssertTrue(offers.allSatisfy { !$0.displayPrice.isEmpty })
        XCTAssertTrue(offers.allSatisfy { $0.isAvailableForPurchase })

        let individualPurchase = await purchaseWithinDeadline(.individualAnnual, using: service)
        guard case let .finished(.purchased(individualState)) = individualPurchase else {
            XCTFail("The local individual subscription did not return a verified transaction: \(individualPurchase).")
            return
        }

        XCTAssertEqual(individualState.status, .valid)
        XCTAssertTrue(individualState.activeRoutes.contains(.individualAnnual))
        assertTransactionRecorded(PurchaseRoute.individualAnnual.productID, in: session)

        let afterIndividual = try await service.productOffers()
        let familyOffer = try XCTUnwrap(afterIndividual.first { $0.route == .familyAnnual })
        XCTAssertTrue(familyOffer.isAvailableForPurchase)
        XCTAssertFalse(familyOffer.isEligibleForIntroOffer)

        let familyPurchase = await purchaseWithinDeadline(.familyAnnual, using: service)
        guard case let .finished(.purchased(familyState)) = familyPurchase else {
            XCTFail("The local family plan did not return a verified transaction: \(familyPurchase).")
            return
        }

        XCTAssertTrue(familyState.activeRoutes.contains(.familyAnnual))
        assertTransactionRecorded(PurchaseRoute.familyAnnual.productID, in: session)

        let permanentPurchase = await purchaseWithinDeadline(.permanent, using: service)
        guard case let .finished(.purchased(permanentState)) = permanentPurchase else {
            XCTFail("The local permanent product did not return a verified transaction: \(permanentPurchase).")
            return
        }

        XCTAssertTrue(permanentState.activeRoutes.contains(.permanent))
        XCTAssertEqual(permanentState.boundary, .nonExpiring)
        assertTransactionRecorded(PurchaseRoute.permanent.productID, in: session)

        let restored = try await service.restorePurchases()
        XCTAssertEqual(restored.status, .valid)
        XCTAssertTrue(restored.activeRoutes.contains(.permanent))
        XCTAssertEqual(restored.boundary, .nonExpiring)
        let offersAfterRestore = try await service.productOffers()
        XCTAssertTrue(offersAfterRestore.allSatisfy { !$0.isAvailableForPurchase })

        let permanentTransaction = try XCTUnwrap(
            session.allTransactions().first { $0.productIdentifier == PurchaseRoute.permanent.productID }
        )
        try session.refundTransaction(identifier: permanentTransaction.identifier)
        let afterRefund = await service.refresh()
        XCTAssertEqual(afterRefund.status, .valid)
        XCTAssertTrue(afterRefund.activeRoutes.contains(.familyAnnual))
        XCTAssertFalse(afterRefund.activeRoutes.contains(.permanent))
    }

    private func assertTransactionRecorded(
        _ productID: String,
        in session: SKTestSession,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertTrue(
            session.allTransactions().contains { $0.productIdentifier == productID },
            "The local StoreKit session must record the purchase for \(productID).",
            file: file,
            line: line
        )
    }

    private func storeKitConfigurationURL() throws -> URL {
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle.main
        #endif
        return try XCTUnwrap(bundle.url(forResource: "StoreKitConfiguration", withExtension: "storekit"))
    }

    private func makeStoreKitSession() throws -> SKTestSession {
        #if SWIFT_PACKAGE
        try SKTestSession(contentsOf: storeKitConfigurationURL())
        #else
        try SKTestSession(configurationFileNamed: "StoreKitConfiguration")
        #endif
    }

    private func purchaseWithinDeadline(
        _ route: PurchaseRoute,
        using service: StoreKitAccessService
    ) async -> PurchaseResultDeadline.Result {
        await PurchaseResultDeadline(timeout: 15).wait {
            try await service.purchase(route)
        }
    }

    /// Requests app activation and records whether the host has a key window.
    private func activateTestHostAndDescribe() async -> TestHostContext {
        for _ in 0 ..< 40 {
            let context = await MainActor.run {
                NSApp.activate(ignoringOtherApps: true)
                NSApp.windows.first?.makeKeyAndOrderFront(nil)
                return TestHostContext(
                    isActive: NSApp.isActive,
                    keyWindowTitle: NSApp.keyWindow?.title,
                    windowCount: NSApp.windows.count
                )
            }
            if context.isReady {
                return context
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return await MainActor.run {
            TestHostContext(
                isActive: NSApp.isActive,
                keyWindowTitle: NSApp.keyWindow?.title,
                windowCount: NSApp.windows.count
            )
        }
    }

    private static func purchaseUsingAppKitConfirmation(
        _ product: Product
    ) async throws -> Product.PurchaseResult {
        if #available(macOS 15.2, *) {
            let purchaseTask = await MainActor.run { () -> Task<Product.PurchaseResult, Error>? in
                NSApp.activate(ignoringOtherApps: true)
                guard let window = NSApp.keyWindow ?? NSApp.windows.first else {
                    return nil
                }

                window.makeKeyAndOrderFront(nil)
                return Task { @MainActor in
                    try await product.purchase(confirmIn: window)
                }
            }
            guard let purchaseTask else {
                throw TestHostPurchaseError.missingWindow
            }

            return try await purchaseTask.value
        }

        return try await product.purchase()
    }
}

/// Records AppKit activation and window state around a purchase test.
private struct TestHostContext: Sendable, CustomStringConvertible {
    let isActive: Bool
    let keyWindowTitle: String?
    let windowCount: Int

    var isReady: Bool {
        isActive && keyWindowTitle != nil
    }

    var description: String {
        "active=\(isActive); keyWindow=\(keyWindowTitle ?? "<none>"); " +
            "windows=\(windowCount); ready=\(isReady)"
    }
}

private enum TestHostPurchaseError: Error {
    case missingWindow
}

/// Records whether the real Product.purchase call starts and returns.
private actor PurchaseCallObservation {
    private var startedProductID: String?
    private var returnedProductID: String?
    private var failure: String?

    func recordStarted(_ productID: String) {
        startedProductID = productID
    }

    func recordReturned(_ productID: String) {
        returnedProductID = productID
    }

    func recordFailed(_ productID: String, error: String) {
        returnedProductID = productID
        failure = error
    }

    func snapshot() -> (startedProductID: String?, returnedProductID: String?, failure: String?) {
        (startedProductID, returnedProductID, failure)
    }
}

/// Pauses a returned StoreKit transaction while a test advances the account context.
private actor PurchaseGate {
    enum Phase: Equatable, Sendable {
        case waiting
        case started
        case finished
    }

    private var phase = Phase.waiting
    private var isReleased = false
    private var releaseContinuation: CheckedContinuation<Void, Never>?

    func waitUntilReleased() async {
        phase = .started
        guard !isReleased else {
            return
        }

        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if isReleased {
                    continuation.resume()
                } else {
                    releaseContinuation = continuation
                }
            }
        } onCancel: {
            Task { await self.release() }
        }
    }

    func markFinished() {
        phase = .finished
    }

    func waitForTransactionReturn(timeout: TimeInterval) async -> Phase {
        let deadline = Date().addingTimeInterval(timeout)
        while phase == .waiting && Date() < deadline {
            try? await Task.sleep(nanoseconds: 25_000_000)
        }
        return phase
    }

    func release() {
        isReleased = true
        releaseContinuation?.resume()
        releaseContinuation = nil
    }
}

#endif
