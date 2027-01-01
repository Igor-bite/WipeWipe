# Выгрузка без дубликатов: план реализации

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** экран «Фото» сам находит на iPhone то, чего нет на выбранном диске, и скачивает только это; всё доступно с клавиатуры.

**Architecture:** вся логика сверки — чистые типы в `WipeCore/Compare` (индекс диска, кусочки, отпечатки, статусы, выделение), чтение с iPhone — через `PhotoSource.read`. В приложении — `CompareRunner` (запуск и состояние), `PhotosState` (фильтр, выделение), сетка на `NSCollectionView`, меню через `focusedSceneValue`.

**Tech Stack:** Swift 6, SwiftUI + AppKit, ImageCaptureCore, ImageIO, GRDB, Swift Testing.

**Spec:** `docs/superpowers/specs/2027-01-01-export-without-duplicates-design.md`

## Global Constraints

- macOS 15+, без новых зависимостей, без сетевого кода (`Scripts/check-no-network.sh`).
- Папки проверки только читаются. Ради сверки файл с iPhone целиком не скачивается.
- Не удалось сверить → `new`. Удаление «с копией» не меняется: полный SHA-256 через DCIM.
- Кусок — 65 536 байт; три куска (начало, середина, конец); файл ≤ 196 608 байт сравнивается целиком.
- Запросы к iPhone — через `ThumbnailLoader.limiter` (4 слота).
- Незакоммиченные логи пользователя (`photoLog`) не трогать. Коммиты — только по просьбе пользователя.

## Review Focus

1. Диск выдернули во время сверки или выгрузки → операция останавливается с причиной, а не «всё новое» (Task 1, 3).
2. Тот же файл уже лежит в **другом** архиве из журнала → в новую папку он всё равно копируется (Task 3).
3. Папки проверки вложены друг в друга или это одна папка → файл учитывается один раз (Task 1).
4. Русская раскладка: «X» в находках приходит как «ч» (Task 7).
5. Размер файла на диске совпал, но файл не читается → `new`, сверка идёт дальше (Task 1).

---

### Task 1: сверка А

**Files:** Create `Sources/WipeCore/Compare/{FileSampling,DiskIndex,ExportMatcher,PhotoUnit}.swift`; Modify `Sources/WipeCore/Photos/PhotoSource.swift`, `Tests/WipeCoreTests/Fakes.swift`; Test `Tests/WipeCoreTests/{DiskIndexTests,ExportMatcherTests,PhotoUnitTests}.swift`.

**Produces:**
- `FileSampling.ranges(size: Int64) -> [Range<Int64>]`, `FileSampling.read(_ url: URL, _ range: Range<Int64>) throws -> Data`
- `PhotoSource.read(_ item: PhotoItem, offset: Int64, length: Int) async throws -> Data`, `PhotoSource.thumbnail(for:maxPixel:) async throws -> CGImage`
- `DiskFile { url, size, modified }`, `DiskIndex { bySize, images, unreadable }`, `DiskIndex.build(folders:sizes:includeImages:onProgress:) throws`
- `ExportStatus { new, onDisk(URL), looksLike(URL) }`
- `PhotoUnit { id, lead, members, bytes }`, `photoUnits(_:) -> [PhotoUnit]`
- `ExportMatcher(read:readLocal:).match(_ units:, index:, folders:, onProgress:) async throws -> ExactMatches { byKey, unverified }`, `exportStatuses(units:exact:visual:)`
- `CompareError.folderUnavailable(URL)`

- [x] Тесты: диапазоны кусков; обход (скрытые, `._`, ссылки, пустые, вложенные папки, `.photoslibrary`, нет папки → ошибка); все ветки 5.3 со счётчиком чтений; таблица Live Photo; `disconnected` и исчезнувшая папка прерывают.
- [x] Реализация, `swift test --filter WipeCoreTests` зелёный.

### Task 2: сверка В

**Files:** Create `Sources/WipeCore/Compare/{VisualSignature,VisualMatcher}.swift`; Modify `Sources/WipeCore/Persistence/IndexStore.swift`; Test `Tests/WipeCoreTests/VisualSignatureTests.swift`.

