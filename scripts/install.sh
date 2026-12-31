#!/bin/bash
# 使い方: scripts/install.sh [アプリのパス]（省略時は scripts/build.sh の出力）
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
NAME=$(plutil -extract CFBundleName raw "$ROOT/App/Info.plist")
SRC=${1:-$ROOT/.build/app/$NAME.app}
DEST="$HOME/Library/Input Methods/$NAME.app"
LS=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
[ -d "$SRC" ] || { echo "先に scripts/build.sh を実行してください"; exit 1; }
[ -f "$HOME/Library/Application Support/$NAME/Models/nano/config.json" ] || echo "注意: 変換モデルがありません（READMEの「開発」を参照）"

mkdir -p "$DEST"
rsync -a --delete "$SRC/" "$DEST/"
codesign --verify --deep --strict "$DEST"
# IME 本体を止めると、変換エンジンも終了する
pkill -f "$DEST/Contents/MacOS/$NAME" || true
pkill -f "$DEST/Contents/Helpers/" || true
OPENER="$(dirname "$SRC")/$NAME Settings.app"
if [ -d "$OPENER" ]; then mkdir -p "$HOME/Applications/$(basename "$OPENER")"; rsync -a --delete "$OPENER/" "$HOME/Applications/$(basename "$OPENER")/"; fi

# 同じ ID のコピーが作業フォルダやゴミ箱にあると、システムがそちらを起動しようとして失敗する
"$LS" -dump | sed -n "s/^path: *\(.*\/$NAME\.app\) (0x[0-9a-f]*)\$/\1/p" | sort -u | while read -r p; do
  [ "$p" = "$DEST" ] || "$LS" -u "$p" || true
done
"$LS" -f "$DEST"

open -g "$DEST"
"$DEST/Contents/MacOS/$NAME" --register && echo "インストールしました。入力メニューから「${NAME}」を選択できます"
