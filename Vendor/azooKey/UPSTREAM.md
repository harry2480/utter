# azooKey の取り込み（Vendor/azooKey）

iOS キーボードの文字の面（iOS-IME-01〜03・08・09）のために取り込んだ azooKey のコード。
決定の記録は [ライセンス・依存関係](../../docs/ライセンス・依存関係.md) の D-10、構成は [アーキテクチャ](../../docs/アーキテクチャ.md) の「iOS キーボードの文字の面（azooKey）」。

## 元のリポジトリ

- リポジトリ：<https://github.com/azooKey/azooKey>
- タグ：`v3.1.1`
- コミット：`754a9ad17cf300596d761845466b9faa652835f5`
- ライセンス：MIT（[LICENSE](LICENSE)。上流の `LICENSE` をそのまま写したもの）
- 取り込みの調査時点（2026-11-24）の main は `568849c3cc57da47ad0aafd48c38090c21fabd8b`。正式版（prerelease を除く）の最新は v3.1.1 で、その祖先にあたる

## 変換エンジン（SwiftPM で固定）

- リポジトリ：<https://github.com/azooKey/AzooKeyKanaKanjiConverter>（MIT）
- 変換エンジンの revision：`93766c46e31fa6a18b7ced49dab31337780f6f45`（上流の `AzooKeyCore/Package.swift` が固定するもの）
- `ZenzaiCPU` の trait は外す（`patches/0001-package-manifest.patch`。iOS-IME-08）。`KanaKanjiConverterModule`（辞書を含まない版）だけを使い、
  絵文字辞書を含む `KanaKanjiConverterModuleWithDefaultDictionary` はリンクしない
- 標準辞書：変換エンジンのサブモジュール <https://github.com/ensan-hcl/azooKey_dictionary_storage>（Apache-2.0）の `Dictionary/`。
  上の revision が固定するコミット `4d418525b090cf49c219819d05a7e3cc2a4346eb` を、SwiftPM が取得したものからキーボード拡張に写す（`Apps/iOS/project.yml`）。
  絵文字辞書（`azooKey_emoji_dictionary_storage`。LICENSE がない）は写さない

## ファイル

| パス | 中身 |
|---|---|
| `files.txt` | 上流から写すファイルの一覧 |
| `upstream/` | `files.txt` のファイルに `patches/` を当てたもの。ビルドはここを使う。**手で直さない** |
| `patches/` | utter の変更。目的ごとに1ファイルで、名前の順に当てる |
| `LICENSE` | 上流の `LICENSE`（MIT） |

## 作り直す・新しい版を取り込む

```sh
scripts/update-azookey.sh v3.1.1   # 記録したタグで実行すると、git diff に差分が出ない
```

- 上流を指定したタグで浅く取得し（サブモジュールは取らない。上流のスクリプトは実行しない）、`files.txt` のとおりに写して `patches/` を当てる。
  この文書のタグ・コミット・変換エンジンの revision の行も書き換える
- `upstream/` を変えたいときは、`upstream/` を直してから差分を `patches/` のファイルに足し（目的が別なら新しいファイルにする）、
  スクリプトで作り直して差分が出ないことを確かめる
- 新しい版でパッチが当たらないときは、スクリプトは何も書き換えずに失敗する。パッチを直してから作り直す
- `Vendor/` は utter のコード規約（swift format など）の対象外。送る API がないこと・キーボード拡張に UtterSpeech・UtterAI が入らないことは `scripts/verify.sh` が確かめる（iAC-08, iAC-14）

## utter の変更（patches/）

| パッチ | 目的 |
|---|---|
