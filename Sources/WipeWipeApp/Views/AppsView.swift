import AppKit
import SwiftUI
import WipeCore

/// Снимок набора к удалению на момент нажатия «Удалить…»: лист и удаление работают только с ним.
struct AppDeletionRequest: Identifiable {
    let id = UUID()
    let apps: [AppInfo]
}

/// Приложения iPhone: размеры, метки, иконки, выбор и удаление.
struct AppsView: View {
    let model: AppModel

    @State private var selection: Set<AppInfo.ID> = []
    @State private var sortOrder = [KeyPathComparator(\AppInfo.totalBytes, order: .reverse)]
    @State private var deletion: AppDeletionRequest?
    @State private var labels: [String: Set<AppLabel>] = [:]

    private var busy: Bool { model.appOperation != nil }
    private var sortedApps: [AppInfo] { model.apps.sorted(using: sortOrder) }
    private var chosen: [AppInfo] { sortedApps.filter { selection.contains($0.id) } }

    var body: some View {
        content
            .navigationTitle("Приложения")
            .toolbar { toolbar }
            .safeAreaInset(edge: .bottom) { footer }
            .task(id: model.deviceInfo?.udid) { await model.loadAppsIfNeeded() }
            .onChange(of: model.apps, initial: true) {
                labels = Dictionary(uniqueKeysWithValues: model.apps.map { ($0.bundleID, AppLabels.labels(for: $0, among: model.apps)) })
                selection.formIntersection(Set(model.apps.map(\.id)))
            }
            .sheet(item: $deletion) { request in
                DeletionSheet(
                    title: RussianCopy.deleteApps(count: request.apps.count, bytes: request.apps.reduce(0) { $0 + $1.totalBytes }),
                    warning: nil, keepCopy: nil, confirmDisabledReason: nil,
                    onConfirm: { model.uninstallApps(request.apps) })
            }
            .alert(
                model.appOperationResult?.title ?? "",
                isPresented: Binding(
                    get: { model.appOperationResult != nil },
                    set: { if !$0 { model.appOperationResult = nil } }),
                presenting: model.appOperationResult
            ) { _ in
                Button("OK") { model.appOperationResult = nil }
            } message: { result in
                Text(result.message)
            }
    }

    @ViewBuilder private var content: some View {
        if model.apps.isEmpty && model.appsLoading {
            ProgressView("Читаю список приложений…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let error = model.appsError, model.apps.isEmpty {
            ContentUnavailableView {
                Label("Приложения не прочитаны", systemImage: "exclamationmark.triangle")
            } description: {
                Text(error)
            } actions: {
                Button("Повторить") { Task { await model.loadApps() } }
            }
        } else if model.apps.isEmpty && model.appsUDID != nil {
            ContentUnavailableView("На iPhone нет пользовательских приложений", systemImage: "square.grid.2x2")
        } else {
            table
        }
    }

    private var table: some View {
        Table(sortedApps, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("") { app in
                AppIconView(model: model, bundleID: app.bundleID)
            }
            .width(32)
            TableColumn("Название", value: \.name) { app in
                Text(app.name).lineLimit(1)
            }
            TableColumn("Версия", value: \.version) { app in
                Text(app.version).foregroundStyle(.secondary)
            }
            .width(min: 50, ideal: 70)
            TableColumn("Приложение", value: \.staticBytes) { app in
                Text(RussianCopy.bytes(app.staticBytes)).monospacedDigit()
            }
            .width(min: 70, ideal: 90)
            TableColumn("Данные", value: \.dynamicBytes) { app in
                Text(RussianCopy.bytes(app.dynamicBytes)).monospacedDigit()
            }
            .width(min: 70, ideal: 90)
            TableColumn("Всего", value: \.totalBytes) { app in
                Text(RussianCopy.bytes(app.totalBytes)).monospacedDigit().fontWeight(.medium)
            }
            .width(min: 70, ideal: 90)
            TableColumn("Метки") { app in
                HStack(spacing: 4) {
                    ForEach(Self.order(labels[app.bundleID] ?? []), id: \.self) { LabelBadge(label: $0) }
                }
            }
            .width(min: 120, ideal: 200)
        }
    }

    private static func order(_ set: Set<AppLabel>) -> [AppLabel] {
        [AppLabel.heavy, .bloated, .hasFiles].filter(set.contains)
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem {
            Button { Task { await model.loadApps() } } label: {
                Label("Обновить", systemImage: "arrow.clockwise")
            }
            .disabled(model.appsLoading || busy)
            .help("Перечитать список приложений")
        }
        ToolbarItem {
            Button {
                deletion = AppDeletionRequest(apps: chosen)
            } label: {
                Label("Удалить…", systemImage: "trash")
            }
            .disabled(selection.isEmpty || busy || model.appOperationsUnavailableReason != nil)
            .help(model.appOperationsUnavailableReason ?? "Удалить выбранные приложения с iPhone")
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if let op = model.appOperation {
                ProgressView().controlSize(.small)
                Text("\(op)…")
                Button("Отменить") { model.cancelAppOperation() }
            } else if model.appsLoading {
                ProgressView().controlSize(.small)
                Text("Обновляю список…")
            }
            Spacer()
            if let reason = model.appOperationsUnavailableReason {
                Text(reason).foregroundStyle(.orange)
            }
            let picked = chosen
            if !picked.isEmpty {
                Text("Выбрано: \(picked.count), " + RussianCopy.bytes(picked.reduce(0) { $0 + $1.totalBytes }))
                    .fontWeight(.medium)
            }
            Text("\(model.apps.count) \(RussianCopy.plural(model.apps.count, "приложение", "приложения", "приложений")), "
                + RussianCopy.bytes(model.apps.reduce(0) { $0 + $1.totalBytes }))
                .foregroundStyle(.secondary)
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }
}

private struct LabelBadge: View {
    let label: AppLabel

    private var text: String {
        switch label {
        case .heavy: "тяжёлое"
        case .bloated: "разрослось"
        case .hasFiles: "есть файлы"
        }
    }

    private var color: Color {
        switch label {
        case .heavy: .orange
        case .bloated: .red
        case .hasFiles: .blue
        }
    }

    var body: some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
    }
}

/// Иконка 24×24; до загрузки или при сбое — системная заглушка.
private struct AppIconView: View {
    let model: AppModel
    let bundleID: String

    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                Image(systemName: "app.dashed").foregroundStyle(.secondary)
            }
        }
        .frame(width: 24, height: 24)
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .task(id: bundleID) {
            image = model.appIcons.cached(bundleID)
            guard image == nil, let udid = model.deviceInfo?.udid else { return }
            image = await model.appIcons.load(bundleID, udid: udid)
        }
    }
}
