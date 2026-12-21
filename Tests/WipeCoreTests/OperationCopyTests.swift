import Foundation
import Testing
@testable import WipeCore

struct OperationCopyTests {
    @Test func findingsTexts() {
        #expect(RussianCopy.basketSummary(count: 3, bytes: 4_500_000) == "В подборке: 3 фото, 4,5\u{A0}МБ")
        #expect(RussianCopy.canFree(2_000_000_000) == "можно освободить 2\u{A0}ГБ")
        #expect(RussianCopy.analysisProgress(done: 12, total: 340) == "Анализ: 12 из 340")
    }

    @Test func deleteSummaryBasic() {
        let r = PipelineReport(deleted: ["a", "b"], failedVerification: ["c"])
        #expect(RussianCopy.deleteSummary(r) == "Удалено 2, не прошли сверку 1 — оставлены на iPhone")
    }

    @Test func deleteSummaryWithExportedAndFailed() {
        let r = PipelineReport(deleted: ["a"], exportedOnly: ["b"], failed: ["c", "d"])
        #expect(RussianCopy.deleteSummary(r)
            == "Удалено 1, не прошли сверку 0 — оставлены на iPhone; только выгружено 1; не удалось обработать 2 файла")
    }

    @Test func deleteFilesSummary() {
        let r = PipelineReport(deleted: ["a", "b"], failedVerification: ["c"], failed: ["d"])
        #expect(RussianCopy.deleteFilesSummary(r)
            == "Удалено 2 файла, не прошли сверку 1 — оставлены на iPhone; не удалось обработать 1 файл")
    }

    @Test func exportSummary() {
        #expect(RussianCopy.exportSummary(PipelineReport(exportedOnly: ["a"])) == "Выгружено 1 файл на Mac")
        #expect(RussianCopy.exportSummary(PipelineReport(exportedOnly: ["a", "b", "c", "d", "e"], failedVerification: ["f"], failed: ["g", "h"]))
            == "Выгружено 5 файлов на Mac; не прошли сверку 1; не удалось скопировать 2 файла")
    }

    @Test func insufficientSpaceText() {
        #expect(RussianCopy.operationError(PipelineError.insufficientSpace(needed: 2_000_000_000, available: 1_500_000_000))
            == "Недостаточно места в архиве: нужно 2\u{A0}ГБ, доступно 1,5\u{A0}ГБ")
        #expect(RussianCopy.operationError(PhotoOperationError.noArchiveRoot) == "Выберите папку архива в настройках")
    }

    @Test func cancellationAndDeviceErrorTexts() {
        #expect(RussianCopy.operationError(CancellationError()) == "Операция отменена")
        #expect(RussianCopy.operationError(DeviceError.disconnected) == "iPhone отключён")
        #expect(RussianCopy.operationError(DeviceError.locked) == "Разблокируйте iPhone")
        #expect(RussianCopy.operationError(DeviceError.service("таймаут")) == "Ошибка iPhone: таймаут")
    }

    @Test func photoDeletionWarnings() {
        #expect(RussianCopy.photoDeletionWarning(.recentlyDeleted)
            == "Фото попадут в „Недавно удалённые“ на iPhone. Место освободится после очистки альбома.")
        #expect(RussianCopy.photoDeletionWarning(.permanent) == "Удаление безвозвратно.")
    }

    @Test func confirmDisabledReason() {
        let root = URL(filePath: "/archive")
        #expect(RussianCopy.confirmDisabledReason(keepCopy: true, archiveRoot: nil) == "Выберите папку архива в настройках")
        #expect(RussianCopy.confirmDisabledReason(keepCopy: false, archiveRoot: nil) == nil)
        #expect(RussianCopy.confirmDisabledReason(keepCopy: true, archiveRoot: root) == nil)
        #expect(RussianCopy.journalUnavailable == "Журнал недоступен")
    }

    @Test func photosTotal() {
        #expect(RussianCopy.photosTotal(count: 3, bytes: 1_200_000) == "3 фото, 1,2\u{A0}МБ")
    }

    @Test func attachmentsNotPlacedText() {
        #expect(RussianCopy.attachmentsNotPlaced(at: URL(filePath: "/A/Фото/_спутники/1"))
            == "Спутники AAE/XMP не разложены рядом с копиями — они в /A/Фото/_спутники/1")
    }

    @Test func interruptedOperationMentionsUnplacedAttachments() {
        let e = PhotoOperationInterrupted(underlying: DeviceError.disconnected, unplacedAttachments: URL(filePath: "/A/x"))
        #expect(RussianCopy.operationError(e)
            == "iPhone отключён\nСпутники AAE/XMP не разложены рядом с копиями — они в /A/x")
    }

    @Test func appUninstallSummary() {
        let r = AppUninstallReport(deleted: ["a"], failed: [AppUninstallFailure(bundleID: "b", message: "x")])
        #expect(RussianCopy.uninstallSummary(r) == "Удалено 1 приложение, не удалось 1")
        let many = AppUninstallReport(deleted: ["a", "b", "c", "d", "e"], failed: [])
        #expect(RussianCopy.uninstallSummary(many) == "Удалено 5 приложений, не удалось 0")
        var cancelled = AppUninstallReport(deleted: ["a", "b"], failed: [])
        cancelled.cancelled = true
        #expect(RussianCopy.uninstallSummary(cancelled) == "Удалено 2 приложения, не удалось 0; операция отменена")
    }

    // Финальное ревью (M4): удаление приложений и файлов привязано к iPhone, для которого его подтвердили.
    @Test func deviceChangedReason() {
        #expect(RussianCopy.deviceChangedReason(confirmedUDID: "A", currentUDID: "A") == nil)
        #expect(RussianCopy.deviceChangedReason(confirmedUDID: "A", currentUDID: "B")
            == "Подключён другой iPhone — удаление отменено")
        #expect(RussianCopy.deviceChangedReason(confirmedUDID: "A", currentUDID: nil) == "iPhone не готов")
    }
}
