import Foundation
import UtterAI
import UtterCore
import UtterPersistence

// 気軽に聞く（2.9節, #446）で使う送信・履歴・パネルの境界。本番は `AskRequestPipeline`・`AskHistoryAccessor`・聞くパネル、
// テストは Stub を渡す。質問・回答・添えた文は、どれも記録・ログ出力しない（ASK-10）。

/// 質問の1回の送信（ASK-05・06, AC-06, AI-04）。
///
/// 本番は `AskRequestPipeline`（設定・同意・API キー・予算を送るたびに読み直し、`AskRouter` で Claude へ送る）。
@MainActor
protocol AskRequestSending: AnyObject {
  /// 保存済みの最新の聞く設定
  func preferences() -> AskPreferences
  /// 送ってよい文脈（CTX-03）：前面アプリのスタイル区分。添えない設定なら `nil`
  func style(forApp app: String?) -> RefinementStyle?
  /// 送る。同意がない・API キーがない・予算を確かめられないなどの場合は送らずに理由を返す。
  ///
  /// - Parameter sensitivity: その時点の前面の判定。予算の確認の前と後、予約の後の送る直前に呼ぶ（ASK-04）
  func send(
    _ request: AskRequest,
    sensitivity: @escaping @MainActor @Sendable () -> SensitiveInputDecision
  ) async -> AskSendStart
}

/// `AskRequestSending.send(_:sensitivity:)` の結果
enum AskSendStart: Sendable {
  /// 送った。回答を届いた順に返す
  case started(StoppableAsyncStream<AskEvent>)
  /// アプリ側の条件がそろわず、送らなかった
  case unavailable(AskProblem)
}

/// 送らなかった・回答を得られなかった理由（ASK-04・07）。本文は持たない
enum AskProblem: Hashable, Sendable {
  /// 質問の同意がない（AC-06）
  case consentNotGranted
  /// Claude API キーが保存されていない
  case apiKeyNotSet
  /// Claude API キーを読み出せない（Mac のロック中・署名のないビルドなど）
  case apiKeyUnavailable
  /// API キーが受け付けられなかった（期限切れ・取り消し）
  case apiKeyRejected
  /// 月次予算の上限に達する
  case budgetExceeded
  /// 予算を確かめられない（予算・単価表が未設定、通貨の不一致、累計を読み書きできない）
  case budgetUnavailable
  /// 送信の設定（モデル名など）を使えない
  case cloudUnavailable
  /// 文字数・往復数の上限を超える（ASK-07）
  case limit(AskRequestIssue)
  /// 前面がパスワード欄・機密アプリ・除外アプリになった、または判定できない（ASK-04）
  case sensitiveInput
  /// 通信・時間切れ・空の回答などで回答を得られなかった。手動の「もう一度」だけで送り直す（AI-04）
  case failed

  /// 開くと直せる設定。なければ `nil`
  var settingsDestination: PanelSettingsDestination? {
    switch self {
    case .consentNotGranted: .consent
    case .apiKeyNotSet, .apiKeyUnavailable, .apiKeyRejected: .apiKey
    case .budgetExceeded, .budgetUnavailable, .cloudUnavailable: .cloudCost
    case .limit, .sensitiveInput, .failed: nil
    }
  }

  /// 「もう一度」を出すか。設定を直さないと同じ結果になる理由と、同じ質問では送れない理由には出さない
  var canRetry: Bool {
    switch self {
    case .failed, .budgetExceeded: true
    default: false
    }
  }

  /// 質問の送信経路の失敗をパネルに出す理由にする
  init(_ failure: AskFailure) {
    switch failure {
    case .request(.emptyQuestion): self = .failed
    case .request(let issue): self = .limit(issue)
    case .stream(.consentNotGranted): self = .consentNotGranted
    case .stream(.sensitiveInputSuppressed): self = .sensitiveInput
    case .stream(.provider(.budgetExceeded)): self = .budgetExceeded
    case .stream(.provider(.budgetUnverifiable)): self = .budgetUnavailable
    case .stream(.provider(.authenticationExpired)): self = .apiKeyRejected
    case .stream, .emptyAnswer: self = .failed
    }
  }
}

/// 質問の履歴の読み書き（ASK-08）。本番は `AskHistoryAccessor`（設定を読むたびに読み直し、`AskHistoryStore` へ）
@MainActor
protocol AskHistoryAccess: AnyObject {
  /// 設定で履歴が有効か
  var isEnabled: Bool { get }
  /// 全削除の世代。会話を始めたときに読み、保存のときに渡す
  func currentGeneration() -> InputHistoryRemovalGate.Generation
  /// 会話を保存する（同じ会話は置き換える）。保存できなくても会話は続ける
  func record(
    _ conversation: AskConversation, startDecision: SensitiveInputDecision,
    generation: InputHistoryRemovalGate.Generation) async
  /// 最終更新の新しい順に、質問か回答に `query` を含む会話を返す。読めなければ空
  func conversations(matching query: String) async -> [AskConversation]
  /// 会話を1件消す。消せたら `true`
  func remove(_ id: UUID) async -> Bool
}

