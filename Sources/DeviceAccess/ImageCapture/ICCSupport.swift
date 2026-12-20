import CoreGraphics
import Foundation
import ImageCaptureCore
import WipeCore

func mapICCError(_ error: any Error) -> DeviceError {
    let ns = error as NSError
    return .service("ImageCaptureCore \(ns.domain) \(ns.code): \(ns.localizedDescription)")
}

/// Одноразовый сигнал: продолжение возобновляется ровно один раз (успех, ошибка события или таймаут).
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
    func wait(period: Duration, onTimeout: @escaping @MainActor () -> (any Error)?) async throws -> T {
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
        return try await withCheckedThrowingContinuation { continuation = $0 }
    }
}

/// Счётчик простоя для ожиданий с прогрессом (`Progress.completedUnitCount`).
@MainActor
final class IdleWatch {
    private let progress: Progress?
    private let maxIdlePeriodsWithoutProgress: Int
    private var last: Int64?
    private var idlePeriods = 0

    init(progress: Progress?, maxIdlePeriodsWithoutProgress: Int) {
        self.progress = progress
        self.maxIdlePeriodsWithoutProgress = maxIdlePeriodsWithoutProgress
    }

    func cancel() { progress?.cancel() }

    /// true — за прошедший период не было прогресса (или, без `Progress`, исчерпан лимит периодов).
    func stalled() -> Bool {
        guard let progress else {
            idlePeriods += 1
            return idlePeriods >= maxIdlePeriodsWithoutProgress
        }
        let now = progress.completedUnitCount
        defer { last = now }
        return last == now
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
        forward(device) { $0.deviceAdded($1) }
    }
    nonisolated func deviceBrowser(_ browser: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool) {
        forward(device) { $0.deviceGone($1) }
    }

    // ICDeviceDelegate
    nonisolated func didRemove(_ device: ICDevice) { forward(device) { $0.deviceGone($1) } }
    nonisolated func device(_ device: ICDevice, didOpenSessionWithError error: (any Error)?) {}
    nonisolated func device(_ device: ICDevice, didCloseSessionWithError error: (any Error)?) {
        forward(device) { $0.sessionClosed($1) }
    }

    // ICCameraDeviceDelegate
    nonisolated func deviceDidBecomeReady(withCompleteContentCatalog device: ICCameraDevice) {
        forward(device) { $0.catalogDidComplete($1) }
    }
    nonisolated func cameraDeviceDidEnableAccessRestriction(_ device: ICDevice) {
        forward(device) { $0.accessRestricted($1) }
    }
    nonisolated func cameraDeviceDidRemoveAccessRestriction(_ device: ICDevice) {}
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
