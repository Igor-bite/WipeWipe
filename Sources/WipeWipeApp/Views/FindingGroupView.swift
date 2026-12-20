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
    @State private var preview: PhotoItem?
    @State private var deletion: PhotoDeletionRequest?
    @State private var keepCopy = true
    @FocusState private var gridFocused: Bool

    private var groups: [FindingGroup] { model.analysis.findings.filter { $0.kind == kind } }
    private var busy: Bool { model.photoOperation != nil }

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
                PhotoDeletionSheet(model: model, chosen: request.items, keepCopy: $keepCopy)
            }
            .sheet(item: $preview) { item in
                PhotoPreviewSheet(item: item, loader: model.thumbnails, source: model.currentPhotoBackend?.source)
            }
            .photoOperationAlert(model)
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
                            preview = byKey[key]
                        })
                }
            }
            .padding(12)
        }
        .focusable()
        .focused($gridFocused)
        .focusEffectDisabled()
        .onKeyPress(.space) {
            guard let focused, let item = byKey[focused] else { return .ignored }
            preview = item
            return .handled
        }
    }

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
            Text(RussianCopy.basketSummary(count: basket.items.count, bytes: basket.bytes))
                .fontWeight(.medium)
            Button("Очистить") { basket.clear() }
                .disabled(basket.keys.isEmpty || busy)
            Button("Удалить…") {
                keepCopy = true
                deletion = PhotoDeletionRequest(items: basket.items)
            }
            .disabled(basket.items.isEmpty || busy || model.photoOperationsUnavailableReason != nil)
            .help(model.photoOperationsUnavailableReason ?? "Удалить подборку с iPhone")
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
                .shadow(color: focused ? Color.accentColor : .clear, radius: 4)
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

/// Крупный просмотр: `analysisImage(maxPixel: 2048)` через общий лимит запросов к iPhone.
struct PhotoPreviewSheet: View {
    let item: PhotoItem
    let loader: ThumbnailLoader
    let source: (any PhotoSource)?

    @State private var image: CGImage?
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                if let image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .scaledToFit()
                } else if let error {
                    ContentUnavailableView("Не удалось загрузить", systemImage: "photo.badge.exclamationmark",
                                           description: Text(error))
                } else {
                    ProgressView()
                }
            }
            .frame(minWidth: 560, idealWidth: 900, maxWidth: .infinity, minHeight: 420, idealHeight: 680, maxHeight: .infinity)
            HStack {
                Text(item.key.name).fontWeight(.medium)
                Text(RussianCopy.bytes(item.key.size)).foregroundStyle(.secondary)
                Text(item.key.created, format: .dateTime.day().month().year().hour().minute()).foregroundStyle(.secondary)
                Spacer()
                Button("Закрыть") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(16)
        .onKeyPress(.space) {
            dismiss()
            return .handled
        }
        .task {
            guard let source else {
                error = "iPhone не готов"
                return
            }
            do {
                image = try await loader.preview(item, from: source)
            } catch is CancellationError {
            } catch {
                self.error = RussianCopy.operationError(error)
            }
        }
    }
}
