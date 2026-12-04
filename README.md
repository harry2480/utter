# utter

話した言葉を自然な文章に整えて、いま使っているアプリの入力欄へ挿入する macOS ネイティブの音声入力アプリ（OSS）。
共通基盤を使った iOS 個人利用版（カスタムキーボード）も開発する。

> **開発状況:** Phase 0 / i0（技術検証）。まだ利用できるアプリはありません。

- 製品要件: [docs/要件定義.md](docs/要件定義.md)
- コンセプト: [docs/サービスコンセプト.md](docs/サービスコンセプト.md)
- 挿入互換性表（macOS、アプリ別の挿入経路・Undo・既知の制限）: [docs/挿入互換性表.md](docs/挿入互換性表.md)
- 既知の制限（使えない・既定で無効な機能と、判定待ちの Issue。AC-19）: [docs/既知の制限.md](docs/既知の制限.md)

## 特徴（目標）

- グローバルショートカットで録音 → ローカル音声認識 → 整形 → 入力欄へ挿入
- Raw / Natural / Structured の整形モード、アプリ別の文体、ユーザー辞書
- ローカル STT 優先（SpeechAnalyzer / WhisperKit）。クラウドへの送信は明示的な同意制
- AI 整形は Claude API・Sign in with ChatGPT・Local Basic から選択。API キーは各自で設定
- テレメトリなし。本文・音声をログに残さない
- 待機中はマイク・STT を止め、Mac 全体を重くしない

## 動作環境（暫定）

- macOS 26 以降 / Apple Silicon
- iOS 版は本人所有の iPhone への Xcode 実機インストールのみ（App Store 非公開）。最低対応バージョンは Phase i0 で確定（現在のビルド設定は仮置きの iOS 26）

## 開発

### 前提

- Xcode 26 以降（Swift 6）
- shellcheck・xcodegen・actionlint（`brew install shellcheck xcodegen actionlint`）

### コマンド

| コマンド | 内容 |
|---|---|
| `scripts/verify.sh [all\|macos\|ios]` | 品質チェック（swift format lint → Swift Package build/test → アプリの署名なし xcodebuild（macOS は build/test、iOS Simulator はアプリとキーボード拡張の build）→ Release の署名設定の検査 → shellcheck → actionlint）。`macos` / `ios` でどちらかだけを実行する（CI は並列に両方） |
| `scripts/build-local.sh` | 自前ビルド（各自の Apple ID の開発用署名。秘密情報は不要） |
| `scripts/format.sh` | swift format で自動整形 |
| `scripts/coverage.sh` | カバレッジ計測（`coverage/*.lcov` を出力） |
| `scripts/merge-pr.sh [PR]` | PR をマージコミットでマージしてブランチ削除（squash 禁止） |
| `scripts/loop-once.sh` / `scripts/loop.sh` | Loop Engineering の実行（[運用ガイド](docs/loop-engineering.md)） |

### ビルド

macOS アプリ（メニューバー常駐。ショートカットでの録音・音声認識・整形・挿入と、設定・入力履歴の画面まで。音声認識のエンジンは既定で未選択で、`Config/Local.xcconfig` の `UTTER_MAC_STT_ENGINE = speechAnalyzer` で SpeechAnalyzer を選んで試せる）と iOS アプリ（現在は録音と結果の確認・コピー、整形の処理系（Local Basic / Claude）・月次予算・単価表、クラウド送信の同意と Claude API キーの設定画面まで。音声認識は既定で未設定で、SpeechAnalyzer を選んで試せる。カスタムキーボード拡張を同じプロジェクトでビルドする）は、xcodegen でプロジェクトを生成してビルドします。
手順と開発用署名（`Config/Local.xcconfig`。Team ID・Bundle ID の接頭辞・STT エンジン・iOS の App Group）の設定方法は [docs/ビルド・配布規約.md](docs/ビルド・配布規約.md) の「ビルド手順」を参照してください。

自前ビルドに開発者の秘密情報は要りません。自分の Apple ID（無料の Personal Team でよい）の開発用署名でビルドします。

```sh
cp Config/Local.xcconfig.example Config/Local.xcconfig   # DEVELOPMENT_TEAM と UTTER_BUNDLE_ID_PREFIX を自分の値にする
scripts/build-local.sh                                    # build/local/DerivedData/Build/Products/Release/utter.app
scripts/build-local.sh --install                          # ビルドして ~/Applications/utter.app にも入れる（普段使うアプリはここから起動する）
```

同じ Team ID・Bundle ID・証明書でビルドし続ければ、Accessibility やマイクの許可は再ビルドで外れません。ビルドフォルダの中のアプリを起動したままフォルダを消すと許可が「許可済み」にならなくなるため、普段使うアプリは `--install` でビルドフォルダの外に入れてください（[自前ビルド（固定の開発用署名）](docs/ビルド・配布規約.md#自前ビルド固定の開発用署名ac-13)）。
公式バイナリ（Developer ID 署名・公証つきの dmg か pkg）は GitHub Releases で配布する予定です。App Store には出しません（[#47 の決定](docs/ライセンス・依存関係.md)）。

## プロジェクト構成

```text
utter/
├── .claude/              # Claude Code の Skills / Commands
├── .github/workflows/    # CI（macOS ランナーで scripts/verify.sh）と Loop 用ワークフロー
├── docs/                 # 要件定義・設計規約・検証結果
├── scripts/              # verify / format / Loop
├── Config/               # アプリ共通の xcconfig（署名・識別子の既定値、Local.xcconfig の雛形）
├── Packages/             # 共通 Swift Package（UtterCore / UtterSpeech / UtterSpeechWhisperKit / UtterAI / UtterText / UtterPersistence）
├── Apps/                 # macOS / iOS アプリ（iOS は録音と結果保存まで）
├── Extensions/           # iOS カスタムキーボード（文字入力・共有結果のプレビューと挿入。Apps/iOS/project.yml でビルド）
└── Workers/              # macOS XPC STT Worker
```

設計は [docs/アーキテクチャ.md](docs/アーキテクチャ.md) を参照してください。

## AI エージェントでの開発

このリポジトリは Claude Code などの AI エージェントでの開発を前提に、`CLAUDE.md`・`AGENTS.md`・`.claude/` にルールと定型作業を置いています。

```
「REC-05（最大録音時間）を実装して」
「Claude API の AIProvider を追加して」
「このエラーを直して: [エラーメッセージ]」
```

## ライセンス

[Apache License 2.0](LICENSE)。配布物に含まれる第三者ソフトウェアのライセンス表示は [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) にあります。依存ライブラリとモデル重みは追加時にライセンスの両立を確認します（STT モデルは同梱せず初回取得）。
