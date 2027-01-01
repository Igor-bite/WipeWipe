import Foundation

/// Тексты операций выгрузки/удаления (сводки, предупреждения, причины недоступности).
extension RussianCopy {
    public static let journalUnavailable = "Журнал недоступен"
    public static let chooseArchiveFolder = "Выберите папку, куда скачивать"

    /// «Удалено N, не прошли сверку M — оставлены на iPhone» (+ выгруженные без удаления и сбои, если есть).
    public static func deleteSummary(_ r: PipelineReport) -> String {
        deleteSummary(r, deleted: "\(r.deleted.count)")
    }

    /// То же, но «Удалено N файлов».
    public static func deleteFilesSummary(_ r: PipelineReport) -> String {
        deleteSummary(r, deleted: files(r.deleted.count))
    }

    private static func deleteSummary(_ r: PipelineReport, deleted: String) -> String {
        var parts = ["Удалено \(deleted), не прошли сверку \(r.failedVerification.count) — оставлены на iPhone"]
        if !r.exportedOnly.isEmpty { parts.append("только выгружено \(r.exportedOnly.count)") }
        if !r.failed.isEmpty { parts.append("не удалось обработать \(files(r.failed.count))") }
        return parts.joined(separator: "; ")
    }

    /// «Скачано N файлов» (+ не прошедшие сверку и сбои, если есть).
    public static func exportSummary(_ r: PipelineReport) -> String {
        var parts = ["Скачано \(files(r.exportedOnly.count))"]
        if !r.failedVerification.isEmpty { parts.append("не прошли сверку \(r.failedVerification.count)") }
        if !r.failed.isEmpty { parts.append("не удалось скопировать \(files(r.failed.count))") }
        if !r.sizeOnly.isEmpty { parts.append("сверен только размер у \(r.sizeOnly.count)") }
        return parts.joined(separator: "; ")
    }

    /// Удаление подтверждено для iPhone `confirmedUDID`; если сейчас подключён другой (или никакой) —
    /// почему удалять нельзя.
    public static func deviceChangedReason(confirmedUDID: String, currentUDID: String?) -> String? {
        guard let currentUDID else { return "iPhone не готов" }
        return currentUDID == confirmedUDID ? nil : "Подключён другой iPhone — удаление отменено"
    }

    /// «Удалено N приложений, не удалось M» (+ пометка об отмене).
    public static func uninstallSummary(_ r: AppUninstallReport) -> String {
        let n = r.deleted.count
        var text = "Удалено \(n) \(plural(n, "приложение", "приложения", "приложений")), не удалось \(r.failed.count)"
        if r.cancelled { text += "; операция отменена" }
        return text
    }

    public static func operationError(_ error: any Error) -> String {
        switch error {
        case PipelineError.insufficientSpace(let needed, let available):
            "Недостаточно места: нужно \(bytes(needed)), доступно \(bytes(available))"
        case PipelineError.archiveRootUnavailable(let path):
            "Папка недоступна, возможно, диск отключён: \(path)"
        case CompareError.folderUnavailable(let url):
            "Папка недоступна, возможно, диск отключён: \(url.path)"
        case PhotoOperationError.noArchiveRoot:
            chooseArchiveFolder
        case PhotoOperationError.unknownItem(let name):
            "Фото нет в текущем каталоге: \(name)"
        case PhotoOperationError.noDCIMPath(let name):
            "Файл не найден в DCIM: \(name)"
        case let e as PhotoOperationInterrupted:
            "\(operationError(e.underlying))\n\(attachmentsNotPlaced(at: e.unplacedAttachments))"
        case is CancellationError:
            "Операция отменена"
        case let e as DeviceError:
            switch e {
            case .notFound: "Подключите iPhone кабелем"
            case .notTrusted, .pairingPending: "Разблокируйте iPhone и нажмите „Доверять“"
            case .locked: "Разблокируйте iPhone"
            case .disconnected: "iPhone отключён"
            case .service(let s): "Ошибка iPhone: \(s)"
            }
        default:
            error.localizedDescription
        }
    }

    public static func photoDeletionWarning(_ mode: DeletionMode) -> String {
        switch mode {
        case .recentlyDeleted: "Фото попадут в „Недавно удалённые“ на iPhone. Место освободится после очистки альбома."
        case .permanent: "Удаление безвозвратно."
        }
    }

    /// Почему нельзя подтвердить удаление: с копией нужна папка архива.
    public static func confirmDisabledReason(keepCopy: Bool, archiveRoot: URL?) -> String? {
        keepCopy && archiveRoot == nil ? chooseArchiveFolder : nil
    }

    public static func attachmentsNotPlaced(at url: URL) -> String {
        "Спутники AAE/XMP не разложены рядом с копиями — они в \(url.path)"
    }

    /// «N фото, X»
    public static func photosTotal(count: Int, bytes b: Int64) -> String {
        "\(count) фото, \(bytes(b))"
    }

    /// «В подборке: N фото, X» — панель подборки находок.
    public static func basketSummary(count: Int, bytes b: Int64) -> String {
        "В подборке: " + photosTotal(count: count, bytes: b)
    }

    /// «можно освободить X» — в заголовке группы находок.
    public static func canFree(_ b: Int64) -> String {
        "можно освободить \(bytes(b))"
    }

    /// «Анализ: N из M» — в тулбаре, пока идёт анализ.
    public static func analysisProgress(done: Int, total: Int) -> String {
        "Анализ: \(done) из \(total)"
    }

    /// «Скачиваю файл 45 из 312 · 3,2 ГБ из 18,4 ГБ»
    public static func copyProgress(_ p: PipelineProgress) -> String {
        "Скачиваю файл \(min(p.done + 1, max(1, p.total))) из \(p.total) · \(bytes(p.bytesDone)) из \(bytes(p.bytesTotal))"
    }

    /// «Выбрано 312 фото · 18,4 ГБ», плюс сколько из них скрыто фильтром.
    public static func selectionSummary(count: Int, bytes b: Int64, hidden: Int) -> String {
        "Выбрано \(count) фото · \(bytes(b))" + (hidden > 0 ? ", не видно в фильтре \(hidden)" : "")
    }

    /// Выгрузка прервалась ошибкой, но часть файлов уже сохранена.
    public static func interruptedExport(_ error: any Error, copied: Int) -> String {
        operationError(error) + (copied > 0 ? "\nУспели скачать и сохранить: \(files(copied))" : "")
    }

    static func files(_ n: Int) -> String {
        "\(n) \(plural(n, "файл", "файла", "файлов"))"
    }
}
