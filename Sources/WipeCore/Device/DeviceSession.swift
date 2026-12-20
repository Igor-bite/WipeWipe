import Foundation
import Observation

@MainActor @Observable
public final class DeviceSession {
    public private(set) var state: DeviceState = .noDevice
    public var selectedUDID: String?

    @ObservationIgnored private let bridge: any DeviceBridging
    @ObservationIgnored private let cameraStatus: @MainActor (String) -> CameraStatus
    @ObservationIgnored private let pollInterval: Duration
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    /// UDID, для которых pairing уже запрошен (сбрасывается при исчезновении/готовности).
    @ObservationIgnored private var pairingRequested = Set<String>()

    public init(bridge: any DeviceBridging,
                cameraStatus: @escaping @MainActor (String) -> CameraStatus,
                pollInterval: Duration = .seconds(2)) {
        self.bridge = bridge
        self.cameraStatus = cameraStatus
        self.pollInterval = pollInterval
    }

    public func start() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshNow()
                guard let interval = self?.pollInterval else { return }
                try? await Task.sleep(for: interval)
            }
        }
    }

    public func stop() {
        pollTask?.cancel()
        pollTask = nil
    }

    public func refreshNow() async {
        let (status, camera) = await poll()
        guard !Task.isCancelled else { return }  // опрос, завершившийся после stop()
        state = combine(bridge: status, camera: camera)
    }

    private func poll() async -> (BridgeStatus, CameraStatus) {
        let udids: [String]
        do { udids = try await bridge.listUDIDs() } catch { return (.error(asDeviceError(error)), .absent) }

        pairingRequested.formIntersection(udids)
        if let sel = selectedUDID, !udids.contains(sel) { selectedUDID = nil }
        guard !udids.isEmpty else { return (.none, .absent) }

        let target: String
        if let sel = selectedUDID {
            target = sel
        } else if udids.count == 1 {
            target = udids[0]
        } else {
            var infos: [DeviceInfo] = []
            for u in udids {
                if let i = try? await bridge.info(udid: u) {
                    infos.append(i)
                } else {
                    // Недоступное сейчас устройство остаётся выбираемым.
                    infos.append(DeviceInfo(udid: u, name: u, productType: "", iosVersion: ""))
                }
            }
            return (.multiple(infos), .absent)
        }

        do {
            let info = try await bridge.info(udid: target)
            pairingRequested.remove(target)
            return (.ready(info), cameraStatus(target))
        } catch {
            let e = asDeviceError(error)
            if e == .notTrusted, pairingRequested.insert(target).inserted {
                do { try await bridge.requestPairing(udid: target) } catch {
                    pairingRequested.remove(target)  // повторить на следующем опросе
                    let pe = asDeviceError(error)
                    if pe != .notTrusted && pe != .pairingPending { return (.error(pe), .absent) }
                }
            }
            return (.error(e), .absent)
        }
    }

    private func asDeviceError(_ error: Error) -> DeviceError {
        (error as? DeviceError) ?? .service(String(describing: error))
    }
}
