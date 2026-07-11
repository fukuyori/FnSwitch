# FnSwitch

[English](README.md) | [日本語](README.ja.md)

`Shift + fn` で、Macのファンクションキーを次の2モード間で切り替えるメニューバーアプリです。

- 標準ファンクションキー: F1、F2…
- 特殊機能キー: 画面の明るさ、音量、メディア操作…

## ビルドと起動

```sh
./scripts/build.sh
open dist/FnSwitch.app
```

`build-app.sh` も互換用のエントリーポイントとして利用できます。ビルド構成、出力先、署名IDなどのオプションは `./scripts/build.sh --help` で確認できます。

初回起動時は「システム設定」→「プライバシーとセキュリティ」→「入力監視」で `FnSwitch` を許可してください。メニューに現在の許可状態が表示され、許可後はアプリを再起動せずに入力監視が開始されます。

メニューバーの表示は、`F1` が標準ファンクションキーモード、`☀︎` が特殊機能モードを表します。切り替え時には、現在のモードが画面中央に短時間表示されます。メニュー内にはインストールされているFnSwitchのバージョンも表示されます。

## インストーラーパッケージの作成

初めて公証する前に、Apple Accountで発行したアプリ用パスワードをログインキーチェーンへ保存します。パスワードはこのリポジトリには保存されません。

```sh
./scripts/store-notary-credentials.sh
```

次のコマンドでアプリのビルド、Developer ID署名、`dist/FnSwitch-0.1.2.pkg` の作成、公証、公証チケットの添付、最終検証まで実行します。Installer画面とパッケージメタデータの両方にバージョン `0.1.2` が表示されます。

```sh
./scripts/build-installer.sh
```

パッケージは `FnSwitch.app` を `/Applications` にインストールします。既定では Team ID `Q6GG27UYG5` の以下の証明書を使用します。

- `Developer ID Application: Noriaki Fukuyori (Q6GG27UYG5)`
- `Developer ID Installer: Noriaki Fukuyori (Q6GG27UYG5)`

公証せず署名まで行う場合は `--no-notarize`、ローカル確認用に署名も省略する場合は `--no-sign` を指定します。その他のオプションは `./scripts/build-installer.sh --help` で確認できます。

## ログイン時に起動する

FnSwitchのメニューバーメニューで「ログイン時に起動」を選択してください。有効になると項目にチェックマークが表示されます。macOS側の承認が必要な場合は、「システム設定」→「一般」→「ログイン項目」が開くので、FnSwitchを許可してください。

## 対応環境

- macOS 13以降
- Swift 5.9以降（ソースからビルドする場合）

設定反映にはmacOS内蔵の `activateSettings` を使用しています。これは非公開のシステム実行ファイルのため、将来のmacOSで変更される可能性があります。
