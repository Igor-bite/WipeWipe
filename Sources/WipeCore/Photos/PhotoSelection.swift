import Foundation

/// Выделение в сетке фото. Помнит, что выделила программа, а что — человек: ручной выбор сверка не трогает.
public struct PhotoSelection: Equatable, Sendable {
    public private(set) var ids: Set<PhotoKey> = []
    /// Всё выделенное предложила программа, и человек его не менял.
    public private(set) var isAutomatic = false

    public init() {}

    /// Предложить новые фото: действует, только если выделения нет или оно и так автоматическое.
    public mutating func suggest(_ new: Set<PhotoKey>) {
        guard ids.isEmpty || isAutomatic else { return }
        ids = new
        isAutomatic = !new.isEmpty
    }

    /// Человек изменил выделение среди видимых. `keepHidden` — выбранное, но скрытое фильтром остаётся
    /// (⌘- и ⇧-клик, «Выделить всё»); обычный клик выбирает заново.
    public mutating func setVisible(_ selected: Set<PhotoKey>, among visible: Set<PhotoKey>, keepHidden: Bool) {
        let next = keepHidden ? ids.subtracting(visible).union(selected) : selected
        guard next != ids else { return }
        ids = next
        isAutomatic = false
    }

    public mutating func invert(among visible: Set<PhotoKey>) {
        setVisible(visible.subtracting(ids), among: visible, keepHidden: true)
    }

    public mutating func clear() {
        ids = []
        isAutomatic = false
    }

    /// Убирает скачанное; чьё было выделение, не меняется.
    public mutating func remove(_ done: Set<PhotoKey>) { retain(ids.subtracting(done)) }

    /// Убирает то, чего больше нет на iPhone.
    public mutating func retain(_ present: Set<PhotoKey>) {
        ids.formIntersection(present)
        if ids.isEmpty { isAutomatic = false }
    }
}

/// Всё от `anchor` до `target` включительно в порядке `order` (⇧-клик).
public func selectionRange(from anchor: PhotoKey, to target: PhotoKey, in order: [PhotoKey]) -> [PhotoKey] {
    guard let a = order.firstIndex(of: anchor), let b = order.firstIndex(of: target) else { return [target] }
    return Array(order[min(a, b)...max(a, b)])
}
