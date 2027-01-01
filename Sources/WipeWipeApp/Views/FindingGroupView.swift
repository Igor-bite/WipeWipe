import SwiftUI
import WipeCore

/// Экран подпункта «Фото» (Дубли, Похожие, …): группы своего вида находок, отметки идут в общую
/// подборку `DeletionBasket`; внизу — панель подборки и удаление через тот же `DeletionSheet` и
/// `AppModel.deletePhotos`, что и в «Все».
struct FindingsView: View {
    let model: AppModel
    let filter: PhotoFilter
    let kind: FindingKind

    @State private var byKey: [PhotoKey: PhotoItem] = [:]
    @State private var focused: PhotoKey?
    @State private var preview: PhotoKey?
    /// Ширина сетки: по ней считается число колонок для стрелок ↑ и ↓.
    @State private var gridWidth: CGFloat = 0
    @State private var deletion: PhotoDeletionRequest?
    @State private var keepCopy = true
    @FocusState private var gridFocused: Bool

    private var groups: [FindingGroup] { model.analysis.findings.filter { $0.kind == kind } }
    private var busy: Bool { model.isBusy }

    var body: some View {
        content
            .navigationTitle(filter.title)
            .safeAreaInset(edge: .bottom) { basketBar }
            .onChange(of: model.photos, initial: true) {
                byKey = Dictionary(model.photos.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
            }
            // Предложения вида (всё, кроме «оставить», в дублях и похожих) отмечаются, когда экран открыт.
            .onAppear { model.basket.show(kind) }
            .sheet(item: $deletion) { request in
                PhotoDeletionSheet(model: model, request: request, keepCopy: $keepCopy)
            }
            .sheet(isPresented: Binding(get: { preview != nil }, set: { if !$0 { preview = nil } })) {
                PhotoPreviewSheet(
                    items: groups.flatMap(\.members).compactMap { byKey[$0] },
                    current: Binding(get: { preview }, set: { preview = $0; if let key = $0 { focused = key } }),
                    loader: model.thumbnails, source: model.currentPhotoBackend?.source,
                    selected: nil)
            }
            .photoOperationAlert(model)
            .focusedSceneValue(\.deleteAction, ScreenAction(title: "Удалить подборку…", isEnabled: canDelete, run: requestDeletion))
    }

    private var canDelete: Bool {
        !model.basket.items.isEmpty && !model.isBusy && deletion == nil && preview == nil
            && model.photoOperationsUnavailableReason == nil
    }

    private func requestDeletion() {
        guard canDelete else { return }
        keepCopy = true
        deletion = PhotoDeletionRequest(udid: model.photosUDID, items: model.basket.items)
    }

    // MARK: Содержимое

    @ViewBuilder private var content: some View {
        let groups = groups
        if model.currentPhotoBackend == nil && model.photos.isEmpty {
            ContentUnavailableView(
                "Фото недоступны", systemImage: "photo.badge.exclamationmark",
                description: Text("Жду доступ к камере iPhone. Разблокируйте iPhone."))
        } else if let reason = model.analysis.unavailableReason {
            ContentUnavailableView("Анализ недоступен", systemImage: "exclamationmark.triangle", description: Text(reason))
        } else if !groups.isEmpty {
            list(groups)
        } else if let error = model.analysis.lastError {
            ContentUnavailableView("Ошибка анализа", systemImage: "exclamationmark.triangle", description: Text(error))
        } else if model.photos.isEmpty && model.photosLoading {
            ProgressView("Читаю каталог фото…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            switch model.analysis.phase {
            case .idle:
                ContentUnavailableView("Анализ ещё не выполнен", systemImage: "sparkle.magnifyingglass")
            case .running:
                ContentUnavailableView {
                    Label("Анализирую…", systemImage: "hourglass")
                } description: {
                    if let p = model.analysis.progress, p.total > 0 {
                        Text(RussianCopy.analysisProgress(done: p.done, total: p.total))
                    }
                }
            case .finished:
                ContentUnavailableView("Ничего не найдено", systemImage: "checkmark.circle")
            }
        }
    }

    private func list(_ groups: [FindingGroup]) -> some View {
        ScrollViewReader { proxy in
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16, pinnedViews: [.sectionHeaders]) {
                ForEach(groups) { group in
                    FindingGroupView(
                        group: group, byKey: byKey, basket: model.basket, focused: focused,
                        loader: model.thumbnails, source: model.currentPhotoBackend?.source,
                        onClick: { key in
                            model.basket.toggle(key)
                            focused = key
                            gridFocused = true
                        },
                        onOpen: { key in
                            focused = key
                            preview = key
                        })
                }
            }
            .padding(12)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { gridWidth = $0 }
        }
        .focusable()
        .focused($gridFocused)
        .focusEffectDisabled()
        .task {
            // Сразу при появлении фокус ещё не принимается: список не в окне.
            try? await Task.sleep(for: .milliseconds(100))
            gridFocused = true
        }
        .onKeyPress(.space) {
            guard let focused = shownFocus(groups) else { return .ignored }
            preview = focused
            return .handled
        }
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
            let move: GridNavigation.Move = switch press.key {
            case .leftArrow: .left
            case .rightArrow: .right
            case .upArrow: .up
            default: .down
            }
            let shown = groups.map { $0.members.filter { byKey[$0] != nil } }
            if let next = GridNavigation.target(from: focused, move: move, groups: shown, columns: columns) {
                focused = next
                proxy.scrollTo(next)
            }
            return .handled
        }
        // X, и та же клавиша в русской раскладке.
        .onKeyPress(characters: CharacterSet(charactersIn: "xXчЧ")) { _ in
            guard let focused = shownFocus(groups), !busy else { return .ignored }
            model.basket.toggle(focused)
            return .handled
        }
        }
    }

    /// Фото под клавиатурой, если оно всё ещё на экране: пересчёт находок мог убрать его группу.
    private func shownFocus(_ groups: [FindingGroup]) -> PhotoKey? {
        focused.flatMap { key in byKey[key] != nil && groups.contains { $0.members.contains(key) } ? key : nil }
    }

    /// Столько колонок помещает `LazyVGrid` с ячейками от 128 pt и промежутком 10.
    private var columns: Int { max(1, Int((gridWidth - 24 + 10) / (128 + 10))) }

    // MARK: Подборка

    private var basketBar: some View {
        let basket = model.basket
        return HStack(spacing: 12) {
            if let op = model.photoOperation {
                ProgressView().controlSize(.small)
                Text("\(op)…")
                Button("Отменить") { model.cancelPhotoOperation() }
            }
            Spacer()
            if let reason = model.photoOperationsUnavailableReason {
                Text(reason).foregroundStyle(.orange)
            }
            Text("X — отметить, пробел — просмотр").foregroundStyle(.tertiary)
            Text(RussianCopy.basketSummary(count: photoUnits(basket.items).count, bytes: basket.bytes))
                .fontWeight(.medium)
            Button("Очистить") { basket.clear() }
                .disabled(basket.keys.isEmpty || busy)
            Button("Удалить…", action: requestDeletion)
                .disabled(!canDelete)
                .help(model.photoOperationsUnavailableReason ?? "Удалить подборку с iPhone: ⌘⌫")
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }
}

