import DeviceAccess
import Foundation
import WipeCore

func usage() -> Never {
    FileHandle.standardError.write(Data("usage: wipe-probe <info|pair|disk-usage|ls-dcim|docs <bundleID>|photos|read-test|apps|delete-test <имя файла>>\n".utf8))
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

// MARK: Фото (ImageCaptureCore)
// Колбэки ImageCaptureCore идут через главный run loop. Top-level `await` выполняется на главном
// акторе, а асинхронный main крутит CFRunLoopRun на главном потоке до выхода — отдельный цикл не нужен.

@MainActor func loadCatalog(_ source: ImageCapturePhotoSource) async throws -> [PhotoItem] {
    do {
        return try await source.catalog()
    } catch {
        print("ImageCaptureCore видит камер: \(source.browsedCameras.count)")
        for cam in source.browsedCameras {
            print("  \(cam.name)  serialNumberString=\(cam.serial ?? "—")  совпадает с UDID: \(cam.matchesUDID ? "да" : "нет")")
        }
        throw error
    }
}

@MainActor func probePhotos(udid: String, media: any ReadOnlyRemoteFileSystem) async throws {
    let source = ImageCapturePhotoSource(udid: udid, media: media, deletionMode: DeviceFindings.photoDeletionMode)
    let items = try await loadCatalog(source)
    print("UDID: \(udid)")
    print("serialNumberString: \(source.cameraSerialNumber ?? "—")  совпадает с UDID: да")
    print("mediaPresentation = originalAssets: \(source.usesOriginalAssets ? "да" : "нет")")
    print("Удаление (ICCameraDeviceCanDeleteOneFile): \(source.cameraCanDelete ? "да" : "нет")")
    let total = items.reduce(Int64(0)) { $0 + $1.key.size }
    print("Файлов: \(items.count), \(fmt(total)); с dcimPath: \(items.filter { $0.dcimPath != nil }.count)")
    var maxSide = 0, thumbFailures = 0
    for item in items.prefix(20) {
        let d = source.diagnostics(for: item)
        var thumb = "превью: ошибка"
        do {
            let img = try await source.thumbnail(for: item, maxPixel: 1024)
            maxSide = max(maxSide, max(img.width, img.height))
            thumb = "превью@1024: \(img.width)x\(img.height)"
        } catch {
            thumbFailures += 1
        }
        print("""
            \(item.key.name)  \(item.uti)  \(fmt(item.key.size))  \(item.kind.rawValue)  \(item.pixelWidth)x\(item.pixelHeight)
              groupUUID=\(d?.groupUUID ?? "—") burstUUID=\(d?.burstUUID ?? "—") relatedUUID=\(d?.relatedUUID ?? "—")
              sidecarFiles=\(d?.sidecars ?? []) pairedRawImage=\(d?.pairedRawImage ?? "—") вложения=\(d?.attachments ?? [])
              dcimPath=\(item.dcimPath ?? "не найден")  \(thumb)
            """)
    }
    print("Максимальная длинная сторона превью при запросе 1024 px: \(maxSide) px (ошибок: \(thumbFailures))")
}

/// Только чтение: куски файлов через ImageCaptureCore (как при поиске дубликатов) против тех же файлов,
/// скачанных через AFC; плюс несколько файлов без пути в DCIM — читаются ли они вообще.
@MainActor func readTest(udid: String, media: any ReadOnlyRemoteFileSystem) async throws {
    let source = ImageCapturePhotoSource(udid: udid, media: media, deletionMode: DeviceFindings.photoDeletionMode)
    let items = try await loadCatalog(source)
    let dir = FileManager.default.temporaryDirectory.appending(path: "wipe-probe-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let known = items.filter { $0.dcimPath != nil && $0.key.size < 50_000_000 }
    let step = max(1, known.count / 5)
    var bad = 0
    for item in stride(from: 0, to: known.count, by: step).prefix(5).map({ known[$0] }) {
        let local = dir.appending(path: UUID().uuidString)
        try await media.download(item.dcimPath!, to: local)
        var notes: [String] = []
        for range in FileSampling.ranges(size: item.key.size) {
            let started = ContinuousClock.now
            do {
                let phone = try await source.read(
                    item, offset: range.lowerBound, length: Int(range.upperBound - range.lowerBound))
                let same = try phone == FileSampling.read(local, range)
                if !same { bad += 1 }
                notes.append("\(range.lowerBound): \(same ? "совпал" : "НЕ СОВПАЛ") за \(started.duration(to: .now))")
            } catch {
                bad += 1
                notes.append("\(range.lowerBound): \(describe(error))")
            }
        }
        print("\(item.key.name)  \(fmt(item.key.size))\n  " + notes.joined(separator: "\n  "))
    }
    let orphans = items.filter { $0.dcimPath == nil }
    print("Без dcimPath: \(orphans.count)")
    for item in orphans.prefix(5) {
        do {
            _ = try await source.read(item, offset: 0, length: Int(min(item.key.size, Int64(FileSampling.chunk))))
            print("  \(item.key.name): читается")
        } catch {
            bad += 1
            print("  \(item.key.name): \(describe(error))")
        }
    }
    print(bad == 0 ? "ИТОГ: куски читаются верно" : "ИТОГ: сбоев \(bad)")
}

/// Удаляет файл, имя которого точно ввёл человек (с парой Live Photo и спутниками AAE/XMP), после явного «yes».
@MainActor func deleteTest(name: String, udid: String, media: any ReadOnlyRemoteFileSystem) async throws {
    let source = ImageCapturePhotoSource(udid: udid, media: media, deletionMode: DeviceFindings.photoDeletionMode)
    let items = try await loadCatalog(source)
    let matches = items.filter { $0.key.name == name }
    guard matches.count == 1, let item = matches.first else {
        print(matches.isEmpty ? "нет файла с именем «\(name)»" : "имя неоднозначно: \(matches.count) файлов «\(name)»")
        exit(1)
    }
    // Источник удаляет ровно переданное — группу (Live Photo) собираем сами и показываем всё, что удалится.
    let targets = try source.expandedTargets([item])
    let attachments = targets.flatMap { source.diagnostics(for: $0)?.attachments ?? [] }
    print("Будет удалено с iPhone через ImageCaptureCore файлов: \(targets.count + attachments.count)")
    for t in targets {
        print("  \(t.key.name)  \(fmt(t.key.size))  создан \(t.key.created)  \(t.uti)  \(t.kind.rawValue)  dcimPath=\(t.dcimPath ?? "—")")
        for a in source.diagnostics(for: t)?.attachments ?? [] { print("    + спутник \(a)") }
    }
    if targets.count > 1 { print("Внимание: файл в группе (Live Photo) — удаляется вся группа.") }
    print("Введите yes, чтобы удалить: ", terminator: "")
    fflush(stdout)
    guard readLine() == "yes" else {
        print("отменено")
        exit(1)
    }
    let deleted = try await source.delete(targets)
    for t in targets { print("\(deleted.contains(t.key) ? "удалён" : "НЕ удалён"): \(t.key.name)") }
    guard targets.allSatisfy({ deleted.contains($0.key) }) else { exit(1) }
    print("Проверьте на iPhone альбом «Недавно удалённые» и запишите итог в docs/device-findings.md.")
}

let args = Array(CommandLine.arguments.dropFirst())
guard let command = args.first,
      ["info", "pair", "disk-usage", "ls-dcim", "docs", "photos", "read-test", "apps", "delete-test"].contains(command)
else { usage() }
if command == "docs" && args.count < 2 { usage() }
if command == "delete-test" && (args.count != 2 || args[1].isEmpty) { usage() }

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
    case "photos":
        try await probePhotos(udid: udid, media: try await bridge.mediaReadOnly(udid: udid))
    case "read-test":
        try await readTest(udid: udid, media: try await bridge.mediaReadOnly(udid: udid))
    case "apps":
        // Только чтение: топ-20 пользовательских приложений по размеру.
        let apps = try await bridge.listApps(udid: udid).sorted { $0.totalBytes > $1.totalBytes }
        print("Приложений: \(apps.count), всего \(fmt(apps.reduce(0) { $0 + $1.totalBytes }))")
        for app in apps.prefix(20) {
            print("\(fmt(app.totalBytes))  (приложение \(fmt(app.staticBytes)), данные \(fmt(app.dynamicBytes)))  \(app.name)  \(app.bundleID)  v\(app.version)\(app.fileSharingEnabled ? "  [есть файлы]" : "")")
        }
    case "delete-test":
        try await deleteTest(name: args[1], udid: udid, media: try await bridge.mediaReadOnly(udid: udid))
    default:
        print(try await bridge.rawDiskUsage(udid: udid))
    }
} catch {
    print(describe(error))
    exit(1)
}
