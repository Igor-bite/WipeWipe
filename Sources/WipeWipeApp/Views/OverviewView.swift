import SwiftUI
import WipeCore

struct OverviewView: View {
    let model: AppModel

    private struct Segment: Identifiable {
        let id: String
        let title: String
        let color: Color
        /// nil — сумма ещё считается.
        let bytes: Int64?
    }

    private func segments(_ s: StorageInfo) -> [Segment] {
        let b = makeBreakdown(
            storage: s, photoBytes: model.photoBytes ?? 0, appBytes: model.appBytes ?? 0,
            pending: model.journalTotals?.pending ?? 0)
        let known = model.photoBytes != nil && model.appBytes != nil
        return [
            Segment(id: "photos", title: "Фото", color: .blue, bytes: model.photoBytes == nil ? nil : b.photos),
            Segment(id: "apps", title: "Приложения", color: .orange, bytes: model.appBytes == nil ? nil : b.apps),
            Segment(id: "other", title: "Прочее", color: .gray, bytes: known ? b.other : nil),
            Segment(id: "free", title: "Свободно", color: .secondary.opacity(0.25), bytes: b.free),
        ]
    }

    private var reclaimable: [ReclaimableRow] {
        makeReclaimable(findings: model.analysis.findings, apps: model.apps)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let info = model.deviceInfo, let s = model.storage {
                    Text("\(info.name) · \(RussianCopy.bytes(s.totalBytes)) · свободно \(RussianCopy.bytes(s.availableBytes))")
                        .font(.title2.bold())
                    let segs = segments(s)
                    StackedBar(total: s.totalBytes, segments: segs.map { ($0.color, $0.bytes ?? 0) })
                        .frame(height: 22)
                        .accessibilityLabel(segs.map { "\($0.title): \($0.bytes.map(RussianCopy.bytes) ?? "считаю")" }.joined(separator: ", "))
                    HStack(spacing: 16) {
                        ForEach(segs) { seg in
                            legend(color: seg.color, "\(seg.title): \(seg.bytes.map(RussianCopy.bytes) ?? "…считаю")")
                        }
                    }
                    .font(.callout)
                } else if let info = model.deviceInfo {
                    Text(info.name).font(.title2.bold())
                    if model.storageError == nil { ProgressView("Читаю ёмкость…") }
                }
                if let e = model.storageError { Text(e).foregroundStyle(.red).font(.callout) }
                if let e = model.journalError { Text(e).foregroundStyle(.orange).font(.callout) }
                newPhotosCard
                reclaimableBlock
                pendingBlock
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .task { await model.refreshJournal() }
    }

    /// Главное действие: сколько новых фото можно скачать или с чего начать.
    private var newPhotosCard: some View {
        Button {
            if model.photosState.isCompared { model.photosState.filter = .new }
            model.selection = .photos(.all)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "square.and.arrow.down.on.square").font(.title2).foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    let (title, detail) = newPhotosText
                    Text(title).font(.headline)
                    Text(detail).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }
            .padding(12)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: 520)
    }

    private var newPhotosText: (String, String) {
        let place = model.compareFolders.map(\.title).joined(separator: ", ")
        switch model.compare.phase {
        case .finished:
            guard let new = model.photosState.totals[.new] else { return ("Новых фото нет", "Всё уже есть: \(place)") }
            return ("Новых фото: \(new.count) · \(RussianCopy.bytes(new.bytes))", "Ещё не скачаны: \(place)")
        case .scanning, .comparing, .visual:
            return ("Ищу новые фото…", "Сверяю с диском: \(place)")
        case .foldersUnavailable(let reasons):
            return ("Новые фото не проверены", reasons.joined(separator: "; "))
        case .failed(let message):
            return ("Новые фото не проверены", message)
        case .idle:
            return model.compareFolders.isEmpty
                ? ("Скачать фото без дубликатов", "Выберите папку — WipeWipe найдёт фото, которых в ней ещё нет")
                : ("Скачать фото", "Жду каталог фото iPhone")
        }
    }

    @ViewBuilder private var reclaimableBlock: some View {
        let rows = reclaimable
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Можно освободить").font(.headline)
                ForEach(rows, id: \.label) { row in
                    Button { model.selection = destination(row.target) } label: {
                        HStack {
                            Text(row.label)
                            Spacer()
                            Text(RussianCopy.bytes(row.bytes)).monospacedDigit().foregroundStyle(.secondary)
                            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Divider()
                }
            }
            .frame(maxWidth: 520)
        }
    }

    @ViewBuilder private var pendingBlock: some View {
        if model.journal != nil, let pending = model.journalTotals?.pending, pending > 0 {
            VStack(alignment: .leading, spacing: 6) {
                Text(RussianCopy.pendingRecentlyDeleted(bytes: pending)).font(.headline)
                Text(RussianCopy.recentlyDeletedHint).font(.callout).foregroundStyle(.secondary)
                Button("Я очистил альбом") { model.markRecentlyDeletedCleared() }
            }
        }
    }

    private func destination(_ target: ReclaimableRow.Target) -> SidebarItem {
        switch target {
        case .heavyApps: .apps
        case .finding(let kind):
            .photos(PhotoFilter.allCases.first { $0.findingKind == kind } ?? .all)
        }
    }

    private func legend(color: Color, _ text: String) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 12, height: 12)
            Text(text)
        }
    }
}

/// Полоса из сегментов по долям ёмкости; сумма сегментов, превышающая ёмкость, ужимается.
struct StackedBar: View {
    let total: Int64
    let segments: [(Color, Int64)]

    var body: some View {
        GeometryReader { geo in
            let sum = max(total, segments.reduce(0) { $0 + $1.1 })
            HStack(spacing: 0) {
                ForEach(Array(segments.enumerated()), id: \.offset) { _, seg in
                    Rectangle().fill(seg.0)
                        .frame(width: sum > 0 ? geo.size.width * Double(seg.1) / Double(sum) : 0)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .background(RoundedRectangle(cornerRadius: 6).fill(.secondary.opacity(0.15)))
        }
        .accessibilityElement()
    }
}
