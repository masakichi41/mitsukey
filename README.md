# Mitsukey

[mitsume-engine](https://github.com/sizumita/mitsume-engine) をベースに、macOS 向けに最適化した日本語入力システム（IME）です。

## 特徴

- **macOS 標準に合わせた操作感**: キーバインド、ローマ字入力のルール、文節の区切り方、候補ウィンドウの見た目を標準の日本語入力に合わせ、スムーズな移行を実現します
- **入力を妨げない変換処理**: 入力した文字は変換を待たずに表示されます。変換エンジンは別プロセスで動作するため、高負荷時やエンジンの異常終了時も入力を続けられます
- **macOS との連携**: システムのユーザ辞書と、標準の日本語入力の数字・句読点の設定をそのまま利用できます。候補には内蔵辞書の語義も表示されます
- **変換機能**: ライブ変換、予測変換、タイプミスの修正、絵文字の変換、英単語の混在入力に対応しています

## 他の IME との比較

| | Mitsukey | [azooKey](https://github.com/azooKey/azooKey-Desktop) | [Mozkey](https://github.com/koyasi777/mozkey) |
| --- | --- | --- | --- |
| 変換エンジン | mitsume-engine | Zenzai | Mozc（AI 補正付き） |
| ライブ変換 | 結果が変わりにくい文節から順に変換 | 1文字入力するたびに全体を変換 | 入力が止まってから全体を変換 |
| 候補ウィンドウ | macOS 標準と同じ見た目と操作 | 独自 | 独自（外観をカスタマイズ可能） |
| 対応 OS | macOS 27 以降 | macOS 14 以降 | Windows、macOS |

※2026年12月時点

## 動作要件

- macOS 27 以降

## インストール

> [!IMPORTANT]
> インストールの前にシステム設定を終了してください。開いたままにしていると、入力ソースの追加を許可するダイアログが表示されない場合があります。

### Homebrew（推奨）

```sh
brew install --cask masakichi41/tap/mitsukey
```

### 手動インストール

1. [Releases](https://github.com/masakichi41/mitsukey/releases/latest) から最新の `Mitsukey-x.y.z.zip` をダウンロードして展開
2. `Mitsukey.app` を `~/Library/Input Methods` に移動
3. `Applications` フォルダ内の `Mitsukey Settings.app` を「アプリケーション」フォルダに移動

インストール後の初期設定は[セットアップガイド](docs/guide.md)を参照してください。

## プライバシー

変換はすべてオンデバイスで処理され、入力内容が外部に送信されることはありません。学習データも端末内にのみ保存されます。

## 開発

バグ報告や機能の要望は [Issues](https://github.com/masakichi41/mitsukey/issues) までお願いします。

ビルドには以下が必要です。

- Apple シリコンの Mac と macOS 27 以降
- Xcode 27（27.3 で確認）
- Rust 1.83 以降、CMake、Python 3
- インターネット接続（変換エンジンのソースと依存ライブラリを、初回のビルドで取得します）

```sh
scripts/build.sh    # 変換エンジンとアプリのビルド
scripts/install.sh  # ~/Library/Input Methods へのインストール
scripts/check.sh    # テスト（Rust と CMake は不要）
```

変換モデルはリポジトリに含まれていません。以下をダウンロードし、`~/Library/Application Support/Mitsukey/Models` に配置してください。

- `nano/`: [mitsume-v1-nano](https://huggingface.co/sizumita/mitsume-v1-nano)
- `reading.gguf`: [zenz-v3.2-xsmall](https://huggingface.co/Miwa-Keita/zenz-v3.2-xsmall-gguf) の `ggml-model-Q5_K_M.gguf`

テストと整形の方法、変換エンジンの更新手順は [CONTRIBUTING.md](CONTRIBUTING.md) を参照してください。

## ライセンス

[MIT License](LICENSE) のもとで公開しています。無償で利用できますが、動作の保証はありません。

同梱しているサードパーティ製ソフトウェアのライセンスは [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) を参照してください。
