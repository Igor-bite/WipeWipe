import CLibIMobileDevice
import Dispatch
import Foundation
import WipeCore

/// AFC /var/mobile/Media, только чтение, только под "/DCIM". Владеет своими C-хендлами.
public actor AFCReadOnly: ReadOnlyRemoteFileSystem {
    static let allowedRoot = "/DCIM"
    private let queue = DispatchSerialQueue(label: "wipewipe.afc.ro")
    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    // Освобождаются в deinit; больше нигде не используются вне актора.
    nonisolated(unsafe) private let device: idevice_t
    // Освобождаются в deinit; больше нигде не используются вне актора.
    nonisolated(unsafe) private let afc: afc_client_t
    private let core: AFCCore

    /// Блокирующий: вызывать с фоновой очереди (IMDBridge).
    init(udid: String) throws {
        var dev: idevice_t?
        let derr = idevice_new_with_options(&dev, udid, IDEVICE_LOOKUP_USBMUX)
        guard derr == IDEVICE_E_SUCCESS, let dev else { throw mapIdevice(derr) }
        var client: afc_client_t?
        let aerr = afc_client_start_service(dev, &client, "WipeWipe")
        guard aerr == AFC_E_SUCCESS, let client else {
            idevice_free(dev)
            throw mapAFC(aerr)
        }
        device = dev
        afc = client
        core = AFCCore(client: client)
    }

    deinit {
        afc_client_free(afc)
        idevice_free(device)
    }

    public func list(_ path: String) async throws -> [RemoteEntry] {
        try core.list(try confineRemotePath(path, to: Self.allowedRoot))
    }

    public func info(_ path: String) async throws -> RemoteEntry {
        try core.info(try confineRemotePath(path, to: Self.allowedRoot))
    }

    public func download(_ path: String, to local: URL) async throws {
        try core.download(try confineRemotePath(path, to: Self.allowedRoot), to: local)
    }

    public func sha256(_ path: String) async throws -> String {
        try core.sha256(try confineRemotePath(path, to: Self.allowedRoot))
    }
}

/// AFC поверх house_arrest (Documents приложения), корень "/Documents". Владеет своими C-хендлами.
public actor AFCReadWrite: RemoteFileSystem {
    static let allowedRoot = "/Documents"
    private let queue = DispatchSerialQueue(label: "wipewipe.afc.rw")
    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    // Освобождаются в deinit; больше нигде не используются вне актора.
    nonisolated(unsafe) private let device: idevice_t
    // Освобождаются в deinit; больше нигде не используются вне актора.
    nonisolated(unsafe) private let houseArrest: house_arrest_client_t
    // Освобождаются в deinit; больше нигде не используются вне актора.
    nonisolated(unsafe) private let afc: afc_client_t
    private let core: AFCCore

    /// Блокирующий: вызывать с фоновой очереди (IMDBridge).
    init(udid: String, bundleID: String) throws {
        var dev: idevice_t?
        let derr = idevice_new_with_options(&dev, udid, IDEVICE_LOOKUP_USBMUX)
        guard derr == IDEVICE_E_SUCCESS, let dev else { throw mapIdevice(derr) }
        let ha: house_arrest_client_t
        let client: afc_client_t
        do {
            (ha, client) = try vendDocuments(device: dev, bundleID: bundleID)
        } catch {
            idevice_free(dev)
            throw error
        }
        device = dev
        houseArrest = ha
        afc = client
        core = AFCCore(client: client)
    }

    deinit {
        afc_client_free(afc)
        house_arrest_client_free(houseArrest)
        idevice_free(device)
    }

    public func list(_ path: String) async throws -> [RemoteEntry] {
        try core.list(try confineRemotePath(path, to: Self.allowedRoot))
    }

    public func info(_ path: String) async throws -> RemoteEntry {
        try core.info(try confineRemotePath(path, to: Self.allowedRoot))
    }

    public func download(_ path: String, to local: URL) async throws {
        try core.download(try confineRemotePath(path, to: Self.allowedRoot), to: local)
    }

    public func sha256(_ path: String) async throws -> String {
        try core.sha256(try confineRemotePath(path, to: Self.allowedRoot))
    }

    /// Только строго под "/Documents": сам корень удалять нельзя.
    public func remove(_ path: String) async throws {
        let confined = try confineRemotePath(path, to: Self.allowedRoot)
        guard confined != Self.allowedRoot else { throw DeviceError.service("path outside allowed root") }
        try core.remove(confined)
    }
}
