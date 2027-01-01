import CoreGraphics
import Foundation
import ImageCaptureCore
import os
import WipeCore

public let photoLog = Logger(subsystem: "WipeWipe", category: "photos")

func mapICCError(_ error: any Error) -> DeviceError {
    let ns = error as NSError
    return .service("ImageCaptureCore \(ns.domain) \(ns.code): \(ns.localizedDescription)")
}

/// Одноразовый сигнал: продолжение возобновляется ровно один раз (успех, ошибка события, таймаут или
/// отмена задачи).
@MainActor
final class Signal<T: Sendable> {
    private var continuation: CheckedContinuation<T, any Error>?
    private var outcome: Result<T, any Error>?

    func finish(_ result: Result<T, any Error>) {
        guard outcome == nil else { return }
        outcome = result
        continuation?.resume(with: result)
        continuation = nil
    }

    /// Каждые `period` вызывает `onTimeout`: nil — ждать ещё период, ошибка — завершить ею.
    /// `cancellable` — отмена ожидающей задачи сразу завершает ожидание `CancellationError`, предварительно
    /// вызвав `onCancel` (например, `Progress.cancel()` — попросить ImageCaptureCore остановить запрос).
    /// `cancellable: false` — отмена задачи игнорируется: ждём настоящий итог запроса, таймаут или
    /// отключение (для удаления на iPhone — иначе журнал разойдётся с телефоном).
    func wait(
        period: Duration, cancellable: Bool = true, onCancel: (@MainActor () -> Void)? = nil,
        onTimeout: @escaping @MainActor () -> (any Error)?
    ) async throws -> T {
        let watchdog = Task { @MainActor [weak self] in
            while true {
                try? await Task.sleep(for: period)
                guard !Task.isCancelled, let self, self.outcome == nil else { return }
                if let error = onTimeout() {
                    self.finish(.failure(error))
                    return
                }
            }
        }
        defer { watchdog.cancel() }
        if let outcome { return try outcome.get() }
        guard cancellable else {
            return try await withCheckedThrowingContinuation { continuation = $0 }
        }
        return try await withTaskCancellationHandler {
            if let outcome { return try outcome.get() }
            if Task.isCancelled { cancel(onCancel) }
            if let outcome { return try outcome.get() }
            return try await withCheckedThrowingContinuation { continuation = $0 }
        } onCancel: {
            Task { @MainActor [weak self] in self?.cancel(onCancel) }
        }
    }

    private func cancel(_ onCancel: (@MainActor () -> Void)?) {
        guard outcome == nil else { return }
        onCancel?()
        finish(.failure(CancellationError()))
    }
}

/// Замер передачи: `Progress.completedUnitCount` и байты на диске в папке загрузки (nil — следить не за чем).
struct TransferSample: Equatable, Sendable {
    var completedUnits: Int64?
    var bytesOnDisk: Int64?
}

/// Правило зависания долгой передачи. Гранулярность `Progress` у ImageCaptureCore не проверена (может
/// считать файлы, а не байты, и стоять на 0 всё время загрузки многогигабайтного видео), поэтому
/// прогрессом считается рост **любого** из сигналов — `completedUnitCount` или размера файлов на диске.
/// Зависло — `limit` без роста обоих; если сигналов нет совсем (удаление без `Progress`) — `limitWithoutSignals`.
struct StallDetector {
    let limit: Duration
    let limitWithoutSignals: Duration
    private var best: TransferSample?
    private var idle: Duration = .zero

    init(limit: Duration, limitWithoutSignals: Duration) {
        self.limit = limit
        self.limitWithoutSignals = limitWithoutSignals
    }

    /// Новый замер через `elapsed` после предыдущего; true — передача зависла.
    mutating func observe(_ sample: TransferSample, after elapsed: Duration) -> Bool {
        if advanced(sample) {
            idle = .zero
        } else {
            idle += elapsed
        }
        best = TransferSample(
            completedUnits: Self.maxOf(best?.completedUnits, sample.completedUnits),
            bytesOnDisk: Self.maxOf(best?.bytesOnDisk, sample.bytesOnDisk))
        let hasSignals = best?.completedUnits != nil || best?.bytesOnDisk != nil
        return idle >= (hasSignals ? limit : limitWithoutSignals)
    }

    /// Рост — новый максимум хотя бы одного сигнала (уменьшение файла прогрессом не считается).
    private func advanced(_ s: TransferSample) -> Bool {
        func grew(_ old: Int64?, _ new: Int64?) -> Bool {
            guard let new else { return false }
            guard let old else { return true }
            return new > old
        }
        return grew(best?.completedUnits, s.completedUnits) || grew(best?.bytesOnDisk, s.bytesOnDisk)
    }

    private static func maxOf(_ a: Int64?, _ b: Int64?) -> Int64? {
        switch (a, b) {
        case let (a?, b?): max(a, b)
        default: a ?? b
        }
    }
}

