import SwiftUI
import WipeCore

@main
struct WipeWipeApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        Window("WipeWipe", id: "main") {
            RootView(model: model)
                .frame(minWidth: 800, minHeight: 520)
                .task { model.start() }
        }
        Settings { SettingsView(model: model) }
    }
}

struct RootView: View {
    @Bindable var model: AppModel

    var body: some View {
        NavigationSplitView {
            SidebarView(selection: $model.selection, findings: model.analysis.findings)
        } detail: {
            detail
        }
        // Каталог (а за ним анализ) грузится, как только камера iPhone готова, на любом экране.
        .task(id: model.photosLoadTrigger) { await model.loadPhotosIfNeeded() }
        // Приложения нужны обзору (сегмент «Приложения», «Тяжёлые приложения») — тоже грузим сразу.
        .task(id: model.deviceInfo?.udid) { await model.loadAppsIfNeeded() }
        .toolbar {
            ToolbarItem(placement: .navigation) { deviceStatus }
            if let p = model.analysis.progress, p.total > 0 {
                ToolbarItem {
                    HStack(spacing: 6) {
                        ProgressView(value: Double(p.done), total: Double(p.total))
                            .progressViewStyle(.circular)
                            .controlSize(.small)
                        Text(RussianCopy.analysisProgress(done: p.done, total: p.total))
                            .monospacedDigit()
                    }
                    .help(model.analysis.lastError
                        ?? (model.analysis.skipped > 0
                            ? "Не удалось проанализировать: \(model.analysis.skipped) (повтор при следующем подключении)"
                            : "Анализ фото iPhone"))
                }
            } else if let error = model.analysis.lastError {
                ToolbarItem {
                    Label("Ошибка анализа", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .help(error)
                }
            }
            ToolbarItem {
                Button { model.refreshStorageInBackground() } label: {
                    Label("Обновить", systemImage: "arrow.clockwise")
                }
                .disabled(model.deviceInfo == nil)
            }
        }
    }

    @ViewBuilder private var deviceStatus: some View {
        if case .choose(let list) = model.session.state {
            Picker("iPhone", selection: Binding(
                get: { model.session.selectedUDID },
                set: { model.session.selectedUDID = $0; Task { await model.session.refreshNow() } })) {
                Text("Выберите iPhone").tag(String?.none)
                ForEach(list, id: \.udid) { Text($0.name).tag(String?.some($0.udid)) }
            }
        } else if let info = model.deviceInfo {
            Label(info.name, systemImage: "iphone")
        } else {
            Label(model.session.state.message ?? "", systemImage: "iphone.slash")
        }
    }

    @ViewBuilder private var detail: some View {
        if let message = model.session.state.message {
            ContentUnavailableView(message, systemImage: "iphone.slash")
        } else {
            switch model.selection ?? .overview {
            case .overview: OverviewView(model: model)
            case .photos(.all): PhotosView(model: model, filter: .all)
            case .photos(let filter):
                if let kind = filter.findingKind { FindingsView(model: model, filter: filter, kind: kind).id(filter) }
            case .apps: AppsView(model: model)
            case .journal:
                JournalView(model: model)
            }
        }
    }
}
