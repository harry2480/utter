import Foundation
import UtterAI
import UtterCore
import UtterPersistence
import UtterText

// 翻訳（2.8節, #441）で使う送信・履歴・使用量・ウィンドウの境界。本番は `TranslationRequestPipeline`・`TranslationHistoryAccessor`・
// `TranslationUsageReader`・翻訳ウィンドウ、テストは Stub を渡す。原文・訳案は、どれも記録・ログ出力しない（TRN-11）。

/// 訳す先の決定と、翻訳の1回の送信（TRN-03・07・08, AC-06）。
///
/// 本番は `TranslationRequestPipeline`（設定・同意・API キー・予算を送るたびに読み直し、`TranslationRouter` で Claude へ送る）。
@MainActor
protocol TranslationRequestSending: AnyObject {
  /// 保存済みの最新の翻訳の設定
  func preferences() -> TranslationPreferences
  /// パネルで選んだ訳す先を、次回の初期値として保存する
  func rememberTarget(_ language: TextLanguage)
  /// パネルの「@」で決めた状況を、直近の状況の先頭に保存する（TRN-06）。機密・除外アプリで始めた翻訳では呼ばない
  func rememberSituation(_ situation: String)
  /// キーフレーズのカードを開いているかを、次の翻訳の初期値として保存する（TRN-15）
  func rememberKeyPhrasesExpanded(_ expanded: Bool)
  /// URL 翻訳（TRN-19）で、リンクのページを読ませることを確かめたと保存する。次からは確かめずに送る
  func rememberPageReadingConfirmed()
  /// 文体を調整（TRN-14）のオン・オフ・選んだ文体・非表示・独自のスタイルを保存する
  func rememberWritingStyles(_ settings: TranslationWritingStyleSettings)
  /// 調整パネルで選んだ値（AI モデル・翻訳スタイル・ヨミガナ・Enter で送信, TRN-16）を保存する。設定画面の翻訳タブと同じ値
  func rememberAdjustOptions(_ options: TranslationAdjustOptions)
  /// 送ってよい文脈（CTX-03）：前面アプリのスタイル区分（使わない設定なら `nil`）と辞書語
  func context(forApp app: String?) async -> TranslationContext
  /// 送る。同意がない・API キーがない・予算を確かめられないなどの場合は送らずに理由を返す。
  ///
  /// - Parameters:
  ///   - sensitivity: 選択を読んだ入力欄と、読んだときの前面アプリでの判定。予算の確認の前と、送る直前に呼ぶ（7章）
  ///   - didRecord: 送り始めたら、費用の記録（予算の確定と統計）を終えたときに呼ぶ（途中で止めたときも）
  func send(
    _ request: TranslationRequest,
    sensitivity: @escaping @MainActor () -> SensitiveInputDecision,
    didRecord: @escaping @MainActor () -> Void
  ) async -> TranslationSendStart
  /// 続きの質問（TRN-17）を送る。確認（翻訳の同意・API キー・予算・送る直前の機密の判定）とモデルは翻訳と同じで、
  /// 統計は用途「翻訳の質問」で記録する。そろわなければ送らずに理由を返す。
  /// 送り始めたら、費用の記録（予算の確定と統計）を終えたときに `didRecord` を呼ぶ（途中で止めたときも）
  func sendFollowUp(
    _ request: TranslationFollowUpRequest,
    sensitivity: @escaping @MainActor () -> SensitiveInputDecision,
    didRecord: @escaping @MainActor () -> Void
  ) async -> TranslationFollowUpSendStart
}

/// 翻訳の履歴の読み書き（TRN-12）。本番は `TranslationHistoryAccessor`（設定を読むたびに読み直し、`TranslationHistoryStore` へ）
@MainActor
protocol TranslationHistoryAccess: AnyObject {
  /// 設定で履歴が有効か
  var isEnabled: Bool { get }
  /// 全削除の世代。翻訳を始めたときに読み、保存のときに渡す
  func currentGeneration() -> InputHistoryRemovalGate.Generation
  /// 翻訳を保存する（同じ ID は置き換える）。保存できなくても翻訳は続ける。保存しなかった理由を返す（保存した・読めなかったなら `nil`）
  @discardableResult
  func record(
    _ entry: TranslationHistoryEntry, startDecision: SensitiveInputDecision,
    generation: InputHistoryRemovalGate.Generation
  ) async -> TranslationHistorySkipReason?
  /// 最終更新の新しい順の履歴。無効なら空、読めなければ `nil`（読めなかったことと、1件もないことを分ける）
  func entries() async -> [TranslationHistoryEntry]?
  /// 履歴を1件消す（左の一覧から消す）。消せた（もともとなかったときを含む）なら `true`、書き込めなければ `false`
  @discardableResult
  func remove(_ id: UUID) async -> Bool
}

/// 履歴を残さない（テスト・組み立て前の既定）
@MainActor
final class DisabledTranslationHistory: TranslationHistoryAccess {
  var isEnabled: Bool { false }
  func currentGeneration() -> InputHistoryRemovalGate.Generation {
    InputHistoryRemovalGate().current
  }
  func record(
    _ entry: TranslationHistoryEntry, startDecision: SensitiveInputDecision,
    generation: InputHistoryRemovalGate.Generation
  ) async -> TranslationHistorySkipReason? { .disabled }
  func entries() async -> [TranslationHistoryEntry]? { [] }
  func remove(_ id: UUID) async -> Bool { true }
}

/// 翻訳ウィンドウに出す今月の推定費用（AI-05・AI-08）。本番は `TranslationUsageReader`（月次予算・単価表がそろうときだけ）
@MainActor
protocol TranslationUsageReading: AnyObject {
  /// 表示する文（例：「$0.12（約 ¥19）」）。出せなければ `nil`（出さない）
  func monthlyCostText() async -> String?
}

