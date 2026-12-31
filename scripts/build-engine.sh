#!/bin/bash
# 使い方: scripts/build-engine.sh        Mitsume を取得し、Swift から使うライブラリをビルドする
#         scripts/build-engine.sh test   実際のモデルでテストする
# 環境変数: REV（Mitsume のコミット）、MITSUKEY_MODELS（テストに使うモデルのフォルダ）
set -euo pipefail
cd "$(dirname "$0")/.."
REV=${REV:-2eb5023}
SRC=.build/mitsume-engine
# REV か engine/edit.py を変更した場合は、元のソースからやり直す
STAMP="$REV $(shasum < engine/edit.py)"
if [ "$(cat "$SRC/.mitsukey" 2> /dev/null)" != "$STAMP" ]; then
  [ -d "$SRC/.git" ] || git clone https://github.com/sizumita/mitsume-engine "$SRC"
  git -C "$SRC" fetch -q --tags origin
  git -C "$SRC" checkout -q --force "$REV"
  git -C "$SRC" submodule update --init --force --depth 1
  python3 engine/edit.py "$SRC"
  echo "$STAMP" > "$SRC/.mitsukey"
fi
export MACOSX_DEPLOYMENT_TARGET=27.0
# 成果物に、ユーザー名を含むビルド環境のパスを残さない（C++ の分は engine/edit.py）
export RUSTFLAGS="--remap-path-prefix=$PWD=mitsukey --remap-path-prefix=${CARGO_HOME:-$HOME/.cargo}/registry/src=crates"
CARGO_TARGET_DIR="$PWD/.build/engine" cargo "${1:-build}" --release --manifest-path engine/Cargo.toml
