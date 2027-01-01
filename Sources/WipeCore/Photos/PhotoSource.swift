import CoreGraphics
import Foundation

public protocol PhotoSource: Sendable {
    var deletionMode: DeletionMode { get }
    func catalog() async throws -> [PhotoItem]
    /// Изображение для анализа, длинная сторона ≤ `maxPixel`.
    func analysisImage(for item: PhotoItem, maxPixel: Int) async throws -> CGImage
    /// Превью, как его отдаёт iPhone: оригинал ради него никогда не скачивается (нет превью — ошибка).
    func thumbnail(for item: PhotoItem, maxPixel: Int) async throws -> CGImage
    /// Ровно `length` байт оригинала начиная с `offset`, без скачивания файла целиком.
    func read(_ item: PhotoItem, offset: Int64, length: Int) async throws -> Data
    /// Скачивает оригинал только этого `item` (плюс его служебные спутники AAE/XMP, без пары по группе —
    /// группы собирает вызывающий) и возвращает URL. Всегда создаёт новый файл (при совпадении имени —
    /// с суффиксом) и никогда не возвращает файл, лежавший в `directory` раньше: вызывающий передаёт
    /// свою отдельную временную папку.
    func download(_ item: PhotoItem, to directory: URL) async throws -> URL
    /// Удаляет ровно переданные элементы (плюс их спутники AAE/XMP), без расширения до групп: целые группы
    /// (Live Photo) собирает вызывающий. Элемент не из текущего каталога не удаляется и не возвращается
    /// (ошибка — только если не удалено ничего). Повторный вызов для уже удалённого этим источником
    /// возвращает его ключ без обращения к устройству. Возвращает ключи реально удалённых.
    func delete(_ items: [PhotoItem]) async throws -> Set<PhotoKey>
}