/// 使用量を出さない（テスト・組み立て前の既定）
@MainActor
final class NoTranslationUsage: TranslationUsageReading {
  func monthlyCostText() async -> String? { nil }
}

/// 調整パネル（TRN-16）で選ぶ値。設定画面の翻訳タブと同じ `TranslationPreferences` の項目を読み書きする。
/// 選んだ値は次の翻訳から使い、いま出ている訳案は言い直さない
struct TranslationAdjustOptions: Hashable, Sendable {
  var modelTier: TranslationModelTier
  var style: TranslationStyleChoice
  var reading: TranslationReadingChoice
  var sendsOnEnter: Bool

  init(_ preferences: TranslationPreferences = TranslationPreferences()) {
    modelTier = preferences.modelTier
    style = preferences.style
    reading = preferences.reading
    sendsOnEnter = preferences.sendsOnEnter
  }

  /// 設定に書き込む（ほかの項目は変えない）
  func apply(to preferences: inout TranslationPreferences) {
    preferences.modelTier = modelTier
    preferences.style = style
    preferences.reading = reading
    preferences.sendsOnEnter = sendsOnEnter
  }
}

extension TranslationStyle {
  /// 設定の値から、送る翻訳スタイルにする
  init(_ choice: TranslationStyleChoice) {
    switch choice {
    case .literal: self = .literal
    case .natural: self = .natural
    }
  }
}

extension TranslationReadingChoice {
  /// 届いたヨミガナ（ひらがな）を、選んだ表記で表示する文にする。表示しない設定なら `nil`
  func display(_ reading: String) -> String? {
    switch self {
    case .hidden: nil
    case .hiragana: reading
    case .katakana: reading.applyingTransform(.hiraganaToKatakana, reverse: false) ?? reading
    }
  }
}

/// 送ってよい文脈（CTX-03）。前面アプリの名前・ウィンドウタイトル・URL は持たない
struct TranslationContext: Hashable, Sendable {
  var style: RefinementStyle?
  var dictionaryTerms: [String]
}

/// `TranslationRequestSending.send(_:sensitivity:)` の結果
enum TranslationSendStart: Sendable {
  /// 送った。訳案を届いた順に返す
  case started(StoppableAsyncStream<TranslationEvent>)
  /// アプリ側の条件がそろわず、送らなかった
  case unavailable(TranslationProblem)
}

/// `TranslationRequestSending.sendFollowUp(_:sensitivity:)` の結果（TRN-17）
enum TranslationFollowUpSendStart: Sendable {
  /// 送った。回答を届いた順に返す
  case started(StoppableAsyncStream<TranslationFollowUpEvent>)
  /// アプリ側の条件がそろわず、送らなかった
  case unavailable(TranslationProblem)
}

/// 翻訳できなかった・送らなかった理由（TRN-08、例外8・10）。どれも同じ形でパネルに出す。本文は持たない
enum TranslationProblem: Hashable, Sendable {
  /// 翻訳の同意がない（AC-06）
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
  /// 送信の設定（整形用モデル名など）を使えない
  case cloudUnavailable
  /// 原文が文字数の上限を超える（TRN-09）
  case sourceTooLong
  /// 「@」の状況が文字数の上限を超える（TRN-09）
  case situationTooLong
  /// 入力先がパスワード欄・機密アプリ・除外アプリになった、または判定できない（7章）
  case sensitiveInput
  /// 打った文・履歴の翻訳を送るときに、フォーカス中の入力欄が分からず判定できない（7章）。入力欄を押せば送り直せる
  case undeterminedFocus
  /// 続きの質問が文字数の上限を超える（TRN-17）
  case questionTooLong
  /// 続きの質問の往復数・会話の文字数の上限に達した（TRN-17）
  case followUpLimitReached
  /// URL 翻訳（TRN-19）で、Claude がリンクのページを読めなかった（公開されていない・ログインが要るなど）
  case pageUnavailable
  /// 通信・時間切れ・応答の検証などで訳案を得られなかった。手動の「もう一度」だけで送り直す（例外10, AI-04）
  case failed
  /// 訳している途中に Esc を2回押して中断した。届いた分は捨て、履歴にも残さない（TRN-14）
  case cancelled

  /// 開くと直せる設定。なければ `nil`
  var settingsDestination: PanelSettingsDestination? {
    switch self {
    case .consentNotGranted: .consent
    case .apiKeyNotSet, .apiKeyUnavailable, .apiKeyRejected: .apiKey
    case .budgetExceeded, .budgetUnavailable, .cloudUnavailable: .cloudCost
    case .sourceTooLong, .situationTooLong, .sensitiveInput, .undeterminedFocus, .questionTooLong,
      .followUpLimitReached, .pageUnavailable, .failed, .cancelled:
      nil
    }
  }

  /// 「もう一度」を出すか。設定を直さないと同じ結果になる理由と、同じ原文では送れない理由には出さない
  var canRetry: Bool {
    switch self {
    case .failed, .budgetExceeded, .pageUnavailable, .cancelled, .undeterminedFocus: true
    default: false
    }
  }

  /// 翻訳の送信経路の失敗をパネルに出す理由にする。訳す先と同じ言語（送らない）は `nil`（別の言語を選べる状態にする）
  init?(_ failure: TranslationFailure) {
    switch failure {
    case .request(.alreadyInTarget): return nil
    case .request(.sourceTooLong): self = .sourceTooLong
    case .request(.situationTooLong): self = .situationTooLong
    case .request: self = .failed
    case .stream(.consentNotGranted): self = .consentNotGranted
    case .stream(.sensitiveInputSuppressed): self = .sensitiveInput
    case .stream(.provider(.budgetExceeded)): self = .budgetExceeded
    case .stream(.provider(.budgetUnverifiable)): self = .budgetUnavailable
    case .stream(.provider(.authenticationExpired)): self = .apiKeyRejected
    case .stream(.pageUnavailable): self = .pageUnavailable
    case .stream, .validation: self = .failed
    }
  }