/// Сколько байт занимают все файлы в `directory` (вложенные и скрытые — временные файлы загрузки тоже);
/// по символическим ссылкам не ходит. nil — папки нет.
func directoryBytes(_ directory: URL) -> Int64? {
    let keys: [URLResourceKey] = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileSizeKey]
    var isDir: ObjCBool = false
    guard FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDir), isDir.boolValue,
          let e = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: keys)
    else { return nil }
    var total: Int64 = 0
    for case let url as URL in e {
        guard let v = try? url.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { continue }
        total += Int64(max(v.totalFileAllocatedSize ?? 0, v.fileSize ?? 0))
    }
    return total
}

/// Наблюдатель долгого запроса (загрузка, удаление): его `Progress` и папка загрузки → `StallDetector`.
@MainActor
final class StallWatch {
    private let progress: Progress?
    private let directory: URL?
    private var detector: StallDetector

    init(progress: Progress?, directory: URL?, limit: Duration, limitWithoutSignals: Duration) {
        self.progress = progress
        self.directory = directory
        detector = StallDetector(limit: limit, limitWithoutSignals: limitWithoutSignals)
    }

    func cancel() { progress?.cancel() }

    /// Очередной замер через `elapsed`; true — зависло.
    func stalled(after elapsed: Duration) -> Bool {
        detector.observe(
            TransferSample(completedUnits: progress?.completedUnitCount, bytesOnDisk: directory.flatMap(directoryBytes)),
            after: elapsed)
    }
}

struct UncheckedBox<T>: @unchecked Sendable { let value: T }

/// Делегат браузера и камеры. ImageCaptureCore держит делегатов как unowned(unsafe), поэтому
/// реле живёт столько же, сколько источник, и пересылает события на главный актор.
@MainActor
final class EventRelay: NSObject, ICDeviceBrowserDelegate, ICCameraDeviceDelegate {
    weak var owner: ImageCapturePhotoSource?

    nonisolated private func forward(_ device: ICDevice, _ body: @escaping @MainActor (ImageCapturePhotoSource, ICDevice) -> Void) {
        let box = UncheckedBox(value: device)
        let work = UncheckedBox(value: body)
        if Thread.isMainThread {
            MainActor.assumeIsolated { if let owner = self.owner { work.value(owner, box.value) } }
        } else {
            Task { @MainActor in if let owner = self.owner { work.value(owner, box.value) } }
        }
    }

    // ICDeviceBrowserDelegate
    nonisolated func deviceBrowser(_ browser: ICDeviceBrowser, didAdd device: ICDevice, moreComing: Bool) {
        photoLog.notice("ICC didAdd \(device.name ?? "-", privacy: .public) serial=\((device as? ICCameraDevice)?.serialNumberString ?? "-", privacy: .public) type=\(device.type.rawValue)")
        forward(device) { $0.deviceAdded($1) }
    }
    nonisolated func deviceBrowser(_ browser: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool) {
        forward(device) { $0.deviceGone($1) }
    }

    // ICDeviceDelegate
    nonisolated func didRemove(_ device: ICDevice) { forward(device) { $0.deviceGone($1) } }
    nonisolated func device(_ device: ICDevice, didOpenSessionWithError error: (any Error)?) {
        photoLog.notice("ICC didOpenSession error=\(String(describing: error), privacy: .public)")
    }
    nonisolated func device(_ device: ICDevice, didCloseSessionWithError error: (any Error)?) {
        forward(device) { $0.sessionClosed($1) }
    }

    // ICCameraDeviceDelegate
    nonisolated func deviceDidBecomeReady(withCompleteContentCatalog device: ICCameraDevice) {
        photoLog.notice("ICC ready (catalog complete)")
        forward(device) { $0.catalogDidComplete($1) }
    }
    nonisolated func cameraDeviceDidEnableAccessRestriction(_ device: ICDevice) {
        photoLog.notice("ICC enableAccessRestriction")
        forward(device) { $0.accessRestricted($1) }
    }
    nonisolated func cameraDeviceDidRemoveAccessRestriction(_ device: ICDevice) {
        photoLog.notice("ICC removeAccessRestriction")
        forward(device) { $0.accessRestrictionRemoved($1) }
    }
    nonisolated func cameraDevice(_ camera: ICCameraDevice, didAdd items: [ICCameraItem]) {}
    nonisolated func cameraDevice(_ camera: ICCameraDevice, didRemove items: [ICCameraItem]) {}
    nonisolated func cameraDevice(_ camera: ICCameraDevice, didRenameItems items: [ICCameraItem]) {}
    nonisolated func cameraDevice(
        _ camera: ICCameraDevice, didReceiveThumbnail thumbnail: CGImage?, for item: ICCameraItem, error: (any Error)?
    ) {}
    nonisolated func cameraDevice(
        _ camera: ICCameraDevice, didReceiveMetadata metadata: [AnyHashable: Any]?, for item: ICCameraItem,
        error: (any Error)?
    ) {}
    nonisolated func cameraDeviceDidChangeCapability(_ camera: ICCameraDevice) {}
    nonisolated func cameraDevice(_ camera: ICCameraDevice, didReceivePTPEvent eventData: Data) {}
}
