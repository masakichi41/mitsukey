#!/bin/bash
# 使い方: scripts/check.sh [引数…]          テストを実行する（Rust と CMake は不要、引数は swift test に渡す）
#         scripts/check.sh format           未整形の箇所があれば失敗する
#         scripts/check.sh engine [引数…]   変換エンジンの、モデルを使わないテストを実行する
#                                           （引数は cargo test に渡す。-- 以降のテスト用の引数は指定できない）
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-}" in
  format) exec scripts/format.sh check ;;
  engine)
    shift
    # モデルが必要なテストは engine/src の tests::real にまとめてある
    exec scripts/build-engine.sh test "$@" -- --skip tests::real::
    ;;
esac
# 変換エンジンを除き、最適化してビルドする（最適化しないと、乱数テストに数十秒かかる）
export MITSUKEY_NO_ENGINE=1 MITSUKEY_FAST=1
# 通常のビルドとフラグが異なるため、出力先を分けて互いの再ビルドを防ぐ
swift build --build-tests --scratch-path .build/check
swift test --skip-build --scratch-path .build/check "$@"
