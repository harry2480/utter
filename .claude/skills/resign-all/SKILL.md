---
description: utter の開発用署名のアプリ（macOS・iOS。無料の Personal Team は約7日で失効）を、全 OS まとめて署名し直して入れ直す。「再署名して」「utter を再署名して」「署名が切れた」「アプリが起動しない（署名切れ）」と言われたときに使う。引数で OS を絞れる（例：`ios`）
---

# 全 OS の再署名

無料の Personal Team の開発用署名は約7日で失効し、失効したアプリは起動しなくなる。
`scripts/resign-all.sh` が、対応する全 OS のアプリを順にビルド・署名して入れ直す。
OS ごとの処理は既存のスクリプトに任せる。

## 対応している OS

| OS | 署名して入れるスクリプト | 入れる先 | 失効日を読むプロファイル |
|---|---|---|---|
| macOS | `scripts/build-local.sh --install --replace` | `~/Applications/utter.app` | `~/Applications/utter.app/Contents/embedded.provisionprofile` |
| iOS | `scripts/install-ios-device.sh` | ペアリング済みの iPhone | `build/device.noindex/Build/Products/Debug-iphoneos/utter.app/embedded.mobileprovision` |

今の一覧は `scripts/resign-all.sh --list` で出せる。

## 前提

- ローカルの Mac でだけ動く（Xcode・キーチェーン・実機が要る）。クラウドのセッションやルーティンでは実行できない
- `xcode-select` は変えない。コマンドには `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` を付ける
- `Config/Local.xcconfig` の Team ID と Bundle ID の接頭辞は変えない（無料枠では、7日あたり新しく作れる App ID は10個まで）

## 手順

1. **どの版を入れるか決める** — 実機には、main に未マージの修正を全部載せた統合ブランチ `local/device-build` から入れる。1本の修正ブランチから入れると、PR 待ちの別の修正が実機から消えて、直した不具合が戻って見える
   - `git worktree list` で `local/device-build` を開いている作業場所を探し、そこで実行する
   - `git log --oneline main..<ブランチ>` で未マージのブランチを確かめ、統合ブランチに入っていないものがあれば利用者に伝える。統合ブランチを作り直すかどうかは利用者に聞く
   - 再署名の目的は、今入っている版の署名を延ばすこと。統合ブランチが最新の origin/main を含まなくても、その版をそのまま入れ直すときは `--allow-behind` を付ける（付けないと `install-ios-device.sh` が止まる）。main の修正も入れたいときは、統合ブランチに main を取り込むか作り直すかを利用者に聞く
2. **今の失効日を見る**

   ```sh
   DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer scripts/resign-all.sh --status
   ```

3. **macOS の utter を終了してもらう** — 起動中のアプリは置き換えられない（`build-local.sh` が止まる）。終了は利用者に頼み、こちらで終了させない
4. **署名し直す** — ビルドに数分かかるので、タイムアウトを 600000ms にするか、バックグラウンドで実行する

   ```sh
   DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer scripts/resign-all.sh --renew
   ```

   - **失効日を延ばすには `--renew` が要る。** Xcode は手元にまだ有効なプロファイルがあると使い回すため、付けないと失効の前に署名し直しても失効日は変わらない（結果に「延びていません」と出る）。`--renew` は、その OS の Bundle ID に一致する手元のプロファイルだけをゴミ箱へ移してから署名する。ゴミ箱へ移すので、付ける前に利用者に確かめる
   - 引数で OS を絞れる。例：`--only ios`
   - 統合ブランチが main より遅れているときは `--allow-behind` を付ける（手順1）
   - iPhone が2台以上あるときは、`-- <UDID>` で選ぶ（`xcrun devicectl list devices` で調べ、どれにするかは利用者に聞く）
   - ある OS で失敗しても、残りの OS は続ける。終わったら、OS ごとの成否と新しい失効日がまとめて出る
5. **報告する** — OS ごとに、入れた版（コミットとブランチ）と新しい失効日（JST）を伝える。macOS は `open ~/Applications/utter.app` で起動し、iPhone はアイコンをタップして起動を確かめるよう頼む。許可（アクセシビリティ・マイク）は、designated requirement が同じなら引き継がれる

## 失敗したとき

| 症状 | 対処 |
|---|---|
| `You have not agreed to the Xcode license agreements` | 利用者に、**ターミナル.app で** `sudo DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -license accept` を実行してもらう（パスワードは扱わない） |
| macOS で「起動中です」 | utter を終了してもらってから `--only macos` で実行し直す |
| iPhone が見つからない・`unavailable` | iPhone のロックを解除し、同じ Wi-Fi につないでもらう。だめなら USB でつないでもらう |
| `Developer Mode is disabled` | 設定 > プライバシーとセキュリティ > デベロッパモードをオンにしてもらう |
| `profile has not been explicitly trusted` | 設定 > 一般 > VPN とデバイス管理で、開発元を信頼してもらう |
| Apple ID の認証エラー | Xcode > Settings > Accounts で Apple ID にサインインし直してもらう |
| macOS で `Your team has no devices from which to generate a provisioning profile` | この Mac がチームの端末として登録されていない。`build-local.sh` はこの Mac を指定して登録させる（`-allowProvisioningDeviceRegistration`）ので、古い `build-local.sh`（`generic/platform=macOS` のもの）で実行していないか確かめる |
| macOS の署名が Ad Hoc になった | Xcode > Settings > Accounts に、Team ID の Apple ID を足してもらう |

利用者の操作が要るときは、要る操作だけを短く頼み、済んだと聞いてから続ける。

## OS を足すとき

1. `scripts/resign-all.sh` の `PLATFORMS` に名前を足す
2. 同じファイルに、`platform_<名前>_label`（表示名）・`platform_<名前>_profile`（入れたアプリの埋め込みプロファイルのパス）・`platform_<名前>_app_ids`（アプリと拡張の Bundle ID の、接頭辞より後ろの部分。`--renew` で移すプロファイルを選ぶのに使う）・`platform_<名前>_resign`（ビルド・署名して入れる）の4つの関数を書く。ビルドと入れる処理は、ほかの OS と同じく OS ごとのスクリプト（`scripts/install-<OS>-device.sh` など）に分ける
3. このファイルの「対応している OS」の表に1行足す
4. `scripts/verify.sh` を回す（shellcheck を通す）
