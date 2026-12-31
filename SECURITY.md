# セキュリティ

## 脆弱性の報告

脆弱性を見つけた場合は、公開の Issue には書かず、GitHub の [Report a vulnerability](https://github.com/masakichi41/mitsukey/security/advisories/new) から非公開で報告してください。

Mitsukey はキー入力を扱うため、次のような問題は脆弱性として扱います。

- 入力内容や学習データが、端末の外や、ほかのユーザーに渡る
- アップデートの署名の検証を回避できる
- ほかのアプリが、変換エンジンや設定を不正に操作できる

報告には、Mitsukey と macOS のバージョン、再現手順を含めてください。

## 対象のバージョン

最新のリリースを対象とします。
