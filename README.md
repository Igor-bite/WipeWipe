# WipeWipe

Приложение для macOS, которое освобождает место на iPhone по кабелю: скачивает фото без дубликатов, находит лишнее и удаляет только то, чья копия проверена.

## Установка

```bash
brew tap igor-bite/tap
brew trust igor-bite/tap
brew install --cask wipewipe
```

Свежий Homebrew загружает casks из сторонних tap только после `brew trust`. Без Homebrew: скачайте `WipeWipe-<версия>.zip` со [страницы последнего релиза](https://github.com/Igor-bite/WipeWipe/releases/latest), распакуйте и перенесите WipeWipe в «Программы».

Нужны Mac с Apple Silicon и macOS 26 или новее. Приложение подписано Developer ID и нотаризовано Apple.

## Что умеет

- **Скачать новое.** Выбираете папку на SSD, сетевом диске или Mac. WipeWipe сверяет её с iPhone по именам, размерам и трём небольшим кускам файлов и выделяет только новые фото.
- **Найти лишнее.** Дубли, похожие и размытые кадры, скриншоты, большие видео. Анализ идёт на Mac.
- **Удалить безопасно.** С включённой копией фото удаляется с iPhone, только когда копия на диске совпала с оригиналом по SHA-256. Каждое удаление попадает в журнал.
- **Разобраться с приложениями.** Размеры, файлы внутри, скачивание и удаление.

## Сеть и приватность

Фото и данные iPhone никуда не отправляются. Единственное обращение в сеть — проверка обновлений на github.com раз в сутки; в запросе только номер версии WipeWipe. Её можно выключить в настройках. Весь сетевой код лежит в `Sources/AppUpdate`, за остальным следит `Scripts/check-no-network.sh`.

## Сборка

```bash
brew install libimobiledevice
export PKG_CONFIG_PATH=/opt/homebrew/lib/pkgconfig
swift test
Scripts/build-app.sh
```

Экраны можно посмотреть без iPhone: `WIPEWIPE_DEMO=1 swift run WipeWipeApp`. Выпуск версии — `Scripts/release.sh`.

Иконку рисует `swift Scripts/make-icon.swift`.

## Лицензия

[MIT](LICENSE).

## Сторонние библиотеки

Внутри приложения лежат [libimobiledevice](https://libimobiledevice.org), libplist, libusbmuxd, libimobiledevice-glue (LGPL-2.1) и OpenSSL (Apache-2.0) из Homebrew — отдельными файлами в `Contents/Frameworks`. Тексты лицензий — в `Contents/Resources/Licenses`. Для базы данных используется [GRDB](https://github.com/groue/GRDB.swift) (MIT).
