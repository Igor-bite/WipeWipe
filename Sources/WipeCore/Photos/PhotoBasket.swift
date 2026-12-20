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
/// Отметки двух видов. Автоматические (`apply`) — предложения находок: при каждом применении находок
/// снимаются те, что перестали быть «не оставить»-членом группы дублей/похожих (в т. ч. стали `keep`);
/// автоматически `keep` никогда не отмечается. Отметки человека (`toggle`, `add`) не снимаются пересчётом;
/// снятое человеком (`toggle`, `remove`, `clear`) больше не отмечается автоматически.
public struct PhotoBasket: Sendable, Equatable {
    public private(set) var keys: Set<PhotoKey> = []
    /// Отмечено автоматически (подмножество `keys`).
    private var auto: Set<PhotoKey> = []
    /// Снято человеком: автоматически не отмечать.
    private var userUnmarked: Set<PhotoKey> = []

    public init() {}

    public mutating func toggle(_ key: PhotoKey) {
        if keys.contains(key) { remove([key]) } else { add([key]) }
    }

    public mutating func add(_ newKeys: some Sequence<PhotoKey>) {
        for key in newKeys {
            keys.insert(key)
            auto.remove(key)
            userUnmarked.remove(key)
        }
    }

    public mutating func remove(_ oldKeys: some Sequence<PhotoKey>) {
        for key in oldKeys {
            keys.remove(key)
            auto.remove(key)
            userUnmarked.insert(key)
        }
    }

    public mutating func clear() {
        remove(keys)
    }

    /// Сверяет автоматические отметки со свежими находками `groups` (все виды): устаревшие снимаются,
    /// предложения групп видов `kinds` (экраны, которые человек открывал) отмечаются.
    public mutating func apply(_ groups: [FindingGroup], suggestFor kinds: Set<FindingKind>) {
        let suggested = Set(groups.flatMap(\.suggestedForDeletion))
        let keeps = Set(groups.compactMap(\.keep))
        let stale = auto.filter { !suggested.contains($0) || keeps.contains($0) }
        keys.subtract(stale)
        auto.subtract(stale)
        for group in groups where kinds.contains(group.kind) {
            for key in group.suggestedForDeletion
            where !keeps.contains(key) && !userUnmarked.contains(key) && !keys.contains(key) {
                keys.insert(key)
                auto.insert(key)
            }
        }
    }

    /// Отмечены все члены группы (для группы с `keep` — удалится и лучший кадр).
    public func allMarked(_ group: FindingGroup) -> Bool {
        !group.members.isEmpty && group.members.allSatisfy(keys.contains)
    }

    /// Убирает то, чего больше нет в каталоге (например, успешно удалённое).
    public mutating func retain(present: Set<PhotoKey>) {
        keys.formIntersection(present)
        auto.formIntersection(present)
    }

    /// Ровно то, что удалится: отмеченное из каталога, расширенное до целых групп (Live Photo).
    public func items(in catalog: [PhotoItem]) -> [PhotoItem] {
        expandGroups(catalog.filter { keys.contains($0.key) }, in: catalog)
    }

    public func bytes(in catalog: [PhotoItem]) -> Int64 {
        items(in: catalog).reduce(0) { $0 + $1.key.size }
    }
}
