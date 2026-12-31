#!/bin/bash
# 配布物（zip、アップデートのフィード、Homebrew の cask、pkg）を生成する
# 使い方: scripts/release.sh
#   MITSUKEY_SIGN_APP    アプリの署名に使う証明書（「Developer ID Application: …」か SHA-1）
#   MITSUKEY_NOTARY      公証の認証情報の名前（xcrun notarytool store-credentials で登録）
# 任意
#   MITSUKEY_SIGN_PKG    pkg の署名に使う証明書（「Developer ID Installer: …」か SHA-1）
#   MITSUKEY_MODELS      モデルのフォルダ
#   MITSUKEY_ED_KEY      アップデートの署名鍵のファイル（省略時はキーチェーン）
#   MITSUKEY_NOTARY_KEY、MITSUKEY_NOTARY_KEY_ID、MITSUKEY_NOTARY_ISSUER
#                        MITSUKEY_NOTARY の代わりに使う、App Store Connect の API キー（.p8）
# 証明書を指定しない場合は、配布できない動作確認用のビルドを .build/pkg に生成する（署名鍵は使わない）
set -euo pipefail
cd "$(dirname "$0")/.."
NAME=$(plutil -extract CFBundleName raw App/Info.plist)
OUT=.build/pkg
APP=$OUT/root/$NAME.app
XPC=$APP/Contents/XPCServices/MitsukeyEngine.xpc/Contents
OPENER="$OUT/applications/$NAME Settings.app"
SETTINGS="$APP/Contents/Helpers/$(basename "$OPENER")"
UPDATER="$APP/Contents/Helpers/$NAME Updater.app"
SPARKLE="$UPDATER/Contents/Frameworks/Sparkle.framework" TOOLS=$PWD/.build/artifacts/sparkle/Sparkle/bin
MODELS=${MITSUKEY_MODELS:-$HOME/Library/Application Support/$NAME/Models}
SIGN_APP=${MITSUKEY_SIGN_APP:-} SIGN_PKG=${MITSUKEY_SIGN_PKG:-}
CHANGES=CHANGELOG.md
NOTARY=()
[ -z "${MITSUKEY_NOTARY:-}" ] || NOTARY=(--keychain-profile "$MITSUKEY_NOTARY")
[ -z "${MITSUKEY_NOTARY_KEY:-}" ] || NOTARY=(--key "$MITSUKEY_NOTARY_KEY" --key-id "${MITSUKEY_NOTARY_KEY_ID:?}" --issuer "${MITSUKEY_NOTARY_ISSUER:?}")

step() { printf '\n== %s\n' "$1"; }
stop() { printf '\n中止しました: %s\n' "$1"; shift; for l in "$@"; do printf '  %s\n' "$l"; done; exit 1; }
value() { plutil -extract "$1" raw "$2"; }
# 「署名が無効になる」などの出力は、失敗したときだけ表示する
quiet() {
  local out
  out=$("$@" 2>&1) || stop "失敗しました: $*" "$out"
}