  /// 続きの質問（TRN-17）の失敗をパネルに出す理由にする
  init(_ failure: TranslationFollowUpFailure) {
    switch failure {
    case .request(.questionTooLong): self = .questionTooLong
    case .request(.tooManyTurns), .request(.conversationTooLong): self = .followUpLimitReached
    case .request: self = .failed
    case .stream(.consentNotGranted): self = .consentNotGranted
    case .stream(.sensitiveInputSuppressed): self = .sensitiveInput
    case .stream(.provider(.budgetExceeded)): self = .budgetExceeded
    case .stream(.provider(.budgetUnverifiable)): self = .budgetUnavailable
    case .stream(.provider(.authenticationExpired)): self = .apiKeyRejected
    case .stream, .emptyAnswer: self = .failed
    }
  }
}

/// 続きの質問（TRN-17）の1往復。質問と、届いた順に埋まる回答。本文を持つため、記録・ログ出力しない
struct TranslationFollowUpTurn: Hashable, Sendable, Identifiable {
  enum State: Hashable, Sendable {
    /// 回答が届いている途中
    case answering
    /// 回答が最後まで届いた
    case finished
    /// 利用者が止めた。届いた分を残す
    case stopped
    /// 送らなかった・得られなかった。届いた分があれば残す
    case failed(TranslationProblem)
  }

  let id: UUID
  let question: String
  /// 届いた回答（止めた・失敗したときは届いた分）
  var answer: String
  var state: State

  init(id: UUID = UUID(), question: String, answer: String = "", state: State = .answering) {
    self.id = id
    self.question = question
    self.answer = answer
    self.state = state
  }

  /// 次の質問に添える・履歴に残すやり取りか（回答の一部でも届いたもの）
  var isExchange: Bool { !answer.allSatisfy(\.isWhitespace) }

  /// 回答をコピーできるか（届いた分があり、届いている途中でない）
  var canCopy: Bool { isExchange && state != .answering }
}

extension TranslationFollowUpTurn: CustomStringConvertible, CustomReflectable {
  /// 本文は出さない（TRN-11）
  var description: String {
    "TranslationFollowUpTurn(questionLength: \(question.count), answerLength: \(answer.count), state: \(state))"
  }

  var customMirror: Mirror {
    Mirror(
      self,
      children: [
        "questionLength": question.count, "answerLength": answer.count, "state": state,
      ],
      displayStyle: .struct)
  }
}

/// 続きの質問の候補（TRN-17）。キーフレーズの下（なければ訳案の下）に並べ、押すとその文を質問として送る
enum TranslationFollowUpSuggestion: Hashable, Sendable {
  /// 「もう少し詳しく解説して」
  case explainMore
  /// 「「（語）」の使い方を簡単に解説して」。語はキーフレーズの先頭から
  case phraseUsage(String)

  /// 送る質問の文（画面にもそのまま出す）
  var question: String {
    switch self {
    case .explainMore: "もう少し詳しく解説して"
    case .phraseUsage(let phrase): "「\(phrase)」の使い方を簡単に解説して"
    }
  }

  /// キーフレーズの語を差し込む候補の数
  static let phraseLimit = 2

  /// 候補の並び。固定の文の後に、キーフレーズの先頭の語（最大2つ）の使い方を聞く文を並べる。キーフレーズがなければ固定の文だけ
  static func suggestions(keyPhrases: [TranslationKeyPhrase]) -> [TranslationFollowUpSuggestion] {
    var seen: Set<String> = []
    let phrases =
      keyPhrases
      .map { $0.phrase.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty && seen.insert($0).inserted }
      .prefix(phraseLimit)
    return [.explainMore] + phrases.map(Self.phraseUsage)
  }
}

extension TranslationFollowUpSuggestion: CustomStringConvertible {
  /// 語は出さない（TRN-11）
  var description: String {
    switch self {
    case .explainMore: "explainMore"
    case .phraseUsage(let phrase): "phraseUsage(\(phrase.count) characters)"
    }
  }
}

extension TranslationFollowUpSuggestion: CustomReflectable {
  /// 既定の Mirror は語を出すため、文字数だけにする（TRN-11）
  var customMirror: Mirror {
    switch self {
    case .explainMore: Mirror(self, children: [], displayStyle: .enum)
    case .phraseUsage(let phrase):
      Mirror(self, children: ["phraseLength": phrase.count], displayStyle: .enum)
    }
  }
}

/// 翻訳パネルの状態（TRN-03）
enum TranslationPanelPhase: Hashable, Sendable {
  /// 送っている・訳案が届いている途中
  case translating
  /// すべての訳案が届いた
  case finished
  /// 原文がすでに訳す先の言語。送らず、別の言語を選べる（例外7）
  case alreadyInTarget
  /// URL 翻訳（TRN-19）で、リンクを Claude に渡してページを読ませるかを、初めて使うときに確かめている。確かめるまで送らない
  case confirmingPage
  /// 送らなかった・訳案を得られなかった（例外8・10）
  case problem(TranslationProblem)
}

/// 原文をどこから得たか（TRN-02・13・14）
enum TranslationSourceKind: Hashable, Sendable {
  /// 他のアプリで選んだ文。値と選択範囲を確かめられた場所なら置き換えられる
  case selection
  /// 翻訳ウィンドウの下の入力欄に打った文。置き換え先がないため、コピーだけ使える（TRN-13）
  case typed
  /// 履歴から開き直した翻訳。置き換え先がないため、コピーだけ使える（TRN-12）
  case history
}

