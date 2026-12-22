---
description: Issue 群を1つずつ、計画 → 実装 → レビュー → Codex レビュー → PR → CodeRabbit レビュー → マージまで進める。引数は追跡 Issue の番号か、Issue 番号の並び。「この Issue 群を順に進めて」「#433 配下をマージまで」と指示されたときに使う
---

# Issue 群をマージまで進めるスキル

引数：追跡 Issue の番号（例：`433`）か、Issue 番号の並び（例：`434 435 436`）。
追跡 Issue のときは、本文の一覧と `gh issue list` から配下の Issue を集める。

最初に、対象の Issue と前提の関係（「前提：#…」）を読み、着手する順番を決めて利用者に示す。
`/goal` で回すときも同じ手順で進める。

## 流れ（1つの Issue ごと）

1. **前提を確かめる** — 前提の Issue がマージ済みかを確かめる。済んでいなければ、着手できる別の Issue へ進む
2. **計画** — 完了条件・[docs/要件定義.md](../../../docs/要件定義.md)・[docs/アーキテクチャ.md](../../../docs/アーキテクチャ.md) を読み、変えるファイルとテストを決める
3. **実装** — main からブランチ（`feature/…`）を切って実装する（まだマージされていない前の作業に依存するときは、そのブランチから切る）。PR に出せる大きさ（テスト込み500行まで）の単位で切り、後から別のブランチに分け直さない。テストの表示名には Issue 番号ではなく機能 ID を入れる（`ASK-08`・`TRN-03` など）。文書（アーキテクチャ・実機確認の手順）も同じブランチで直す
4. **検証** — `scripts/verify.sh`（macOS だけの変更なら `scripts/verify.sh macos`）を回す。**通ったときだけコミット・push する**（手順5・6で直したときも同じ）。コミットしたら、下の「実機用ビルド」に従って `local/device-build` にも取り込む
5. **レビュー** — 差分をレビューする（`review` スキル、または `code-reviewer` エージェント）。指摘を直して検証し直し、通ったらコミット・push する
6. **Codex レビュー** — `codex review --base main`（未コミットの差分なら `codex review --uncommitted`）を回し、指摘を直して検証し直し、通ったらコミット・push する
7. **PR** — 手順5・6の修正がすべて push 済みであることを `git status`・`git log origin/<ブランチ>..` で確かめてから、下の「CodeRabbit の枠の扱い」に従って PR を作る。本文は `Closes #<番号>`（実機確認が残る Issue は `Refs #<番号>`）とし、末尾にツールの署名を入れる
   - 変更が小さく CodeRabbit を挟まなくてよいと判断したときは、本文に `@coderabbitai ignore` を付ける（基本は CodeRabbit のレビューを受ける）
8. **CodeRabbit の指摘への対応** — 下の「レビューの待ち方」で反応を待ち、指摘を直して検証し、push する。`@coderabbitai ignore` を付けた PR は CodeRabbit が反応しないため、待たずに手順9へ進む
   - 直す前に、PR のブランチの作業場所に移る。`git worktree list` で PR のブランチを開いている worktree を探し、あればそこへ移る。なければ `git worktree add ../utter-<PR のブランチ> <PR のブランチ>` で作ってそこへ移る（今の Issue の作業には触れない）。どちらも `git branch --show-current` で PR のブランチにいることを確かめてから直す
   - **指摘のスレッドに日本語で返信する**（`gh api repos/<owner>/<repo>/pulls/<PR>/comments/<コメント id>/replies -f body=…`）。新しい会話（PR へのコメント）は立てない
   - 直さない指摘にも、理由を返信する
   - レビューの本文にある設計の指摘（Architecture Findings）には返事を書かない（スレッドがなく、PR へのコメントとして新しく立ってしまうため）。直すものは直して push するだけにする
   - 2回目以降のレビューで直すのは、CLAUDE.md の「CodeRabbit の指摘への対応」の3つ（プライバシーの規約違反・ビルドや CI の失敗・普通の使い方で起きる不具合）だけにする。それ以外のエッジケースは直さず、見送る理由をスレッドに日本語で返信して `@coderabbitai approve` を頼む
   - 直した修正は `local/device-build` にも取り込む（PR の側だけを直すと、実機の版が PR より古くなる）
   - 直した後の再レビューは、枠が戻る時刻に `scripts/coderabbit-rereview.sh <PR> <時刻>` で依頼する
