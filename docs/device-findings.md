# Находки по устройству

## disk_usage

Статус: pending — needs device.

Сырой словарь домена `com.apple.disk_usage` снимается командой `swift run wipe-probe disk-usage` при подключённом и доверенном iPhone. Результат записать сюда.

## house_arrest VendDocuments

Статус: pending — needs device.

Проверить `swift run wipe-probe docs <bundleID>` на текущей iOS (риск §11.4): срабатывает ли `VendDocuments`, и что является корнем AFC (папка «Documents» внутри корня или сразу её содержимое). Код ожидает корень `/Documents`; если на устройстве иначе, поправить `AFCReadWrite.allowedRoot`. Записать результат сюда.

## Фото через ImageCaptureCore (§11)

Статус всех пунктов: pending — needs device. Снимаются командами `swift run wipe-probe photos` и (только человеком) `wipe-probe delete-test <имя>`; порядок — docs/manual-checklist.md, разделы «Фото» и «Фото: удаление».

1. Удаление через ImageCaptureCore → «Недавно удалённые» или безвозвратно: pending — needs device. До проверки `DeviceFindings.photoDeletionMode = .recentlyDeleted` (консервативно: освобождённое место показывается как «ждёт очистки»).
2. Как отдаются Live Photo, отредактированные снимки, серии (`groupUUID` / `burstUUID` / `relatedUUID` / `sidecarFiles`): pending — needs device.
5. ImageCaptureCore и libimobiledevice одновременно с одним устройством (`wipe-probe photos` держит AFC `/DCIM` и сессию ImageCaptureCore): pending — needs device.
6. Максимальный размер превью при запросе 1024 px: pending — needs device. Код не зависит от ответа: решение «превью или оригинал» принимается во время работы (см. ниже).
7. Совпадение имён `ICCameraFile` с путями в `DCIM` через AFC: pending — needs device.

Итог `deletionMode`: pending — needs device (сейчас `.recentlyDeleted`).

Совпадение `ICDevice.serialNumberString` с UDID lockdown: pending — needs device. Код сравнивает без «-» и без учёта регистра.

## ImageCaptureCore mapping (pending verification)

Сверено с заголовками SDK (Xcode 27.2, MacOSX.sdk, ImageCaptureCore.framework/Headers) и синтезированным Swift-интерфейсом.

- **Поиск камеры.** `ICDeviceBrowser`, `browsedDeviceTypeMask = ICDeviceTypeMask(rawValue: camera | ICDeviceLocationTypeMask.local)`; камера выбирается по `ICDevice.serialNumberString` (macOS-only свойство) ≈ UDID (без «-», верхний регистр — `cameraMatches`). Нет совпадения за 30 с → `DeviceError.notFound`. Зонд печатает все увиденные камеры с их серийными номерами.
- **Авторизация.** `requestContentsAuthorization(completion:)` / `requestControlAuthorization(completion:)` в SDK помечены `IC_UNAVAILABLE(macos)` (только iOS 14+), поэтому на macOS не вызываются. Из заголовков не следует, какой из ключей Info.plist (`NSCameraUsageDescription` / `NSRemovableVolumesUsageDescription`) нужен; оба оставлены до проверки `.app` на устройстве.
- **Блокировка.** `ICCameraDevice.isAccessRestrictedAppleDevice` («Apple-устройство под паролем и подключено к недоверенному хосту») → `DeviceError.locked`: проверяется после нахождения камеры, после открытия сессии, на таймауте и по `cameraDeviceDidEnableAccessRestriction(_:)`. `isLocked` («заблокированное устройство не даёт удалять») → удаление отказывает с `service` ошибкой.
- **Сессия.** `requestOpenSession(options:completion:)`, таймаут 30 с. Каталог готов по `deviceDidBecomeReady(withCompleteContentCatalog:)`; таймаут — 30 с без прогресса (`contentCatalogPercentCompleted` и число `mediaFiles` не меняются), чтобы большие медиатеки успевали загрузиться.
- **Оригиналы.** `mediaPresentation = .originalAssets` ставится до открытия сессии и повторно после (если сбросилось), до чтения каталога. По заголовку свойство действует при capability `ICCameraDeviceSupportsHEIF`.
- **Каталог.** `ICCameraDevice.mediaFiles` (все фото/видео без иерархии папок), только `ICCameraFile`. Ключ: `name`, `fileSize`, дата `creationDate ?? fileCreationDate ?? exifCreationDate` (целые секунды). Повтор того же ключа отбрасывается (первый побеждает).
- **Группы.** `groupID = groupUUID`. `burstUUID` намеренно **не** группирует: кадры серии должны удаляться по одному (лучший — «оставить»). `relatedUUID` пока не используется — смысл проверить зондом. Сборка каталога — чистая функция `assembleCatalog` (PhotoMapping.swift, покрыта тестами):
  - основной файл и его фото/видео-спутники из `sidecarFiles` (например, MOV Live Photo) получают **общий** `groupID` независимо от того, есть ли спутник в `mediaFiles`: `groupUUID` основного, иначе `groupUUID` спутника, иначе синтетический `sidecar:<ключ основного файла>`;
  - спутник, которого нет в `mediaFiles`, становится отдельным `PhotoItem` сразу после основного (размер учитывается);
  - не-медиа спутник (AAE/XMP) прикрепляется к основному файлу;
  - если пара HEIC + MOV пришла **без** `groupUUID` и **без** связи через `sidecarFiles`, связать их нечем — это и проверяет зонд (§11.2).
  Страховка целостности — на стороне удаления: `delete` расширяет выбор до целых групп текущего каталога (`planDeletion` → `expandTargets` → `expandGroups`) и идемпотентен — ключи, уже удалённые этим источником (например, MOV, ушедший вместе с HEIC), возвращаются без обращения к устройству; ошибка только для ключей, которых никогда не было в каталоге. `download` группу **не** расширяет: группы собирает вызывающий (конвейер/UI). Спутники AAE/XMP всегда идут вместе с основным файлом. `pairedRawImage` — подмножество `sidecarFiles` (заголовок), отдельно не обрабатывается.
