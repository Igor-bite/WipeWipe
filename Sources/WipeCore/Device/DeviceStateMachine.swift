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

/// Что делать с анализом фото и подборкой при смене состояния.
public enum AnalysisStateAction: Equatable, Sendable {
    /// Ничего не трогать.
    case keep
    /// Остановить идущий анализ; находки, подборка и память об отметках остаются (тот же iPhone вернётся).
    case cancel
    /// Другой iPhone или iPhone отключён: всё с нуля.
    case reset
}

/// `analyzedUDID` — iPhone, для которого загружен каталог и идёт/шёл анализ. Сбрасываем только при
/// `.noDevice`/`.choose` и при готовности другого iPhone; временные состояния (блокировка, доверие,
/// ошибки) лишь останавливают анализ.
public func analysisStateAction(for state: DeviceState, analyzedUDID: String?) -> AnalysisStateAction {
    switch state {
    case .noDevice, .choose: .reset
    case .ready(let info, _): analyzedUDID.map { $0 == info.udid ? .keep : .reset } ?? .keep
    case .locked, .notTrusted, .pairingPending, .failed: .cancel
    }
}
