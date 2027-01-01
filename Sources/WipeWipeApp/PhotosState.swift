import Foundation
import Observation
import WipeCore

/// Состояние экрана «Фото → Все»: живёт в модели, поэтому переживает переход на другой экран.
@MainActor @Observable
final class PhotosState {
    enum Filter: CaseIterable {
        case new, all, onDisk, looksLike

        var title: String {
            switch self {
            case .new: "Новые"
            case .all: "Все"
            case .onDisk: "Уже есть"
            case .looksLike: "Похожие"
            }
        }

        func matches(_ status: ExportStatus?) -> Bool {
            switch (self, status) {
            case (.all, _), (.new, .new?), (.onDisk, .onDisk?), (.looksLike, .looksLike?): true
            default: false
            }
        }
    }

    struct Total: Equatable {
        var count = 0
        var bytes: Int64 = 0
    }

    var filter: Filter = .all { didSet { if filter != oldValue { rebuildSections() } } }
    var sort: PhotoSortOrder = .date { didSet { if sort != oldValue { rebuildSections() } } }
    /// Показать просмотр этого фото; nil — закрыт.
    var preview: PhotoKey?
    var deletion: PhotoDeletionRequest?

    private(set) var sections: [PhotoSection] = []
    /// Растёт при каждом изменении `sections` или `statuses`: сетка обновляется только тогда.
    private(set) var revision = 0
    private(set) var statuses: [PhotoKey: ExportStatus] = [:]
    private(set) var totals: [Filter: Total] = [:]
    private(set) var selection = PhotoSelection()
    /// Все фото, включая скрытые фильтром.
    @ObservationIgnored private(set) var byID: [PhotoKey: PhotoUnit] = [:]
    @ObservationIgnored private var units: [PhotoUnit] = []
    @ObservationIgnored private var filterAfterCompare: Filter?
    /// Видимые в порядке показа.
    @ObservationIgnored private(set) var visible: [PhotoKey] = []
    @ObservationIgnored private(set) var visibleSet: Set<PhotoKey> = []

    var isCompared: Bool { !statuses.isEmpty }

    func setPhotos(_ photos: [PhotoItem]) {
        units = photoUnits(photos)
        byID = Dictionary(units.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        selection.retain(Set(byID.keys))
        if let preview, byID[preview] == nil { self.preview = nil }
        rebuild()
    }

    func setStatuses(_ new: [PhotoKey: ExportStatus], suggest: Bool) {
        statuses = new
        // Без статусов фильтровать нечего; после новой сверки вернётся прежний фильтр.
        if new.isEmpty {
            if filter != .all { filterAfterCompare = filter }
            filter = .all
        }
        rebuild()
        if !new.isEmpty, let wanted = filterAfterCompare {
            filterAfterCompare = nil
            if filter == .all { filter = wanted }
        }
        if suggest { selection.suggest(Set(units.lazy.map(\.id).filter { new[$0] == .new })) }
    }

    private func rebuild() {
        var totals: [Filter: Total] = [:]
        for unit in units {
            let status = statuses[unit.id]
            for f in Filter.allCases where f.matches(status) {
                totals[f, default: Total()].count += 1
                totals[f, default: Total()].bytes += unit.bytes
            }
        }
        self.totals = totals
        rebuildSections()
    }

    private func rebuildSections() {
        let filter = filter, statuses = statuses
        sections = photoSections(filter == .all ? units : units.filter { filter.matches(statuses[$0.id]) }, order: sort)
        visible = sections.flatMap { $0.units.map(\.id) }
        visibleSet = Set(visible)
        if let preview, !visibleSet.contains(preview) { self.preview = nil }
        revision += 1
    }

    // MARK: Выделение

    var visibleSelection: Set<PhotoKey> { selection.ids.intersection(visibleSet) }
    var hiddenSelectionCount: Int { selection.ids.count - visibleSelection.count }

    func select(_ ids: Set<PhotoKey>, keepHidden: Bool) {
        selection.setVisible(ids, among: visibleSet, keepHidden: keepHidden)
    }

    func selectAllVisible() { select(visibleSet, keepHidden: true) }
    func invertSelection() { selection.invert(among: visibleSet) }
    func clearSelection() { selection.clear() }

    /// Снимает выделение с фото, все файлы которых скачаны.
    func deselect(downloaded keys: Set<PhotoKey>) {
        selection.remove(selection.ids.filter { byID[$0]?.members.allSatisfy { keys.contains($0.key) } == true })
    }

    /// Добавить раздел; если он уже выбран целиком — убрать.
    func toggle(_ section: PhotoSection) {
        let ids = Set(section.units.map(\.id)), chosen = visibleSelection
        select(ids.isSubset(of: chosen) ? chosen.subtracting(ids) : chosen.union(ids), keepHidden: true)
    }

    /// «Выделить новые»: заменяет выделение.
    func selectNew() {
        selection.clear()
        selection.suggest(Set(units.map(\.id).filter { self.statuses[$0] == .new }))
    }

    func total(_ ids: Set<PhotoKey>) -> Total {
        Total(count: ids.count, bytes: ids.reduce(0) { $0 + (byID[$1]?.bytes ?? 0) })
    }

    /// Файлы выделенных фото (Live Photo — вместе с видео) в порядке каталога.
    func items(_ ids: Set<PhotoKey>) -> [PhotoItem] {
        units.filter { ids.contains($0.id) }.flatMap(\.members)
    }
}
