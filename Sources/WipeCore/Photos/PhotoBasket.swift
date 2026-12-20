import Foundation

extension FindingGroup {
    /// Что предлагается удалить: для дублей и похожих — все, кроме `keep`; для остальных видов — ничего
    /// (выбирает человек).
    public var suggestedForDeletion: [PhotoKey] {
        switch kind {
        case .duplicates, .similar: members.filter { $0 != keep }
        case .blurry, .screenshots, .utility, .largeVideos: []
        }
    }
}

/// Подборка фото к удалению, общая для всех групп находок.
///
/// Предложения (`suggest`) отмечаются один раз: снятая человеком отметка (или «Очистить») не возвращается
/// при пересчёте находок; новые члены группы отмечаются.
public struct PhotoBasket: Sendable, Equatable {
    public private(set) var keys: Set<PhotoKey> = []
    /// Всё, что уже предлагалось.
    private var suggested: Set<PhotoKey> = []

    public init() {}

    public mutating func toggle(_ key: PhotoKey) {
        if keys.remove(key) == nil { keys.insert(key) }
    }

    public mutating func add(_ newKeys: some Sequence<PhotoKey>) {
        keys.formUnion(newKeys)
    }

    public mutating func remove(_ oldKeys: some Sequence<PhotoKey>) {
        keys.subtract(oldKeys)
    }

    public mutating func clear() {
        keys.removeAll()
    }

    public mutating func suggest(_ groups: [FindingGroup]) {
        for key in groups.flatMap(\.suggestedForDeletion) where suggested.insert(key).inserted {
            keys.insert(key)
        }
    }

    /// Убирает то, чего больше нет в каталоге (например, успешно удалённое).
    public mutating func retain(present: Set<PhotoKey>) {
        keys.formIntersection(present)
    }

    /// Ровно то, что удалится: отмеченное из каталога, расширенное до целых групп (Live Photo).
    public func items(in catalog: [PhotoItem]) -> [PhotoItem] {
        expandGroups(catalog.filter { keys.contains($0.key) }, in: catalog)
    }

    public func bytes(in catalog: [PhotoItem]) -> Int64 {
        items(in: catalog).reduce(0) { $0 + $1.key.size }
    }
}
