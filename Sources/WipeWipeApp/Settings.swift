import AppKit
import Foundation

/// Выбор папки через NSOpenPanel.
@MainActor
func chooseFolder(startingAt current: URL?, message: String) -> URL? {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = true
    panel.allowsMultipleSelection = false
    panel.prompt = "Выбрать"
    panel.message = message
    panel.directoryURL = current
    return panel.runModal() == .OK ? panel.url : nil
}
