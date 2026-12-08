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
# 記録したタグとコミットで実行すると、git diff に差分が出ない
scripts/update-azookey.sh v3.1.1 754a9ad17cf300596d761845466b9faa652835f5
```

- 上流を指定したタグで浅く取得し（サブモジュールは取らない。上流のスクリプトは実行しない）、タグの指すコミットが指定したコミットと
  違えば止まる（タグの付け替えで別のコードを取り込まない）。`files.txt` のとおりに写して（シンボリックリンクは拒む）`patches/` を当てる。
  この文書のタグ・コミット・変換エンジンの revision の行も書き換える
- 新しい正式版は `.github/workflows/azookey-update.yml` が毎週確かめ、このスクリプトで作り直した PR（または取り込めない理由の Issue）を作る。自動ではマージしない（[ビルド・配布規約](../../docs/ビルド・配布規約.md) の「依存関係」）
- 新しい版を取り込むときは、コミットを上流のリリースの画面などで確かめてから渡す。変換エンジンの revision が変わったら、
  この文書の標準辞書のコミットと `Apps/iOS/AzooKeyDictionary-outputs.xcfilelist` も作り直す（スクリプトの最後の案内）
- `upstream/` を変えたいときは、`upstream/` を直してから差分を `patches/` のファイルに足し（目的が別なら新しいファイルにする）、
  スクリプトで作り直して差分が出ないことを確かめる
- 新しい版でパッチが当たらないときは、スクリプトは何も書き換えずに失敗する。パッチを直してから作り直す
- `Vendor/` は utter のコード規約（swift format など）の対象外。送る API がないこと・キーボード拡張に UtterSpeech・UtterAI が入らないことは `scripts/verify.sh` が確かめる（iAC-08, iAC-14）

## utter の変更（patches/）

| パッチ | 目的 |
|---|---|
| `0001-package-manifest.patch` | AzooKeyCore の `Package.swift` から `ZenzaiCPU` の trait と C++ との相互運用（Zenzai・llama.cpp のため）とテストターゲットを外す。つなぎの部分（`Keyboard/Display/`）を Swift Package にする `Keyboard/Package.swift` を足す |
| `0002-remove-network.patch` | 通信する機能を外す：`SharedStore.sendSharedWord`（単語の共有）、`KeyboardActionManager` の変換の誤りの報告、候補のメニューの「フィードバックを送信」（iOS-IME-03） |
| `0003-storage-without-app-group.patch` | azooKey の App Group（utter の Entitlement にない）を使わず、設定・テーマ・カスタムタブ・ユーザー辞書の置き場所をキーボード拡張自身の領域にする。学習の既定をオフ（`LearningType.nothing`）にする（iOS-IME-04） |
| `0004-dictionary.patch` | 標準辞書を、キーボードを表示した後にメインスレッドの外で読み込み、読み込みが終わるまではかなのまま入れる（iOS-PERF-01）。辞書の場所は呼び出し側が渡す。絵文字辞書・FoundationModels の絵文字の提案・Zenzai を使わない（iOS-IME-05・08） |
| `0005-utter-keyboard-host.patch` | 上流のキーボードの画面の親（`KeyboardViewController`）の代わりに `KeyboardHostViewController` プロトコルを満たすビューコントローラーを受け取り、utter のキーボードから使う API を `public` にする。音声の面へ移るときに入力中の文字を確定する `commitComposition` を足す。azooKey の本体アプリ向けのお知らせを出さない |
| `0006-keyboard-bar-idle-accessory.patch` | 候補バーが空のとき（入力していないとき）に、外から渡した部品（utter はマイク）を出す環境値 `keyboardBarIdleAccessory` を足す（iOS-IME-01） |
| `0007-release-debug-output.patch` | `CustardExpressionTokenizer` の `print` を Debug ビルドだけにする（iOS-IME-03）。上流のその他のデバッグ出力は変換エンジンの `debug()`（`#if DEBUG`）を通る |
| `0008-default-tab-bar.patch` | 既定のタブバーから、大きさを変える項目（utter のキーボードは高さを自分で決める）と絵文字タブ（絵文字辞書を同梱しない）を外し、設定の画面がなくてもローマ字の日本語の配列へ移れる「ローマ字」を足す（iOS-IME-01） |
| `0009-reload-settings.patch` | 本体アプリで変えた設定（ライブ変換など）を表示の前に読み直させる `KeyboardActionManager.reloadSettings()` を足す。上流はライブ変換の設定を入力を止めたときにだけ読み直すため（iOS-IME-07, #283） |
| `0010-user-dictionary.patch` | 本体アプリの辞書の読みのある語を変換の候補に足す `KeyboardActionManager.importUserWords(_:)` を足す。上流の動的なユーザー辞書（`importDynamicUserDictionary`）に、固有名詞の品詞・コスト -5 で渡す（iOS-IME-05, iAC-16, #285） |
| `0011-reload-custom-tab.patch` | キーボードを出し直したとき、前回のカスタムタブ（保存されたタブ）を保存先から読み直して出す。本体アプリで変えた・消したタブの古い内容を出さない（消えていれば既定の日本語のタブにする）（iOS-IME-06, iAC-17, #284） |
| `0012-upstream-ios27-key-touch-surface.patch` | 上流の main の修正（azooKey/azooKey#766、コミット `5da43881`）の先取り。v3.1.1 で入った iOS 27 向けのキーのタッチ処理は、タッチの開始がキーに届かないことがある（実機の iOS 27.2.1 で、確定・空白が何回かに1回しか効かなかった）。キーごとに透明な UIView を置いてタッチを受ける形にする。上流のテスト（`azooKeyTests/`）は写さない。この修正を含む正式版を取り込むときに外す |
| `0013-hide-tab-bar-button.patch` | 候補欄が空のときのタブバーボタン（azooKey のロゴのボタン）を出さない。ロゴ用のフォント（`AzooKeyIcon-Regular`）を同梱しないためロゴの代わりに「1」が出ていた。入力方式の切り替えは utter のキーボードの上の行のボタンで行う（iOS-IME-01） |
| `0014-qwerty-english-shift-key.patch` | 英字の QWERTY 配列で、標準のキーボードと同じく Z の左に Shift を置き（1回で次の1文字、2回か長押しで大文字固定）、L の右の「Aa」の代わりに言語の切り替え（Aあ）を置く。上流の「シフトキーを使う」がオフ（既定）のときの並びだけを変える（iOS-IME-01） |
| `0015-dismiss-predictions.patch` | 予測変換の候補か、入力欄で選んだ文字の再変換の候補を出しているときだけ、候補バーの右に候補をしまうボタン（×）を出す。しまうと入力していないときの表示（utter のコピー・ペースト・カーソルのボタン）に戻り、選んだ文字をコピーできる（iOS-IME-01） |
| `0016-composition-and-cursor.patch` | 入力中の文字を確定するとき（`KeyboardActionManager.commitComposition`。入力方式の切り替え・音声の面へ移るとき）、カーソルが入力中の文字の途中にあっても、先に末尾へ動かしてから全体を確定する。文字を選んでいる間にカーソルを左へ動かす操作（候補バーの ◀）で、選択を解除して左へ動かす（上流は向きによらず右へ動かす）（iOS-IME-01） |

## 既知の制限

- 変換エンジン（SwiftPM で取得するため、パッチを当てられない）の予測変換に、入力の文字列を条件なしに `print` する箇所がある
  （`KanaKanjiConverter.swift` の `getPredictionCandidate`）。キーボード拡張は標準出力・標準エラーを `/dev/null` に向けて出さない
  （`Extensions/iOSKeyboard/Sources/AzooKeyTextPane.swift`。Debug ビルドで環境変数 `UTTER_KEYBOARD_DEBUG_OUTPUT=1` のときだけ残す）
- SwiftPM は変換エンジンの取得の際に、使わない llama.cpp のバイナリ（`binaryTarget`）も落とす。リンク・同梱はしない（`scripts/verify.sh` が確かめる）
- 標準辞書のファイルの一覧（`Apps/iOS/AzooKeyDictionary-outputs.xcfilelist`）は、ビルドの段階のサンドボックスのために出力を並べたもの。
  変換エンジンの revision を変えて辞書が変わったら、取得した `azooKey_dictionary_storage/Dictionary` から作り直す
