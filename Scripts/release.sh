#!/bin/bash
# Выпуск версии: тесты → подписанная сборка → нотаризация → zip и cask в dist/.
#
#   Scripts/release.sh 1.2.3 [--publish]
#
#   APP_IDENTITY    по умолчанию — единственный "Developer ID Application" из связки ключей
#   NOTARY_PROFILE  профиль notarytool, создаётся один раз:
#                   xcrun notarytool store-credentials <имя> --apple-id <почта> --team-id <TEAMID>
#
# --publish создаёт релиз v1.2.3 на GitHub из HEAD, уже отправленного в origin/main.
# Раздел `## 1.2.3 — дата` в CHANGELOG.md обязателен: он становится описанием релиза.
set -euo pipefail
cd "$(dirname "$0")/.."
die() { echo "ОШИБКА: $*" >&2; exit 1; }

VERSION=${1:-}
PUBLISH=0
[[ "${2:-}" == "--publish" ]] && PUBLISH=1
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "нужна версия вида 1.2.3"
[[ -n "${NOTARY_PROFILE:-}" ]] || die "задайте NOTARY_PROFILE"
IDENTITY=${APP_IDENTITY:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: .*\)"/\1/p' | head -1)}
[[ -n "$IDENTITY" ]] || die "нет сертификата Developer ID Application"
NOTES=$(awk -v v="$VERSION" '/^## / { inside = ($2 == v); next } inside' CHANGELOG.md | sed -E 's/^### +(.*)/**\1**/' | sed -e '/./,$!d')
grep -q '^- ' <<<"$NOTES" || die "в CHANGELOG.md нет раздела ${VERSION}"
if [[ $PUBLISH -eq 1 ]]; then
    [[ -z "$(git status --porcelain)" ]] || die "есть незакоммиченные изменения"
    git fetch -q origin main
    [[ "$(git rev-parse HEAD)" == "$(git rev-parse origin/main)" ]] || die "HEAD не совпадает с origin/main"
fi

export PKG_CONFIG_PATH="${PKG_CONFIG_PATH:-}:/opt/homebrew/lib/pkgconfig"
Scripts/check-no-network.sh
swift test
APP_IDENTITY="$IDENTITY" VERSION="$VERSION" Scripts/build-app.sh

APP=build/WipeWipe.app
ZIP="dist/WipeWipe-$VERSION.zip"
rm -rf dist
mkdir -p dist
pack() { rm -f "$ZIP"; ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"; }
pack
xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait | tee dist/notary.log
grep -q 'status: Accepted' dist/notary.log || die "Apple отклонила сборку: xcrun notarytool log <id> --keychain-profile $NOTARY_PROFILE"
xcrun stapler staple "$APP"
spctl --assess --type execute --verbose=2 "$APP"
pack   # архив с вклеенным билетом нотаризации

SHA=$(shasum -a 256 "$ZIP" | awk '{ print $1 }')
sed -e "s/@VERSION@/$VERSION/" -e "s/@SHA256@/$SHA/" Packaging/cask.rb.template > dist/wipewipe.rb
printf '%s\n' "$NOTES" > dist/notes.md
if [[ $PUBLISH -eq 1 ]]; then
    gh release create "v$VERSION" "$ZIP" --repo Igor-bite/WipeWipe --target "$(git rev-parse HEAD)" \
        --title "WipeWipe $VERSION" --notes-file dist/notes.md
fi
echo "Готово: $ZIP ($SHA)"
echo "Cask для tap: dist/wipewipe.rb"
