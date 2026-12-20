import SwiftUI
import WipeCore

struct SettingsView: View {
    @Bindable var model: AppModel

    private var megabytes: Binding<Int> {
        Binding(
            get: { Int(model.settings.largeVideoBytes / 1_000_000) },
            set: { model.settings.largeVideoBytes = Int64(min(max(1, $0), 10_000_000)) * 1_000_000 })
    }

    var body: some View {
        Form {
            LabeledContent("Папка архива") {
                HStack {
                    Text(model.settings.archiveRoot?.path ?? "не выбрана")
                        .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    Button("Выбрать…") {
                        if let url = chooseArchiveFolder(startingAt: model.settings.archiveRoot) {
                            model.settings.archiveRoot = url
                        }
                    }
                }
            }
            TextField("Порог „большое видео“, МБ", value: megabytes, format: .number)
                .frame(maxWidth: 320)
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .padding()
    }
}
