# Ручной чек-лист

Пункты дописываются в задачах и проверяются на реальном iPhone в конце.

## Подключение

- [ ] `wipe-probe info` при заблокированном iPhone печатает `locked`.
- [ ] `wipe-probe pair` показывает на iPhone «Доверять?»; после согласия `wipe-probe info` печатает UDID, имя, модель, iOS, ёмкость и свободное место.
- [ ] `wipe-probe disk-usage` — записать сырой словарь в docs/device-findings.md (раздел «disk_usage»).

## Фото

## Находки

## Приложения

## Файлы приложений

- [ ] `wipe-probe ls-dcim` печатает первые 50 записей `/DCIM` с размерами (только чтение).
- [ ] `wipe-probe docs <bundleID>` печатает дерево Documents приложения; результат `VendDocuments` записать в docs/device-findings.md.

## Обзор/Журнал
