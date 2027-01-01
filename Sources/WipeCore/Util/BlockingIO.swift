import Darwin
import Foundation
import Synchronization

/// Блокирующая работа с диском вне общего пула Swift: зависший сетевой диск не отнимает потоки у остального.
/// Отмена задачи возвращает управление сразу, даже если системный вызов ещё висит; сама работа узнаёт о ней
/// через переданную проверку.
public func blockingIO<T: Sendable>(
    _ work: @escaping @Sendable (_ checkCancellation: () throws -> Void) throws -> T
) async throws -> T {
    let state = BlockingState<T>()
    return try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { continuation in
            guard state.begin(continuation) else { return }
            DispatchQueue.global(qos: .userInitiated).async {
                state.finish(Result { try work { if state.isCancelled { throw CancellationError() } } })
            }
        }
    } onCancel: {
        state.cancel()
    }
}

private final class BlockingState<T: Sendable>: Sendable {
    private struct State {
        var cancelled = false
        var continuation: CheckedContinuation<T, any Error>?
    }
    private let state = Mutex(State())

    var isCancelled: Bool { state.withLock { $0.cancelled } }

    /// false — уже отменено, работу не начинать.
    func begin(_ continuation: CheckedContinuation<T, any Error>) -> Bool {
        let cancelled = state.withLock { s in
            if !s.cancelled { s.continuation = continuation }
            return s.cancelled
        }
        if cancelled { continuation.resume(throwing: CancellationError()) }
        return !cancelled
    }

    func finish(_ result: Result<T, any Error>) { take { _ in }?.resume(with: result) }
    func cancel() { take { $0.cancelled = true }?.resume(throwing: CancellationError()) }

    private func take(_ change: (inout State) -> Void) -> CheckedContinuation<T, any Error>? {
        state.withLock { s in
            change(&s)
            defer { s.continuation = nil }
            return s.continuation
        }
    }
}

/// Сбрасывает файл из кэша macOS на диск. `full` — и из кэша самого диска (перед удалением оригинала).
func flushToDisk(_ url: URL, full: Bool) throws {
    let fd = open(url.path, O_RDONLY)
    guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    defer { close(fd) }
    // Не всякая файловая система умеет F_FULLFSYNC (сетевые — нет).
    if full, fcntl(fd, F_FULLFSYNC) == 0 { return }
    guard fsync(fd) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
}
