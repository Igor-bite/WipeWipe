import Foundation
import Synchronization
import Testing
@testable import WipeCore

struct ConcurrencyLimiterTests {
    @Test func runsAtMostLimitAtOnce() async throws {
        let limiter = ConcurrencyLimiter(limit: 4)
        let counter = Mutex((now: 0, peak: 0))
        try await withThrowingTaskGroup(of: Int.self) { group in
            for i in 0..<12 {
                group.addTask {
                    try await limiter.run {
                        counter.withLock { $0.now += 1; $0.peak = max($0.peak, $0.now) }
                        try await Task.sleep(for: .milliseconds(30))
                        counter.withLock { $0.now -= 1 }
                        return i
                    }
                }
            }
            var sum = 0
            for try await v in group { sum += v }
            #expect(sum == 66)
        }
        #expect(counter.withLock { $0.peak } == 4)
    }

    @Test func cancelledWaiterLeavesQueueWithoutRunning() async throws {
        let limiter = ConcurrencyLimiter(limit: 1)
        let (gate, open) = AsyncStream<Void>.makeStream()
        let blocker = Task { try await limiter.run { for await _ in gate { break } } }
        try await Task.sleep(for: .milliseconds(50))
        let ran = Mutex(false)
        let waiter = Task { try await limiter.run { ran.withLock { $0 = true } } }
        try await Task.sleep(for: .milliseconds(50))
        waiter.cancel()
        await #expect(throws: CancellationError.self) { try await waiter.value }
        open.yield(())
        open.finish()
        try await blocker.value
        #expect(ran.withLock { $0 } == false)
        // Слот свободен: следующий запуск проходит.
        #expect(try await limiter.run { 7 } == 7)
    }
}
