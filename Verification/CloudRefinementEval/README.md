# CloudRefinementEval — 評価セットをクラウド整形（Claude）で整形する道具（#342）

評価セットの発話を、アプリと同じ経路で Claude で整形し、`utter-eval` が読む結果の JSON（`refinedOutput`）を書き出す検証用のコマンドです。
[docs/精度評価.md](../../docs/精度評価.md) の「クラウド整形のフィラー除去（TXT-02, #291）」の評価を、手で JSON を作らずに実行するために使います。

- 対象 Issue: #342（#291、TXT-02・9章・AC-19）
- 本番コードではありません。`Packages/` からは参照しません
- **実行すると、評価セットの発話を Anthropic の Claude API へ送り、API の利用料がかかります。実行は maintainer が行います**
- ネットワークに出るため、`scripts/verify.sh` と CI には組み込みません（ビルドとテストは下の手順で手動で行う。テストは Stub の送信部を使い、ネットワークに出ません）

## 整形の経路

アプリのクラウド整形と同じ本番の型をそのまま使い、指示文を組み立て直しません。

| 段 | 使う型 |
|---|---|
| 入力の組み立て（辞書の置換・話した記号の名前の変換・辞書語） | `RefinementRequestPreparer` |
| 指示文 | `ClaudeProvider` の中の `RefinementPromptBuilder` |
| 送信（1件につき1回。再送しない） | `ClaudeProvider`（`URLSessionTransport`） |
| 応答の検証・仕上げ（紛れのないフィラーの除去・前後の空白の除去）・上限時間 | `RefinementRouter`（`RefinementValidator`） |
| 費用の上限（送る前に見込み費用を予約し、応答のトークン数で確定する） | `BudgetGuard`・`MonthlyBudget`・`PriceTable`・`CostEstimator` |

同意は `--yes` を Claude への整形の送信の同意として渡します。検証で弾かれた・送れなかった発話は、アプリならローカル整形に退避しますが、この道具では退避した結果を評価に混ぜず、`refinedOutput` を書きません。

## 送る前の確認と上限

