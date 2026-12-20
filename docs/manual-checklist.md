# Ручной чек-лист

Пункты дописываются в задачах и проверяются на реальном iPhone в конце.

## Подключение

- [ ] `wipe-probe info` при заблокированном iPhone печатает `locked`.
- [ ] `wipe-probe pair` показывает на iPhone «Доверять?»; после согласия `wipe-probe info` печатает UDID, имя, модель, iOS, ёмкость и свободное место.
- [ ] `wipe-probe disk-usage` — записать сырой словарь в docs/device-findings.md (раздел «disk_usage»).
- [ ] `wipe-probe photos` при доверенном и разблокированном iPhone: печатает `serialNumberString` и «совпадает с UDID: да». Если печатает «no device» и список камер с «совпадает: нет» — записать оба значения в docs/device-findings.md (§11, R10) и поправить `cameraMatches`.
- [ ] `wipe-probe photos` при заблокированном iPhone печатает `locked` (ImageCaptureCore `isAccessRestrictedAppleDevice`), а не зависает дольше ~30 с.
- [ ] Запустить приложение как `.app` (Scripts/build-app.sh) и открыть фото: появляется ли системный запрос доступа (камера / съёмные тома)? Записать, какой ключ Info.plist реально нужен (`NSCameraUsageDescription` или `NSRemovableVolumesUsageDescription`), в docs/device-findings.md.

## Фото

- [ ] `wipe-probe photos`: число файлов и общий размер похожи на «Настройки → Основные → Хранилище iPhone → Фото».
- [ ] В выводе первых 20 файлов: для Live Photo HEIC и MOV — один `groupUUID` (или MOV в `sidecarFiles`); для серии — `burstUUID`; для отредактированного снимка — что в `groupUUID`/`relatedUUID`/`sidecarFiles` (AAE?). Записать в docs/device-findings.md (§11.2).
- [ ] Строка «Максимальная длинная сторона превью при запросе 1024 px» — записать число в docs/device-findings.md (§11.6). Если < 512, анализ будет качать оригиналы (это уже заложено в код).
- [ ] Почти у всех файлов `dcimPath` найден (строка «с dcimPath: N» ≈ «Файлов»); записать результат (§11.7).
- [ ] UTI фото — `public.heic`, а не `public.jpeg` (значит, `mediaPresentation = originalAssets` сработал), при настройке iPhone «Фото → Перенос на Mac или ПК: Автоматически».
- [ ] `wipe-probe photos` работает, пока открыт AFC (`/DCIM` читается в той же команде) — ImageCaptureCore и libimobiledevice уживаются (§11.5).

## Фото: удаление

Делает человек, не агент. Удаляет один реальный файл с iPhone.

1. На iPhone выключить Live (значок в «Камере»), сделать тестовый снимок чего угодно.
2. `swift run wipe-probe photos` — найти в выводе имя этого снимка (последний `IMG_XXXX.HEIC`; если его нет среди первых 20, посмотреть имя на iPhone: «Фото → снимок → ⓘ»).
3. `swift run wipe-probe delete-test IMG_XXXX.HEIC` — проверить список: напечатан этот файл (имя, размер, дата) и, если есть, его пара Live Photo и спутники AAE/XMP — удаляются все перечисленные. Ввести `yes`.
4. Ожидается «удалён: IMG_XXXX.HEIC» (и «удалён» для каждой части группы); если хоть одна строка «НЕ удалён» — команда выходит с кодом 1. На iPhone открыть «Фото → Альбомы → Недавно удалённые».
- [ ] Снимок оказался в «Недавно удалённых» → в docs/device-findings.md §11.1 записать «recentlyDeleted»; `DeviceFindings.photoDeletionMode` оставить `.recentlyDeleted`.
- [ ] Снимка там нет (удалён безвозвратно) → записать «permanent» и поменять `DeviceFindings.photoDeletionMode` на `.permanent` (Sources/DeviceAccess/ImageCapture/ImageCapturePhotoSource.swift).
- [ ] Записать, что напечатала строка «Удаление (ICCameraDeviceCanDeleteOneFile)».
- [ ] Выдернуть кабель во время `wipe-probe photos` (на шаге превью): команда завершается `disconnected` или ошибкой таймаута за ≤ 30 с, а не висит.

## Находки

## Приложения

## Файлы приложений

- [ ] `wipe-probe ls-dcim` печатает первые 50 записей `/DCIM` с размерами (только чтение).
- [ ] `wipe-probe docs <bundleID>` печатает дерево Documents приложения; результат `VendDocuments` записать в docs/device-findings.md.

## Обзор/Журнал