/// Одна группа находок: заголовок с «можно освободить X» и сетка членов. `keep` обведён и подписан
/// «оставить»; отмеченные к удалению — красной рамкой. Клик меняет отметку, двойной клик — крупный просмотр.
struct FindingGroupView: View {
    let group: FindingGroup
    let byKey: [PhotoKey: PhotoItem]
    let basket: DeletionBasket
    let focused: PhotoKey?
    let loader: ThumbnailLoader
    let source: (any PhotoSource)?
    let onClick: (PhotoKey) -> Void
    let onOpen: (PhotoKey) -> Void

    private var members: [PhotoItem] { group.members.compactMap { byKey[$0] } }

    var body: some View {
        let members = members
        Section {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 128, maximum: 168), spacing: 10)], spacing: 10) {
                ForEach(members) { item in
                    FindingCell(
                        item: item, isKeep: item.key == group.keep, marked: basket.contains(item.key),
                        focused: item.key == focused, loader: loader, source: source)
                    .onTapGesture(count: 2) { onOpen(item.key) }
                    .onTapGesture { onClick(item.key) }
                }
            }
        } header: {
            header(members)
        }
    }

    private func header(_ members: [PhotoItem]) -> some View {
        let keys = members.map(\.key)
        return HStack(spacing: 8) {
            Text("\(members.count) фото").fontWeight(.semibold)
            Text("· " + RussianCopy.canFree(group.suggestedDeleteBytes)).foregroundStyle(.secondary)
            if group.keep != nil, basket.allMarked(group) {
                Label("Отмечены все фото группы", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .help("Удалится и лучший кадр «оставить»")
            }
            Spacer()
            Button("Отметить все") { basket.add(keys.filter { $0 != group.keep }) }
                .help(group.keep == nil ? "Отметить все фото группы" : "Отметить все, кроме «оставить»")
            Button("Снять отметки") { basket.remove(keys) }
        }
        .font(.callout)
        .controlSize(.small)
        .padding(.vertical, 6)
        .padding(.horizontal, 4)
        .background(.background)
    }
}

/// Ячейка находки: превью, «оставить» (зелёная рамка и подпись) или отметка к удалению (красная рамка, корзина).
private struct FindingCell: View {
    let item: PhotoItem
    let isKeep: Bool
    let marked: Bool
    let focused: Bool
    let loader: ThumbnailLoader
    let source: (any PhotoSource)?

    private var borderColor: Color { marked ? .red : isKeep ? .green : .clear }

    var body: some View {
        VStack(spacing: 4) {
            PhotoThumbnail(item: item, loader: loader, source: source)
                .opacity(marked ? 0.75 : 1)
                .overlay {
                    RoundedRectangle(cornerRadius: 6).strokeBorder(borderColor, lineWidth: 3)
                }
                .overlay(alignment: .topTrailing) {
                    if marked {
                        Image(systemName: "trash.circle.fill")
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, Color.red)
                            .font(.title3)
                            .padding(5)
                    }
                }
                .overlay {
                    // Где сейчас клавиатура: снаружи, чтобы не спорить с красной и зелёной рамкой.
                    RoundedRectangle(cornerRadius: 9).inset(by: -4)
                        .strokeBorder(focused ? Color.accentColor : .clear, lineWidth: 2)
                }
            HStack(spacing: 4) {
                if isKeep {
                    Text("оставить").fontWeight(.semibold).foregroundStyle(.green)
                }
                Text(RussianCopy.bytes(item.key.size)).foregroundStyle(.secondary)
            }
            .font(.caption)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(item.key.name), \(RussianCopy.bytes(item.key.size))" + (isKeep ? ", оставить" : "")
                + (marked ? ", к удалению" : ""))
        .accessibilityAddTraits(marked ? [.isSelected, .isButton] : .isButton)
    }
}
