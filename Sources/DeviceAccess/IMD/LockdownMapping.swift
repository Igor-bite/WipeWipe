import CLibIMobileDevice
import WipeCore

func mapLockdown(_ e: lockdownd_error_t) -> DeviceError {
    switch e {
    case LOCKDOWN_E_PASSWORD_PROTECTED:
        return .locked
    case LOCKDOWN_E_PAIRING_DIALOG_RESPONSE_PENDING:
        return .pairingPending
    case LOCKDOWN_E_INVALID_HOST_ID, LOCKDOWN_E_USER_DENIED_PAIRING, LOCKDOWN_E_PAIRING_FAILED,
         LOCKDOWN_E_MISSING_PAIR_RECORD, LOCKDOWN_E_INVALID_PAIR_RECORD, LOCKDOWN_E_MISSING_HOST_ID:
        return .notTrusted
    case LOCKDOWN_E_MUX_ERROR, LOCKDOWN_E_SSL_ERROR, LOCKDOWN_E_RECEIVE_TIMEOUT, LOCKDOWN_E_NO_RUNNING_SESSION:
        return .disconnected
    default:
        return .service("lockdown:\(e.rawValue)")
    }
}

func mapIdevice(_ e: idevice_error_t) -> DeviceError {
    switch e {
    case IDEVICE_E_NO_DEVICE:
        return .notFound
    case IDEVICE_E_SSL_ERROR, IDEVICE_E_CONNREFUSED, IDEVICE_E_TIMEOUT, IDEVICE_E_NOT_ENOUGH_DATA:
        return .disconnected
    default:
        return .service("idevice:\(e.rawValue)")
    }
}
