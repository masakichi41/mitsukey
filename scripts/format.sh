#!/bin/bash
# 使い方: scripts/format.sh          コードを整形する
#         scripts/format.sh check    未整形の箇所があれば、整形したうえで失敗する
set -euo pipefail
cd "$(dirname "$0")/.."
if [ "${1:-}" = check ]; then
  [ -z "$(git status --porcelain)" ] || { echo "コミットしていない変更があります"; exit 2; }
  scripts/format.sh
  git diff --quiet || { git diff --stat; echo "未整形の箇所がありました（上の差分は整形後の内容）"; exit 1; }
  exit 0
fi
swift format format --in-place --parallel --recursive --configuration .swift-format Sources Tests Package.swift scripts
find Sources Tests scripts engine/src engine/examples \( -name '*.swift' -o -name '*.rs' \) -print0 | xargs -0 python3 scripts/wrap-comments.py
# cargo fmt は Mitsume のソース（scripts/build-engine.sh が取得する）が無いと動かないため、rustfmt を直接使う
# engine/src のほかのファイルは、lib.rs の mod 宣言からたどって整形される
rustfmt --edition 2021 --config-path engine engine/src/lib.rs engine/examples/*.rs
