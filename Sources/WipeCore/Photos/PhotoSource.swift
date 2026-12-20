import CoreGraphics
import Foundation

public protocol PhotoSource: Sendable {
    var deletionMode: DeletionMode { get }
    func catalog() async throws -> [PhotoItem]
    /// Изображение для анализа, длинная сторона ≤ `maxPixel`.
    func analysisImage(for item: PhotoItem, maxPixel: Int) async throws -> CGImage
    /// Скачивает оригинал в `directory`, возвращает URL файла.
    func download(_ item: PhotoItem, to directory: URL) async throws -> URL
    /// Ключи реально удалённых.
    func delete(_ items: [PhotoItem]) async throws -> Set<PhotoKey>
}
