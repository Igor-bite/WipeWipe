import AppKit
import SwiftUI
import WipeCore

/// Сетка фото на `NSCollectionView`: системные рамка мышью, ⌘- и ⇧-выбор, стрелки и ⌘A.
struct PhotoGrid: NSViewRepresentable {
    struct Actions {
        let open: (PhotoKey) -> Void
        let delete: () -> Void
        let download: () -> Void
        /// Пункты «Скачать» и «Удалить» контекстного меню доступны.
        let canDownload: () -> Bool
        let canDelete: () -> Bool
    }

    let state: PhotosState
    let size: Double
    let loader: ThumbnailLoader
    let source: (any PhotoSource)?
    let actions: Actions
    let onZoom: (Double) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let grid = GridView()
        grid.collectionViewLayout = GridLayout()
        grid.isSelectable = true
        grid.allowsMultipleSelection = true
        grid.allowsEmptySelection = true
        grid.backgroundColors = [.clear]
        grid.register(PhotoGridCell.self, forItemWithIdentifier: PhotoGridCell.identifier)
        grid.register(
            PhotoGridHeader.self, forSupplementaryViewOfKind: NSCollectionView.elementKindSectionHeader,
            withIdentifier: PhotoGridHeader.identifier)
        grid.coordinator = context.coordinator
        context.coordinator.grid = grid
        grid.dataSource = context.coordinator
        grid.delegate = context.coordinator
        let scroll = NSScrollView()
        scroll.documentView = grid
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        // Чтение наблюдаемых свойств здесь подписывает представление на их изменения.
        _ = (state.revision, state.selection, state.preview, state.filter)
        context.coordinator.update(self)
    }

    @MainActor
    final class Coordinator: NSObject, NSCollectionViewDataSource, NSCollectionViewDelegateFlowLayout {
        private(set) var parent: PhotoGrid
        weak var grid: GridView?
        private var sections: [PhotoSection] = []
        private var paths: [PhotoKey: IndexPath] = [:]
        private var revision = -1
        private var filter: PhotosState.Filter?
        private var lastPreview: PhotoKey?
        private var hadSource = false

        init(_ parent: PhotoGrid) { self.parent = parent }

        /// Больше 160 pt мелкого превью уже не хватает.
        private var pixels: Int { parent.size > 160 ? 512 : 256 }

        func update(_ new: PhotoGrid) {
            guard let grid else { return }
            let oldPixels = pixels
            parent = new
            let state = new.state
            if let layout = grid.collectionViewLayout as? GridLayout, layout.side != new.size {
                layout.side = new.size
                layout.invalidateLayout()
            }
            if revision != state.revision {
                revision = state.revision
                let same = sections.map(\.id) == state.sections.map(\.id)
                    && sections.map { $0.units.map(\.id) } == state.sections.map { $0.units.map(\.id) }
                sections = state.sections
                if same {
                    for path in grid.indexPathsForVisibleItems() {
                        let unit = sections[path.section].units[path.item]
                        (grid.item(at: path) as? PhotoGridCell)?.updateStatus(unit, state.statuses[unit.id])
                    }
                } else {
                    paths = [:]
                    for (s, section) in sections.enumerated() {
                        for (i, unit) in section.units.enumerated() { paths[unit.id] = IndexPath(item: i, section: s) }
                    }
                    grid.reloadData()
                }
                if filter != nil, filter != state.filter { grid.scroll(.zero) }
                filter = state.filter
            }
            if oldPixels != pixels || hadSource != (new.source != nil) {
                hadSource = new.source != nil
                for path in grid.indexPathsForVisibleItems() {
                    (grid.item(at: path) as? PhotoGridCell)?.loadImage(
                        sections[path.section].units[path.item].lead, pixels: pixels, loader: new.loader, source: new.source)
                }
            }
            let wanted = Set(state.visibleSelection.compactMap { paths[$0] })
            if wanted != grid.selectionIndexPaths { grid.selectionIndexPaths = wanted }
            updateHeaders()
            if let shown = state.preview, shown != lastPreview, let path = paths[shown] {
                grid.scrollToItems(at: [path], scrollPosition: .nearestHorizontalEdge)
            }
            lastPreview = state.preview
        }

        private func updateHeaders() {
            guard let grid else { return }
            let kind = NSCollectionView.elementKindSectionHeader
            for path in grid.indexPathsForVisibleSupplementaryElements(ofKind: kind) {
                (grid.supplementaryView(forElementKind: kind, at: path) as? PhotoGridHeader)?
                    .setAllSelected(isAllSelected(path.section))
            }
        }

        private func isAllSelected(_ section: Int) -> Bool {
            let chosen = parent.state.selection.ids
            return sections.indices.contains(section) && sections[section].units.allSatisfy { chosen.contains($0.id) }
        }

        // MARK: Данные

        func numberOfSections(in collectionView: NSCollectionView) -> Int { sections.count }

        func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
            sections[section].units.count
        }

        func collectionView(
            _ collectionView: NSCollectionView, itemForRepresentedObjectAt path: IndexPath
        ) -> NSCollectionViewItem {
            let item = collectionView.makeItem(withIdentifier: PhotoGridCell.identifier, for: path)
            let unit = sections[path.section].units[path.item]
            (item as? PhotoGridCell)?.show(
                unit, status: parent.state.statuses[unit.id], pixels: pixels, loader: parent.loader, source: parent.source)
            return item
        }

        func collectionView(
            _ collectionView: NSCollectionView,
            viewForSupplementaryElementOfKind kind: NSCollectionView.SupplementaryElementKind, at path: IndexPath
        ) -> NSView {
            let view = collectionView.makeSupplementaryView(
                ofKind: kind, withIdentifier: PhotoGridHeader.identifier, for: path)
            if let header = view as? PhotoGridHeader {
                let section = sections[path.section]
                header.show(section) { [weak self] in self?.parent.state.toggle(section) }
                header.setAllSelected(isAllSelected(path.section))
            }
            return view
        }

        func collectionView(
            _ collectionView: NSCollectionView, layout: NSCollectionViewLayout, referenceSizeForHeaderInSection section: Int
        ) -> NSSize { NSSize(width: collectionView.bounds.width, height: PhotoGridHeader.height) }

        // MARK: Выделение

        func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt paths: Set<IndexPath>) { report() }
        func collectionView(_ collectionView: NSCollectionView, didDeselectItemsAt paths: Set<IndexPath>) { report() }

        /// Передаёт модели выделение сетки; с ⌘ и ⇧ скрытое фильтром остаётся выбранным.
        func report() {
            guard let grid else { return }
            parent.state.select(Set(grid.selectionIndexPaths.compactMap(key)), keepHidden: grid.extendsSelection)
        }

        func key(at path: IndexPath) -> PhotoKey? {
            guard sections.indices.contains(path.section), sections[path.section].units.indices.contains(path.item)
            else { return nil }
            return sections[path.section].units[path.item].id
        }

        func toggle(_ key: PhotoKey) {
            var chosen = parent.state.visibleSelection
            if chosen.remove(key) == nil { chosen.insert(key) }
            parent.state.select(chosen, keepHidden: true)
        }

        func extend(from anchor: PhotoKey, to key: PhotoKey) {
            let state = parent.state
            state.select(
                state.visibleSelection.union(selectionRange(from: anchor, to: key, in: state.visible)), keepHidden: true)
        }

        /// Что открывать по пробелу: последнее нажатое, если оно выбрано, иначе первое выбранное.
        func openFocused(_ last: PhotoKey?) {
            let state = parent.state, chosen = state.visibleSelection
            if let last, chosen.contains(last) { parent.actions.open(last) }
            else if let first = state.visible.first(where: chosen.contains) { parent.actions.open(first) }
        }

        /// Стрелка без выделения: выбрать последнее нажатое или первое из тех, что на экране.
        func selectStart(_ last: PhotoKey?) {
            let first = last.flatMap { paths[$0] } ?? grid?.indexPathsForVisibleItems().min()
            if let first, let key = key(at: first) { parent.state.select([key], keepHidden: false) }
        }

        func menu(for key: PhotoKey) -> NSMenu {
            let state = parent.state, actions = parent.actions
            if !state.visibleSelection.contains(key) { state.select([key], keepHidden: false) }
            let menu = NSMenu()
            menu.autoenablesItems = false
            func add(_ title: String, enabled: Bool = true, _ run: @escaping () -> Void) {
                let item = ClosureMenuItem(title, run)
                item.isEnabled = enabled
                menu.addItem(item)
            }
            add("Просмотр") { actions.open(key) }
            switch state.statuses[key] {
            case .onDisk(let url)?, .looksLike(let url)?:
                add("Показать копию в Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            case .new?, nil: break
            }
            menu.addItem(.separator())
            add("Скачать \(state.selection.ids.count) фото", enabled: actions.canDownload(), actions.download)
            add("Удалить \(state.visibleSelection.count) фото…", enabled: actions.canDelete(), actions.delete)
            return menu
        }
    }
}

