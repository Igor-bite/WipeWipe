import Foundation
import Testing
@testable import WipeCore

struct ReclaimableTests {
    private func group(_ kind: FindingKind, _ bytes: Int64, _ id: String) -> FindingGroup {
        let key = PhotoKey(name: id, size: bytes, created: Date(timeIntervalSince1970: 1_700_000_000))
        return FindingGroup(id: id, kind: kind, members: [key], keep: nil, suggestedDeleteBytes: bytes)
    }

    @Test func sumsPerKindInFixedOrderAndSkipsEmpty() {
        let rows = makeReclaimable(
            findings: [group(.similar, 30, "s1"), group(.duplicates, 10, "d1"), group(.duplicates, 5, "d2"),
                       group(.largeVideos, 0, "v")],
            apps: [])
        #expect(rows.map(\.target) == [.finding(.duplicates), .finding(.similar)])
        #expect(rows.map(\.label) == ["Дубли", "Похожие"])
        #expect(rows.map(\.bytes) == [15, 30])
    }

    @Test func labelsForAllKinds() {
        let groups = FindingKind.allCases.map { group($0, 1, $0.rawValue) }
        #expect(makeReclaimable(findings: groups, apps: []).map(\.label)
            == ["Дубли", "Похожие", "Размытые", "Скриншоты", "Служебные", "Большие видео"])
    }

    @Test func heavyAppsRowSumsOnlyHeavy() {
        let big = AppInfo.fixture("big", s: 600_000_000, d: 600_000_000)
        let small = AppInfo.fixture("small", s: 0, d: 0)
        let rows = makeReclaimable(findings: [], apps: [big, small])
        #expect(rows == [ReclaimableRow(target: .heavyApps, label: "Тяжёлые приложения", bytes: 1_200_000_000)])
    }

    @Test func nothingToReclaimIsEmpty() {
        #expect(makeReclaimable(findings: [], apps: []).isEmpty)
    }
}

struct JournalLabelsTests {
    @Test func outcomeLabels() {
        #expect(JournalLabels.outcome(.deleting) == "Удаляется")
        #expect(JournalLabels.outcome(.freed) == "Освобождено")
        #expect(JournalLabels.outcome(.pendingRecentlyDeleted) == "Ждёт очистки")
        #expect(JournalLabels.outcome(.exportedOnly) == "Выгружено")
        #expect(JournalLabels.outcome(.failedVerification) == "Не прошло сверку")
        #expect(JournalLabels.outcome(.failed) == "Ошибка")
    }

    @Test func kindLabels() {
        #expect(JournalLabels.kind(.photo) == "Фото")
        #expect(JournalLabels.kind(.app) == "Приложение")
        #expect(JournalLabels.kind(.appFile) == "Файл")
    }
}
