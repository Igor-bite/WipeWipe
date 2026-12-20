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
            SidebarView(selection: $model.selection)
        } detail: {
            detail
        }
        .toolbar {
            ToolbarItem(placement: .navigation) { deviceStatus }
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
            case .photos, .apps, .journal:
                ContentUnavailableView("Скоро", systemImage: "hourglass",
                                       description: Text("Раздел появится в одной из следующих версий"))
            }
        }
    }
}