/// 前面のアプリの表示名（画面に出すだけで、送らない。CTX-03）
@MainActor
protocol AskAppNaming: AnyObject {
  func displayName(forApp app: String) -> String?
}

/// クリップボードの文字列を読む（ASK-03。利用者が添えると選んだときだけ呼ぶ）
@MainActor
protocol AskClipboardReading: AnyObject {
  func readText() -> String?
}

/// 1往復のやり取りの状態
enum AskTurnPhase: Hashable, Sendable {
  /// 送っている・回答が届いている途中
  case answering
  /// 回答が最後まで届いた
  case finished
  /// 利用者が止めた。届いた分を残す（ASK-05）
  case stopped
  /// 送らなかった・回答を得られなかった。会話のやり取りにも履歴にも入れない（ASK-04）
  case failed(AskProblem)
}

/// 1往復のやり取り。本文を持つため、記録・ログ出力しない
struct AskTurn: Hashable, Sendable {
  let question: String
  let attachments: [AskAttachment]
  var answer = ""
  var phase: AskTurnPhase = .answering

  /// 会話のやり取りとして次の質問に添え、履歴に残すか。送って回答の一部でも届いたものだけ
  var isExchange: Bool {
    switch phase {
    case .finished, .stopped: !answer.allSatisfy(\.isWhitespace)
    case .answering, .failed: false
    }
  }

  /// 回答をコピー・挿入できるか。最後まで届いたか、止めて届いた分があるとき
  var hasUsableAnswer: Bool { isExchange }
}

/// 添えた文を読めなかった・読まなかった理由（ASK-03・04）
enum AskAttachmentProblem: Hashable, Sendable {
  /// 前面がパスワード欄・機密アプリ・除外アプリ、または判定できない。読んでいない
  case sensitiveInput
  /// アクセシビリティの許可がない
  case accessibilityNotTrusted
  /// 選択テキストがない
  case noSelection
  /// 選択テキストを読めない
  case selectionUnreadable
  /// クリップボードに文字列がない
  case clipboardEmpty
  /// 添える文が多すぎる（ASK-07）
  case tooLong

  init(_ failure: SelectionCaptureFailure) {
    switch failure {
    case .accessibilityNotTrusted: self = .accessibilityNotTrusted
    case .sensitiveInput: self = .sensitiveInput
    case .noSelection: self = .noSelection
    case .targetMissing, .selectionUnreadable: self = .selectionUnreadable
    }
  }
}

/// 履歴を探している間の表示（ASK-08）
extension Notification.Name {
  /// 設定画面から質問の履歴を全部消した（ASK-08）。聞くパネルが出している履歴の一覧を消す。本文は載せない
  static let askHistoryRemovedAll = Notification.Name("UtterAskHistoryRemovedAll")
}

struct AskHistoryBrowser: Hashable, Sendable {
  var query = ""
  var results: [AskConversation] = []
  /// `results` を探し始めたときの全削除の世代。まだ結果を出していなければ `nil`
  var generation: InputHistoryRemovalGate.Generation?
}

/// 聞くパネルに出す内容。質問・回答・添えた文を持つため、記録・ログ出力しない（文字列表現・リフレクションでは本文を伏せる）
struct AskPanelContent: Hashable, Sendable {
  /// 前面のアプリの表示名。画面に出すだけで送らない（CTX-03）
  var appName: String?
  /// 開いたときの入力欄が残っていて、回答を挿入できる（ASK-05）
  var canInsert = false
  /// 次の質問に添える文
  var attachments: [AskAttachment] = []
  /// 添えようとして読めなかった・読まなかった理由
  var attachmentProblem: AskAttachmentProblem?
  /// この会話のやり取り（古い順）
  var turns: [AskTurn] = []
  /// 履歴を残す設定か。オフなら履歴を探せない（ASK-08）
  var historyEnabled = false
  /// 履歴を探している間だけ持つ
  var history: AskHistoryBrowser?
  /// 添えた選択テキストを翻訳へ渡せるか（ASK-09, #447）。選択テキストを添えていなければ `nil`（ボタンを出さない）
  var translation: AskTranslationAvailability?

  /// 送っている・回答が届いている途中か
  var isAnswering: Bool { turns.last?.phase == .answering }

