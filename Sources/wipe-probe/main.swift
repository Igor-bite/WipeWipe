import DeviceAccess
import Foundation
import WipeCore

func usage() -> Never {
    FileHandle.standardError.write(Data("usage: wipe-probe <info|pair|disk-usage|ls-dcim|docs <bundleID>>\n".utf8))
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

/// Рекурсивный обход; печатает не больше `limit` записей. Возвращает true, если лимит достигнут.
func walk(_ fs: any ReadOnlyRemoteFileSystem, _ path: String, depth: Int, limit: Int, printed: inout Int) async throws -> Bool {
    for entry in try await fs.list(path).sorted(by: { $0.path < $1.path }) {
        if printed >= limit { return true }
        let name = entry.path.split(separator: "/").last.map(String.init) ?? entry.path
        let indent = String(repeating: "  ", count: depth)
        print(entry.isDirectory ? "\(indent)\(name)/" : "\(indent)\(name)  \(fmt(entry.size))")
        printed += 1
        if entry.isDirectory, try await walk(fs, entry.path, depth: depth + 1, limit: limit, printed: &printed) { return true }
    }
    return false
}

let args = Array(CommandLine.arguments.dropFirst())
guard let command = args.first, ["info", "pair", "disk-usage", "ls-dcim", "docs"].contains(command) else { usage() }
if command == "docs" && args.count < 2 { usage() }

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
    case "ls-dcim":
        let fs = try await bridge.mediaReadOnly(udid: udid)
        var printed = 0
        let truncated = try await walk(fs, "/DCIM", depth: 0, limit: 50, printed: &printed)
        if truncated { print("… показаны первые 50 записей") }
    case "docs":
        let fs = try await bridge.appDocuments(udid: udid, bundleID: args[1])
        var printed = 0
        _ = try await walk(fs, "/Documents", depth: 0, limit: .max, printed: &printed)
    default:
        print(try await bridge.rawDiskUsage(udid: udid))
    }
} catch {
    print(describe(error))
    exit(1)
}
