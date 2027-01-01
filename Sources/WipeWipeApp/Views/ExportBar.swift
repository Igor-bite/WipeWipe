import SwiftUI
import WipeCore

/// Куда скачивать, где искать дубликаты и чем закончилась сверка.
struct ExportBar: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.settings.archiveRoot == nil && model.settings.checkFolders.isEmpty {
                invitation
            } else {
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
                    GridRow {
                        Text("Куда").foregroundStyle(.secondary).gridColumnAlignment(.trailing)
                        destination
                    }
                    GridRow {
                        Text("Дубликаты в").foregroundStyle(.secondary)
                        checks
                    }
                }
                status
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.bar)
        .disabled(model.isBusy)
    }

    private var invitation: some View {
        HStack(spacing: 12) {
            Image(systemName: "externaldrive.badge.plus").font(.title2).foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text("Выберите, куда скачивать").fontWeight(.semibold)
                Text("Папка на SSD, сетевом диске или этом Mac. WipeWipe сверит её с iPhone и выделит только новые фото.")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Выбрать папку…") { model.chooseDestination() }
                .buttonStyle(.borderedProminent)
        }
        .font(.callout)
    }

    private var destination: some View {
        HStack(spacing: 8) {
            Button { model.chooseDestination() } label: {
                Label(model.destination?.title ?? "Выбрать папку…", systemImage: "externaldrive")
            }
            .help((model.settings.archiveRoot?.path).map { "\($0)\nИзменить: ⌘O" } ?? "Изменить: ⌘O")
            if let problem = model.destination?.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            } else if let free = model.destination?.freeBytes {
                Text("свободно \(RussianCopy.bytes(free))").foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
    }

    private var checks: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    if model.settings.checkDestination, let destination = model.destination {
                        FolderChip(folder: destination) { model.settings.checkDestination = false }
                    }
                    ForEach(model.extraCheckFolders, id: \.ref) { folder in
                        FolderChip(folder: folder) { model.settings.checkFolders.removeAll { $0 == folder.ref } }
                    }
                    if model.compareFolders.isEmpty {
                        Text("нигде — новые фото не выделяются").foregroundStyle(.secondary)
                    }
                }
            }
            .scrollIndicators(.never)
            .fixedSize(horizontal: false, vertical: true)
            .layoutPriority(-1)
            Menu {
                Button("Добавить папку…") { model.addCheckFolder() }
                if !model.settings.checkDestination, model.destination != nil {
                    Button("Искать и в папке назначения") { model.settings.checkDestination = true }
                }
            } label: {
                Image(systemName: "plus")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Добавить папку, где искать дубликаты")
            .accessibilityLabel("Добавить папку, где искать дубликаты")
            Spacer(minLength: 8)
            Toggle("Искать и похожие внешне", isOn: $model.settings.visualCheck)
                .toggleStyle(.checkbox)
                .fixedSize()
                .help("Найдёт пережатые и переименованные копии: сравнивает уменьшенные изображения. "
                    + "Первый раз на большой папке — долго. Похожие только отмечаются, решаете вы.")
        }
    }

    // MARK: Итог сверки

    @ViewBuilder private var status: some View {
        switch model.compare.phase {
        case .idle:
            EmptyView()
        case .scanning(let files):
            running(files == 0 ? "Просматриваю папки…" : "Просматриваю папки: \(files) \(RussianCopy.plural(files, "файл", "файла", "файлов"))", nil)
        case .comparing(let done, let total):
            running(total == 0 ? "Сверяю с диском…" : "Сверяю с диском: \(done) из \(total)", (done, total))
        case .visual(let done, let total):
            running("Ищу похожие внешне: \(done) из \(total)", (done, total))
        case .finished:
            if let note = model.compare.note {
                Label("Сверка закончена: \(note)", systemImage: "info.circle").foregroundStyle(.secondary)
            }
        case .failed(let message):
            HStack {
                Label("Сверка прервана: \(message)", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Button("Повторить") { model.startCompare() }.controlSize(.small)
            }
        case .foldersUnavailable(let reasons):
            HStack {
                Label(reasons.joined(separator: "; ") + ". Сверка не начата", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                if reasons.count < model.compareFolders.count {
                    Button("Сверить без \(reasons.count == 1 ? "неё" : "них")") { model.startCompare(withoutMissing: true) }
                        .controlSize(.small)
                        .help("Фото, которые есть только в недоступной папке, будут выглядеть новыми")
                }
            }
        }
    }

    private func running(_ text: String, _ progress: (done: Int, total: Int)?) -> some View {
        HStack(spacing: 8) {
            if let progress, progress.total > 0 {
                ProgressView(value: Double(progress.done), total: Double(progress.total)).frame(width: 160)
            } else {
                ProgressView().controlSize(.small)
            }
            Text(text).monospacedDigit().foregroundStyle(.secondary)
        }
    }
}

private struct FolderChip: View {
    let folder: FolderStatus
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            if folder.available { Image(systemName: "folder") }
            else { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
            Text(folder.title).lineLimit(1)
            Button(action: onRemove) { Image(systemName: "xmark").font(.caption2.bold()) }
                .buttonStyle(.borderless)
                .help("Не искать здесь")
                .accessibilityLabel("Не искать в \(folder.title)")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(.quaternary, in: Capsule())
        .help(folder.problem ?? folder.url.path)
    }
}

extension AppModel {
    func chooseDestination() {
        guard !isBusy, let url = chooseFolder(
            startingAt: settings.archiveRoot, message: "Куда скачивать фото и файлы с iPhone") else { return }
        settings.archiveRoot = url
    }

    func addCheckFolder() {
        guard !isBusy, let url = chooseFolder(startingAt: nil, message: "Где искать уже скачанные фото") else { return }
        if url.path == settings.archiveRoot?.path {
            settings.checkDestination = true
        } else if !settings.checkFolders.contains(where: { $0.path == url.path }) {
            settings.checkFolders.append(FolderRef(url))
        }
    }

    /// `step` > 0 — крупнее.
    func zoomThumbnails(_ step: Double) {
        let range = AppSettings.thumbnailSizes
        settings.thumbnailSize = min(range.upperBound, max(range.lowerBound, settings.thumbnailSize + step * 25))
    }
}