ID=$(value CFBundleIdentifier App/Info.plist) VERSION=$(value CFBundleShortVersionString App/Info.plist)
# 例: https://github.com/<所有者>/<リポジトリ>/releases/latest/download/appcast.xml
FEED=$(value SUFeedURL App/Info.plist 2>/dev/null) || FEED=
KEY=$(value SUPublicEDKey App/Info.plist 2>/dev/null) || KEY=
BASE=${FEED%/latest/download/appcast.xml}
if [ -n "$SIGN_APP" ]; then
  # 公開鍵のないバージョンを配布すると、以降のアップデートが届かない
  [ -n "$KEY" ] && [ "$BASE" != "$FEED" ] || stop "App/Info.plist に SUPublicEDKey か SUFeedURL がありません" \
    "SUPublicEDKey: $TOOLS/generate_keys で表示される公開鍵（コマンドがなければ、先に swift build を実行）" \
    "SUFeedURL: https://github.com/<所有者>/<リポジトリ>/releases/latest/download/appcast.xml"
  grep -qxF "## $VERSION" "$CHANGES" || stop "$CHANGES に $VERSION の変更点がありません"
  # 配布したバージョンを後から調べられるよう、コミット済みの内容からバージョンごとに1回だけ生成する
  [ -z "$(git status --porcelain)" ] || stop "コミットしていない変更があります" "コミットしてから再実行してください"
  [ ! -e "release/$VERSION" ] || stop "$VERSION は生成済みです: release/$VERSION" "App/Info.plist の CFBundleShortVersionString と CFBundleVersion を上げてください"
  # CFBundleVersion を上げ忘れると、アップデートとして配信されない
  BUILD=$(value CFBundleVersion App/Info.plist)
  LAST=$(cat release/*/upload/appcast.xml 2>/dev/null | sed -n 's/.*<sparkle:version>\([0-9]*\)<.*/\1/p' | sort -n | tail -1) || true
  [ "$BUILD" -gt "${LAST:-0}" ] || stop "CFBundleVersion が前回のリリースより大きくありません（今回 ${BUILD}、前回 ${LAST}）" "App/Info.plist の CFBundleVersion を $LAST より大きくしてください"
fi

step "ビルド"
scripts/build.sh
mkdir -p "$OUT/root" "$OUT/applications"
rsync -a --delete ".build/app/$NAME.app/" "$APP/"
rsync -a --delete ".build/app/$(basename "$OPENER")/" "$OPENER/"

step "モデルの同梱"
SUMS=$PWD/scripts/models.sha256
# ライセンスを確認したモデルだけを同梱する
(cd "$MODELS" && shasum -a 256 --quiet -c "$SUMS") || stop "モデルが確認済みのものと一致しません: $MODELS" \
  "nano: https://huggingface.co/sizumita/mitsume-v1-nano の5ファイル" \
  "reading.gguf: https://huggingface.co/Miwa-Keita/zenz-v3.2-xsmall-gguf の ggml-model-Q5_K_M.gguf" \
  "モデルを新しくするときは、scripts/models.sha256 とライセンスの表記も更新してください"
awk '{ print $2 }' "$SUMS" | rsync -a --files-from=- "$MODELS/" "$XPC/Resources/Models/"
# for の中で実行すると、失敗しても一覧が空のまま検査を通過する
CRATES=$(cargo tree --manifest-path engine/Cargo.toml -e normal,no-proc-macro --prefix none --format '{p}' | cut -d' ' -f1 | sort -u | grep -v -e '^mitsukey-' -e '^mitsume-') || CRATES=
[ -n "$CRATES" ] || stop "Rust のクレートの一覧を取得できません" "cargo tree --manifest-path engine/Cargo.toml の出力を確認してください"
for c in $CRATES; do
  grep -qE "^([^ ].*, )?$c(,|\$)" licenses/MIT.txt || stop "Rust のクレート $c の著作権表示がありません" "licenses/MIT.txt に追加してください"
done

step "配布物の検査"
# M1 にない命令があると変換エンジンが落ちる（実行時に CPU を判定する KleidiAI の _kai_ は除く）
BAD=$(xcrun objdump -d --no-show-raw-insn --mattr=+all "$XPC/Frameworks/libmitsukey_engine.dylib" |
  awk '/^[0-9a-f]+ <.*>:$/ { f = $2 } $2 ~ /^(smmla|ummla|usmmla|usdot|sudot|bfmmla|bfdot|bfcvtn?2?|bfmlal[bt]?)(\.|$)/ && f !~ /_kai_/ { print f }' | sort -u)
[ -z "$BAD" ] || stop "M1 で動作しない命令が含まれています" $BAD "scripts/build-engine.sh で再ビルドしてください（engine/edit.py の GGML_NATIVE の行が必要）"
# クラッシュログの解析用に dSYM を保存し、配布物からはデバッグ情報とビルド環境のパスを削除する
mkdir -p "$OUT/dSYM"
rsync -a --delete ".build/release/$NAME.dSYM" .build/release/MitsukeyEngineService.dSYM .build/release/MitsukeySettings.dSYM .build/release/MitsukeyUpdater.dSYM "$OUT/dSYM/"
quiet strip -S "$APP/Contents/MacOS/$NAME" "$SETTINGS/Contents/MacOS/MitsukeySettings" "$UPDATER/Contents/MacOS/MitsukeyUpdater" "$OPENER/Contents/MacOS/MitsukeySettingsOpener" \
  "$XPC/MacOS/MitsukeyEngineService" "$XPC/Frameworks/libmitsukey_engine.dylib"
FOUND=$(grep -rlaF "$HOME" "$APP" "$OPENER" || true)
[ -z "$FOUND" ] || stop "ビルド環境のパス（${HOME}）が残っています" "$FOUND" "scripts/build-engine.sh で再ビルドしてください"
# アップデーター以外に、通信用のライブラリを使う実行ファイルがないか確認する
SEEN=0 NET=
while IFS= read -r -d '' f; do
  file -b "$f" | grep -q Mach-O || continue
  SEEN=$((SEEN + 1))
  USES=$(nm -u -arch arm64 "$f" | grep -E '_(socket|connect|getaddrinfo|nw_.*|CF(Socket|HTTP|Stream).*)$|URLSession|URLConnection' | tr '\n' ' ') || true
  [ -z "$USES" ] || NET="$NET${f#"$OUT"/}: $USES"$'\n'
  [ "$f" = "$UPDATER/Contents/MacOS/MitsukeyUpdater" ] || ! otool -L "$f" | grep -q Sparkle || NET="$NET${f#"$OUT"/}: Sparkle"$'\n'
done < <(find "$APP" "$OPENER" -type f -not -path "$SPARKLE/*" -print0)
[ -z "$NET" ] || stop "アップデーター以外に、通信用のライブラリを使うものがあります" "$NET" "READMEの「プライバシー」と矛盾しないか確認してください"
# 対象が見つからないまま検査を通過するのを防ぐ（実行ファイル5つとライブラリ2つ）
[ "$SEEN" -ge 7 ] || stop "確認できた実行ファイルが $SEEN 個だけです" "アプリ内の配置が変わっていないか確認してください"
echo "問題なし（実行ファイル $SEEN 個）"

step "署名"
if [ -n "$SIGN_APP" ]; then TIME=--timestamp; else
  SIGN_APP=- TIME=--timestamp=none
  [ -z "$SIGN_PKG" ] && [ ${#NOTARY[@]} -eq 0 ] || stop "MITSUKEY_SIGN_APP がありません" "security find-identity -v で表示される「Developer ID Application: …」の名前を MITSUKEY_SIGN_APP に指定してください"
fi
sign() { codesign --force --options runtime $TIME --sign "$SIGN_APP" "$@"; }
# 内側から順に署名する（--deep は使わない）
sign "$XPC/Frameworks/ZenzBackend.framework" || stop "署名できません: $SIGN_APP" "証明書の名前と期限を security find-identity -v で確認してください"
sign --identifier "$ID.libmitsukey_engine" "$XPC/Frameworks/libmitsukey_engine.dylib"
if [ "$SIGN_APP" = - ]; then
  # アドホック署名では library validation を満たせないため、動作確認用のビルドだけ無効にする
  printf '%s' '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>com.apple.security.cs.disable-library-validation</key><true/></dict></plist>' > "$OUT/test.entitlements"
  sign --entitlements "$OUT/test.entitlements" "$APP/Contents/XPCServices/MitsukeyEngine.xpc"
else
  sign "$APP/Contents/XPCServices/MitsukeyEngine.xpc"
fi
sign "$SPARKLE/Versions/B/Autoupdate"
sign "$SPARKLE/Versions/B/Updater.app"
sign "$SPARKLE"
if [ "$SIGN_APP" = - ]; then sign --entitlements "$OUT/test.entitlements" "$UPDATER"; else sign "$UPDATER"; fi
sign "$SETTINGS"
sign "$APP"
sign "$OPENER"
codesign --verify --strict --deep "$APP" "$OPENER"
if [ "$SIGN_APP" != - ]; then
  # 発行者が OU=G2 でない証明書は、2027年2月1日以降使えない
  quiet codesign -d --extract-certificates="$OUT/cert" "$APP"
  UNTIL=$(LC_ALL=C date -j -u -f '%b %e %T %Y %Z' "$(openssl x509 -inform DER -in "$OUT/cert0" -noout -enddate | cut -d= -f2)" +%s)
  LEFT=$(((UNTIL - $(date +%s)) / 86400))
  echo "証明書の期限: $(date -j -r "$UNTIL" +%Y-%m-%d)（残り $LEFT 日）"
  [ "$LEFT" -gt 90 ] || echo "注意: 証明書の期限が近づいています。期限前に署名したバージョンは引き続き使えますが、次のバージョンのために新しい証明書を作成してください"
fi

step "動作確認（約40秒）"
"$APP/Contents/MacOS/$NAME" --check-engine 50 || stop "変換エンジンが動作しません" "上の出力を確認してください"

# アプリが2つ並ぶと generate_appcast が対象を判別できないため、直下には IME 本体だけを置く
archive() {
  mkdir -p "$OUT/zip/Applications"
  rsync -a --delete "$APP" "$OUT/zip/"
  rsync -a --delete "$OPENER" "$OUT/zip/Applications/"
  [ "$(ls "$OUT/zip" | wc -l)" -eq 2 ] || stop "zip の対象外のファイルが残っています: $OUT/zip"
  # 拡張属性は別のファイル（._…）になり、署名と一致しなくなることがある
  ditto -c -k --norsrc --noextattr --noacl "$OUT/zip" "$1"
}
notarize() {
  xcrun notarytool submit "$1" "${NOTARY[@]}" --wait --output-format json > "$OUT/notary.json" || true
  [ "$(value status "$OUT/notary.json" 2>/dev/null)" != Accepted ] || return 0
  SUBMISSION=$(value id "$OUT/notary.json" 2>/dev/null) || SUBMISSION=
  [ -z "$SUBMISSION" ] || xcrun notarytool log "$SUBMISSION" "${NOTARY[@]}" "$OUT/notary-log.json" || true
  stop "公証に失敗しました" "$(cat "$OUT/notary.json")" "理由: $OUT/notary-log.json"
}
if [ "$SIGN_APP" != - ]; then
  step "公証"
  [ ${#NOTARY[@]} -gt 0 ] || stop "MITSUKEY_NOTARY がありません（アプリの署名は完了）" \
    "xcrun notarytool store-credentials mitsukey で認証情報を登録し、MITSUKEY_NOTARY=mitsukey を指定して再実行してください"
  archive "$OUT/notary.zip"
  notarize "$OUT/notary.zip"
  # zip にはステープルできないため、アプリにステープルしてから圧縮し直す
  for a in "$APP" "$OPENER"; do
    xcrun stapler staple "$a"
    spctl --assess --type execute -vv "$a"
  done
fi

step "zip とアップデートのフィード"
# upload の中身を、そのまま GitHub Releases に置く
DEST=$OUT/$VERSION UPLOAD=$OUT/$VERSION/upload
[ ! -e "$DEST" ] || mv "$DEST" "$OUT/old-$(date +%s)"
mkdir -p "$UPLOAD"
ZIP=$UPLOAD/$NAME-$VERSION.zip
archive "$ZIP"
# 動作確認用のビルドでは、キーチェーンの署名鍵を使わない
if [ "$SIGN_APP" = - ] && [ -z "${MITSUKEY_ED_KEY:-}" ]; then
  echo "動作確認用のため、フィードは生成しません（MITSUKEY_ED_KEY を指定すると生成）"
elif [ -n "$KEY" ]; then
  # 過去のバージョンからの差分も生成し、ダウンロード量を減らす
  LIST=$OUT/list-$(date +%s); mkdir -p "$LIST"
  cp -c "$ZIP" "$LIST/"
  # アップデートの確認画面に、変更点として表示する
  awk -v v="## $VERSION" '$0 == v { on = 1; next } /^## / { on = 0 } on && NF' "$CHANGES" > "$LIST/$NAME-$VERSION.md"
  # 新しい順に並べるために ls を使う（ファイル名に空白は含まれない）
  # shellcheck disable=SC2045
  for z in $(ls -t release/*/upload/"$NAME"-*.zip 2>/dev/null | head -5); do cp -c "$z" "$LIST/"; done
  "$TOOLS/generate_appcast" ${MITSUKEY_ED_KEY:+--ed-key-file "$MITSUKEY_ED_KEY"} --maximum-versions 1 --embed-release-notes \
    --download-url-prefix "$BASE/download/v$VERSION/" --full-release-notes-url "$BASE/tag/v$VERSION" "$LIST" || stop "アップデートのフィードを生成できません" "上の出力を確認してください"
  # 鍵が SUPublicEDKey と一致しないと署名のないフィードになり、アップデートがすべて拒否される
  FILES=$(grep -c '<enclosure' "$LIST/appcast.xml") || FILES=0
  SIGNED=$(grep '<enclosure' "$LIST/appcast.xml" | grep -c 'sparkle:edSignature=') || SIGNED=0
  [ "$FILES" -gt 0 ] && [ "$FILES" = "$SIGNED" ] || stop "アップデートのフィードに署名がありません（$FILES 個中 $SIGNED 個）" "App/Info.plist の SUPublicEDKey が署名鍵と対になっているか確認してください"
  cp "$LIST/appcast.xml" "$UPLOAD/"
  for d in "$LIST"/*.delta; do [ ! -e "$d" ] || cp "$d" "$UPLOAD/"; done
else
  echo "App/Info.plist に公開鍵がないため、フィードを生成しません（このバージョンはアップデートを確認しない）"
fi

# Homebrew を使わない場合の配布用で、別の証明書が必要なため任意にする
if [ -n "$SIGN_PKG" ] || [ "$SIGN_APP" = - ]; then
  step "pkg"
  mkdir -p "$OUT/resources" "$OUT/scripts"
  for f in distribution.xml resources/welcome.html resources/conclusion.html scripts/postinstall; do
    sed -e "s/@ID@/$ID/g" -e "s/@VERSION@/$VERSION/g" -e "s/@NAME@/$NAME/g" "scripts/pkg/$f" > "$OUT/$f"
  done
  chmod +x "$OUT/scripts/postinstall"
  component() {
    local root=$1 place=$2 id=$3 out=$4; shift 4
    pkgbuild --quiet --analyze --root "$root" "$OUT/component.plist"
    # 別の場所にある同じ ID のアプリを上書きせず、旧バージョンにも戻せるようにする
    plutil -replace 0.BundleIsRelocatable -bool NO "$OUT/component.plist"
    plutil -replace 0.BundleIsVersionChecked -bool NO "$OUT/component.plist"
    # 削除してから置き換えると、入力ソースの一覧から外れることがある（google/mozc#1439）
    plutil -replace 0.BundleOverwriteAction -string "" "$OUT/component.plist"
    pkgbuild --quiet --root "$root" --component-plist "$OUT/component.plist" --identifier "$id" --version "$VERSION" --install-location "$place" "$@" "$out"
  }
  component "$OUT/root" "/Library/Input Methods" "$ID.pkg" "$OUT/$NAME-component.pkg" --scripts "$OUT/scripts"
  component "$OUT/applications" /Applications "$ID.settings.pkg" "$OUT/$NAME-settings.pkg"
  PKG=$UPLOAD/$NAME-$VERSION.pkg
  productbuild --quiet --distribution "$OUT/distribution.xml" --resources "$OUT/resources" --package-path "$OUT" ${SIGN_PKG:+--sign "$SIGN_PKG" --timestamp} "$PKG"
  if [ -n "$SIGN_PKG" ]; then
    pkgutil --check-signature "$PKG" | sed -n 1,3p
    notarize "$PKG"
    xcrun stapler staple "$PKG"
    spctl --assess --type install -vv "$PKG"
  fi
fi

step "Homebrew の cask"
SUM=$(shasum -a 256 "$ZIP" | cut -d' ' -f1)
sed -e "/^#/d" -e "s/^  version .*/  version \"$VERSION\"/" -e "s/^  sha256 .*/  sha256 \"$SUM\"/" ${BASE:+-e "s#https://github.com/OWNER/REPO#${BASE%/releases}#"} packaging/homebrew/mitsukey.rb > "$DEST/mitsukey.rb"
mv "$OUT/dSYM" "$DEST/"
if [ "$SIGN_APP" = - ]; then
  echo "動作確認用: $DEST"
  echo "Developer ID で署名していないため、ほかの Mac では開けません"
  exit 0
fi
mkdir -p release
mv "$DEST" "release/$VERSION"
printf '\n完成: release/%s\n' "$VERSION"
(cd "release/$VERSION" && ls -lh upload | awk 'NR > 1 { print "  upload/" $NF "  " $5 }')
echo "次の手順"
echo "1. upload の中身をすべて、${BASE%/releases} の Release「v${VERSION}」に登録する（Pre-release や下書きではアップデートが配信されない）"
echo "2. mitsukey.rb を tap の Casks/ に置く"
echo "3. release/$VERSION は、次のバージョンの差分の生成とクラッシュログの解析（dSYM）に使うため残しておく"