9. **マージ** — CodeRabbit の Approve と CI の成功がそろったら（`@coderabbitai ignore` を付けた PR は CodeRabbit がレビューしないため、手順5・6のレビューの指摘を直し終えたうえで CI の成功だけを条件にする）、`scripts/merge-pr.sh <PR>` でマージする。続いて main を開いている作業場所（`git worktree list` で探す。ふつうはリポジトリの元のフォルダ）に移って `git pull` で最新にする（PR の worktree の中では main を開けない）。PR 用に作った worktree は `git worktree remove` で片付ける。`local/device-build` にも main をマージする。Issue が閉じたかを確かめる
10. **後続の取り込み** — 進めている後続の Issue のブランチに main をマージし直し（リベースしない）、検証し直す

すべての Issue を終えたら、閉じた Issue・残った Issue と残る理由（実機確認など）をまとめて報告する。

## CodeRabbit の枠の扱い

- レビューは1時間に1回まで。最後のレビューの時刻は、`coderabbitai[bot]` のレビューだけで数える（こちらの返信も COMMENTED のレビューとして記録されるため）。どの PR でも同じ枠を使う

  ```sh
  # 枠は1時間なので、直近2時間に更新された PR だけを見れば足りる（レビューが付くと PR の更新時刻も進む）。
  # PR の一覧もレビューも全ページ取る。何も出なければ、2時間以内のレビューはない（枠は空いている）
  since=$(date -u -v-2H +%FT%TZ)
  times=$(set -o pipefail
    gh api --paginate "repos/{owner}/{repo}/pulls?state=all&sort=updated&direction=desc&per_page=100" \
      --jq ".[] | select(.updated_at >= \"$since\") | .number" 2>/dev/null |
      while read -r n; do
        gh api --paginate "repos/{owner}/{repo}/pulls/$n/reviews" \
          --jq '.[] | select(.user.login == "coderabbitai[bot]") | .submitted_at' 2>/dev/null || exit 1
      done) && printf '%s\n' "$times" | sort | tail -1 ||   # UTC。報告では JST に直す
    echo "レビューの時刻を取れなかった" >&2
  ```

  取得に失敗したとき（認証・通信のエラー）は、予約の時刻を決めずに原因を報告する

- 枠が切れている間は push だけにする。PR の作成と再レビューの依頼は、枠が戻る時刻に予約する
  - PR：`scripts/pr-create-at.sh <時刻> <ブランチ> <タイトル> <本文のファイルのパス>`（第4引数は本文そのものではなくファイルのパス。GitHub の 500 などで作れなければ3分おきに作り直す）
    - タイトルに括弧書き（「（TRN-19）」のような要件 ID・「部品」など）を付けない。要件 ID は本文で、中身を言葉で添えて書く
  - 再レビュー：`scripts/coderabbit-rereview.sh <PR> <時刻>`（予約の時刻に、現在の head への CodeRabbit の Approve がすでにあれば、依頼せずに `REVIEW APPROVED` を出して終わる）
  - 時刻の形式は `scripts/wait-until.sh` と同じ（`HH:MM`・`YYYY-MM-DDTHH:MM` はローカル時刻）
  - どちらも待ちが長いため、バックグラウンドで実行し、出力をファイルに残す
- 待っている間は、ほかの Issue を進める。ただし、2つの PR で同じ枠を取り合わないよう、予約の時刻をずらす

## 実機用ビルド（local/device-build）

PR を順に出している間も、実機には実装をすべて終えた最新の状態を入れておく。そのために、**PR に出すブランチと、実機用ビルドに取り込むブランチを同じものにする**。実機は `local/device-build`（main に未マージのブランチをすべてマージした統合ブランチ。push しない）から入れる。