/// 翻訳パネルに出す内容。原文・訳案を持つため、記録・ログ出力しない（文字列表現・リフレクションでは本文を伏せる）
struct TranslationPanelContent: Hashable, Sendable {
  /// 原文（選択テキスト）
  let source: String
  /// 端末の中で判定した原文の言語。判定できなければ `nil`
  let sourceLanguage: TextLanguage?
  var target: TextLanguage
  /// 届いた訳案（表示する順）。届いている途中の案は `inProgress` のトーン
  var candidates: [TranslationCandidate] = []
  var inProgress: TranslationTone?
  /// 短い解説
  var note: String?
  /// 選んでいる訳案のトーン。Enter で置き換え、Tab で次の案、⌘C でコピーする
  var selectedTone: TranslationTone?
  var phase: TranslationPanelPhase = .translating
  /// このパネルで置き換えた訳案のトーン。置き換えていなければ `nil`。訳し直すと消える（同じトーンでも置き換えられる）
  var replacedTone: TranslationTone?
  /// 元に戻せる置き換えがある（元に戻すを出す）。訳し直しても残り、元に戻すか次の翻訳を始めると消える
  var canUndo = false
  /// 選択範囲を置き換えられる。Web ページの本文など、値と選択範囲を確かめられない場所で選んだ文は `false` で、コピーだけ使える（TRN-02）
  var canReplace = true
  /// 訳す先の言語の声が端末にあり、訳案を読み上げられる（読み上げのボタンを出す, #443）
  var canSpeak = false
  /// 読み上げている訳案のトーン。読み上げていなければ `nil`
  var speakingTone: TranslationTone?
  /// チップでの言い直し（TRN-06, #442）。言い直している間・失敗したときだけ持つ。届き終わると `candidates` を置き換えて消える
  var adjustment: TranslationAdjustmentState?
  /// 戻し訳（TRN-06, #442）。出している間だけ持つ。訳案が変わると消える
  var backTranslation: TranslationBackTranslationState?
  /// 訳案のカードで出しているタブ（「翻訳」か「わかりやすく」, TRN-18）。訳案が変わると「翻訳」に戻る
  var resultTab: TranslationResultTab = .translation
  /// わかりやすく（TRN-18）。タブを初めて開いたときに送り、訳案が変わるまで持つ。履歴には残さない
  var plain: TranslationPlainState?
  /// 「@」で決めた状況（相手・場面など, TRN-06）。訳す・言い直すときに、利用者自身の指示として添える（CTX-03）。
  /// このパネルの中だけで使い、次の翻訳には引き継がない
  var situation: String?
  /// 状況の候補に出す、直近に使った状況（新しい順）
  var recentSituations: [String] = []
  /// 原文をどこから得たか。選択以外（打った文・履歴）は `canReplace` を `false` にする
  var sourceKind: TranslationSourceKind = .selection
  /// キーフレーズ（TRN-15）。訳案と同じ応答で全体が届いて検証を通ってから入れる（途中では出さない）。
  /// 訳し直す（訳す先の切り替え・状況・もう一度）と消し、言い直し・戻し訳では残す
  var keyPhrases: [TranslationKeyPhrase] = []
  /// キーフレーズのカードを開いているか。最後に開閉した状態（`TranslationPreferences.keyPhrasesExpanded`）で始める
  var keyPhrasesExpanded = false
  /// 訳案ごとのヨミガナ（TRN-16）。送ったときの設定の表記（ひらがな・カタカナ）にした表示用の文。
  /// 表示するだけで、置き換え・コピーには使わない。訳し直す・言い直すと、その応答のものに替わる。履歴には残さない
  var readings: [TranslationTone: String] = [:]
  /// 続きの質問と回答（TRN-17）。聞いた順。訳し直す（訳す先の切り替え・状況・もう一度）と消し、言い直し・戻し訳では残す。
  /// 履歴にも保存し、開き直すと出す
  var followUps: [TranslationFollowUpTurn] = []
  /// URL 翻訳（TRN-19）の続きを訳している間の、前回までの訳。届いた続きはこの後につなげて出す。続きを訳していなければ `nil`
  var pageContinuationBase: String?

  /// 入力画面の「文体を調整」で選んだ文体（TRN-14）。訳す・言い直すときに訳し方の指示として添える。選んでいなければ `nil`
  var writingStyle: TranslationAppliedWritingStyle?

  /// 会話を翻訳しているか（TRN-14）。訳は話し手ごとの Markdown として訳案に、相手が求めていることは解説に出す。
  /// 訳し終えたら、利用者が書いた返信を会話の相手の言語に訳せる。翻訳の履歴には残さない
  var isConversation = false
  /// 会話の返信の訳（TRN-14）。返信を訳していなければ `nil`。会話を訳し直すと消す
  var conversationReply: TranslationConversationReplyState?

  /// 会話の返信を訳せるか。会話の訳が届き終わり、ほかに送っていないときだけ
  var canReplyToConversation: Bool {
    isConversation && phase == .finished && !completedCandidates.isEmpty && !isSending
  }

  /// 打った文を訳さずに添削しているか（TRN-14）。結果は自然のトーンの訳案として出し、直した所は解説に出す。
  /// 言い直し・戻し訳・わかりやすく・続きの質問は使わない。翻訳の履歴にも残さない
  var isProofread = false

  /// 訳案をもとにした追いの操作（言い直し・戻し訳・わかりやすく・続きの質問）を使わない結果か。URL 翻訳と添削
  var isFixedResult: Bool {
    isPage || isProofread || isConversation
  }

