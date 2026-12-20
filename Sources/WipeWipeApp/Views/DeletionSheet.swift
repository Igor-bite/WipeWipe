import SwiftUI
import WipeCore

/// Подтверждение удаления со сводкой «что и сколько»; общий для фото и файлов приложений.
struct DeletionSheet: View {
    let title: String
    let warning: String?
    /// nil — без галочки (приложения).
    let keepCopy: Binding<Bool>?
    let confirmDisabledReason: String?
    let onConfirm: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title)
                .font(.title3.bold())
                .fixedSize(horizontal: false, vertical: true)
            if let warning {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let keepCopy {
                Toggle(RussianCopy.keepCopy, isOn: keepCopy)
            }
            if let confirmDisabledReason {
                Text(confirmDisabledReason)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Отмена", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Удалить", role: .destructive) {
                    onConfirm()
                    dismiss()
                }
                .disabled(confirmDisabledReason != nil)
                .help(confirmDisabledReason ?? "")
            }
        }
        .padding(24)
        .frame(width: 440)
    }
}
