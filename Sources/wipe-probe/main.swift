import DeviceAccess
import Foundation
import WipeCore

func usage() -> Never {
    FileHandle.standardError.write(Data("usage: wipe-probe <info|pair|disk-usage>\n".utf8))
    exit(64)
}

func describe(_ error: Error) -> String {
    switch error as? DeviceError {
    case .notFound?: return "no device: iPhone не найден (подключите по USB)"
    case .notTrusted?: return "not trusted: нажмите «Доверять» на iPhone (wipe-probe pair)"
    case .pairingPending?: return "pairing pending: подтвердите «Доверять» на iPhone и повторите"
    case .locked?: return "locked: разблокируйте iPhone"
    case .disconnected?: return "disconnected: связь с iPhone потеряна"
    case .service(let s)?: return "service error: \(s)"
    case nil: return "error: \(error)"
    }
}

func firstUDID(_ bridge: IMDBridge) async throws -> String {
    guard let udid = try await bridge.listUDIDs().first else { throw DeviceError.notFound }
    return udid
}

func fmt(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}

let args = CommandLine.arguments.dropFirst()
guard let command = args.first, ["info", "pair", "disk-usage"].contains(command) else { usage() }

let bridge = IMDBridge()
do {
    let udid = try await firstUDID(bridge)
    switch command {
    case "info":
        let info = try await bridge.info(udid: udid)
        print("UDID: \(info.udid)\nИмя: \(info.name)\nМодель: \(info.productType)\niOS: \(info.iosVersion)")
        let st = try await bridge.storage(udid: udid)
        print("Ёмкость: \(fmt(st.totalBytes))\nСвободно: \(fmt(st.availableBytes))")
    case "pair":
        try await bridge.requestPairing(udid: udid)
        print("paired: доверие установлено")
    default:
        print(try await bridge.rawDiskUsage(udid: udid))
    }
} catch {
    print(describe(error))
    exit(1)
}