  /// 会話のやり取り（次の質問に添えるもの）の数
  var exchangeCount: Int { turns.filter(\.isExchange).count }

  /// 続けて質問できるか（ASK-07 の往復数）
  var canAsk: Bool { !isAnswering && exchangeCount < AskLimits.maxTurns }

  /// 選択テキストを添えているか
  var hasSelectionAttachment: Bool { attachments.contains { $0.kind == .selection } }

  /// よく使う質問のボタンを出すか（ASK-12）。選択テキスト・クリップボードを添えているときだけ
  var showsQuickQuestions: Bool { !attachments.isEmpty }
}

/// よく使う質問（ASK-12）。添えた文の下にボタンで並べ、押すとその質問を添えた文と一緒にすぐ送る。
/// 並びは `allCases` の順で、最後に「翻訳する →」（ASK-09）を置く
enum AskQuickQuestion: CaseIterable, Hashable, Sendable {
  case explain
  case summarize
  case rephrase
  case reply

  /// ボタンの文言で、そのまま質問として送る文
  var question: String {
    switch self {
    case .explain: "分かりやすく説明して"
    case .summarize: "要約して"
    case .rephrase: "言い換えて"
    case .reply: "返事を考えて"
    }
  }
}

extension AskPanelContent: CustomStringConvertible, CustomReflectable {
  /// 本文は出さず、件数・状態だけを出す（ASK-10）
  var description: String {
    "AskPanelContent(turns: \(turns.count), attachments: \(attachments.count), "
      + "canInsert: \(canInsert), history: \(history?.results.count ?? -1))"
  }

  var customMirror: Mirror {
    Mirror(
      self,
      children: [
        "turns": turns.count, "attachments": attachments.count, "canInsert": canInsert,
        "history": history?.results.count ?? -1,
      ],
      displayStyle: .struct)
  }
}

extension AskTurn: CustomStringConvertible, CustomReflectable {
  /// 本文は出さない（ASK-10）
  var description: String {
    "AskTurn(questionLength: \(question.count), attachments: \(attachments.count), "
      + "answerLength: \(answer.count), phase: \(phase))"
  }

  var customMirror: Mirror {
    Mirror(
      self,
      children: [
        "questionLength": question.count, "attachments": attachments.count,
        "answerLength": answer.count, "phase": phase,
      ],
      displayStyle: .struct)
  }
}

extension AskHistoryBrowser: CustomStringConvertible, CustomReflectable {
  /// 探している言葉・本文は出さない（ASK-10）
  var description: String {
    "AskHistoryBrowser(queryLength: \(query.count), results: \(results.count))"
  }

  var customMirror: Mirror {
    Mirror(
      self, children: ["queryLength": query.count, "results": results.count],
      displayStyle: .struct)
  }
}

/// 添えた選択テキストを翻訳へ渡せるか（ASK-09, #447）
enum AskTranslationAvailability: Hashable, Sendable {
  case available
  /// 設定で翻訳がオフ
  case disabled
  /// 翻訳の選択テキストを Claude へ送る同意がない（聞く側の同意では翻訳を送らない）
  case consentNotGranted
}

/// 聞くパネルの外に出す通知。本文は含めない
enum AskNotice: Hashable, Sendable {
  /// 前面がパスワード欄・機密アプリ・除外アプリ（判定できないときを含む）のため開かない（ASK-04）
  case sensitiveInput
  /// 録音・整形・Edit Mode の進行中のため開かない（ASK-01）
  case sessionInProgress
  /// 翻訳のパネルが開いているため開かない（ASK-01）
  case otherPanelOpen
  /// 回答を入力欄へ入れた。`verified` が `false` なら読み戻しで確かめられていない（成功不明, INS-05）
  case inserted(verified: Bool)
}

/// 聞くパネル・通知を表示する
@MainActor
protocol AskPresenting: AnyObject {
  /// パネルを出す（開いていれば中身を置き換える）
  func showPanel(_ content: AskPanelContent)
  /// パネルを閉じる
  func dismissPanel()
  /// 外を押して後ろへ下がっているパネルを最前面に戻す。戻したら `true`（下がっていない・開いていなければ `false`）
  func bringPanelToFront() -> Bool
  /// 結果を通知する。本文は含めない
  func showNotice(_ notice: AskNotice)
  /// クリップボードへコピーする。コピーできたら `true`
  func copy(_ text: String) -> Bool
}

/// 回答を元の入力欄へ入れる（ASK-05）。本番は `InsertionExecutor`。成功不明でも再試行せず、入れられなければプレビューへ退避する
@MainActor
protocol AskInserting: AnyObject {
  func insert(_ text: String, recordedTarget: InsertionTargetID?) async -> InsertionReport
}

extension InsertionExecutor: AskInserting {}
