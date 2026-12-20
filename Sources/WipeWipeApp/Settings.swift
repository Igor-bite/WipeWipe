import AppKit
import Foundation

/// Выбор папки архива через NSOpenPanel (только папки).
@MainActor
func chooseArchiveFolder(startingAt current: URL?) -> URL? {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = true
    panel.allowsMultipleSelection = false
    panel.prompt = "Выбрать"
    panel.message = "Папка для архива фото и файлов с iPhone"
    panel.directoryURL = current
    return panel.runModal() == .OK ? panel.url : nil
}
