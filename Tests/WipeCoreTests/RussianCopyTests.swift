import Testing
@testable import WipeCore

struct RussianCopyTests {
    @Test func russianPlurals() {
        #expect(RussianCopy.plural(1, "приложение", "приложения", "приложений") == "приложение")
        #expect(RussianCopy.plural(3, "приложение", "приложения", "приложений") == "приложения")
        #expect(RussianCopy.plural(11, "приложение", "приложения", "приложений") == "приложений")
        #expect(RussianCopy.plural(21, "файл", "файла", "файлов") == "файл")
        #expect(RussianCopy.deleteApps(count: 2, bytes: 0).hasPrefix("Удалить 2 приложения, "))
        #expect(RussianCopy.deleteApps(count: 2, bytes: 0).hasSuffix(". Данные приложений пропадут"))
    }

    @Test(arguments: [
        (0, "файлов"), (1, "файл"), (2, "файла"), (5, "файлов"), (11, "файлов"), (12, "файлов"),
        (14, "файлов"), (21, "файл"), (22, "файла"), (25, "файлов"), (111, "файлов"),
    ])
    func pluralEdgeCases(n: Int, expected: String) {
        #expect(RussianCopy.plural(n, "файл", "файла", "файлов") == expected)
    }

    @Test func deletePhotosText() {
        let s = RussianCopy.deletePhotos(count: 3, bytes: 0)
        #expect(s.hasPrefix("Удалить 3 фото ("))
        #expect(s.hasSuffix(") с iPhone"))
    }

    @Test func deleteFilesText() {
        let s = RussianCopy.deleteFiles(count: 22, bytes: 0)
        #expect(s.hasPrefix("Удалить 22 файла ("))
        #expect(s.hasSuffix(")"))
    }

    @Test func pendingRecentlyDeletedText() {
        let s = RussianCopy.pendingRecentlyDeleted(bytes: 0)
        #expect(s.hasPrefix("Ждёт очистки „Недавно удалённых“: "))
        #expect(s.count > "Ждёт очистки „Недавно удалённых“: ".count)
    }

    @Test func staticTexts() {
        #expect(RussianCopy.keepCopy == "Сохранить копию на Mac")
        #expect(RussianCopy.recentlyDeletedHint == "iPhone → Фото → Альбомы → Недавно удалённые → Выбрать → Удалить все")
    }

    @Test(arguments: [
        (Int64(0), "0\u{A0}Б"), (999, "999\u{A0}Б"), (1_000, "1\u{A0}КБ"), (1_500, "1,5\u{A0}КБ"),
        (3_200_000_000, "3,2\u{A0}ГБ"), (1_000_000_000, "1\u{A0}ГБ"), (999_000_000, "999\u{A0}МБ"),
        (128_000_000_000, "128\u{A0}ГБ"), (2_500_000_000_000, "2,5\u{A0}ТБ"),
    ])
    func bytesExact(b: Int64, expected: String) {
        #expect(RussianCopy.bytes(b) == expected)
    }

    @Test func fullStrings() {
        let nb = "\u{A0}"
        #expect(RussianCopy.deletePhotos(count: 3, bytes: 3_200_000_000) == "Удалить 3 фото (3,2\(nb)ГБ) с iPhone")
        #expect(RussianCopy.deleteApps(count: 2, bytes: 1_500_000) == "Удалить 2 приложения, 1,5\(nb)МБ. Данные приложений пропадут")
        #expect(RussianCopy.deleteFiles(count: 5, bytes: 1_500) == "Удалить 5 файлов (1,5\(nb)КБ)")
        #expect(RussianCopy.pendingRecentlyDeleted(bytes: 40_000_000) == "Ждёт очистки „Недавно удалённых“: 40\(nb)МБ")
    }
}
