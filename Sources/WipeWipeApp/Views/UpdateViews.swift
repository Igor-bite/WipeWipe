import AppKit
import AppUpdate
import SwiftUI

/// Полоса над экраном: вышла новая версия.
struct UpdateBanner: View {
    let updates: UpdateModel
    @State private var showsNotes = false

    var body: some View {
        if updates.showsBanner, let offer = updates.offer {
            HStack(spacing: 10) {
                Image(systemName: "arrow.down.circle.fill").foregroundStyle(.tint)
                Text(updates.statusText).fontWeight(.medium).monospacedDigit()
                if case .ready = updates.state, let block = updates.block {
                    Text(block.text).foregroundStyle(.secondary)
                }
                Spacer()
                if let notes = offer.release.notes, !notes.isEmpty {
                    Button("Что нового") { showsNotes = true }
                        .popover(isPresented: $showsNotes) {
                            ScrollView { UpdateNotes(markdown: notes).padding(16) }.frame(width: 420, height: 300)
                        }
                }
                UpdateButton(updates: updates)
                Button { updates.dismiss() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .disabled(updates.isWorking)
                    .help("Не напоминать об этой версии")
                    .accessibilityLabel("Не напоминать об этой версии")
            }
            .font(.callout)
            .lineLimit(1)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.bar)
            .overlay(alignment: .bottom) { Divider() }
        }
    }
}

/// «Обновить» или, если заменить приложение на месте нельзя, переход к релизу.
private struct UpdateButton: View {
    let updates: UpdateModel

    var body: some View {
        if let block = updates.block, block != .appIsBusy {
            Button("Открыть релиз") { updates.offer.map { _ = NSWorkspace.shared.open($0.release.pageURL) } }
                .help(block.text)
        } else {
            Button("Обновить") { Task { await updates.update() } }
                .buttonStyle(.borderedProminent)
                .disabled(updates.isWorking)
                .help("Скачает, проверит подпись и перезапустит WipeWipe")
        }
    }
}

private struct UpdateNotes: View {
    let markdown: String

    var body: some View {
        Text((try? AttributedString(
            markdown: markdown, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(markdown))
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Раздел «Обновления» в настройках.
struct UpdateSettings: View {
    @Bindable var updates: UpdateModel

    var body: some View {
        Section("Обновления") {
            LabeledContent("Версия \(updates.currentVersion?.description ?? "для разработки")") {
                HStack {
                    Text(updates.statusText).foregroundStyle(.secondary)
                    if updates.offer != nil { UpdateButton(updates: updates) }
                    else {
                        Button("Проверить") { Task { await updates.check(userInitiated: true) } }
                            .disabled(updates.isWorking || updates.currentVersion == nil)
                    }
                }
            }
            if updates.offer != nil, let block = updates.block { Text(block.text).foregroundStyle(.secondary) }
            Toggle(isOn: $updates.autoCheck) {
                Text("Проверять раз в сутки")
                Text("Запрос уходит на github.com и содержит только номер версии WipeWipe. Других обращений в сеть у приложения нет.")
            }
        }
    }
}
