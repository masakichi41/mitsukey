#!/bin/bash
# 使い方: scripts/build.sh（.build/app に IME 本体とランチャーを生成する）
set -euo pipefail
cd "$(dirname "$0")/.."
# 古い変換エンジンのままビルドすると、変更が反映されず、テストでも気付きにくい（変更がなければすぐに終わる）
scripts/build-engine.sh
swift build -c release
BIN=$(swift build -c release --show-bin-path)
value() { plutil -extract "$1" raw App/Info.plist; }
# 「署名を置き換えた」などの出力は、失敗したときだけ表示する
quiet() {
  local out
  out=$("$@" 2>&1) || { printf '失敗しました: %s\n%s\n' "$*" "$out" >&2; return 1; }
}
NAME=$(value CFBundleName)
# 隠しフォルダ以外に置くと、システムが入力ソースの本体と誤認することがある
APP=.build/app/$NAME.app SETTINGS="$NAME Settings" UPDATER="$NAME Updater"
XPC=$APP/Contents/XPCServices/MitsukeyEngine.xpc/Contents
# 実行中のファイルを壊さないよう、別名で書き込んでから置き換える rsync を使う
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$XPC/MacOS" "$XPC/Frameworks"
rsync -a App/Info.plist "$APP/Contents/"
rsync -a --delete App/ja.lproj App/en.lproj App/menu.tiff App/AppIcon.icns "$APP/Contents/Resources/"
for f in LICENSE licenses/*.txt; do
  title=$(basename "$f" .txt)
  printf '======== %s ========\n\n' "${title/LICENSE/$NAME}"
  cat "$f"
  printf '\n\n'
done > "$APP/Contents/Resources/Licenses.txt"
rsync -a App/Engine-Info.plist "$XPC/Info.plist"
# バージョンは App/Info.plist だけで管理する
for k in CFBundleShortVersionString CFBundleVersion; do plutil -replace "$k" -string "$(value "$k")" "$XPC/Info.plist"; done
rsync -a "$BIN/$NAME" "$APP/Contents/MacOS/"
rsync -a "$BIN/MitsukeyEngineService" "$XPC/MacOS/"
rsync -a .build/engine/release/libmitsukey_engine.dylib "$XPC/Frameworks/"
rsync -a --delete "$BIN/ZenzBackend.framework" "$XPC/Frameworks/"
quiet install_name_tool -delete_rpath "$PWD/.build/engine/release" -add_rpath @executable_path/../Frameworks "$XPC/MacOS/MitsukeyEngineService"
# Finder は Info.plist の名前がファイル名と一致する場合だけ、InfoPlist.strings の表示名を使う
small() {
  local dir="$1/$2.app/Contents" name=$2 shown=$3 bin=$4 id=$5
  shift 5
  mkdir -p "$dir/MacOS" "$dir/Resources"/{ja,en}.lproj
  rsync -a "$BIN/$bin" "$dir/MacOS/"
  rsync -a App/AppIcon.icns "$dir/Resources/"
  rsync -a App/Settings-Info.plist "$dir/Info.plist"
  set -- CFBundleExecutable "$bin" CFBundleIdentifier "$(value CFBundleIdentifier).$id" CFBundleName "$name" CFBundleDisplayName "$name" \
    CFBundleShortVersionString "$(value CFBundleShortVersionString)" CFBundleVersion "$(value CFBundleVersion)" "$@"
  while [ $# -gt 0 ]; do
    plutil -replace "$1" -string "$2" "$dir/Info.plist"
    shift 2
  done
  printf '"CFBundleName" = "%s";\n"CFBundleDisplayName" = "%s";\n' "$shown" "$shown" |
    tee "$dir/Resources/en.lproj/InfoPlist.strings" > "$dir/Resources/ja.lproj/InfoPlist.strings"
}
# install.sh が「/Mitsukey.app」で終わるほかのコピーの登録を解除するため、ファイル名は変えておく
small "$APP/Contents/Helpers" "$SETTINGS" "$NAME" MitsukeySettings Settings
small "$APP/Contents/Helpers" "$UPDATER" "$UPDATER" MitsukeyUpdater Updater LSUIElement 1
UPDATE="$APP/Contents/Helpers/$UPDATER.app/Contents"
SPARKLE="$UPDATE/Frameworks/Sparkle.framework"
mkdir -p "$UPDATE/Frameworks"
# XPCServices はサンドボックス内のアプリだけが使う
rsync -a --delete --delete-excluded --exclude XPCServices --exclude Headers --exclude PrivateHeaders --exclude Modules "$BIN/Sparkle.framework" "$UPDATE/Frameworks/"
otool -l "$UPDATE/MacOS/MitsukeyUpdater" | grep -q '@executable_path/../Frameworks' ||
  quiet install_name_tool -add_rpath @executable_path/../Frameworks "$UPDATE/MacOS/MitsukeyUpdater"
# すぐに終了するため、Dock に表示しない
small .build/app "$SETTINGS" "$NAME" MitsukeySettingsOpener SettingsOpener LSUIElement 1 Opens "Library/Input Methods/$NAME.app/Contents/Helpers/$SETTINGS.app"
# アップデートされないランチャーに版があると、brew upgrade が古いと判断して入れ直す
for k in CFBundleShortVersionString CFBundleVersion; do plutil -remove "$k" ".build/app/$SETTINGS.app/Contents/Info.plist"; done
# 内側から順に署名する
SIGNED=(
  "$XPC/Frameworks/ZenzBackend.framework"
  "$XPC/Frameworks/libmitsukey_engine.dylib"
  "$APP/Contents/XPCServices/MitsukeyEngine.xpc"
  "$APP/Contents/Helpers/$SETTINGS.app"
  "$SPARKLE/Versions/B/Autoupdate"
  "$SPARKLE/Versions/B/Updater.app"
  "$SPARKLE"
  "$APP/Contents/Helpers/$UPDATER.app"
  "$APP"
  ".build/app/$SETTINGS.app"
)
for f in "${SIGNED[@]}"; do quiet codesign --force --sign - "$f"; done
codesign --verify --strict --deep "$APP" ".build/app/$SETTINGS.app"
echo "完成: $APP"
