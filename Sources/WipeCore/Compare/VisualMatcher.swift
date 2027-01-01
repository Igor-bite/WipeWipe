import CoreGraphics
import Foundation

/// Поиск внешне похожих изображений на диске. Отпечатки кэшируются, поэтому повторный прогон быстрый.
public struct VisualMatcher: Sendable {
    public typealias Thumbnail = @Sendable (PhotoItem) async throws -> CGImage

    private static let parallel = 4
    private static let batch = 64
    private let store: IndexStore?
    private let thumbnail: Thumbnail

    /// `thumbnail` — превью с iPhone (без скачивания оригинала); `store` nil — без кэша.
    public init(store: IndexStore?, thumbnail: @escaping Thumbnail) {
        self.store = store
        self.thumbnail = thumbnail
    }

    /// Ключ фото → самый похожий файл. Нечитаемые файлы и фото без превью пропускаются.
    @concurrent
    public func match(
        _ items: [PhotoItem], images: [DiskFile], folders: [URL],
        onProgress: (@Sendable (_ done: Int, _ total: Int) async -> Void)? = nil
    ) async throws -> [PhotoKey: URL] {
        guard !items.isEmpty, !images.isEmpty else { return [:] }
        let total = items.count + images.count
        await onProgress?(0, total)

        // Сбой кэша не мешает сверке: отпечатки просто считаются заново.
        var disk = (try? store?.diskSignatures(for: images)) ?? [:]
        var done = disk.count
        try await compute(images.filter { disk[$0] == nil }, { try VisualSignature.make(fileAt: $0.url) }) { batch in
            if batch.contains(where: { $0.1 == nil }), let gone = folders.first(where: { !DiskIndex.isReadableFolder($0) }) {
                throw CompareError.folderUnavailable(gone)
            }
            let ready = batch.compactMap { file, signature in signature.map { (file, $0) } }
            for (file, signature) in ready { disk[file] = signature }
            try? store?.putDiskSignatures(ready)
            done += batch.count
            await onProgress?(done, total)
        }

        var phone = (try? store?.photoSignatures(for: items.map(\.key))) ?? [:]
        done = images.count + phone.count
        try await compute(items.filter { phone[$0.key] == nil }, { VisualSignature(image: try await thumbnail($0)) }) { batch in
            let ready = batch.compactMap { item, signature in signature.map { (item.key, $0) } }
            for (key, signature) in ready { phone[key] = signature }
            try? store?.putPhotoSignatures(ready)
            done += batch.count
            await onProgress?(done, total)
        }

        var result: [PhotoKey: URL] = [:]
        // Сначала только хеши: пар бывают сотни миллионов. При равной близости — первый по пути.
        let files = disk.sorted { $0.key.url.path < $1.key.url.path }
        let hashes = files.map(\.value.hash)
        for (key, signature) in phone {
            try Task.checkCancellation()
            var best: (distance: Double, url: URL)?
            for i in hashes.indices where (hashes[i] ^ signature.hash).nonzeroBitCount <= VisualSignature.maxHashDistance {
                guard let d = signature.distance(to: files[i].value), d < best?.distance ?? .infinity else { continue }
                best = (d, files[i].key.url)
            }
            result[key] = best?.url
        }
        return result
    }

    /// Считает отпечатки по `parallel` сразу, отдаёт пачками. Сбой одного — nil; отмена и отключение — ошибка.
    private func compute<Input: Sendable>(
        _ inputs: [Input], _ make: @escaping @Sendable (Input) async throws -> VisualSignature,
        _ consume: ([(Input, VisualSignature?)]) async throws -> Void
    ) async throws {
        var start = 0
        while start < inputs.count {
            let slice = Array(inputs[start..<min(start + Self.batch, inputs.count)])
            start += slice.count
            var results: [(Input, VisualSignature?)] = []
            try await withThrowingTaskGroup(of: (Int, VisualSignature?).self) { group in
                var next = 0
                func add() {
                    guard next < slice.count else { return }
                    let i = next, input = slice[i]
                    next += 1
                    group.addTask {
                        try Task.checkCancellation()
                        do { return (i, try await make(input)) } catch {
                            if stopsEverything(error) { throw error }
                            return (i, nil)
                        }
                    }
                }
                for _ in 0..<Self.parallel { add() }
                while let (i, signature) = try await group.next() {
                    results.append((slice[i], signature))
                    add()
                }
            }
            try await consume(results)
        }
    }
}

extension IndexStore {
    public func diskSignatures(for files: [DiskFile]) throws -> [DiskFile: VisualSignature] {
        let wanted = Dictionary(files.map { ($0.url.path, $0) }, uniquingKeysWith: { a, _ in a })
        var result: [DiskFile: VisualSignature] = [:]
        try signatureRows(table: .disk) { id, stamp, data in
            guard let file = wanted[id], stamp == Self.stamp(file), let s = VisualSignature(data: data) else { return }
            result[file] = s
        }
        return result
    }

    public func putDiskSignatures(_ entries: [(DiskFile, VisualSignature)]) throws {
        try putSignatures(table: .disk, entries.map { ($0.0.url.path, Self.stamp($0.0), $0.1.data) })
    }

    public func photoSignatures(for photos: [PhotoKey]) throws -> [PhotoKey: VisualSignature] {
        let wanted = Dictionary(photos.map { ($0.description, $0) }, uniquingKeysWith: { a, _ in a })
        var result: [PhotoKey: VisualSignature] = [:]
        try signatureRows(table: .photo) { id, stamp, data in
            guard let photo = wanted[id], stamp == Self.photoStamp, let s = VisualSignature(data: data) else { return }
            result[photo] = s
        }
        return result
    }

    public func putPhotoSignatures(_ entries: [(PhotoKey, VisualSignature)]) throws {
        try putSignatures(table: .photo, entries.map { ($0.0.description, Self.photoStamp, $0.1.data) })
    }

    private static var photoStamp: String { "v\(VisualSignature.version)" }

    /// Файл изменился или алгоритм обновился — метка другая, запись не используется.
    private static func stamp(_ file: DiskFile) -> String {
        "v\(VisualSignature.version)|\(file.size)|\(Int64(file.modified.timeIntervalSince1970.rounded(.down)))"
    }
}