private final class ClosureMenuItem: NSMenuItem {
    private let run: () -> Void

    init(_ title: String, _ run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(runClosure), keyEquivalent: "")
        target = self
    }

    @available(*, unavailable) required init(coder: NSCoder) { fatalError() }

    @objc private func runClosure() { run() }
}

/// Колонки занимают всю ширину: сторона ячейки — не меньше `side`.
private final class GridLayout: NSCollectionViewFlowLayout {
    var side = AppSettings.defaultThumbnailSize
    private static let gap: CGFloat = 8

    override init() {
        super.init()
        minimumInteritemSpacing = Self.gap
        minimumLineSpacing = Self.gap
        sectionInset = NSEdgeInsets(top: 4, left: 14, bottom: 14, right: 14)
        sectionHeadersPinToVisibleBounds = true
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func prepare() {
        if let width = collectionView?.bounds.width {
            let available = width - sectionInset.left - sectionInset.right
            let columns = max(1, ((available + Self.gap) / (side + Self.gap)).rounded(.down))
            let fitted = max(40, ((available - Self.gap * (columns - 1)) / columns).rounded(.down))
            let size = NSSize(width: fitted, height: fitted + PhotoGridCell.captionHeight)
            if itemSize != size { itemSize = size }
        }
        super.prepare()
    }

    override func shouldInvalidateLayout(forBoundsChange newBounds: NSRect) -> Bool {
        newBounds.width != collectionView?.bounds.width || super.shouldInvalidateLayout(forBoundsChange: newBounds)
    }
}

/// Дополняет `NSCollectionView` тем, чего в нём нет: ⇧-диапазоном, кружком выбора, просмотром и удалением.
final class GridView: NSCollectionView {
    weak var coordinator: PhotoGrid.Coordinator?
    /// Последнее нажатое фото — начало ⇧-диапазона.
    private var anchor: PhotoKey?
    /// Последнее нажатие было с ⌘ или ⇧: выделение дополняется, а не начинается заново.
    private(set) var extendsSelection = false

