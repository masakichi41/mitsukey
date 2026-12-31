# 開発ガイド

不具合の報告と機能の要望は [Issues](https://github.com/masakichi41/mitsukey/issues) で受け付けています。脆弱性は Issue に書かず、[SECURITY.md](SECURITY.md) の方法で報告してください。

大きな変更は、実装の前に Issue で相談してください。

## ビルド

必要なものは [README](README.md#開発) を参照してください。

```sh
scripts/build.sh    # 変換エンジンとアプリをビルドし、.build/app に生成する
scripts/install.sh  # ~/Library/Input Methods にインストールする
```

`scripts/build.sh` は、最初に `scripts/build-engine.sh` で変換エンジンをビルドします。変換エンジンだけをビルドし直す場合は、`scripts/build-engine.sh` を直接実行できます。

変換には変換モデルが必要です。配置先は README を参照してください。

## テスト

| コマンド | 対象 | 必要なもの |
| --- | --- | --- |
| `scripts/check.sh` | Swift のテスト（MitsukeyCore と MitsukeyLink） | Xcode |
| `scripts/check.sh engine` | 変換エンジンのテストのうち、モデルを使わないもの | Xcode、Rust、CMake |
| `scripts/build-engine.sh test` | 変換エンジンのすべてのテスト | 上記と変換モデル |

`scripts/check.sh` は、変換エンジンに依存するターゲットを除き（`MITSUKEY_NO_ENGINE`）、最適化して（`MITSUKEY_FAST`）ビルドします。引数は `swift test` に渡されます。

```sh
scripts/check.sh --filter ClauseTests
```

変換モデルを使うテストは `engine/src/tests/real.rs` にあります。モデルを `~/Library/Application Support/Mitsukey/Models` 以外に置いている場合は、環境変数 `MITSUKEY_MODELS` でフォルダを指定します。

IME 本体（`Sources/Mitsukey`）と設定アプリ（`Sources/MitsukeySettings`）には自動テストがありません。変更した場合は、`scripts/install.sh` でインストールして動作を確認してください。

## 整形と静的解析

```sh
scripts/format.sh        # Swift と Rust のコードを整形する
scripts/format.sh check  # 未整形の箇所があれば失敗する（コミット済みの状態で実行する）
scripts/build-engine.sh clippy --all-targets -- -D warnings
```

Swift は `swift format`（設定は `.swift-format`）、Rust は `rustfmt`（設定は `engine/rustfmt.toml`）で整形します。幅を超える1行のコメントは、`scripts/wrap-comments.py` が句読点の後で折り返します。

`cargo` は `scripts/build-engine.sh` から実行してください。直接実行すると、出力先とコンパイラのオプションが変わり、依存するクレートもビルドし直しになります。

## CI

プルリクエストと main へのプッシュで、整形の検査、ShellCheck、`scripts/check.sh`、clippy、`scripts/check.sh engine`、`scripts/build.sh` を実行します（`.github/workflows/ci.yml`）。

変換モデルを使うテストは CI で実行しません。`engine/` を変更した場合は、手元で `scripts/build-engine.sh test` を実行してください。

## 変換エンジン（Mitsume）の更新

変換エンジンは [Mitsume](https://github.com/sizumita/mitsume-engine) を利用しています。`scripts/build-engine.sh` が、`REV` のコミットを `.build/mitsume-engine` に取得し、`engine/edit.py` で書き換えてからビルドします。

Mitsume を新しいコミットに更新する手順は次のとおりです。

1. `REV=<コミットの完全な ID> scripts/build-engine.sh` を実行します。書き換えられない箇所があると、`engine/edit.py` がその箇所を表示して失敗します。
2. 表示された箇所について、`engine/edit.py` の置き換え元を新しいソースに合わせます。Mitsume を別のフォルダに取得してある場合は、`python3 engine/edit.py --check <Mitsume のフォルダ>` で、書き込まずに確認できます。
3. Cargo.lock の更新が必要というエラーになった場合は、`cargo fetch --manifest-path engine/Cargo.toml` で更新します。クレートが増えた場合は、著作権表示を `licenses/MIT.txt` に追加します（`scripts/release.sh` が検査します）。
4. `scripts/build-engine.sh test` と、インストールしての動作確認を行います。
5. `scripts/build-engine.sh` の `REV` を更新します。

## データの追加

`engine/` の TSV ファイルは、先頭のコメントに書式と追加の条件を書いています。`emoji.tsv` と `english-common.tsv` は自動生成のため編集せず、`emoji-own.tsv` と `english.tsv` に追加してください。

## 補助スクリプト

| スクリプト | 用途 |
| --- | --- |
| `scripts/release.sh` | 配布物（zip、アップデートのフィード、Homebrew の cask、pkg）を生成します。配布には Developer ID の証明書と公証の認証情報が必要です。指定しない場合は、動作確認用のビルドを `.build/pkg` に生成します |
| `scripts/crash.py` | クラッシュログ（.ips）のスタックトレースを、行番号付きで表示します |
| `scripts/make-icon.swift` | 入力メニューのアイコンを描きます。`swift scripts/make-icon.swift あ App/menu.tiff` |
| `scripts/make-app-icon.swift` | アプリのアイコンを描きます。`swift scripts/make-app-icon.swift AppIcon.iconset` の後、`iconutil -c icns AppIcon.iconset -o App/AppIcon.icns` で変換します |

## プルリクエスト

- 1つのプルリクエストでは、1つの目的の変更だけを扱ってください。
- `scripts/check.sh` と `scripts/format.sh` を実行してから送ってください。
- コードのコメントは日本語で、処理の内容ではなく理由を書いています。
