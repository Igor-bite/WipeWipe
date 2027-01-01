#!/bin/bash
# Собирает build/WipeWipe.app со всеми библиотеками внутри: Homebrew на Mac пользователя не нужен.
#
#   APP_IDENTITY  "Developer ID Application: Имя (TEAMID)"; пусто — подпись ad-hoc, только для этого Mac
#   VERSION       CFBundleShortVersionString (по умолчанию из Resources/Info.plist)
#   BUILD_NUMBER  CFBundleVersion (по умолчанию — число коммитов)
set -euo pipefail
cd "$(dirname "$0")/.."
export PKG_CONFIG_PATH="${PKG_CONFIG_PATH:-}:/opt/homebrew/lib/pkgconfig"
IDENTITY=${APP_IDENTITY:-}
BUILD_NUMBER=${BUILD_NUMBER:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}

swift build -c release --product WipeWipeApp
BIN_DIR="$(swift build -c release --show-bin-path)"

APP=build/WipeWipe.app
EXE="$APP/Contents/MacOS/WipeWipe"
LIBS="$APP/Contents/Frameworks"
LICENSES="$APP/Contents/Resources/Licenses"
PLIST="$APP/Contents/Info.plist"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$LIBS" "$LICENSES"
cp "$BIN_DIR/WipeWipeApp" "$EXE"
cp Resources/Info.plist "$PLIST"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"

# --- Библиотеки: рекурсивно всё, что берётся из Homebrew ---------------------
brew_deps() { otool -L "$1" | awk 'NR > 1 && $1 ~ /^\/opt\/homebrew\// { print $1 }'; }
bundle_deps() {
    local dep name
    for dep in $(brew_deps "$1"); do
        name=$(basename "$dep")
        install_name_tool -change "$dep" "@rpath/$name" "$1" 2>/dev/null
        [[ -e "$LIBS/$name" ]] && continue
        cp "$dep" "$LIBS/$name"
        chmod u+w "$LIBS/$name"
        install_name_tool -id "@rpath/$name" "$LIBS/$name" 2>/dev/null
        # Лицензии требуют прикладывать свой текст (LGPL-2.1, Apache-2.0).
        local prefix formula
        prefix=$(cd "$(dirname "$dep")/.." && pwd -P)
        formula=$(basename "$(dirname "$prefix")")
        find "$prefix" -maxdepth 1 \( -name 'COPYING*' -o -name 'LICENSE*' \) -type f | while read -r text; do
            cp "$text" "$LICENSES/$formula-$(basename "$text" .txt).txt"
        done
        bundle_deps "$LIBS/$name"
    done
}
bundle_deps "$EXE"
otool -l "$EXE" | awk '/LC_RPATH/ { getline; getline; print $2 }' | while read -r path; do
    install_name_tool -delete_rpath "$path" "$EXE" 2>/dev/null
done
install_name_tool -add_rpath "@executable_path/../Frameworks" "$EXE" 2>/dev/null
for binary in "$EXE" "$LIBS"/*.dylib; do
    if otool -L "$binary" | grep -q /opt/homebrew/; then echo "Осталась ссылка на Homebrew: $binary" >&2; exit 1; fi
done

# --- Info.plist: версия и самая новая macOS, которую требуют вложенные библиотеки ---
set_plist() { /usr/libexec/PlistBuddy -c "Set :$1 $2" "$PLIST"; }
[[ -n "${VERSION:-}" ]] && set_plist CFBundleShortVersionString "$VERSION"
set_plist CFBundleVersion "$BUILD_NUMBER"
MIN_OS=$(for binary in "$EXE" "$LIBS"/*.dylib; do otool -l "$binary" | awk '/minos/ { print $2 }'; done | sort -V | tail -1)
set_plist LSMinimumSystemVersion "$MIN_OS"

# --- Подпись: сначала вложенное, потом приложение ------------------------------
if [[ -n "$IDENTITY" ]]; then
    SIGN=(codesign --force --timestamp --options runtime --sign "$IDENTITY")
else
    SIGN=(codesign --force --sign -)
fi
for lib in "$LIBS"/*.dylib; do "${SIGN[@]}" "$lib"; done
"${SIGN[@]}" --entitlements Resources/WipeWipe.entitlements "$APP"
codesign --verify --deep --strict "$APP"
echo "Built $APP ($(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$PLIST"), macOS $MIN_OS+, $(lipo -archs "$EXE"))"