    override var acceptsFirstResponder: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Клавиши работают сразу, без клика по сетке.
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window else { return }
            window.makeFirstResponder(self)
        }
    }

    override func mouseDown(with event: NSEvent) {
        let flags = event.modifierFlags, command = flags.contains(.command), shift = flags.contains(.shift)
        extendsSelection = command || shift
        let point = convert(event.locationInWindow, from: nil)
        guard let coordinator, let path = indexPathForItem(at: point), let key = coordinator.key(at: path) else {
            // Мимо фото: рамка выделения; простой клик снимает и то, что скрыто фильтром.
            if !extendsSelection { coordinator?.parent.state.clearSelection() }
            return super.mouseDown(with: event)
        }
        window?.makeFirstResponder(self)
        let onMark = (item(at: path) as? PhotoGridCell).map { $0.isSelectionMark(at: $0.view.convert(point, from: self)) } ?? false
        if shift, let anchor {
            coordinator.extend(from: anchor, to: key)
            return
        }
        anchor = key
        if command || onMark {
            coordinator.toggle(key)
        } else if event.clickCount == 2 {
            coordinator.parent.actions.open(key)
        } else {
            coordinator.parent.state.select([key], keepHidden: false)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let coordinator, let path = indexPathForItem(at: convert(event.locationInWindow, from: nil)),
              let key = coordinator.key(at: path) else { return nil }
        return coordinator.menu(for: key)
    }

    override func keyDown(with event: NSEvent) {
        extendsSelection = event.modifierFlags.contains(.shift)
        guard let coordinator, event.modifierFlags.isDisjoint(with: [.command, .option, .control]) else {
            return super.keyDown(with: event)
        }
        switch event.keyCode {
        case 49: coordinator.openFocused(anchor)
        case 53: coordinator.parent.state.clearSelection()
        case 51, 117: coordinator.parent.actions.delete()
        case 123...126 where selectionIndexPaths.isEmpty: coordinator.selectStart(anchor)
        default:
            super.keyDown(with: event)
            if selectionIndexPaths.count == 1, let path = selectionIndexPaths.first { anchor = coordinator.key(at: path) }
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // ⌘= — то же, что ⌘+, но без ⇧.
        if event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
           event.charactersIgnoringModifiers == "=", window?.attachedSheet == nil {
            coordinator?.parent.onZoom(1)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func selectAll(_ sender: Any?) { coordinator?.parent.state.selectAllVisible() }
    override func deselectAll(_ sender: Any?) { coordinator?.parent.state.clearSelection() }
}
