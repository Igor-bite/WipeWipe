import SwiftUI

struct SidebarView: View {
    @Binding var selection: SidebarItem?

    var body: some View {
        List(selection: $selection) {
            Label("Обзор", systemImage: "gauge.with.dots.needle.50percent").tag(SidebarItem.overview)
            Section("Фото") {
                ForEach(PhotoFilter.allCases, id: \.self) { filter in
                    Label(filter.title, systemImage: icon(filter)).tag(SidebarItem.photos(filter))
                }
            }
            Label("Приложения", systemImage: "square.grid.2x2").tag(SidebarItem.apps)
            Label("Журнал", systemImage: "list.bullet.clipboard").tag(SidebarItem.journal)
        }
        .navigationSplitViewColumnWidth(min: 180, ideal: 210)
    }

    private func icon(_ f: PhotoFilter) -> String {
        switch f {
        case .all: "photo.on.rectangle"
        case .duplicates: "square.on.square"
        case .similar: "photo.stack"
        case .blurry: "drop"
        case .screenshots: "camera.viewfinder"
        case .utility: "doc.text.image"
        case .largeVideos: "video"
        }
    }
}