- **Тип.** Видео — UTI соответствует `public.audiovisual-content`; Live Photo — обе части группы, где есть и фото, и видео. Скриншоты — Task 10.
- **dcimPath.** Один раз на загрузку каталога рекурсивно обходится `/DCIM` через AFC (только чтение). Имя встречается один раз → этот путь; несколько раз → тот, у кого размер равен `fileSize` (если он ровно один), иначе nil.
- **Превью / анализ.** `requestThumbnailData(options: [.imageSourceThumbnailMaxPixelSize: maxPixel])` → JPEG → `CGImage`. Если превью нет или его длинная сторона < min(maxPixel, 512), оригинал фото качается в уникальную папку внутри `~/Library/Caches/WipeWipe/analysis/`, уменьшается `CGImageSourceCreateThumbnailAtIndex` (FromImageAlways, MaxPixelSize, WithTransform — EXIF-поворот, ShouldCacheImmediately) и папка удаляется в любом исходе. Оригиналы видео ради анализа не качаются (нет превью → ошибка). Ориентация самих превью ImageCaptureCore — проверить.
- **Выгрузка.** Только сам элемент и его спутники AAE/XMP (`downloadTargets`), без пары. `requestDownload(options: [.downloadsDirectoryURL: dir, .overwrite: false, .saveAsFilename: <уникальное имя>])`: имя выбирается так, чтобы его ещё не было в папке (`IMG_1.HEIC` → `IMG_1-1.HEIC`), а возвращённый путь проверяется — уже существовавший файл никогда не возвращается (иначе конвейер мог бы принять старую архивную копию за свежую и удалить её). Вызывающий передаёт отдельную временную папку. `ICDownloadOption.sidecarFiles` не используется, чтобы MOV Live Photo не качался дважды (он — свой `PhotoItem`).
- **Удаление.** `requestDeleteFiles(_:deleteFailed:completion:)` (macOS 10.15+); удаляются **ровно** переданные элементы и их спутники AAE/XMP, без расширения до групп по текущему каталогу (целые группы собирает вызывающий: единица конвейера — группа, сверенная по своему снимку каталога; зонд — `expandedTargets`). Уже удалённое не отправляется повторно; элементы не из текущего каталога пропускаются (ошибка — только если удалять нечего); удалёнными считаются только файлы из `result[.successful]` (сравнение по объекту, запасной вариант — имя + размер). Перед вызовом: нет `isAccessRestrictedAppleDevice`, нет `isLocked`, есть capability `ICCameraDeviceCanDeleteOneFile`.
- **Таймауты запросов к файлам.** Превью — 30 с. Загрузка и удаление проверяются каждые 5 с и считаются зависшими после 60 с, за которые не вырос **ни** `Progress.completedUnitCount`, **ни** размер файлов в папке загрузки на диске (`StallDetector`: гранулярность `Progress` не проверена — он может считать файлы, а не байты); если следить не за чем (удаление без `Progress`) — 10 мин. На таймауте и при отмене задачи («Отменить») вызывается `Progress.cancel()`, ожидание завершается сразу. Гранулярность `Progress` и рост файла на диске при загрузке видео ≥ 1 ГБ: pending — needs device (чек-лист «Разрушающие сценарии»). Если ImageCaptureCore пишет во временный файл вне папки загрузки и `Progress` файловый — длинная загрузка оборвётся через 60 с: тогда увеличить `stallLimit`. Отключение камеры или закрытие сессии сразу завершает все текущие запросы с `.disconnected`; блокировка их не обрывает (удаление может продолжаться), но вставший запрос завершится `.locked`. Временная папка анализа удаляется и при таймауте.
- **Потоки.** Блочные колбэки ImageCaptureCore приходят на любой очереди — все замыкания явно `@Sendable` и завершают одноразовый `Signal` (`withCheckedThrowingContinuation`, возобновляется ровно один раз) на главном акторе. События делегата пересылаются на главный актор; процессу нужен главный run loop (у `wipe-probe` его крутит асинхронный main).