**Produces:** `VisualSignature(image:aspect:)`, `.data`, `init?(data:)`, `looksLike(_:) -> Bool`, `static func make(fileAt:) throws`; `VisualMatcher(store:thumbnail:).match(_ items:, images:, onProgress:) async throws -> [PhotoKey: URL]`; `IndexStore.diskSignature(for:)/putDiskSignature`, `photoSignature/putPhotoSignature`.

- [x] Тесты: JPEG q=0.3 и уменьшение до 25 % совпадают; другие сцены, сильный сдвиг и другие пропорции — нет; упаковка; кэш диска сбрасывается при смене размера или даты; нечитаемая картинка пропускается.
- [x] Реализация, тесты зелёные.

### Task 3: выгрузка

**Files:** Modify `SafeDeletePipeline.swift`, `PhotoOperations.swift`, `AppFileOperations.swift`, `OperationCopy.swift`; Test `SafeDeletePipelineTests`, `PhotoOperationsTests`.

**Produces:** `PipelineProgress { done, total, bytesDone, bytesTotal }`; `export(_:archiveRoot:onProgress:)`; `DeleteOperations.verifyExport`; `PipelineReport.{sizeOnly, copies}`; `PipelineError.archiveRootUnavailable(String)`; `usableFreeSpace(important:plain:)`.

- [x] Тесты: 0 или nil «важного» места → обычное; корень не создаётся; выгрузка не зовёт полный SHA; файл без `dcimPath` выгружается; кусок не читается → пометка «сверен только размер»; подменённый кусок → не сохранён; копия в чужом архиве не засчитывается; `disconnected` останавливает; прогресс доходит до итога; удаление без `dcimPath` по-прежнему отклонено.
- [x] Реализация, тесты зелёные.

### Task 4: чтение кусков с iPhone

**Files:** Modify `ImageCapturePhotoSource.swift`, `Sources/wipe-probe/main.swift`, `docs/manual-checklist.md`.

- [x] `read` через `requestReadData(atOffset:length:)`, длина ответа проверяется; `thumbnail` без запасного скачивания.
- [x] `wipe-probe read-test`: куски 5 файлов с `dcimPath` против скачанного через AFC.

### Task 5: папки, диски, запуск сверки

**Files:** Modify `AppSettings.swift`, `AppModel.swift`, `PhotoOperations.swift` (app); Create `Sources/WipeCore/Persistence/FolderRef.swift`, `Sources/WipeCore/Compare/PhotoSelectionRules.swift`, `Sources/WipeWipeApp/{CompareRunner,PhotosState}.swift`; Test `AppSettingsTests`, `PhotoSelectionRulesTests`.

- [x] Тесты: настройки туда и обратно, папка по bookmark после переименования, автовыделение не трогает ручное, скрытое фильтром остаётся выделенным, диапазон ⇧.
- [x] `CompareRunner`: запуск, отмена, недоступные папки, этап В, обновление после выгрузки.

### Task 6: экран «Фото»

**Files:** Create `Sources/WipeWipeApp/Views/{PhotoGrid,PhotoGridCell,ExportBar}.swift`; Modify `PhotosView.swift`, `OverviewView.swift`, `FindingGroupView.swift`; Create `Sources/WipeWipeApp/Demo.swift` (DEBUG).

- [x] Сетка, разделы по месяцам, фильтры, панель папок, прогресс, просмотр с листанием и сравнением, карточка в «Обзоре», демо-режим `WIPEWIPE_DEMO=1`.

### Task 7: клавиатура

**Files:** Create `Sources/WipeWipeApp/Commands.swift`, `Sources/WipeCore/Photos/GridNavigation.swift`; Modify `WipeWipeApp.swift`, `FindingGroupView.swift`, `AppsView.swift`; Test `GridNavigationTests`.

- [x] Тесты: перемещение внутри группы и между группами.
- [x] Меню «Фото», «Вид», «Правка» по таблице §9 спеки.

### Task 8: проверка

- [x] Все тесты, `check-no-network.sh`, `build-app.sh`.
- [x] Демо-режим: сверка, фильтры, клавиши, выгрузка на образ exFAT, повторная сверка.
- [x] Пункты для iPhone и сетевого диска в `docs/manual-checklist.md`.
- [x] Независимое ревью всей правки.
