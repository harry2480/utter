# utter

話した言葉を自然な文章に整えて、いま使っているアプリの入力欄へ挿入する、macOS ネイティブの音声入力アプリ（OSS）。
同じ基盤を使った iPhone 版（カスタムキーボード）もあります。

> **開発状況:** 技術検証中（Phase 0 / i0）。公式バイナリはまだ配布していません。自分でビルドすれば macOS・iPhone とも試せますが、音声認識のエンジンは既定で未選択のため、[ビルドの設定](#音声認識を有効にする)で選ぶまで文字になりません。

## できること

### macOS

メニューバーに常駐し、どのアプリの上からでもショートカットで使います。ショートカットの既定の割り当てはないので、設定の「一般」タブで決めます。

| 機能 | 内容 |
|---|---|
| 音声入力 | 録音 → 端末内の音声認識 → 整形 → 入力欄へ挿入。録音中は小さな HUD に音量の波形を出す |
| 文体 | 「そのまま」「自然に」「整理して」の3つ。アプリ別にも選べる |
| 辞書 | 固有名詞や専門用語の登録と、語の置き換え |
| 翻訳 | 選んだ文を訳して置き換える。翻訳ウィンドウで、打った文も訳せる |
| 気軽に聞く | 小さなパネルから、選んだ文などについて Claude に質問する |
| Edit Mode | 選んだ文を、声の指示で書き換える |
| ペット | 録音や整形の状態に合わせて動く小さなペット（既定はオフ）。音声入力をすると育つ |

### iPhone

- **キーボード**: マイクで話した結果を、確かめてから入力欄に入れる。文字入力は、azooKey の変換エンジンによるフリックとローマ字の日本語入力
- **本体アプリ**: ホーム・辞書・スタイル・翻訳・設定の5つのタブ。翻訳は、画像から読み取った文と、メールや DM のやり取りにも使える
- **共有メニュー**: ほかのアプリの文や画像を「utter で翻訳」へ渡す

キーボードと本体アプリの連携・共有メニューには、App Group の設定が要ります。

使えない機能・既定で無効な機能・未計測の項目は [既知の制限](docs/既知の制限.md) にまとめています。

## プライバシー

- 音声認識は端末内が既定です。クラウドへは、機能ごとに同意したときだけ送ります
- クラウドの整形・翻訳・質問には Claude を使います。macOS の整形では ChatGPT（ChatGPT のプランか OpenAI API キー）も選べます。API キーは各自で用意し、Keychain に保存します
- 整形で送る文脈は、文体の区分と辞書の語だけです。ウィンドウのタイトル・入力欄の既存の文・URL は送りません
- テレメトリはありません。本文と音声をログに残しません
- パスワード欄では録音も送信もしません。ただし、一部のアプリの独自のパスワード欄は見分けられないことがあります（[既知の制限](docs/既知の制限.md)）
- iPhone のキーボードは通信しません

## 動作環境

- macOS 26 以降 / Apple Silicon
- iOS 26 以降（仮置き。検証の結果で変わることがあります）。App Store では公開せず、自分の iPhone に Xcode で入れて使います

## 開発

### 前提

- Xcode 26 以降（Swift 6）
- shellcheck・xcodegen・actionlint（`brew install shellcheck xcodegen actionlint`）

### コマンド

| コマンド | 内容 |
|---|---|
| `scripts/verify.sh` | 品質チェック（lint・テスト・署名なしのビルド）。`macos` / `ios` を付けると片方だけ |
| `scripts/format.sh` | swift format で自動整形 |
| `scripts/coverage.sh` | カバレッジ計測（`coverage/*.lcov` を出力） |
| `scripts/show-logs.sh` | アプリのログを読む（本文・音声・キーは含まない） |
| `python3 scripts/clean-builds.py` | 使っていないビルド結果を調べる（`--delete` で消す） |
| `scripts/merge-pr.sh [PR]` | PR をマージコミットでマージしてブランチ削除（squash 禁止） |
| `scripts/loop-once.sh` / `scripts/loop.sh` | Loop Engineering の実行（[運用ガイド](docs/loop-engineering.md)） |

### ビルド

開発者の秘密情報は要りません。自分の Apple ID（無料の Personal Team でよい）の開発用署名でビルドします。

```sh
cp Config/Local.xcconfig.example Config/Local.xcconfig   # DEVELOPMENT_TEAM と UTTER_BUNDLE_ID_PREFIX を自分の値にする
scripts/build-local.sh --install                          # macOS: ビルドして ~/Applications/utter.app に入れる
scripts/install-ios-device.sh                             # iOS: ビルドして、ペアリング済みの iPhone に入れる
```

- macOS のアプリは `~/Applications` から起動してください。ビルドフォルダの中のアプリを起動したままフォルダを消すと、アクセシビリティなどの許可が効かなくなります
- 同じ Team ID・Bundle ID・証明書でビルドし続ければ、許可は再ビルドで外れません
- 無料の Personal Team の署名は約7日で切れます。`scripts/resign-all.sh --renew` で、macOS と iPhone のアプリをまとめて署名し直せます

くわしい手順は [ビルド・配布規約](docs/ビルド・配布規約.md) を参照してください。

#### 音声認識を有効にする

`Config/Local.xcconfig` で次の行を有効にしてからビルドし、アプリの設定から認識モデルを取得します。

```text
UTTER_MAC_STT_ENGINE = speechAnalyzer
UTTER_IOS_STT_ENGINE = speechAnalyzer
```

iPhone のキーボードに結果を渡すには、同じファイルの `UTTER_APP_GROUP_ENABLED` と `UTTER_APP_GROUP_ID` も設定します。

### 配布

公式バイナリ（Developer ID 署名・公証つき）は GitHub Releases で配布する予定です。App Store には出しません（[決定の記録](docs/ライセンス・依存関係.md)）。

## プロジェクト構成

```text
utter/
├── Apps/          # macOS アプリ・iOS アプリ
├── Extensions/    # iOS のキーボード拡張・共有拡張
├── Workers/       # macOS の音声認識を別プロセスで動かす XPC Worker
├── Packages/      # 共通の Swift Package（Core / Speech / SpeechWhisperKit / AI / Text / Persistence / Evaluation）
├── Vendor/        # 取り込んだ azooKey のコード
├── Verification/  # 技術検証用の小さなアプリ・ツール
├── Config/        # アプリ共通の xcconfig（署名・識別子の既定値と Local.xcconfig の雛形）
├── scripts/       # 品質チェック・ビルド・配布・運用
├── docs/          # 要件定義・設計・検証結果
└── .claude/       # Claude Code の Skills / Commands
```

- 製品要件: [要件定義](docs/要件定義.md)
- 何を作り、何を作らないか: [サービスコンセプト](docs/サービスコンセプト.md)
- 設計: [アーキテクチャ](docs/アーキテクチャ.md)
- アプリ別の挿入経路と制限（計測前）: [挿入互換性表](docs/挿入互換性表.md)

## AI エージェントでの開発

このリポジトリは Claude Code などの AI エージェントでの開発を前提に、`CLAUDE.md`・`AGENTS.md`・`.claude/` にルールと定型作業を置いています。

```
「REC-05（最大録音時間）を実装して」
「Claude API の AIProvider を追加して」
「このエラーを直して: [エラーメッセージ]」
```

## ライセンス

[Apache License 2.0](LICENSE)。配布物に含まれる第三者ソフトウェアのライセンス表示は [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) にあります。依存ライブラリとモデル重みは追加時にライセンスの両立を確認します（STT モデルは同梱せず初回取得）。
