import AppKit
import SwiftUI
import WipeCore

/// Журнал операций: что удалено, освобождено, ждёт очистки; копии на Mac.
struct JournalView: View {
    let model: AppModel
    @State private var search = ""
    @State private var sortOrder = [KeyPathComparator(\JournalEntry.date, order: .reverse)]

    private var rows: [JournalEntry] {
        let q = search.trimmingCharacters(in: .whitespaces)
        let filtered = q.isEmpty ? model.journalEntries : model.journalEntries.filter {
            $0.name.localizedCaseInsensitiveContains(q)
        }
        return filtered.sorted(using: sortOrder)
    }

    var body: some View {
        if model.journal == nil {
            ContentUnavailableView(RussianCopy.journalUnavailable, systemImage: "exclamationmark.triangle",
                                   description: Text(model.journalError ?? ""))
        } else {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 24) {
                    Text("Освобождено всего: \(RussianCopy.bytes(model.journalTotals?.freed ?? 0))")
                    Text("Ждёт очистки: \(RussianCopy.bytes(model.journalTotals?.pending ?? 0))")
                }
                .font(.headline)
                Table(rows, sortOrder: $sortOrder) {
                    TableColumn("Дата", value: \.date) { e in
                        Text(e.date.formatted(date: .abbreviated, time: .shortened))
                    }
                    TableColumn("Тип") { e in Text(JournalLabels.kind(e.kind)) }
                    TableColumn("Имя", value: \.name) { e in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(e.name).lineLimit(1)
                            if let note = e.note, !note.isEmpty {
                                Text(note).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }
                        .help(e.note ?? e.name)
                    }
                    TableColumn("Размер", value: \.bytes) { e in
                        Text(RussianCopy.bytes(e.bytes)).monospacedDigit()
                    }
                    TableColumn("Итог") { e in
                        Text(JournalLabels.outcome(e.outcome)).help(e.note ?? "")
                    }
                    TableColumn("Копия") { e in
                        if let path = e.copyPath {
                            Button("Показать в Finder") {
                                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                            }
                            .help(path)
                        }
                    }
                }
                .overlay {
                    if model.journalEntries.isEmpty {
                        ContentUnavailableView("Журнал пуст", systemImage: "list.bullet.clipboard")
                    }
                }
            }
            .padding(16)
            .searchable(text: $search, prompt: "Имя")
            .task { await model.refreshJournal() }
        }
    }
}
