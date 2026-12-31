#!/bin/bash
# 使い方: scripts/format.sh          コードを整形する
#         scripts/format.sh check    未整形の箇所があれば、整形したうえで失敗する
set -euo pipefail
cd "$(dirname "$0")/.."
if [ "${1:-}" = check ]; then
  [ -z "$(git status --porcelain)" ] || { echo "コミットしていない変更があります"; exit 2; }
  "$0"
  git diff --quiet || { git diff --stat; echo "未整形の箇所がありました（上の差分は整形後の内容）"; exit 1; }
  exit 0
fi
swift format format --in-place --parallel --recursive --configuration .swift-format Sources Tests Package.swift scripts
python3 scripts/wrap-comments.py $(find Sources Tests scripts engine/src -name '*.swift' -o -name '*.rs')
rustfmt --edition 2024 --config-path engine engine/src/lib.rs
