import Foundation

/// Порядок сетки фото.
public enum PhotoSortOrder: String, CaseIterable, Sendable {
    /// Новые сверху.
    case date
    /// Большие сверху.
    case size

    public var title: String {
        switch self {
        case .date: "По дате"
        case .size: "По размеру"
        }
    }

    /// Равные — по имени, чтобы порядок не прыгал между перезагрузками каталога.
    public func sorted(_ items: [PhotoItem]) -> [PhotoItem] {
        items.sorted { a, b in
            switch self {
            case .date where a.key.created != b.key.created: a.key.created > b.key.created
            case .size where a.key.size != b.key.size: a.key.size > b.key.size
            default: a.key.name < b.key.name
            }
        }
    }
}

/// Клик — выбрать только этот элемент; ⌘-клик — добавить/убрать его.
public func photoSelection(after clicked: PhotoKey, command: Bool, current: Set<PhotoKey>) -> Set<PhotoKey> {
    guard command else { return [clicked] }
    var next = current
    if next.remove(clicked) == nil { next.insert(clicked) }
    return next
}
