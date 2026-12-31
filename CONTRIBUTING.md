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

Swift のテストは `Tests/` の3つのターゲットに分かれています。

| ターゲット | 内容 |
| --- | --- |
| `MitsukeyCoreTests` | MitsukeyCore のテスト。台本どおりに変換結果を返す `Rig` と、乱数テスト用の `FakeEngine` は `Support/` にあります |
| `MitsukeyLinkTests` | MitsukeyLink のテスト。実際のファイルや UserDefaults を使うものが多くあります |
| `MitsukeyTestSupport` | 両方で使う道具（乱数、一時フォルダ、待機、乱数テストの回し方） |

一部のテストは、環境によって実行されません。

- `AppleConformance` は、ローマ字の規則とキーの割り当てを macOS に入っている Apple の日本語入力の設定ファイルと比べます。ファイルが無い macOS では実行されません。
- `Performance` は処理時間を確かめるテストで、環境変数 `MITSUKEY_PERF_TESTS` を指定したときだけ実行されます。

```sh
MITSUKEY_PERF_TESTS=1 scripts/check.sh --filter Performance
```

変換モデルを使うテストは `engine/src/tests/real.rs` にあります。モデルを `~/Library/Application Support/Mitsukey/Models` 以外に置いている場合は、環境変数 `MITSUKEY_MODELS` でフォルダを指定します。

IME 本体（`Sources/Mitsukey`）と設定アプリ（`Sources/MitsukeySettings`）には自動テストがありません。変更した場合は、`scripts/install.sh` でインストールして動作を確認してください。

### 乱数テスト

`Fuzz` のテストは、乱数で選んだキー操作を続けて、入力した文字が失われないことなどを確かめます。既定では、テストごとに決めた seed の乱数列を使うため、毎回同じ操作を試します。別の操作を試すときは、環境変数で指定します。

| 環境変数 | 働き |
| --- | --- |
| `MITSUKEY_FUZZ_SEED` | 既定の列の代わりに、この値から作った乱数列を試します |
| `MITSUKEY_FUZZ_ROUND` | `MITSUKEY_FUZZ_SEED` と合わせて指定し、そのラウンドだけを実行します |
| `MITSUKEY_FUZZ_ROUNDS` | ラウンド数を何倍にするかを指定します |

```sh
MITSUKEY_FUZZ_SEED=20261231 MITSUKEY_FUZZ_ROUNDS=4 scripts/check.sh --filter Fuzz
```

`MITSUKEY_FUZZ_SEED` を指定して失敗した場合は、再現に使う `MITSUKEY_FUZZ_SEED` と `MITSUKEY_FUZZ_ROUND` の値が失敗の内容に表示されます。

### 開発用のコマンド

IME 本体の実行ファイルには、開発用のコマンドがあります（`Sources/Mitsukey/DevTools`）。使い方は各ファイルの冒頭に書いています。

| コマンド | 用途 |
| --- | --- |
| `--check-engine` | 変換エンジンの往復時間と、異常終了や停止からの復帰を確認します。変換モデルが必要で、`scripts/release.sh` が配布物の動作確認に使います |
| `--check-words` | ユーザ辞書を読み込めるかと、変更が変換エンジンに届くかを確認します |
| `--replay` | 場面のファイルに書いたキー入力を、画面を使わずに IME 本体へ送り、表示と確定を出力します |
| `--soak` | 文章を入力し続け、文字の欠落とキー入力の遅延がないかを確認します |

`--replay` の場面のファイルと、`--soak` に渡す文章のファイルは、リポジトリに含まれていません。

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

乱数テストを別の乱数列で実行するワークフロー（`.github/workflows/fuzz.yml`）は、週に1回と手動で実行します。プルリクエストの検査には含めていません。

## 変換エンジンの構成

`engine/` は、Mitsume を呼び出して Swift に結果を返す Rust のライブラリです。

| ファイル | 内容 |
| --- | --- |
| `engine/src/lib.rs` | 変換の本体 |
| `engine/src/ffi.rs` | Swift から呼ぶ C API（宣言は `Sources/CMitsukeyNative/include/CMitsukeyNative.h`） |
| `engine/src/candidates.rs` | 候補の一覧の内容と並び順 |
| `engine/src/rows.rs` | 候補の語の並びと、カタカナ語を英語に替えた候補 |
| `engine/src/registry.rs` | 登録語の設定 |
| `engine/src/learned.rs` | 変換学習 |
| `engine/src/tests/real.rs` | 変換モデルを使うテスト（`tests::real`） |
| `engine/examples/` | 評価と計測に使う実行ファイル。使い方は各ファイルの冒頭に書いています |

## 変換エンジン（Mitsume）の更新

変換エンジンは [Mitsume](https://github.com/sizumita/mitsume-engine) を利用しています。`scripts/build-engine.sh` が、`REV` のコミットを `.build/mitsume-engine` に取得し、`engine/edit.py` で書き換えてからビルドします。

Mitsume を新しいコミットに更新する手順は次のとおりです。

1. `scripts/build-engine.sh` の `REV` を、新しいコミットの完全な ID に書き換えます。以降の手順は、この `REV` でビルドします。
2. `scripts/build-engine.sh` を実行します。書き換えられない箇所があると、`engine/edit.py` がその箇所を表示して失敗します。
3. 表示された箇所について、`engine/edit.py` の置き換え元を新しいソースに合わせます。Mitsume を別のフォルダに取得してある場合は、`python3 engine/edit.py --check <Mitsume のフォルダ>` で、書き込まずに確認できます。
4. Cargo.lock の更新が必要というエラーになった場合は、`cargo fetch --manifest-path engine/Cargo.toml` で更新します。クレートが増えた場合は、著作権表示を `licenses/MIT.txt` に追加します（`scripts/release.sh` が検査します）。
5. `scripts/build-engine.sh test` と、インストールしての動作確認を行います。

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
