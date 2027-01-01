import AppKit
import DeviceAccess
import SwiftUI
import WipeCore

/// Все фото iPhone: папки и сверка сверху, сетка, внизу — выделенное и главные действия.
struct PhotosView: View {
    @Bindable var model: AppModel
    @Bindable var state: PhotosState

    @State private var keepCopy = true

    init(model: AppModel) {
        self.model = model
        state = model.photosState
    }

    private var source: (any PhotoSource)? { model.currentPhotoBackend?.source }

    var body: some View {
        VStack(spacing: 0) {
            ExportBar(model: model)
            Divider()
            content
        }
        .navigationTitle("Фото")
        .safeAreaInset(edge: .bottom, spacing: 0) { footer }
        .task(id: model.photosLoadTrigger) { await model.loadPhotos() }
        .sheet(item: $state.deletion) { request in
            PhotoDeletionSheet(model: model, request: request, keepCopy: $keepCopy)
        }
        .sheet(isPresented: Binding(get: { state.preview != nil }, set: { if !$0 { state.preview = nil } })) {
            PhotoPreviewSheet(
                items: state.visible.compactMap { state.byID[$0]?.lead },
                current: Binding(get: { state.preview }, set: { move(to: $0) }),
                loader: model.thumbnails, source: source,
                similarFile: { if case .looksLike(let url)? = state.statuses[$0] { url } else { nil } },
                selected: { key in
                    Binding(
                        get: { state.selection.ids.contains(key) },
                        set: { on in
                            let chosen = state.visibleSelection
                            state.select(on ? chosen.union([key]) : chosen.subtracting([key]), keepHidden: true)
                        })
                })
        }
        .photoOperationAlert(model)
        .focusedSceneValue(\.deleteAction, ScreenAction(title: "Удалить…", isEnabled: canDelete, run: requestDeletion))
    }

    /// Листание в просмотре переносит и выделение, если выбрано было одно это фото.
    private func move(to next: PhotoKey?) {
        if let next, let now = state.preview, state.selection.ids == [now] { state.select([next], keepHidden: false) }
        state.preview = next
    }

    private var canDownload: Bool {
        !state.selection.ids.isEmpty && !model.isBusy && source != nil && model.exportDisabledReason == nil
    }
    private var canDelete: Bool {
        !state.visibleSelection.isEmpty && !model.isBusy && source != nil && state.deletion == nil && state.preview == nil
            && model.photoOperationsUnavailableReason == nil
    }

    private func requestDeletion() {
        guard canDelete else { return }
        keepCopy = true
        model.requestPhotoDeletion()
    }

    // MARK: Содержимое

