import Foundation
import Testing
@testable import DeviceAccess

// Финальное ревью (I2): зависание загрузки — только когда 60 с не растут ни файл на диске, ни Progress.
/// Замер через `seconds` (в `#expect` нельзя звать mutating-метод).
private func step(_ d: inout StallDetector, _ units: Int64?, _ bytes: Int64?, _ seconds: Int) -> Bool {
    d.observe(TransferSample(completedUnits: units, bytesOnDisk: bytes), after: .seconds(seconds))
}

struct StallDetectorTests {
    private func detector() -> StallDetector {
        StallDetector(limit: .seconds(60), limitWithoutSignals: .seconds(600))
    }

    @Test func growingFileIsNotStalledEvenIfProgressIsFrozen() {
        // Progress считает файлы (0 из 1) — не двигается минутами, а файл растёт.
        var d = detector()
        for i in 0..<100 {
            #expect(!step(&d, 0, Int64(i) * 1_000_000, 5))
        }
    }

    @Test func advancingProgressIsNotStalledEvenIfFileIsInvisible() {
        var d = detector()
        for i in 0..<100 {
            #expect(!step(&d, Int64(i), 0, 5))
        }
    }

    @Test func stallsOnlyAfterSixtySecondsWithNeitherAdvancing() {
        var d = detector()
        #expect(!step(&d, 0, 10, 5))
        // 55 с без роста — ещё ждём.
        for _ in 0..<11 { #expect(!step(&d, 0, 10, 5)) }
        // 60 с без роста — зависло.
        #expect(step(&d, 0, 10, 5))
    }

    @Test func anyAdvanceResetsTheIdleClock() {
        var d = detector()
        _ = step(&d, 0, 0, 5)
        #expect(!step(&d, 0, 0, 50))
        #expect(!step(&d, 0, 1, 5))   // файл подрос
        #expect(!step(&d, 0, 1, 55))
        #expect(!step(&d, 1, 1, 5))   // Progress подрос
        #expect(!step(&d, 1, 1, 55))
        #expect(step(&d, 1, 1, 5))
    }

    @Test func shrinkingFileIsNotProgress() {
        var d = detector()
        _ = step(&d, nil, 100, 5)
        #expect(!step(&d, nil, 50, 30))
        #expect(step(&d, nil, 99, 30))
    }

    @Test func withoutAnySignalWaitsTheLongLimit() {
        // Удаление без Progress: следить не за чем — ждём 10 мин, а не 60 с.
        var d = detector()
        for _ in 0..<119 { #expect(!step(&d, nil, nil, 5)) }
        #expect(step(&d, nil, nil, 5))
    }

    @Test func directoryBytesCountHiddenAndNestedFiles() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "WipeWipeTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir.appending(path: "sub"), withIntermediateDirectories: true)
        #expect(directoryBytes(dir) == 0)
        try Data(count: 5000).write(to: dir.appending(path: ".IMG_1.MOV.part"))
        let one = try #require(directoryBytes(dir))
        #expect(one > 0)
        try Data(count: 5000).write(to: dir.appending(path: "sub/x"))
        #expect(try #require(directoryBytes(dir)) > one)
        #expect(directoryBytes(dir.appending(path: "missing")) == nil)
    }
}

// Финальное ревью (M6): ожидание сигнала реагирует на отмену задачи.
@MainActor
struct SignalCancellationTests {
    @Test func cancellingTheWaitingTaskThrowsCancellationAndCallsOnCancel() async throws {
        let signal = Signal<Int>()
        var cancelled = false
        let task = Task { @MainActor in
            try await signal.wait(period: .seconds(3600), onCancel: { cancelled = true }) { nil }
        }
        try await Task.sleep(for: .milliseconds(50))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(cancelled)
    }

    @Test func alreadyCancelledTaskDoesNotHang() async throws {
        let signal = Signal<Int>()
        let task = Task { @MainActor in
            withUnsafeCurrentTask { $0?.cancel() }
            return try await signal.wait(period: .seconds(3600)) { nil }
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    // Удаление на iPhone: отмена задачи не должна обрывать ожидание — иначе журнал запишет «отменено»,
    // а телефон всё равно удалит файлы. Ждём настоящий итог запроса.
    @Test func nonCancellableWaitIgnoresTaskCancellationAndReturnsRealOutcome() async throws {
        let signal = Signal<Int>()
        var cancelled = false
        let task = Task { @MainActor in
            try await signal.wait(period: .seconds(3600), cancellable: false, onCancel: { cancelled = true }) { nil }
        }
        try await Task.sleep(for: .milliseconds(50))
        task.cancel()
        try await Task.sleep(for: .milliseconds(50))
        signal.finish(.success(42))
        #expect(try await task.value == 42)
        #expect(!cancelled)
    }

    @Test func nonCancellableWaitStillEndsOnTimeoutError() async throws {
        let signal = Signal<Int>()
        let task = Task { @MainActor in
            withUnsafeCurrentTask { $0?.cancel() }
            return try await signal.wait(period: .milliseconds(10), cancellable: false) { DeviceErrorStub() }
        }
        await #expect(throws: DeviceErrorStub.self) { try await task.value }
    }

    @Test func finishedSignalIgnoresLaterCancellation() async throws {
        let signal = Signal<Int>()
        let task = Task { @MainActor in try await signal.wait(period: .seconds(3600)) { nil } }
        try await Task.sleep(for: .milliseconds(20))
        signal.finish(.success(7))
        #expect(try await task.value == 7)
        task.cancel()
    }
}

private struct DeviceErrorStub: Error {}

struct StallTextTests {
    @Test func describesLimitsInRussian() {
        #expect(ImageCapturePhotoSource.describe(.seconds(30)) == "30 с")
        #expect(ImageCapturePhotoSource.describe(.seconds(60)) == "1 мин")
        #expect(ImageCapturePhotoSource.describe(.seconds(600)) == "10 мин")
    }
}