  /// URL 翻訳（TRN-19）か。原文がリンク1つだけなら、Claude にそのページを読ませて全文訳する。
  /// 言い直し・戻し訳・わかりやすく・読み上げ・状況（@）・置き換えは使わない
  var isPage: Bool {
    TranslationPageLink(source) != nil
  }

  /// URL 翻訳（TRN-19）で、Claude がページを訳さずに返事を返したか（全文訳を断った・聞き返したなど）。
  /// 訳ではないため、見出しを変えて返事として出す。履歴から開き直したときも注記で見分ける
  /// （保存済みの履歴を見分けられなくなるため、`replyNote` の文言は変えない）
  var isPageReply: Bool {
    isPage && note == TranslationPageLimits.replyNote
  }

  /// URL 翻訳（TRN-19）の訳が応答の上限で切れていて、続きを訳せるか
  var canContinuePage: Bool {
    isPage && phase == .finished && pageContinuationBase == nil
      && note?.contains(TranslationPageLimits.truncatedNote) == true
      && !(completedCandidates.first?.text.isEmpty ?? true)
  }

  /// URL 翻訳（TRN-19）の続きを訳しているか
  var isContinuingPage: Bool {
    pageContinuationBase != nil
  }

  /// 言い直し・戻し訳を出せるか。URL 翻訳では出さない
  var canRephrase: Bool {
    !isFixedResult && canFollowUp
  }

  /// 訳している途中で、Esc ×2 で中断できるか（TRN-14）。URL 翻訳の続きは、今の訳を残すため中断できない。
  /// 会話への返信を訳している途中も中断できる（会話の訳は残す）
  var canCancelTranslation: Bool {
    (phase == .translating && pageContinuationBase == nil) || conversationReply?.isRunning == true
  }

  /// 続きの質問の回答が届いている途中か
  var isAnsweringFollowUp: Bool {
    followUps.last?.state == .answering
  }

  /// 続きの質問を送れるか。全体が届いた訳案があり、ほかに送っておらず、往復数の上限に達していないときだけ
  /// URL 翻訳（TRN-19）では出さない（続きの質問ではページを読めず、訳にないことを推測で足しやすいため）
  var canAskFollowUp: Bool {
    !isFixedResult && canFollowUp
      && followUps.filter(\.isExchange).count < TranslationFollowUpLimits.maxTurns
  }

  /// 続きの質問の候補を出すか。訳案が届き終わったときだけ（送っている間は押せないだけで出しておく）
  var showsFollowUpSuggestions: Bool {
    !isFixedResult && phase == .finished && !completedCandidates.isEmpty
  }

  /// 続きの質問の候補
  var followUpSuggestions: [TranslationFollowUpSuggestion] {
    TranslationFollowUpSuggestion.suggestions(keyPhrases: keyPhrases)
  }

  /// キーフレーズのカードを出すか。訳案が届き終わり、キーフレーズが1つ以上あるときだけ（0個なら出さない）
  var showsKeyPhrases: Bool {
    phase == .finished && !keyPhrases.isEmpty
  }

  /// 何かを送っている途中か。送っている間は、ほかの送信（チップ・戻し訳）を始めない（TRN-07：操作1回につき送信1回）
  var isSending: Bool {
    phase == .translating || adjustment?.isRunning == true
      || backTranslation?.isRunning == true || plain?.isRunning == true || isAnsweringFollowUp
      || conversationReply?.isRunning == true
  }

  /// チップで言い直す・戻し訳を出せるか。全体が届いて検証を通った訳案があり、ほかに送っていないときだけ
  var canFollowUp: Bool {
    phase == .finished && !completedCandidates.isEmpty && !isSending
  }

  /// 選んでいる訳案。届き終わっていない案は選ばない
  var selectedCandidate: TranslationCandidate? {
    guard let selectedTone, selectedTone != inProgress else { return nil }
    return candidates.first { $0.tone == selectedTone }
  }

  /// 置き換え・コピーに使える訳案。全体が届いて検証を通った（`finished`）ときの、選んでいる訳案だけ。
  /// 途中の訳案は最後の検証で棄却されることがあるため、表示はしても書き込まない
  var applicableCandidate: TranslationCandidate? {
    phase == .finished ? selectedCandidate : nil
  }

  /// 「わかりやすく」のタブで、届き終わったわかりやすくの文。コピー（⌘C・Enter）に使う
  var applicablePlainText: String? {
    guard resultTab == .plain, let plain, plain.tone == selectedTone, plain.isFinished,
      let text = plain.text
    else {
      return nil
    }
    return text
  }

  /// 「わかりやすく」のタブを押せるか。届き終わった訳案があり、選んでいる訳案のわかりやすくを出しているか、
  /// ほかに送っていないときだけ（押すと送り直す場合に、送っている途中の別の送信を止めない, TRN-07）
  var canShowPlain: Bool {
    guard !isFixedResult, phase == .finished, let selectedCandidate else { return false }
    let showsSelected =
      plain.map { $0.problem == nil && $0.tone == selectedCandidate.tone } ?? false
    return showsSelected || !isSending
  }

  /// 届き終わった訳案
  var completedCandidates: [TranslationCandidate] {
    candidates.filter { $0.tone != inProgress && !$0.text.isEmpty }
  }
}

/// チップでの言い直しの進み具合（TRN-06, #442）。言い直している間も前の訳案（`TranslationPanelContent.candidates`）は残し、
/// そこから置き換え・コピーできる。訳案を持つため、記録・ログ出力しない
struct TranslationAdjustmentState: Hashable, Sendable {
  let adjustment: TranslationAdjustment
  /// 届いた言い直しの訳案（表示だけ。届き終わるまで置き換えに使わない）
  var candidates: [TranslationCandidate] = []
  var inProgress: TranslationTone?
  /// 言い直せなかった理由。前の訳案はそのまま残す。「もう一度」はチップを押し直す
  var problem: TranslationProblem?