    @ViewBuilder private var content: some View {
        if source == nil && model.photos.isEmpty {
            ContentUnavailableView(
                "Фото недоступны", systemImage: "photo.badge.exclamationmark",
                description: Text("Жду доступ к камере iPhone. Разблокируйте iPhone."))
        } else if model.photos.isEmpty && model.photosLoading {
            ProgressView("Читаю каталог фото…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let error = model.photosError, model.photos.isEmpty {
            ContentUnavailableView {
                Label("Фото не прочитаны", systemImage: "exclamationmark.triangle")
            } description: {
                Text(error)
            } actions: {
                Button("Повторить") { Task { await model.loadPhotos() } }
            }
        } else if model.photos.isEmpty {
            ContentUnavailableView("На iPhone нет фото", systemImage: "photo.on.rectangle")
        } else {
            filterBar
            Divider()
            ZStack {
                PhotoGrid(
                    state: state, size: model.settings.thumbnailSize, loader: model.thumbnails, source: source,
                    actions: PhotoGrid.Actions(
                        open: { state.preview = $0 }, delete: requestDeletion, download: model.downloadSelection,
                        canDownload: { canDownload }, canDelete: { canDelete }),
                    onZoom: model.zoomThumbnails)
                if state.visible.isEmpty { emptyFilter }
            }
        }
    }

    private var emptyFilter: some View {
        ContentUnavailableView(
            state.filter == .new ? "Новых фото нет" : "Здесь пусто",
            systemImage: state.filter == .new ? "checkmark.circle" : "photo.on.rectangle",
            description: state.filter == .new ? Text("Всё, что есть на iPhone, уже есть на диске.") : nil)
    }

    private var filterBar: some View {
        HStack(spacing: 12) {
            Picker("Показать", selection: $state.filter) {
                ForEach(filters, id: \.self) { f in
                    Text("\(f.title) \(state.totals[f]?.count ?? 0)").tag(f)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Spacer(minLength: 0)
            Picker("Порядок", selection: $state.sort) {
                ForEach(PhotoSortOrder.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
            HStack(spacing: 4) {
                Image(systemName: "photo").font(.caption2)
                Slider(value: $model.settings.thumbnailSize, in: AppSettings.thumbnailSizes)
                    .controlSize(.small)
                    .frame(width: 90)
                    .accessibilityLabel("Размер превью")
                Image(systemName: "photo").font(.body)
            }
            .foregroundStyle(.secondary)
            .help("Размер превью: ⌘+ и ⌘−")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
    }

    /// До сверки — только «Все»; «Похожие» — когда их ищут.
    private var filters: [PhotosState.Filter] {
        guard state.isCompared else { return [.all] }
        return model.settings.visualCheck ? [.new, .all, .onDisk, .looksLike] : [.new, .all, .onDisk]
    }

    // MARK: Итог и действия

    private var footer: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 12) {
                if let op = model.photoOperation {
                    operation(op)
                } else {
                    summary
                    Spacer()
                    actions
                }
            }
            .font(.callout)
            .frame(minHeight: 28)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .background(.bar)
    }

    @ViewBuilder private func operation(_ title: String) -> some View {
        if let p = model.photoProgress, p.done < p.total {
            ProgressView(value: Double(p.bytesDone), total: Double(max(1, p.bytesTotal))).frame(maxWidth: 260)
            Text(RussianCopy.copyProgress(p)).monospacedDigit()
        } else {
            ProgressView().controlSize(.small)
            Text("\(title)…")
        }
        Spacer()
        Button("Отменить") { model.cancelPhotoOperation() }.help("⌘.")
    }

    @ViewBuilder private var summary: some View {
        let chosen = state.total(state.selection.ids)
        if model.photosLoading {
            ProgressView().controlSize(.small)
            Text("Обновляю каталог…").foregroundStyle(.secondary)
        }
        if let reason = model.photoOperationsUnavailableReason {
            Text(reason).foregroundStyle(.orange)
        } else if chosen.count > 0 {
            Text(RussianCopy.selectionSummary(count: chosen.count, bytes: chosen.bytes, hidden: state.hiddenSelectionCount))
                .fontWeight(.medium)
        } else if state.isCompared, state.totals[.new] == nil {
            Label("Новых фото нет", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        } else {
            let all = state.totals[.all] ?? .init()
            Text(RussianCopy.photosTotal(count: all.count, bytes: all.bytes)).foregroundStyle(.secondary)
        }
        if let similar = state.totals[.looksLike], state.filter != .looksLike {
            Button("\(similar.count) \(RussianCopy.plural(similar.count, "похожее не выбрано", "похожих не выбраны", "похожих не выбраны")) — посмотреть") {
                state.filter = .looksLike
            }
            .buttonStyle(.link)
        }
    }

    @ViewBuilder private var actions: some View {
        let visible = state.visibleSelection.count, all = state.selection.ids.count
        Button(visible > 0 ? "Удалить \(visible)…" : "Удалить…", action: requestDeletion)
            .disabled(!canDelete)
            .help(model.photoOperationsUnavailableReason ?? "Удалить с iPhone выбранное из того, что сейчас видно: ⌘⌫")
        Button(all > 0 ? "Скачать \(all)" : "Скачать", action: model.downloadSelection)
            .buttonStyle(.borderedProminent)
            .disabled(!canDownload)
            .help(model.exportDisabledReason ?? "Скачать выбранное на диск, с iPhone ничего не удаляется: ⌘E")
    }
}

extension AppModel {
    /// Каталог грузится, когда камера iPhone стала доступна (и при смене iPhone).
    var photosLoadTrigger: String? {
        guard currentPhotoBackend != nil, let udid = deviceInfo?.udid else { return nil }
        return udid
    }
}

/// Снимок набора к удалению на момент нажатия «Удалить…»: лист и удаление работают только с ним,
/// даже если выбор/подборка меняются, пока лист открыт.
struct PhotoDeletionRequest: Identifiable {
    let id = UUID()
    /// iPhone, с которого удалять.
    let udid: String?
    let items: [PhotoItem]
}

/// Подтверждение удаления фото (общее для «Все» и находок): `chosen` уже расширен до целых групп;
/// подтверждение идёт в `AppModel.deletePhotos` — единственный путь удаления фото.
struct PhotoDeletionSheet: View {
    let model: AppModel
    let request: PhotoDeletionRequest
    @Binding var keepCopy: Bool

    /// Live Photo — одно фото, как и на кнопке.
    private var photos: [PhotoUnit] { photoUnits(request.items) }

    /// Без копии — сколько из удаляемого не нашлось на диске (если сверка была).
    private var notDownloaded: String? {
        let missing = photos.filter { if case .onDisk? = model.photosState.statuses[$0.id] { false } else { true } }.count
        guard !keepCopy, model.photosState.isCompared, missing > 0 else { return nil }
        return "На диске не найдено: \(missing) из \(photos.count). Их копии не останется"
    }

    var body: some View {
        let mode = model.currentPhotoBackend?.source.deletionMode ?? DeviceFindings.photoDeletionMode
        DeletionSheet(
            title: RussianCopy.deletePhotos(count: photos.count, bytes: photos.reduce(0) { $0 + $1.bytes }),
            warning: [notDownloaded, RussianCopy.photoDeletionWarning(mode)].compactMap { $0 }.joined(separator: "\n"),
            keepCopy: $keepCopy,
            confirmDisabledReason: keepCopy ? model.copyUnavailableReason : nil,
            onConfirm: { model.deletePhotos(request.items, keepCopy: keepCopy, udid: request.udid) })
    }
}

extension View {
    /// Alert со сводкой последней операции над фото.
    func photoOperationAlert(_ model: AppModel) -> some View {
        alert(
            model.photoOperationResult?.title ?? "",
            isPresented: Binding(
                get: { model.photoOperationResult != nil },
                set: { if !$0 { model.photoOperationResult = nil } }),
            presenting: model.photoOperationResult
        ) { _ in
            Button("OK") { model.photoOperationResult = nil }
        } message: { result in
            Text(result.message)
        }
    }
}

/// Превью 128×128 (или заглушка) со значком видео/Live Photo; грузится через `ThumbnailLoader`.
struct PhotoThumbnail: View {
    let item: PhotoItem
    let loader: ThumbnailLoader
    let source: (any PhotoSource)?

    @State private var image: CGImage?

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Rectangle().fill(.quaternary)
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: item.kind == .video ? "video" : "photo")
                    .font(.title)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            badge.padding(5)
        }
        .frame(width: 128, height: 128)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .task(id: item.key) {
            image = loader.cached(item)
            guard image == nil, let source else { return }
            image = await loader.load(item, from: source)
        }
    }

    @ViewBuilder private var badge: some View {
        switch item.kind {
        case .video:
            Label(item.durationSeconds.map(Self.duration) ?? "", systemImage: "video.fill")
                .labelStyle(.titleAndIcon)
                .font(.caption2.bold())
                .foregroundStyle(.white)
                .shadow(radius: 2)
        case .livePhoto:
            Image(systemName: "livephoto")
                .font(.caption.bold())
                .foregroundStyle(.white)
                .shadow(radius: 2)
        case .photo:
            EmptyView()
        }
    }

    private static func duration(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// Превью для сетки: `analysisImage` не больше 4 одновременно, кэш в памяти по ключу фото.
/// Сбой — заглушка (повтор после перезагрузки каталога).
@MainActor
final class ThumbnailLoader {
    private let cache = NSCache<NSString, CGImage>()
    private var failed: Set<String> = []
    /// Единственный лимит запросов изображений к iPhone: превью сетки, анализ и крупный просмотр делят
    /// одни 4 слота (очередь FIFO), поэтому ImageCaptureCore никогда не получает больше 4 запросов сразу.
    let limiter = ConcurrencyLimiter(limit: 4)

    init() {
        cache.totalCostLimit = 800_000_000
    }

    private static func key(_ item: PhotoItem, _ maxPixel: Int) -> String { "\(item.key.description)@\(maxPixel)" }

    func cached(_ item: PhotoItem, maxPixel: Int = 256) -> CGImage? {
        cache.object(forKey: Self.key(item, maxPixel) as NSString)
    }

    /// nil — нет превью или запрос отменён (ячейка ушла с экрана).
    func load(_ item: PhotoItem, from source: any PhotoSource, maxPixel: Int = 256) async -> CGImage? {
        let key = Self.key(item, maxPixel)
        if let hit = cache.object(forKey: key as NSString) { return hit }
        guard !failed.contains(key) else { return nil }
        do {
            let image = try await limiter.run { try await source.analysisImage(for: item, maxPixel: maxPixel) }
            cache.setObject(image, forKey: key as NSString, cost: image.bytesPerRow * image.height)
            return image
        } catch is CancellationError {
            return nil
        } catch {
            failed.insert(key)
            return nil
        }
    }

    func forgetFailures() {
        failed.removeAll()
    }

    /// Крупный просмотр (без кэша), через тот же лимит.
    func preview(_ item: PhotoItem, from source: any PhotoSource, maxPixel: Int = 2048) async throws -> CGImage {
        try await limiter.run { try await source.analysisImage(for: item, maxPixel: maxPixel) }
    }
}
