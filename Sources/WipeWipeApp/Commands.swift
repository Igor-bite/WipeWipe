import SwiftUI
import WipeCore

/// Действие текущего экрана для строки меню.
struct ScreenAction {
    let title: String
    let isEnabled: Bool
    let run: () -> Void
}

extension FocusedValues {
    /// Удаление на текущем экране (⌘⌫).
    @Entry var deleteAction: ScreenAction?
}

/// Строка меню: все команды видны здесь вместе со своими клавишами.
struct AppCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(after: .appInfo) { MenuItems(model: model, part: .app) }
        CommandGroup(replacing: .newItem) { MenuItems(model: model, part: .file) }
        CommandGroup(after: .pasteboard) { MenuItems(model: model, part: .edit) }
        CommandGroup(before: .sidebar) { MenuItems(model: model, part: .view) }
        CommandMenu("iPhone") { MenuItems(model: model, part: .phone) }
    }
}

/// Пункты одного меню; доступность каждого — по состоянию модели и открытого экрана.
private struct MenuItems: View {
    enum Part { case app, file, edit, view, phone }

    let model: AppModel
    let part: Part
    @FocusedValue(\.deleteAction) private var delete
    @Environment(\.openSettings) private var openSettings

    private var state: PhotosState { model.photosState }
    private var hasDevice: Bool { model.session.state.message == nil }
    /// Открыт экран «Фото → Все» без листов поверх него.
    private var onPhotos: Bool {
        hasDevice && model.selection == .photos(.all) && !model.photos.isEmpty && !model.hasSheet
    }

    var body: some View {
        switch part {
        case .app:
            if let updates = model.updates {
                Button("Проверить обновления…") {
                    openSettings()
                    Task { await updates.check(userInitiated: true) }
                }
                .disabled(updates.isWorking || updates.currentVersion == nil)
            }
        case .file: file
        case .edit: edit
        case .view: view
        case .phone: phone
        }
    }

    @ViewBuilder private var file: some View {
        Button("Куда скачивать…") { model.chooseDestination() }
            .keyboardShortcut("o")
            .disabled(model.isBusy || model.hasSheet)
        Button("Добавить папку для поиска дубликатов…") { model.addCheckFolder() }
            .keyboardShortcut("o", modifiers: [.command, .shift])
            .disabled(model.isBusy || model.hasSheet)
    }

    @ViewBuilder private var edit: some View {
        Button("Снять выделение") { state.clearSelection() }
            .keyboardShortcut("a", modifiers: [.command, .shift])
            .disabled(!onPhotos || state.selection.ids.isEmpty)
        Button("Инвертировать выделение") { state.invertSelection() }
            .keyboardShortcut("i", modifiers: [.command, .shift])
            .disabled(!onPhotos)
        Button("Выделить новые") { state.selectNew() }
            .keyboardShortcut("n", modifiers: [.command, .shift])
            .disabled(!onPhotos || state.totals[.new] == nil)
    }

    @ViewBuilder private var view: some View {
        screen("Обзор", .overview, "1")
        screen("Фото", .photos(.all), "2")
        screen("Приложения", .apps, "3")
        screen("Журнал", .journal, "4")
        Divider()
        Button("Крупнее") { model.zoomThumbnails(1) }
            .keyboardShortcut("+")
            .disabled(!onPhotos)
        Button("Мельче") { model.zoomThumbnails(-1) }
            .keyboardShortcut("-")
            .disabled(!onPhotos)
        Divider()
    }

    @ViewBuilder private var phone: some View {
        Button("Скачать выделенное") { model.downloadSelection() }
            .keyboardShortcut("e")
            .disabled(!onPhotos || state.selection.ids.isEmpty || model.isBusy || model.currentPhotoBackend == nil
                || model.exportDisabledReason != nil)
        Button(delete?.title ?? "Удалить…") { delete?.run() }
            .keyboardShortcut(.delete)
            .disabled(delete?.isEnabled != true)
        Divider()
        Button("Сверить с диском заново") { model.startCompare() }
            .disabled(!hasDevice || model.compareFolders.isEmpty || model.photos.isEmpty || model.isBusy)
        Button("Обновить данные iPhone") { model.refreshAll() }
            .keyboardShortcut("r")
            .disabled(model.deviceInfo == nil || model.isBusy)
        Button("Отменить операцию") { model.cancelCurrent() }
            .keyboardShortcut(".")
            .disabled(!model.isBusy && !model.compare.isRunning)
    }

    private func screen(_ title: String, _ item: SidebarItem, _ key: KeyEquivalent) -> some View {
        Button(title) { model.selection = item }
            .keyboardShortcut(key)
            .disabled(!hasDevice || model.hasSheet)
    }
}

extension AppModel {
    /// Поверх экрана «Фото» открыт просмотр или подтверждение.
    var hasSheet: Bool { photosState.preview != nil || photosState.deletion != nil }
}
