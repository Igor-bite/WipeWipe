import SwiftUI
import WipeCore

struct OverviewView: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let info = model.deviceInfo, let s = model.storage {
                Text("\(info.name) · \(RussianCopy.bytes(s.totalBytes)) · свободно \(RussianCopy.bytes(s.availableBytes))")
                    .font(.title2.bold())
                CapacityBar(total: s.totalBytes, free: s.availableBytes)
                    .frame(height: 22)
                HStack(spacing: 16) {
                    legend(color: .accentColor, "Занято: \(RussianCopy.bytes(s.totalBytes - s.availableBytes))")
                    legend(color: .secondary.opacity(0.25), "Свободно: \(RussianCopy.bytes(s.availableBytes))")
                }
                .font(.callout)
            } else if let info = model.deviceInfo {
                Text(info.name).font(.title2.bold())
                if model.storageError == nil { ProgressView("Читаю ёмкость…") }
            }
            if let e = model.storageError { Text(e).foregroundStyle(.red).font(.callout) }
            if let e = model.journalError { Text(e).foregroundStyle(.orange).font(.callout) }
            Spacer()
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func legend(color: Color, _ text: String) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 12, height: 12)
            Text(text)
        }
    }
}

/// Полоса «занято / свободно»; сегменты фото/приложений появятся позже.
struct CapacityBar: View {
    let total: Int64
    let free: Int64

    var body: some View {
        GeometryReader { geo in
            let usedFraction = total > 0 ? Double(max(0, total - free)) / Double(total) : 0
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 6).fill(.secondary.opacity(0.25))
                RoundedRectangle(cornerRadius: 6).fill(Color.accentColor)
                    .frame(width: geo.size.width * min(1, usedFraction))
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Занято \(RussianCopy.bytes(max(0, total - free))) из \(RussianCopy.bytes(total))")
    }
}
