import AppKit
import DeviceAccess
import SwiftUI
import WipeCore

/// Сетка фото iPhone: сортировка, выбор (клик / ⌘-клик), выгрузка на Mac и удаление через конвейер.
struct PhotosView: View {
    let model: AppModel
    let filter: PhotoFilter

    @State private var sort: PhotoSortOrder = .date
    @State private var sorted: [PhotoItem] = []
    @State private var selection: Set<PhotoKey> = []
    @State private var deletion: PhotoDeletionRequest?
    @State private var keepCopy = true

    private var busy: Bool { model.photoOperation != nil }

    /// Выбор, расширенный до целых групп (Live Photo) — ровно то, что выгрузится/удалится.
    private var expandedSelection: [PhotoItem] {
        expandGroups(model.photos.filter { selection.contains($0.key) }, in: model.photos)
    }

    var body: some View {
        content
            .navigationTitle("Фото")
            .toolbar { toolbar }
            .safeAreaInset(edge: .bottom) { footer }
            .task(id: model.photosLoadTrigger) { await model.loadPhotos() }
            .onChange(of: model.photos, initial: true) { resort() }
            .onChange(of: sort) { resort() }
            .sheet(item: $deletion) { request in
                PhotoDeletionSheet(model: model, chosen: request.items, keepCopy: $keepCopy)
            }
            .photoOperationAlert(model)
    }

    private func resort() {
        sorted = sort.sorted(model.photos)
        let present = Set(model.photos.map(\.key))
        selection.formIntersection(present)
    }

    // MARK: Содержимое

    @ViewBuilder private var content: some View {
        if model.currentPhotoBackend == nil {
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
            grid
        }
    }

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 128, maximum: 168), spacing: 10)], spacing: 10) {
                ForEach(sorted) { item in
                    PhotoCell(
                        item: item, selected: selection.contains(item.key),
                        loader: model.thumbnails, source: model.currentPhotoBackend?.source)
                    .onTapGesture {
                        selection = photoSelection(
                            after: item.key, command: NSEvent.modifierFlags.contains(.command), current: selection)
                    }
                }
            }
            .padding(12)
        }
        .background {
            // Клик по пустому месту снимает выбор.
            Color.clear.contentShape(Rectangle()).onTapGesture { selection = [] }
        }
    }

    // MARK: Панель и итог

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem {
            Picker("Сортировка", selection: $sort) {
                ForEach(PhotoSortOrder.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
        }
        ToolbarItem {
            Button { model.exportPhotos(expandedSelection) } label: {
                Label("Выгрузить на Mac", systemImage: "square.and.arrow.down")
            }
            .disabled(selection.isEmpty || busy || model.photoExportDisabledReason != nil)
            .help(model.photoExportDisabledReason ?? "Скопировать выбранное в архив на Mac со сверкой")
        }
        ToolbarItem {
            Button {
                keepCopy = true
                deletion = PhotoDeletionRequest(items: expandedSelection)
            } label: {
                Label("Удалить…", systemImage: "trash")
            }
            .disabled(selection.isEmpty || busy || model.photoOperationsUnavailableReason != nil)
            .help(model.photoOperationsUnavailableReason ?? "Удалить выбранное с iPhone")
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if let op = model.photoOperation {
                ProgressView().controlSize(.small)
                Text("\(op)…")
                Button("Отменить") { model.cancelPhotoOperation() }
            } else if model.photosLoading {
                ProgressView().controlSize(.small)
                Text("Обновляю каталог…")
            }
            Spacer()
            if let reason = model.photoOperationsUnavailableReason {
                Text(reason).foregroundStyle(.orange)
            }
            let chosen = expandedSelection
            if !chosen.isEmpty {
                Text("Выбрано: " + RussianCopy.photosTotal(count: chosen.count, bytes: total(chosen)))
                    .fontWeight(.medium)
            }
            Text(RussianCopy.photosTotal(count: model.photos.count, bytes: total(model.photos)))
                .foregroundStyle(.secondary)
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func total(_ items: [PhotoItem]) -> Int64 {
        items.reduce(0) { $0 + $1.key.size }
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
    let items: [PhotoItem]
}

/// Подтверждение удаления фото (общее для «Все» и находок): `chosen` уже расширен до целых групп;
/// подтверждение идёт в `AppModel.deletePhotos` — единственный путь удаления фото.
struct PhotoDeletionSheet: View {
    let model: AppModel
    let chosen: [PhotoItem]
    @Binding var keepCopy: Bool

    var body: some View {
        let mode = model.currentPhotoBackend?.source.deletionMode ?? DeviceFindings.photoDeletionMode
        DeletionSheet(
            title: RussianCopy.deletePhotos(count: chosen.count, bytes: chosen.reduce(0) { $0 + $1.key.size }),
            warning: RussianCopy.photoDeletionWarning(mode),
            keepCopy: $keepCopy,
            confirmDisabledReason: RussianCopy.confirmDisabledReason(keepCopy: keepCopy, archiveRoot: model.settings.archiveRoot),
            onConfirm: { model.deletePhotos(chosen, keepCopy: keepCopy) })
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

/// Ячейка: превью (или заглушка), значок видео/Live Photo, размер; выбранная — с рамкой и галочкой.
private struct PhotoCell: View {
    let item: PhotoItem
    let selected: Bool
    let loader: ThumbnailLoader
    let source: (any PhotoSource)?

    var body: some View {
        VStack(spacing: 4) {
            PhotoThumbnail(item: item, loader: loader, source: source)
                .overlay {
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 3)
                }
                .overlay(alignment: .topTrailing) {
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, Color.accentColor)
                            .font(.title3)
                            .padding(5)
                    }
                }
            Text(RussianCopy.bytes(item.key.size))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.key.name), \(RussianCopy.bytes(item.key.size))")
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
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

/// Превью для сетки: `analysisImage(maxPixel: 256)` не больше 4 одновременно, кэш в памяти по ключу фото.
/// Сбой — заглушка (повтор после перезагрузки каталога).
@MainActor
final class ThumbnailLoader {
    private let cache = NSCache<NSString, CGImage>()
    private var failed: Set<String> = []
    /// Единственный лимит запросов изображений к iPhone: превью сетки, анализ и крупный просмотр делят
    /// одни 4 слота (очередь FIFO), поэтому ImageCaptureCore никогда не получает больше 4 запросов сразу.
    let limiter = ConcurrencyLimiter(limit: 4)

    init() {
        cache.countLimit = 3000
    }

    func cached(_ item: PhotoItem) -> CGImage? {
        cache.object(forKey: item.key.description as NSString)
    }

    /// nil — нет превью или запрос отменён (ячейка ушла с экрана).
    func load(_ item: PhotoItem, from source: any PhotoSource) async -> CGImage? {
        let key = item.key.description
        if let hit = cache.object(forKey: key as NSString) { return hit }
        guard !failed.contains(key) else { return nil }
        do {
            let image = try await limiter.run { try await source.analysisImage(for: item, maxPixel: 256) }
            cache.setObject(image, forKey: key as NSString)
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