## serialNumberString ↔ UDID (проверено 2026-12-21, iPhone15,2, iOS 26.6.2)

- UDID lockdown: `00008120-001A2B3C4D5E6F7E`
- `ICDevice.serialNumberString`: `00008120-01A2B3C4D5E6F7E` — ImageCaptureCore отбрасывает ведущие нули второй части.
- Сопоставление: при одинаковом числе частей через «-» части сравниваются без ведущих нулей (`cameraMatches`).

## Доступ к фото: isAccessRestrictedAppleDevice (проверено 2026-12-21, iPhone15,2, iOS 26.6.2)

- Сразу после подключения камера ImageCaptureCore приходит с `isAccessRestrictedAppleDevice = true` даже при разблокированном экране.
- `requestOpenSession` возвращает ошибку `-9943 «Please unlock “iPhone”»`, но сразу после этого приходит
  `cameraDeviceDidRemoveAccessRestriction`, затем `deviceDidBecomeReady(withCompleteContentCatalog:)` — сессия открыта.
- Вывод: ограничение снимается только после запроса сессии с Mac. Приложение само просит сессию, пока доступ ограничен
  (`requestAccessIfRestricted`, не чаще раза в 10 с), и ждёт события снятия ограничения.

## Каталог (тот же iPhone)

- Файлов 5428, 304,34 GB; `mediaPresentation = originalAssets` принимается; `ICCameraDeviceCanDeleteOneFile` — да.
- Превью при запросе 1024 px: 768×1024 (фото), 1024×576 (видео) — анализ идёт по превью, без скачивания оригиналов.
- `dcimPath` найден у 4598 из 5428: у остальных сверка копии невозможна → с копией они не удаляются (failedVerification).
  Проверить, какие это файлы (вероятно, вне `/DCIM` или с другими именами).
- Live Photo в режиме `originalAssets`: у HEIC `groupUUID` заполнен и `sidecarFiles` содержит `IMG_xxxx.MOV`
  (248 таких снимков); тот же MOV перечислен и в `mediaFiles` отдельно, с `groupUUID = nil`. `relatedUUID` у HEIC и MOV
  разные — для связи не годится. Связь строится по `sidecarFiles` (`assembleCatalog`), как и задумано.
- Правки: `IMG_xxxx.AAE` и `IMG_Oxxxx.AAE` приходят в `sidecarFiles` снимка → вложения, выгружаются и удаляются вместе с ним.
- Без `originalAssets` (по умолчанию) связи HEIC↔MOV нет вовсе — режим оригиналов обязателен.
