#!/bin/bash
# 使い方: scripts/build-engine.sh                Mitsume を取得し、Swift から使うライブラリをビルドする
#         scripts/build-engine.sh test [引数…]   テストする（実際のモデルが必要、引数は cargo test に渡す）
#         scripts/build-engine.sh clippy [引数…] ほかの cargo のサブコマンドも同じように実行できる
# 環境変数: REV（Mitsume のコミット）、MITSUME_URL（Mitsume の取得元）、MITSUKEY_MODELS（テストに使うモデルのフォルダ）
set -euo pipefail
cd "$(dirname "$0")/.."
# 短縮した ID は、ほかのコミットと先頭が重なると取得できなくなるため使わない
REV=${REV:-2eb502377e1b4fcb04fdd3fa20f801dca2b86772}
URL=${MITSUME_URL:-https://github.com/sizumita/mitsume-engine}
SRC=.build/mitsume-engine
# REV、取得元、engine/edit.py のどれかを変更した場合は、元のソースからやり直す
STAMP="$REV $URL $(shasum < engine/edit.py)"
if [ "$(cat "$SRC/.mitsukey" 2> /dev/null)" != "$STAMP" ]; then
  [ -d "$SRC/.git" ] || git clone "$URL" "$SRC"
  git -C "$SRC" remote set-url origin "$URL"
  git -C "$SRC" fetch -q --tags origin
  git -C "$SRC" checkout -q --force "$REV"
  git -C "$SRC" submodule update --init --force --depth 1
  python3 engine/edit.py "$SRC"
  # Mitsume に加えた変更の量を、ビルドの記録に残す
  git -C "$SRC" --no-pager diff --stat
  echo "$STAMP" > "$SRC/.mitsukey"
fi
export MACOSX_DEPLOYMENT_TARGET=27.0
# 成果物に、ユーザー名を含むビルド環境のパスを残さない（C++ の分は engine/edit.py）
export RUSTFLAGS="--remap-path-prefix=$PWD=mitsukey --remap-path-prefix=${CARGO_HOME:-$HOME/.cargo}/registry/src=crates"
# --locked を付け、Cargo.lock と異なる版のクレートではビルドしない
CARGO_TARGET_DIR="$PWD/.build/engine" cargo "${1:-build}" --release --locked --manifest-path engine/Cargo.toml "${@:2}"