  /// 言い直している途中か
  var isRunning: Bool { problem == nil }
}

extension TranslationAdjustmentState: CustomStringConvertible, CustomReflectable {
  /// 本文は出さない（TRN-11）
  var description: String {
    "TranslationAdjustmentState(adjustment: \(adjustment), candidates: \(candidates.count))"
  }

  var customMirror: Mirror {
    Mirror(
      self, children: ["adjustment": adjustment, "candidates": candidates.count],
      displayStyle: .struct)
  }
}

/// 戻し訳（訳案を原文の言語へ戻したもの）の表示（TRN-06, #442）。本文を持つため、記録・ログ出力しない
struct TranslationBackTranslationState: Hashable, Sendable {
  /// 戻し訳した訳案のトーン
  let tone: TranslationTone
  /// 届いた戻し訳。届く前は `nil`
  var text: String?
  /// 戻し訳できなかった理由
  var problem: TranslationProblem?
  /// すべて届いたか
  var isFinished = false

  /// 送っている途中か
  var isRunning: Bool { problem == nil && !isFinished }
}

/// 訳案のカードのタブ（TRN-18）
enum TranslationResultTab: Hashable, Sendable {
  /// 翻訳（訳案）
  case translation
  /// わかりやすく
  case plain
}

/// わかりやすく（TRN-18）の進み具合。訳案を持つため、記録・ログ出力しない
struct TranslationPlainState: Hashable, Sendable {
  /// わかりやすくした訳案のトーン
  let tone: TranslationTone
  /// 届いた文。届く前は `nil`
  var text: String?
  /// 書き直せなかった理由。タブを押し直すと送り直す（TRN-07）
  var problem: TranslationProblem?
  /// すべて届いたか
  var isFinished = false

  /// 送っている途中か
  var isRunning: Bool { problem == nil && !isFinished }
}

extension TranslationPlainState: CustomStringConvertible, CustomReflectable {
  /// 本文は出さない（TRN-11）
  var description: String {
    "TranslationPlainState(tone: \(tone), characters: \(text?.count ?? 0))"
  }

  var customMirror: Mirror {
    Mirror(
      self, children: ["tone": tone, "characters": text?.count ?? 0], displayStyle: .struct)
  }
}

extension TranslationBackTranslationState: CustomStringConvertible, CustomReflectable {
  /// 本文は出さない（TRN-11）
  var description: String {
    "TranslationBackTranslationState(tone: \(tone), characters: \(text?.count ?? 0))"
  }

  var customMirror: Mirror {
    Mirror(
      self, children: ["tone": tone, "characters": text?.count ?? 0], displayStyle: .struct)
  }
}

extension TranslationPanelContent: CustomStringConvertible, CustomReflectable {
  /// 本文は出さず、文字数・件数・状態だけを出す（TRN-11）
  var description: String {
    "TranslationPanelContent(sourceCharacters: \(source.count), target: \(target), "
      + "candidates: \(candidates.count), phase: \(phase), "
      + "situationCharacters: \(situation?.count ?? 0), recentSituations: \(recentSituations.count), "
      + "keyPhrases: \(keyPhrases.count), readings: \(readings.count), "
      + "followUps: \(followUps.count))"
  }

  var customMirror: Mirror {
    Mirror(
      self,
      children: [
        "sourceCharacters": source.count, "target": target.rawValue,
        "candidates": candidates.count, "phase": phase,
        "situationCharacters": situation?.count ?? 0, "recentSituations": recentSituations.count,
        "keyPhrases": keyPhrases.count, "readings": readings.count,
        "followUps": followUps.count,
      ],
      displayStyle: .struct)
  }
}

/// 翻訳のパネルの外に出す通知。本文は含めない
enum TranslationNotice: Hashable, Sendable {
  /// 選択を読まずに終えた（機密・除外アプリ・パスワード欄は例外9）
  case couldNotStart(SelectionCaptureFailure)
  /// 録音・整形・Edit Mode の進行中のため始めない（TRN-01）
  case sessionInProgress
  /// 気軽に聞くのパネルが開いているため始めない（TRN-01）
  case otherPanelOpen
  /// 置き換えた。`verified` が `false` なら読み戻しで確かめられていない（成功不明, INS-05。例外4・5）
  case replaced(verified: Bool)
  /// 原文へ書き戻した
  case restored(verified: Bool)
  /// アプリの取り消し（⌘Z）などで、すでに原文に戻っていた
  case alreadyRestored
  /// 気軽に聞くで添えたときと同じ入力欄・同じ範囲・同じ文が選ばれていない（読めないときを含む）ため始めない（ASK-09, #447）
  case selectionChangedSinceAsk
  /// 選んだ文を読めなかったため、空のウィンドウを開いた（TRN-14）
  case openedWithoutSelection
}

/// 気軽に聞くで添えた選択テキスト。翻訳へ渡して、同じ選択で始める（ASK-09, #447）。
/// 選択テキストを持つため、記録・ログ出力しない（文字列表現・リフレクションでは本文を伏せる）
struct TranslationHandoff {
  /// 添えたときの選択範囲（UTF-16 単位）
  let range: FieldSnapshot.Selection
  /// 添えたときの選択テキスト
  let text: String
  /// 前面の入力欄が、添えたときと同じ入力欄か。入力欄の識別子は読んだ側のアダプターごとに振るため、聞く側で確かめる
  let isSameField: @MainActor () -> Bool

