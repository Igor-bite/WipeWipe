# Находки по устройству

## disk_usage

Статус: pending — needs device.

Сырой словарь домена `com.apple.disk_usage` снимается командой `swift run wipe-probe disk-usage` при подключённом и доверенном iPhone. Результат записать сюда.

## house_arrest VendDocuments

Статус: pending — needs device.

Проверить `swift run wipe-probe docs <bundleID>` на текущей iOS (риск §11.4): срабатывает ли `VendDocuments`, и что является корнем AFC (папка «Documents» внутри корня или сразу её содержимое). Код ожидает корень `/Documents`; если на устройстве иначе, поправить `AFCReadWrite.allowedRoot`. Записать результат сюда.