- 実装をコミットしたら、そのブランチをそのまま `local/device-build` にマージする。PR の作成や CodeRabbit の枠を待っている間に足した実装も同じ
- PR は、`local/device-build` にマージしたのと同じブランチで出す。同じ変更を別のブランチに作り直さない（cherry-pick・中身の写し・分け直しをしない）。作り直したコミットにレビューの修正が入って main に入ると、`local/device-build` の元のコミットと競合する
- レビュー（手順5・6・8）の修正も同じブランチにコミットし、`local/device-build` にマージし直す
- `local/device-build` にマージしたブランチはリベースしない（コミットが作り直されて二重になる）。main の変更が要るときは main をブランチにマージする
- 実機に入れるときは、1本の PR のブランチからではなく `local/device-build` からビルドする
- PR がマージされたら（`scripts/merge-pr.sh` はマージコミットで入れる）、`local/device-build` に main をマージする。同じコミットなので競合しない。作り直す必要はない
- `local/device-build` に直接コミットしない（PR のブランチにない変更が実機にだけ残る）

## レビューの待ち方

`scripts/coderabbit-wait.sh`（`pr-create-at.sh`・`coderabbit-rereview.sh` も中で使う）は、次のどれかで待ちを終える。出力の `^(REVIEW|THREAD_REPLY|SUMMARY_UPDATED|RATELIMIT|TIMEOUT)` の行を見て、中身を読む。

| 出力 | 起きたこと | すること |
|---|---|---|
| `REVIEW APPROVED` | Approve が出た | Approve の commit（reviews の `commit_id`）が PR の現在の head（`gh pr view <PR> --json headRefOid`）と一致するかを確かめる。一致すれば CI を確かめてマージへ。違えば再レビューを依頼する |
| `REVIEW CHANGES_REQUESTED` など | 指摘が出た | 新しい指摘と、既存のスレッドへの返事の両方を読んで対応する |
| `THREAD_REPLY` | 既存のスレッドに返事をした | 確認を求めていることがある（「この取りこぼしを許容するか」など）。答えるか直す |
| `SUMMARY_UPDATED unresolved-threads` | レビューを出さずに要約だけを書き換えた | 新しい指摘が0件でも、未解決のスレッドが残っていると Approve を出さない。未解決のスレッドの最後の返事を読み、答えるか直してから再レビューを依頼する |
| `SUMMARY_UPDATED`（上以外） | 要約だけを書き換えた | 要約と新しい指摘・スレッドを読む。指摘があれば対応する。なければ reviews から `coderabbitai[bot]` の最新のレビューを読み（`reviewDecision` は人の Approve でも APPROVED になるため使わない）、APPROVED で `commit_id` が現在の head と一致すれば `REVIEW APPROVED` と同じに進む。そうでなければ、枠が戻る時刻に再レビューを依頼する（同じ開始時刻で待ち直すと、読み終えた要約をまた検出して止まるため、待ち直さない） |
| `RATELIMIT` | 枠が切れていた | 枠が戻る時刻に再レビューを予約する |
| `TIMEOUT` | 4時間反応がない | PR の状態を読み、必要なら再レビューを依頼する |

未解決のスレッドは GraphQL の `reviewThreads { isResolved }` で数える。

## 守ること

- 時間に左右されるテストを書かない。固定の待ちのあとで件数を確かめる形は CI で落ちる（#456）。条件が成り立つまで待つか、時間によらない性質を確かめる
- 実機での確認が要る Issue は、確認が済むまで閉じない（PR は `Refs`）。手順は docs に残し、結果が出ていなければ「未実施」のままにする。その Issue に依存する後続には進まない
- 副作用のある行為（PR・マージ・コメント）は、依頼の範囲の中だけで行う。依頼にないことは先に聞く
- 進めなくなったら（権限の拒否・実機確認・利用者の判断待ち）、達成できない理由と残作業を書いて `/goal clear` を案内する。止められた操作を、形を変えて再試行しない
- 時刻は JST で報告する
- プライバシーとアーキテクチャのルールは [CLAUDE.md](../../../CLAUDE.md) に従う

## 対象外

- Loop（[docs/loop-engineering.md](../../../docs/loop-engineering.md)）の自動実行への組み込み
- 1つの PR の指摘への対応だけなら、`loop-resolve-coderabbit`・`resolve-reviews` を使ってよい
