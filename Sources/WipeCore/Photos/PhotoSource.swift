import CoreGraphics
import Foundation

public protocol PhotoSource: Sendable {
    var deletionMode: DeletionMode { get }
    func catalog() async throws -> [PhotoItem]
    /// Изображение для анализа, длинная сторона ≤ `maxPixel`.
    func analysisImage(for item: PhotoItem, maxPixel: Int) async throws -> CGImage
    /// Скачивает оригинал только этого `item` (плюс его служебные спутники AAE/XMP, без пары по группе —
    /// группы собирает вызывающий) и возвращает URL. Всегда создаёт новый файл (при совпадении имени —
    /// с суффиксом) и никогда не возвращает файл, лежавший в `directory` раньше: вызывающий передаёт
    /// свою отдельную временную папку.
    func download(_ item: PhotoItem, to directory: URL) async throws -> URL
    /// Удаляет выбранное вместе с целыми группами (Live Photo не разрывается). Повторный вызов для уже
    /// удалённого этим источником возвращает его ключ без обращения к устройству.
    /// Возвращает ключи реально удалённых.
    func delete(_ items: [PhotoItem]) async throws -> Set<PhotoKey>
}
