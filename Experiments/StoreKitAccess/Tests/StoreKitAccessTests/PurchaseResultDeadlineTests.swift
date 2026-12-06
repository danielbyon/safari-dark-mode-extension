import XCTest
@testable import StoreKitAccess

final class PurchaseResultDeadlineTests: XCTestCase {
    func testCallerCancellationResumesWaitAndCancelsPurchaseOperation() async {
        let deadline = PurchaseResultDeadline(timeout: 5)
        let operationStarted = AsyncLatch()
        let operationCancelled = AsyncLatch()
        let waitTask = Task {
            await deadline.wait {
                await operationStarted.signal()
                return try await withTaskCancellationHandler {
                    try await Task.sleep(nanoseconds: 60_000_000_000)
                    return .cancelled
                } onCancel: {
                    Task { await operationCancelled.signal() }
                }
            }
        }

        await operationStarted.wait()
        waitTask.cancel()

        let result = await waitTask.value
        XCTAssertEqual(result, .cancelled)
        await operationCancelled.wait()
    }
}

actor PurchaseResultDeadline {
    enum Result: Sendable, Equatable, CustomStringConvertible {
        case finished(StoreKitPurchaseOutcome)
        case failed(String)
        case timedOut
        case cancelled

        var description: String {
            switch self {
            case let .finished(outcome):
                "finished with \(outcome)"
            case let .failed(message):
                "failed with \(message)"
            case .timedOut:
                "timed out"
            case .cancelled:
                "cancelled"
            }
        }
    }

    private let timeout: TimeInterval
    private var continuation: CheckedContinuation<Result, Never>?
    private var operationTask: Task<Void, Never>?
    private var timeoutTask: Task<Void, Never>?

    init(timeout: TimeInterval) {
        self.timeout = timeout
    }

    func wait(
        for operation: @escaping @Sendable () async throws -> StoreKitPurchaseOutcome
    ) async -> Result {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                self.continuation = continuation
                operationTask = Task {
                    do {
                        try await self.finish(.finished(await operation()))
                    } catch {
                        await self.finish(.failed(String(describing: error)))
                    }
                }
                timeoutTask = Task {
                    do {
                        try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                        await self.finish(.timedOut)
                    } catch {
                        // Completion or caller cancellation already resolved the wait.
                    }
                }
            }
        } onCancel: {
            Task { await self.finish(.cancelled) }
        }
    }

    private func finish(_ result: Result) {
        guard let continuation else {
            return
        }

        self.continuation = nil
        operationTask?.cancel()
        timeoutTask?.cancel()
        operationTask = nil
        timeoutTask = nil
        continuation.resume(returning: result)
    }
}

private actor AsyncLatch {
    private var signalled = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func signal() {
        guard !signalled else {
            return
        }

        signalled = true
        let pending = waiters
        waiters.removeAll()
        pending.forEach { $0.resume() }
    }

    func wait() async {
        guard !signalled else {
            return
        }

        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }
}