- `--yes` がなければ **dry-run**（既定）です。評価セットの件数・送る件数・送信先・単価・最大見込み費用・書き出し先を表示して終わります。dry-run では API キーを読まず、送信部も作りません
- 送信件数の上限 `--max-requests` と費用の上限 `--max-cost` は必須で、既定値はありません。送る件数が `--max-requests` を超える、または最大見込み費用の合計が `--max-cost` を超えるときは、`--yes` を付けても1件も送りません
- 最大見込み費用は、アプリの予算の判定と同じ式（指示文のバイト数 + 64 を入力、`--max-output-tokens` を出力のトークン数とする）で、`--input-price`・`--output-price` の単価から計算します。応答が最大トークン数まで返った場合の値なので、実際の費用はこれより小さくなります
- 送信中も `BudgetGuard` が1件ごとに見込み費用を予約し、`--max-cost` に達する発話は送りません
- 認証の失敗・利用枠の不足・費用の上限に達したとき、または送ったが失敗した件（上限時間の超過・通信失敗・応答を解釈できない）が3件続いたときは、残りの発話を送りません（`stoppedAfterFailure`）
- 単価はコードに持ちません（AI-05）。送る前に [Anthropic の料金表](https://www.anthropic.com/pricing) でモデルの単価を確かめて渡してください。単価が 0 だと費用の上限が効かないため、0 より大きい値だけを受け付けます

## API キー

キーの値は、リポジトリ・ログ・標準出力・標準エラー・結果の JSON に出しません。読むのは `--yes` で送るときだけです。

- 既定は環境変数 `ANTHROPIC_API_KEY`（`--api-key-env` で変数名を変えられる。渡すのは変数名で、キーの値ではない。変数名は英字か `_` で始まり英数字と `_` だけの形に限り、それ以外は値を表示せずに止める）。シェルの履歴に残さないよう、`read -rs` で入力します

  ```sh
  read -rs ANTHROPIC_API_KEY && export ANTHROPIC_API_KEY
  ```

- `--keychain-service <名前>` を付けると、ログインキーチェーンの汎用パスワード（アカウントは既定で `claude-api-key`、`--keychain-account` で変更）から読みます。サービス名・アカウント名は英数字と `.` `_` `-` の64文字までです。登録は `-w` を値なしで付けて、プロンプトで入力します（初回の読み出しでは macOS がアクセスの許可を確かめます）

  ```sh
  security add-generic-password -s utter-cloud-eval -a claude-api-key -w
  ```

アプリが保存した API キー（data protection keychain。アプリの署名に紐づく）は、この道具からは読めません。

## 出力

結果の JSON は発話本文と整形結果を含むため、**リポジトリ（git の作業ツリー）の外**に書きます。`--output` がリポジトリの中（シンボリックリンクを解決した後で判定）、既にあるファイル、親ディレクトリがないパスのときは、送る前に止めます。ファイルは所有者だけが読み書きできる権限（600）で作ります。

送り終えたら、書き出す直前に出力先を検査し直し、同じディレクトリの一時ファイルに書き終えてから目的の名前を付けます（途中までのファイルを目的の名前で残さない。目的の名前が既にあれば上書きしない）。目的の名前で書けなかったときは、送った結果を失わないよう別名（`<出力先>.partial-<UUID>`。それも書けなければ一時ディレクトリ）に書き、そのパスを標準エラーに出して終了コード 73 で終わります。別名のファイルも発話本文を含むため、確かめたら移すか消してください。

形式は `utter-eval` が読む `EvaluationSample` の配列（[docs/精度評価.md](../../docs/精度評価.md) の「結果の JSON」）に、各発話の整形の結果の区分 `cloudRefinement` を足したものです。`utter-eval` は `cloudRefinement` を読み飛ばすため、そのまま集計できます。

```json
{
  "id": "FP01",
  "category": "japanese",
  "reference": "…",
  "fillers": ["…"],
  "refinedOutput": "…",
  "cloudRefinement": {
    "status": "refined",
    "inputTokens": 412,
    "outputTokens": 18,
    "estimatedCost": "0.000502",
    "currency": "USD"
  }
}
```

| `status` | 意味 | `reason` の例 | `refinedOutput` |
|---|---|---|---|
| `refined` | 応答が検証を通った。仕上げた後の結果を書いた | なし | あり |
| `validationFailed` | 応答が検証で弾かれた | `empty`・`lengthRatioOutOfRange`・`protectedContentChanged`・`preambleOrRefusal`・`questionAnswered`・`unrelatedContent` | なし |
| `providerFailed` | 送ったが失敗した | `networkUnavailable`・`timeout`・`authenticationExpired`・`quotaExceeded`・`invalidResponse` | なし |
| `notSent` | 送らなかった | `budgetExceeded`・`stoppedAfterFailure`（前の失敗で止めた）・`noSTTOutput` | なし |

`refinedOutput` がない発話は、`utter-eval` のフィラー除去成功率の分母に入りません。実行の最後に標準出力へ出る区分ごとの件数も記録してください。`estimatedCost` は単価表からの推定で、請求額ではありません。
入力に `meaningChanges` があっても、整形結果が変わるため書き出しません（判定し直す）。

## ビルドとテスト

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
swift build --package-path Verification/CloudRefinementEval
swift test --package-path Verification/CloudRefinementEval
```

テストは、引数の解釈・出力先の検査・上限の判定・整形の実行（`StubAIProvider`）・コマンド全体（本番の `ClaudeProvider` に Stub の送信部を渡す）・JSON の書き出しを確かめます。ネットワークには出ません。

## 使い方

```sh
eval_tool=Verification/CloudRefinementEval/.build/debug/cloud-refinement-eval

# 1. dry-run（送らない）。件数・最大見込み費用・書き出し先を確かめる
$eval_tool --set local-basic-filler --output ~/utter-eval/claude-filler.json \
  --model <整形用モデル名> --input-price <入力の単価> --output-price <出力の単価> \
  --max-cost <費用の上限> --max-requests <件数の上限>

# 2. 確かめたら --yes を付けて送る
$eval_tool --set local-basic-filler --output ~/utter-eval/claude-filler.json \
  --model <整形用モデル名> --input-price <入力の単価> --output-price <出力の単価> \
  --max-cost <費用の上限> --max-requests <件数の上限> --yes

# 3. 集計する
swift run --package-path Packages/UtterEvaluation utter-eval ~/utter-eval/claude-filler.json
```

主な引数（すべては `--help`）:

| 引数 | 内容 |
|---|---|
| `--set local-basic-filler` | Local Basic のフィラー除去の評価セット（`Packages/UtterEvaluation/Sources/UtterEvaluationSets/LocalBasicFillerEvaluationSet.swift`）。辞書語も評価セットのものを使う |
| `--input <パス>` | `EvaluationSample` の配列の JSON（`--set` の代わり） |
| `--output <パス>` | 結果の JSON（リポジトリの外、まだないファイル） |
| `--model` | 整形用モデル名。アプリの既定は `AppSettings.defaultRefinementModel` |
| `--input-price` / `--output-price` / `--currency` | 100万トークンあたりの単価（0 より大きい）と通貨（英字3文字、既定 USD） |
| `--max-cost` / `--max-requests` | 費用と送信件数の上限（必須） |
| `--max-output-tokens` | 応答の最大トークン数（既定 4096、アプリと同じ）。小さくすると最大見込み費用が下がるが、長い発話の応答が途中で切れて検証で弾かれうる |
| `--mode` / `--style` / `--dictionary-term` | 整形モード（既定 natural）・文体（既定 standard）・追加の辞書語 |
| `--text stt-output` | `reference` の代わりに `sttOutput` を整形する（STT の結果を入れた評価セット向け） |
| `--timeout` | 応答待ちの上限時間（秒。既定 10、アプリと同じ） |
| `--api-key-env` / `--keychain-service` / `--keychain-account` | API キーの読み出し元 |
| `--yes` | 実際に送る |
