import CLibIMobileDevice
import Foundation
import WipeCore

func mapAFC(_ e: afc_error_t) -> DeviceError {
    switch e {
    case AFC_E_MUX_ERROR, AFC_E_SERVICE_NOT_CONNECTED, AFC_E_OP_TIMEOUT, AFC_E_NOT_ENOUGH_DATA:
        return .disconnected
    default:
        return .service("afc:\(e.rawValue)")
    }
}

/// Общая логика AFC-операций. Путь должен быть уже проверен вызывающим на принадлежность корню.
/// Не Sendable: используется только внутри владеющего актора.
struct AFCCore {
    static let chunkSize = 1 << 20
    let client: afc_client_t

    func list(_ path: String) throws -> [RemoteEntry] {
        var raw: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
        let err = afc_read_directory(client, path, &raw)
        guard err == AFC_E_SUCCESS else { throw mapAFC(err) }
        defer { afc_dictionary_free(raw) }
        var names: [String] = []
        var i = 0
        while let p = raw?[i] { names.append(String(cString: p)); i += 1 }
        let base = path == "/" ? "" : path
        return try names.filter { $0 != "." && $0 != ".." }.map { try info("\(base)/\($0)") }
    }

    func info(_ path: String) throws -> RemoteEntry {
        var raw: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
        let err = afc_get_file_info(client, path, &raw)
        guard err == AFC_E_SUCCESS else { throw mapAFC(err) }
        defer { afc_dictionary_free(raw) }
        var fields: [String: String] = [:]
        var i = 0
        while let k = raw?[i], let v = raw?[i + 1] {
            fields[String(cString: k)] = String(cString: v)
            i += 2
        }
        return RemoteEntry(path: path, isDirectory: fields["st_ifmt"] == "S_IFDIR",
                           size: Int64(fields["st_size"] ?? "") ?? 0)
    }

    /// Читает файл чанками по 1 МБ и отдаёт каждый в `sink`.
    func read(_ path: String, _ sink: (Data) throws -> Void) throws {
        var handle: UInt64 = 0
        let oerr = afc_file_open(client, path, AFC_FOPEN_RDONLY, &handle)
        guard oerr == AFC_E_SUCCESS else { throw mapAFC(oerr) }
        defer { afc_file_close(client, handle) }
        var buffer = [CChar](repeating: 0, count: Self.chunkSize)
        while true {
            try Task.checkCancellation()
            var got: UInt32 = 0
            let rerr = afc_file_read(client, handle, &buffer, UInt32(Self.chunkSize), &got)
            guard rerr == AFC_E_SUCCESS else { throw mapAFC(rerr) }
            if got == 0 { return }
            try buffer.withUnsafeBytes { try sink(Data($0.prefix(Int(got)))) }
        }
    }

    func download(_ path: String, to local: URL) throws {
        guard FileManager.default.createFile(atPath: local.path, contents: nil) else {
            throw DeviceError.service("cannot create \(local.lastPathComponent)")
        }
        let out = try FileHandle(forWritingTo: local)
        do {
            try read(path) { try out.write(contentsOf: $0) }
            try out.close()
        } catch {
            try? out.close()
            try? FileManager.default.removeItem(at: local)
            throw error
        }
    }

    func sha256(_ path: String) throws -> String {
        let s = Hashing.Streaming()
        try read(path) { s.update($0) }
        return s.finalize()
    }

    /// Удаляет только файл, нерекурсивно (`afc_remove_path`).
    func remove(_ path: String) throws {
        try Self.removeFile(path, info: info, removePath: { afc_remove_path(client, $0) })
    }

    /// Папка (в том числе ставшая папкой после чтения дерева) — ошибка, ничего не удаляется.
    static func removeFile(
        _ path: String, info: (String) throws -> RemoteEntry, removePath: (String) -> afc_error_t
    ) throws {
        guard !(try info(path)).isDirectory else { throw DeviceError.service("не файл: \(path)") }
        let err = removePath(path)
        guard err == AFC_E_SUCCESS else { throw mapAFC(err) }
    }
}
