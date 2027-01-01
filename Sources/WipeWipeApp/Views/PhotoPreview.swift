import ImageIO
import SwiftUI
import WipeCore

/// Крупный просмотр с листанием. Если на диске есть похожий файл, показывает его рядом.
struct PhotoPreviewSheet: View {
    let items: [PhotoItem]
    @Binding var current: PhotoKey?
    let loader: ThumbnailLoader
    let source: (any PhotoSource)?
    var similarFile: (PhotoKey) -> URL? = { _ in nil }
    /// Отметка «Выбрано» под фото; nil — не показывать.
    var selected: ((PhotoKey) -> Binding<Bool>)?

    private var index: Int? { items.firstIndex { $0.key == current } }

    var body: some View {
        VStack(spacing: 12) {
            if let index {
                let item = items[index]
                HStack(spacing: 12) {
                    PreviewPane(title: similarFile(item.key) == nil ? nil : "На iPhone", id: item.key.description) {
                        guard let source else { throw DeviceError.disconnected }
                        return try await loader.preview(item, from: source)
                    }
                    if let file = similarFile(item.key) {
                        PreviewPane(title: "На диске", id: file.path) { try await diskPreview(file) }
                    }
                }
                .frame(minWidth: 720, idealWidth: 960, maxWidth: .infinity, minHeight: 420, idealHeight: 680, maxHeight: .infinity)
                footer(item, index)
            }
        }
        .padding(16)
        .background {
            // Пробел закрывает просмотр так же, как открывает.
            Button("") { current = nil }.keyboardShortcut(.space, modifiers: []).opacity(0).accessibilityHidden(true)
        }
    }

    private func footer(_ item: PhotoItem, _ index: Int) -> some View {
        HStack(spacing: 10) {
            Button { current = items[index - 1].key } label: { Image(systemName: "chevron.left") }
                .keyboardShortcut(.leftArrow, modifiers: [])
                .disabled(index == 0)
                .accessibilityLabel("Предыдущее")
            Button { current = items[index + 1].key } label: { Image(systemName: "chevron.right") }
                .keyboardShortcut(.rightArrow, modifiers: [])
                .disabled(index + 1 == items.count)
                .accessibilityLabel("Следующее")
            Text("\(index + 1) из \(items.count)").monospacedDigit().foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.key.name).fontWeight(.medium).truncationMode(.middle)
                (Text("\(RussianCopy.bytes(item.key.size)) · \(item.pixelWidth)×\(item.pixelHeight) · ")
                    + Text(item.key.created, format: .dateTime.day().month().year().hour().minute()))
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if let file = similarFile(item.key) {
                Button("Копия в Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                    .help(file.path)
                    .fixedSize()
            }
            if let selected { Toggle("Выбрано", isOn: selected(item.key)).toggleStyle(.checkbox).fixedSize() }
            Button("Закрыть") { current = nil }.keyboardShortcut(.cancelAction)
        }
        .lineLimit(1)
    }

    @concurrent
    private func diskPreview(_ url: URL) async throws -> CGImage {
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2048,
        ] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options)
        else { throw CocoaError(.fileReadCorruptFile, userInfo: [NSURLErrorKey: url]) }
        return image
    }
}

private struct PreviewPane: View {
    let title: String?
    let id: String
    let load: () async throws -> CGImage

    @State private var image: CGImage?
    @State private var error: String?

    var body: some View {
        VStack(spacing: 6) {
            if let title { Text(title).font(.callout.weight(.semibold)).foregroundStyle(.secondary) }
            ZStack {
                if let image {
                    Image(decorative: image, scale: 1).resizable().scaledToFit()
                } else if let error {
                    ContentUnavailableView("Не удалось загрузить", systemImage: "photo.badge.exclamationmark", description: Text(error))
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task(id: id) {
            (image, error) = (nil, nil)
            do {
                let loaded = try await load()
                if !Task.isCancelled { image = loaded }
            } catch is CancellationError {
            } catch {
                if !Task.isCancelled { self.error = RussianCopy.operationError(error) }
            }
        }
    }
}
