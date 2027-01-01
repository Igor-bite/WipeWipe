import Foundation

public enum ExportStatus: Hashable, Sendable {
    /// Совпадений нет или сверить не удалось.
    case new
    /// Тот же файл есть на диске.
    case onDisk(URL)
    /// На диске есть внешне похожее изображение — решает человек.
    case looksLike(URL)
}

public struct ExactMatches: Sendable, Equatable {
    public var byKey: [PhotoKey: URL] = [:]
    /// Кандидаты были, но сравнить не удалось: такие фото считаются новыми.
    public var unverified = 0
    public init() {}
}

/// Сверка файлов iPhone с диском без скачивания: размер → имя → три куска по 64 КБ.
public struct ExportMatcher: Sendable {
    public typealias PhoneRead = @Sendable (PhotoItem, Int64, Int) async throws -> Data
    public typealias LocalRead = @Sendable (URL, Range<Int64>) throws -> Data

    private static let parallel = 4
    private let read: PhoneRead
    private let readLocal: LocalRead

    public init(read: @escaping PhoneRead, readLocal: @escaping LocalRead = FileSampling.read) {
        self.read = read
        self.readLocal = readLocal
    }

    /// Имя без учёта регистра и формы Unicode (APFS, exFAT и SMB хранят их по-разному).
    static func normalized(_ name: String) -> String {
        name.precomposedStringWithCanonicalMapping.lowercased()
    }

    /// Отключение iPhone или папки проверки — ошибка: неполная сверка выдала бы имеющееся за новое.
    @concurrent
    public func match(
        _ items: [PhotoItem], index: DiskIndex, folders: [URL],
        onProgress: (@Sendable (_ done: Int, _ total: Int) async -> Void)? = nil
    ) async throws -> ExactMatches {
        var result = ExactMatches()
        var toRead: [(item: PhotoItem, candidates: [DiskFile])] = []
        for item in items {
            guard let candidates = index.bySize[item.key.size] else { continue }
            let name = Self.normalized(item.key.name)
            if let same = candidates.first(where: { Self.normalized($0.url.lastPathComponent) == name }) {
                result.byKey[item.key] = same.url
            } else {
                toRead.append((item, candidates))
            }
        }
        let work = toRead
        await onProgress?(0, work.count)
        try await withThrowingTaskGroup(of: (PhotoKey, Comparison).self) { group in
            var next = 0, done = 0
            func add() {
                guard next < work.count else { return }
                let (item, candidates) = work[next]
                next += 1
                group.addTask { (item.key, try await compare(item, candidates, folders: folders)) }
            }
            for _ in 0..<Self.parallel { add() }
            while let (key, comparison) = try await group.next() {
                switch comparison {
                case .same(let url): result.byKey[key] = url
                case .different: break
                case .unverified: result.unverified += 1
                }
                done += 1
                await onProgress?(done, work.count)
                add()
            }
        }
        return result
    }

    private enum Comparison: Sendable { case same(URL), different, unverified }

    private func compare(_ item: PhotoItem, _ candidates: [DiskFile], folders: [URL]) async throws -> Comparison {
        var left = candidates
        var unreadable = false
        for range in FileSampling.ranges(size: item.key.size) {
            try Task.checkCancellation()
            let phone: Data
            do {
                phone = try await read(item, range.lowerBound, Int(range.upperBound - range.lowerBound))
            } catch {
                if stopsEverything(error) { throw error }
                return .unverified
            }
            var kept: [DiskFile] = []
            for file in left {
                do {
                    if try await blockingIO({ [readLocal] _ in try readLocal(file.url, range) }) == phone { kept.append(file) }
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    if let gone = folders.first(where: { !DiskIndex.isReadableFolder($0) }) {
                        throw CompareError.folderUnavailable(gone)
                    }
                    unreadable = true
                }
            }
            left = kept
            if left.isEmpty { return unreadable ? .unverified : .different }
        }
        return left.first.map { .same($0.url) } ?? .different
    }
}

/// Ошибки, после которых продолжать со следующими файлами бессмысленно: отмена, iPhone отключён или заблокирован.
func stopsEverything(_ error: any Error) -> Bool {
    if error is CancellationError { return true }
    switch error as? DeviceError {
    case .disconnected?, .locked?, .notFound?, .notTrusted?, .pairingPending?: return true
    case .service?, nil: return false
    }
}

/// Кадры, которым поможет поиск похожих: точно не нашлись только изображения группы, видео на месте.
public func visualCandidates(units: [PhotoUnit], exact: [PhotoKey: URL]) -> [PhotoItem] {
    units.flatMap { unit -> [PhotoItem] in
        let missing = unit.members.filter { exact[$0.key] == nil }
        return missing.contains(where: \.isVideoFile) ? [] : missing
    }
}

/// Статус единицы — общий для всех её файлов. Не хватает хотя бы одного — `new`.
public func exportStatuses(
    units: [PhotoUnit], exact: [PhotoKey: URL], visual: [PhotoKey: URL]
) -> [PhotoKey: ExportStatus] {
    var result: [PhotoKey: ExportStatus] = [:]
    for unit in units {
        let missing = unit.members.filter { exact[$0.key] == nil }
        let status: ExportStatus
        if let found = exact[unit.lead.key], missing.isEmpty {
            status = .onDisk(found)
        } else if let first = missing.first, let similar = visual[first.key],
                  missing.allSatisfy({ !$0.isVideoFile && visual[$0.key] != nil }) {
            status = .looksLike(similar)
        } else {
            status = .new
        }
        for member in unit.members { result[member.key] = status }
    }
    return result
}
