import Foundation

public struct ReclaimableRow: Equatable, Sendable {
    public enum Target: Equatable, Sendable {
        case finding(FindingKind)
        case heavyApps
    }

    public let target: Target
    public let label: String
    public let bytes: Int64

    public init(target: Target, label: String, bytes: Int64) {
        self.target = target
        self.label = label
        self.bytes = bytes
    }
}

/// Названия видов находок — как в боковой панели.
public func findingKindLabel(_ kind: FindingKind) -> String {
    switch kind {
    case .duplicates: "Дубли"
    case .similar: "Похожие"
    case .blurry: "Размытые"
    case .screenshots: "Скриншоты"
    case .utility: "Служебные"
    case .largeVideos: "Большие видео"
    }
}

/// Строки «Можно освободить»: по виду находок (сумма `suggestedDeleteBytes`; для групп без keep это
/// весь размер членов) + «Тяжёлые приложения». Пустые суммы пропускаются.
public func makeReclaimable(findings: [FindingGroup], apps: [AppInfo]) -> [ReclaimableRow] {
    var rows: [ReclaimableRow] = []
    for kind in FindingKind.allCases {
        let bytes = findings.lazy.filter { $0.kind == kind }.reduce(Int64(0)) { $0 + $1.suggestedDeleteBytes }
        if bytes > 0 { rows.append(ReclaimableRow(target: .finding(kind), label: findingKindLabel(kind), bytes: bytes)) }
    }
    let heavy = apps.lazy.filter { AppLabels.labels(for: $0, among: apps).contains(.heavy) }
        .reduce(Int64(0)) { $0 + $1.totalBytes }
    if heavy > 0 { rows.append(ReclaimableRow(target: .heavyApps, label: "Тяжёлые приложения", bytes: heavy)) }
    return rows
}

public enum JournalLabels {
    public static func outcome(_ o: Outcome) -> String {
        switch o {
        case .deleting: "Удаляется"
        case .freed: "Освобождено"
        case .pendingRecentlyDeleted: "Ждёт очистки"
        case .exportedOnly: "Выгружено"
        case .failedVerification: "Не прошло сверку"
        case .failed: "Ошибка"
        }
    }

    public static func kind(_ k: ItemKind) -> String {
        switch k {
        case .photo: "Фото"
        case .app: "Приложение"
        case .appFile: "Файл"
        }
    }
}
