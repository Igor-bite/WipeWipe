import Foundation

public enum RussianCopy {
    public static func plural(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
        let n = abs(n)
        if n % 10 == 1 && n % 100 != 11 { return one }
        if (2...4).contains(n % 10) && !(12...14).contains(n % 100) { return few }
        return many
    }

    /// Десятичные (1000) единицы как в Finder/iOS: "3,2 ГБ", "1 ГБ", "0 Б"; между числом и единицей U+00A0.
    public static func bytes(_ b: Int64) -> String {
        let units = ["Б", "КБ", "МБ", "ГБ", "ТБ"]
        let value = max(0, b)
        if value < 1000 { return "\(value)\u{A0}Б" }
        var unit = 0
        var divisor: Int64 = 1
        while unit < units.count - 1, value / divisor >= 1000 {
            divisor *= 1000
            unit += 1
        }
        var tenths = (value * 10 + divisor / 2) / divisor
        if tenths >= 10_000, unit < units.count - 1 {
            unit += 1
            tenths = (value * 10 + divisor * 1000 / 2) / (divisor * 1000)
        }
        let whole = tenths / 10, frac = tenths % 10
        let number = frac == 0 ? "\(whole)" : "\(whole),\(frac)"
        return "\(number)\u{A0}\(units[unit])"
    }

    public static func deletePhotos(count: Int, bytes b: Int64) -> String {
        "Удалить \(count) фото (\(bytes(b))) с iPhone"
    }

    public static func deleteApps(count: Int, bytes b: Int64) -> String {
        "Удалить \(count) \(plural(count, "приложение", "приложения", "приложений")), \(bytes(b)). Данные приложений пропадут"
    }

    public static func deleteFiles(count: Int, bytes b: Int64) -> String {
        "Удалить \(count) \(plural(count, "файл", "файла", "файлов")) (\(bytes(b)))"
    }

    public static func pendingRecentlyDeleted(bytes b: Int64) -> String {
        "Ждёт очистки „Недавно удалённых“: \(bytes(b))"
    }

    public static let recentlyDeletedHint = "iPhone → Фото → Альбомы → Недавно удалённые → Выбрать → Удалить все"
    public static let interruptedNote = "прервано: состояние неизвестно, проверьте устройство"
    public static let keepCopy = "Сохранить копию на Mac"
}