  /// 読み直した選択が、添えたときと同じ入力欄・同じ範囲・同じ文か
  @MainActor
  func matches(_ captured: CapturedSelection) -> Bool {
    captured.range == range && captured.text == text && isSameField()
  }
}

extension TranslationHandoff: CustomStringConvertible, CustomReflectable {
  /// 本文は出さず、範囲と文字数だけを出す（ASK-10, TRN-11）
  var description: String {
    "TranslationHandoff(range: \(range.location)+\(range.length), characters: \(text.count))"
  }

  var customMirror: Mirror {
    Mirror(
      self,
      children: ["range": "\(range.location)+\(range.length)", "characters": text.count],
      displayStyle: .struct)
  }
}

extension Notification.Name {
  /// 設定画面から翻訳の履歴を全部消した（TRN-12）。翻訳ウィンドウの一覧を読み直す。本文は載せない
  static let translationHistoryRemovedAll = Notification.Name("UtterTranslationHistoryRemovedAll")
}

/// 翻訳ウィンドウの左に出す履歴の一覧（TRN-12）。原文の書き出しを持つため、記録・ログ出力しない
struct TranslationHistoryList: Hashable, Sendable {
  /// 1件。見出しは原文の書き出し
  struct Item: Hashable, Sendable, Identifiable {
    let id: UUID
    let title: String
  }

  /// 設定で履歴が有効か。無効なら一覧の代わりに案内を出す
  var isEnabled = false
  var items: [Item] = []
  /// いま開いている翻訳の履歴の件。開いていなければ `nil`
  var selectedID: UUID?
  /// 直前に消した件を「元に戻す」で戻せるか
  var canUndoDeletion = false
}

extension TranslationHistoryList: CustomStringConvertible, CustomReflectable {
  /// 本文は出さない（TRN-11）
  var description: String {
    "TranslationHistoryList(isEnabled: \(isEnabled), items: \(items.count))"
  }

  var customMirror: Mirror {
    Mirror(
      self, children: ["isEnabled": isEnabled, "items": items.count], displayStyle: .struct)
  }
}

extension TranslationHistoryList.Item: CustomStringConvertible, CustomReflectable {
  /// 本文は出さない（TRN-11）
  var description: String { "TranslationHistoryList.Item(titleLength: \(title.count))" }

  var customMirror: Mirror {
    Mirror(self, children: ["titleLength": title.count], displayStyle: .struct)
  }
}

/// 翻訳ウィンドウ・通知・退避を表示する
@MainActor
protocol TranslationPresenting: AnyObject {
  /// ウィンドウを出し、訳している翻訳を出す（開いていれば中身を置き換える）
  func showPanel(_ content: TranslationPanelContent)
  /// ウィンドウを出し、翻訳のない空の状態（下の入力欄に打てる状態）にする（TRN-13・14）。`target` は次に打った文を訳す先。
  /// `keepsSituation` なら、入力画面の「@」で選んだ文脈や訳し方を残す（入力画面のまま訳す先だけを選び直したとき）
  func showEmpty(target: TextLanguage, keepsSituation: Bool)
  /// 左の履歴の一覧を出す（TRN-12）
  func showHistory(_ history: TranslationHistoryList)
  /// 今月の推定費用を出す。`nil` なら出さない（AI-08）
  func showUsage(_ text: String?)
  /// 調整パネル（TRN-16）の値と、下の入力欄の Enter の動きを出す
  func showAdjustOptions(_ options: TranslationAdjustOptions)
  /// 開いたままのウィンドウで別の選択の翻訳に替えたとき、前の翻訳の原文・状況の編集をやめる（TRN-14）
  func endEditing()
  /// 文体を調整（TRN-14）の保存済みの状態を、入力画面と「文体を管理」に映す
  func showWritingStyles(_ settings: TranslationWritingStyleSettings)
  /// ウィンドウを閉じる
  func dismissPanel()
  /// 外を押して後ろへ下がっているパネルを最前面に戻す。戻したら `true`（下がっていない・開いていなければ `false`）
  func bringPanelToFront() -> Bool
  /// ウィンドウが開いたまま、外を押して後ろへ下がっているか
  var isPanelLowered: Bool { get }
  /// 結果を通知する。本文は含めない
  func showNotice(_ notice: TranslationNotice)
  /// 自動で置き換え・復元できなかった文字列を、コピーできるパネルで表示する（例外6, AC-09 と同じ退避）
  func showFallback(text: String, cause: SelectionReplacementFailure)
  /// クリップボードへコピーする。コピーできたら `true`
  func copy(_ text: String) -> Bool
  /// 翻訳を本体ウィンドウの「翻訳」の画面の中に出す（TRN-14）。翻訳ウィンドウで開いていれば、中身を外さずに移す。
  /// 出している間に閉じたら（Esc・設定へ移るなど）、中身を外して `leave` を呼ぶ（本体ウィンドウはホームへ戻る）
  func attachToMainWindow(leave: @escaping @MainActor () -> Void)
  /// 本体ウィンドウの中に出すのをやめる。出していたら `true`（中身は外さない。呼んだ側が閉じる）
  func detachFromMainWindow() -> Bool
}

extension TranslationPresenting {
  func showWritingStyles(_ settings: TranslationWritingStyleSettings) {}
  func attachToMainWindow(leave: @escaping @MainActor () -> Void) {}
  func detachFromMainWindow() -> Bool { false }
}

