import Foundation

public enum RussianCopy {
    public static func plural(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
        let n = abs(n)
        if n % 10 == 1 && n % 100 != 11 { return one }
        if (2...4).contains(n % 10) && !(12...14).contains(n % 100) { return few }
        return many
    }

    public static func bytes(_ b: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: b)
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
    public static let keepCopy = "Сохранить копию на Mac"
}
