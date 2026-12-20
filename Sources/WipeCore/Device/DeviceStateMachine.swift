public enum BridgeStatus: Equatable, Sendable {
    case none, multiple([DeviceInfo]), error(DeviceError), ready(DeviceInfo)
}

/// restricted = ICCameraDevice.isAccessRestrictedAppleDevice
public enum CameraStatus: Equatable, Sendable { case absent, restricted, ready }

public enum DeviceState: Equatable, Sendable {
    case noDevice, choose([DeviceInfo]), notTrusted, pairingPending, locked
    case ready(DeviceInfo, photosAvailable: Bool)
    case failed(String)

    public var message: String? {
        switch self {
        case .noDevice: "Подключите iPhone кабелем"
        case .choose: "Выберите iPhone"
        case .notTrusted, .pairingPending: "Разблокируйте iPhone и нажмите „Доверять“"
        case .locked: "Разблокируйте iPhone"
        case .failed(let s): s
        case .ready: nil
        }
    }
}

public func combine(bridge: BridgeStatus, camera: CameraStatus) -> DeviceState {
    switch bridge {
    case .none: .noDevice
    case .multiple(let list): .choose(list)
    case .error(let e):
        switch e {
        case .notFound, .disconnected: .noDevice
        case .notTrusted: .notTrusted
        case .pairingPending: .pairingPending
        case .locked: .locked
        case .service(let s): .failed(s)
        }
    case .ready(let info):
        switch camera {
        case .restricted: .locked
        case .ready: .ready(info, photosAvailable: true)
        case .absent: .ready(info, photosAvailable: false)
        }
    }
}

/// Какие закэшированные источники фото оставить: сбрасываем только при `.noDevice` (все)
/// и `.choose` (не из списка); при временных состояниях (locked, ошибки, pairing) держим всё.
public func photoSourcesToKeep(for state: DeviceState, cached: Set<String>) -> Set<String> {
    switch state {
    case .noDevice: []
    case .choose(let list): cached.intersection(list.map(\.udid))
    default: cached
    }
}