/// `TranslationCoordinator.replace()` の結果。本文は含めない
enum TranslationReplaceResult: Hashable, Sendable {
  /// 選択範囲を置き換えた（`.verified` / `.unconfirmed(.accessibility)`）。成功不明でも再試行しない（INS-05）
  case replaced(InsertionResult)
  /// 置き換えず、訳案をコピーできるパネルへ退避した（例外6）
  case fallback(SelectionReplacementFailure)
  /// 置き換えられる訳案がない（届いていない・選んでいない）
  case noCandidate
}

/// `TranslationCoordinator.undo()` の結果。本文は含めない
enum TranslationUndoResult: Hashable, Sendable {
  /// 原文へ書き戻した
  case restored(InsertionResult)
  /// すでに原文に戻っていた。何もしていない
  case alreadyRestored
  /// 書き戻さず、原文をコピーできるパネルへ退避した
  case fallback(SelectionReplacementFailure)
  /// 元に戻せる置き換えがない
  case nothingToUndo
}

extension TranslationPanelContent {
  /// 打った文が「もう一度試す」を出せない理由（選んだモデルの単価がないなど）で断られたときに、入力欄へ戻す原文。
  /// 入力欄に打ちかけの文があれば戻さない
  func draftToRestore(over draft: String) -> String? {
    guard sourceKind == .typed, case .problem(let problem) = phase, !problem.canRetry,
      draft.allSatisfy(\.isWhitespace)
    else { return nil }
    return source
  }

  /// 設定画面へ移るためにウィンドウを閉じるとき、入力欄が空なら代わりに預ける原文。
  /// 打った文が訳し終わっていない（訳している途中・断られた・訳す先と同じ言語）ときだけ。訳し終えたものは履歴に残る
  /// 断られて入力欄に戻した会話（TRN-14）を、直して送り直すときも会話として訳すか。
  /// 入力欄に戻す失敗（長すぎるなど、そのままでは送り直せないもの）のときだけ。中断・通信の失敗のあとに打つ文は普通の翻訳
  var resendsTypedAsConversation: Bool {
    guard isConversation, sourceKind == .typed, case .problem(let problem) = phase,
      !problem.canRetry
    else { return false }
    return true
  }

  var sourceToKeepForSettings: String? {
    guard sourceKind == .typed, phase != .finished else { return nil }
    return source
  }
}

/// 翻訳に添える文体（TRN-14「文体を調整」）。保存した文体か、入力画面で書いた独自の指示
struct TranslationAppliedWritingStyle: Hashable, Sendable {
  /// 画面に出す名前
  let name: String
  /// 送る指示
  let instruction: String
  /// 訳す先が日本語のときだけ使うか
  let japaneseOnly: Bool

  init(name: String, instruction: String, japaneseOnly: Bool = false) {
    self.name = name
    self.instruction = instruction
    self.japaneseOnly = japaneseOnly
  }

  init(_ style: TranslationWritingStyle) {
    self.init(name: style.name, instruction: style.instruction, japaneseOnly: style.japaneseOnly)
  }

  /// この訳す先で使えるか。日本語のときだけ使う文体（関西弁など）は、訳す先が日本語のときだけ
  func applies(to target: TextLanguage) -> Bool {
    !japaneseOnly || target == .japanese
  }
}

/// 文体の名前・指示は利用者が選んだ・書いた文のため、文字列表現・リフレクションでは長さだけを出す（TRN-11）
extension TranslationAppliedWritingStyle: CustomStringConvertible, CustomReflectable {
  var description: String {
    "TranslationAppliedWritingStyle(nameLength: \(name.count), instructionLength: \(instruction.count), japaneseOnly: \(japaneseOnly))"
  }

  var customMirror: Mirror {
    Mirror(
      self,
      children: [
        "nameLength": name.count, "instructionLength": instruction.count,
        "japaneseOnly": japaneseOnly,
      ])
  }
}

/// 入力画面から打った文を訳すときに添えるもの（TRN-14）
struct TranslationTypedOptions: Hashable, Sendable {
  /// 「@」で選んだ文脈や訳し方
  var situation: String?
  /// 「文体を調整」で選んだ文体
  var writingStyle: TranslationAppliedWritingStyle?
}

/// 文脈・文体は利用者が書いた文のため、文字列表現・リフレクションでは長さだけを出す（TRN-11）
extension TranslationTypedOptions: CustomStringConvertible, CustomReflectable {
  var description: String {
    "TranslationTypedOptions(situationLength: \(situation?.count ?? 0), writingStyle: \(writingStyle.map(String.init(describing:)) ?? "nil"))"
  }

  var customMirror: Mirror {
    Mirror(
      self,
      children: [
        "situationLength": situation?.count ?? 0,
        "writingStyle": writingStyle.map(String.init(describing:)) ?? "nil",
      ])
  }
}

/// 会話の返信の訳（TRN-14）。返信・訳は利用者の文のため、文字列表現・リフレクションでは文字数だけを出す
struct TranslationConversationReplyState: Hashable, Sendable {
  /// 利用者が書いた返信
  let draft: String
  /// 訳す先（会話の相手の言語）
  let target: TextLanguage
  /// 届いた訳。届く前は `nil`
  var text: String?
  /// 訳せなかった理由。送り直すときは、もう一度「相手の言語に訳す」を押す（TRN-07）
  var problem: TranslationProblem?
  /// すべて届いたか
  var isFinished = false

  /// 送っている途中か
  var isRunning: Bool { problem == nil && !isFinished }
}

extension TranslationConversationReplyState: CustomStringConvertible, CustomReflectable {
  var description: String {
    "TranslationConversationReplyState(draftLength: \(draft.count), target: \(target), "
      + "textLength: \(text?.count ?? 0), finished: \(isFinished))"
  }

  var customMirror: Mirror {
    Mirror(
      self,
      children: [
        "draftLength": draft.count, "target": target.rawValue, "textLength": text?.count as Any,
      ])
  }
}
