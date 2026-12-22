import Foundation
import Observation
import UtterAI
import UtterPersistence
import UtterText

/// 翻訳タブが使う送信の口（本番は `CloudTranslation`、テストは Stub）
@MainActor
public protocol TranslationScreenSending: AnyObject {
  /// 保存済みの翻訳の設定
  func preferences() -> TranslationPreferences
  /// 翻訳の設定を書き換えて保存する
  func updatePreferences(_ change: (inout TranslationPreferences) -> Void)
  /// 訳す・言い直す・戻し訳を1回送る
  func translate(_ request: TranslationRequest) async -> CloudTranslationStart<TranslationEvent>
  /// 続きの質問を1回送る
  func askFollowUp(_ request: TranslationFollowUpRequest) async -> CloudTranslationStart<
    TranslationFollowUpEvent
  >
}

extension CloudTranslation: TranslationScreenSending {}

/// 本体アプリの「翻訳」タブの状態（iTRN-01〜07）。
///
/// 打った・貼り付けた文を「翻訳」で1回送り、訳案を届いた順に出す。訳案は置き換え先がないためコピーだけ使える。
/// 送っている間は、ほかの送信（言い直し・戻し訳・続きの質問）を始めない（TRN-07：操作1回につき送信1回）。
/// 原文・訳案・質問は画面の中だけに持ち、保存・記録しない（iTRN-07）。文字列表現・リフレクションでは本文を伏せる
@MainActor
@Observable
public final class TranslationScreenModel {
  /// 画面の段階
  public enum Phase: Hashable, Sendable {
    /// 入力欄に打つ・貼り付ける
    case input
    /// 送っている・訳案が届いている途中
    case translating
    /// すべての訳案が届いた
    case finished
    /// 送らなかった・訳案を得られなかった
    case problem(TranslationScreenProblem)
  }

  /// 結果の種類（iTRN-08・10）。添削の結果には言い直し・戻し訳・続きの質問を出さない
  public enum ResultKind: Hashable, Sendable {
    /// 訳す（iTRN-01）
    case translation
    /// 添削する（iTRN-10）。直した文を訳案（自然）として、直した所と理由を解説として受け取る
    case proofread
    /// 会話を翻訳（iTRN-13）。会話の訳を訳案（自然）として、相手が求めていることを解説として受け取る
    case conversation
    /// 画像を翻訳（iTRN-11）。端末の中で読み取った文字を訳す。訳案は自然の1案だけ
    case image
  }

  /// 会話の返信の訳（iTRN-13）
  public struct ConversationReply: Hashable, Sendable {
    /// 訳す先（会話の相手の言語）
    public let target: TextLanguage
    /// 届いた訳。届いている途中は途中まで
    public var text: String
    public var isRunning: Bool
    public var problem: TranslationScreenProblem?
    /// コピーしたか（「コピーしました」を出す）
    public var isCopied = false
  }

  /// 言い直しの状態（TRN-06）
  public struct Adjustment: Hashable, Sendable {
    public let adjustment: TranslationAdjustment
    public var problem: TranslationScreenProblem?
  }

  /// 戻し訳の状態（TRN-06）
  public struct BackTranslation: Hashable, Sendable {
    public let tone: TranslationTone
    /// 届いた戻し訳。届いている途中は途中まで
    public var text: String
    public var isRunning: Bool
    public var problem: TranslationScreenProblem?
  }

  /// 続きの質問のやり取り（TRN-17）。回答が届いている途中は `isRunning`
  public struct FollowUp: Hashable, Sendable, Identifiable {
    public let id: Int
    public let question: String
    public var answer: String
    public var isRunning: Bool
    public var problem: TranslationScreenProblem?
  }

  /// 入力欄の文
  public var input = "" {
    didSet { if input.isEmpty { inputHasImageText = false } }
  }
  public private(set) var phase = Phase.input
  /// いま出している（出そうとしている）結果の種類
  public private(set) var resultKind = ResultKind.translation
  /// 入力画面の「@ 文脈や訳し方を追加」で選んだ・書いた文脈（iTRN-09）。次に送る文に状況（TRN-06）として添える。
  /// 送った後も、同じ原文で送り直す（もう一度・訳す先の切り替え）ときは添える。「あたらしく翻訳」で外す。
  /// 直近の状況としては保存しない
  public var situation: String?
  /// 入力画面を「会話を翻訳」にしているか（iTRN-13）。「翻訳する」の代わりに「会話を訳す」を出す
  public var isConversationComposing = false
  /// 会話の訳の下の「自分の返信も訳す」の入力欄
  public var replyDraft = ""
  public private(set) var conversationReply: ConversationReply?
  /// 文体を調整（iTRN-12）の保存済みの状態。本体アプリの設定の中だけに保存する
  public private(set) var writingStyles: TranslationWritingStyleSettings
  /// 「＋」で開く独自の指示の欄を開いているか
  public var isCustomInstructionOpen = false
  /// 独自の指示（保存していない、この翻訳だけの文体）
  public var customInstruction = ""
  /// 画像から文字を読み取っている状態（iTRN-11）
  public private(set) var imageReadState = TranslationImageReadState.idle
  /// 入力画面のまま送らなかった理由（リンクを会話として訳そうとしたなど）。次に送る・あたらしく翻訳で消す
  public private(set) var inputProblem: TranslationScreenProblem?
  /// 履歴から開いた訳案を出しているか（iTRN-14）。送らずに出し、コピーだけ使える
  public private(set) var isHistoryEntry = false
  /// 共有から翻訳（iTRN-15）で文・画像を受け取った回数。増えたら翻訳のタブを開く
  public private(set) var sharedArrival = 0
  /// 履歴の一覧（新しい順）。一覧を開いたときに読み直す
  public private(set) var historyEntries: [TranslationHistoryEntry] = []
  /// 設定の「翻訳」（iTRN-16）で選ぶ値
  public private(set) var showsKeyPhrases: Bool
  public private(set) var historyEnabled: Bool
  public private(set) var historyRetention: AskHistoryRetention
  /// 訳す先の既定（入力画面で選び直した言語と同じ値）。選んでいなければ `nil`（原文の言語から決める）
  public private(set) var defaultTarget: TextLanguage?
  /// 訳している原文。入力の段階では `nil`
  public private(set) var source: String?
  /// 端末の中で判定した原文の言語
  public private(set) var sourceLanguage: TextLanguage?
  /// 訳す先の言語
  public private(set) var target: TextLanguage
  /// 届いた訳案（表示する順）
  public private(set) var candidates: [TranslationCandidate] = []
  /// 届いている途中の訳案のトーン
  public private(set) var inProgressTone: TranslationTone?
  /// 短い解説
  public private(set) var note: String?
  /// 選んでいる訳案のトーン
  public var selectedTone: TranslationTone?
  /// キーフレーズ（TRN-15）
  public private(set) var keyPhrases: [TranslationKeyPhrase] = []
  /// キーフレーズのカードを開いているか。最後の開閉を次の翻訳の初期値にする
  public private(set) var keyPhrasesExpanded: Bool
  /// 訳案ごとのヨミガナ（TRN-16）。送ったときの表記にした表示用の文
  public private(set) var readings: [TranslationTone: String] = [:]
  public private(set) var adjustment: Adjustment?
  public private(set) var backTranslation: BackTranslation?
  public private(set) var followUps: [FollowUp] = []
  /// 続きの質問の入力欄
  public var question = ""
  /// コピーした訳案のトーン（「コピーしました」を出す）。訳案が変わると消える
  public private(set) var copiedTone: TranslationTone?
  /// 調整のシートで選ぶ値（TRN-16）
  public private(set) var modelTier: TranslationModelTier
  public private(set) var style: TranslationStyleChoice
  public private(set) var reading: TranslationReadingChoice

  @ObservationIgnored private let sender: any TranslationScreenSending
  @ObservationIgnored private let detector: any LanguageDetecting
  @ObservationIgnored private let dictionaryTerms: @MainActor () async -> [String]
  @ObservationIgnored private let copy: @MainActor (String) -> Void
  @ObservationIgnored private let imageReader: (any TranslationImageTextReading)?
  /// 読み取りの番号。読み取っている間に別の画像を受けたら、前の結果は使わない
  @ObservationIgnored private var imageReadNumber = 0
  /// いまの結果を送ったときの文体（言い直し・返信にも同じ文体を添える）
  @ObservationIgnored private var resultWritingStyle: TranslationAppliedWritingStyle?
  @ObservationIgnored private let history: (any TranslationHistoryAccess)?
  /// いまの翻訳を履歴に残すときの件。1回の翻訳につき1件で、言い直し・訳す先の切り替え・続きの質問のたびに同じ件を保存し直す
  @ObservationIgnored private var historyRecord: HistoryRecord?
  @ObservationIgnored private var historyTask: Task<Void, Never>?
  /// 一覧を消す操作（1件・すべて・オフ）の番号。読み込みの間に進んでいれば、古い一覧で上書きしない
  @ObservationIgnored private var historyChangeCount = 0

  private struct HistoryRecord {
    let id: UUID
    let createdAt: Date
    let generation: InputHistoryRemovalGate.Generation
  }
  @ObservationIgnored private var task: Task<Void, Never>?
  /// 送るたびに進める。止めた・次を送った後に届いた古い出来事を捨てる
  @ObservationIgnored private var generation = 0
  @ObservationIgnored private var nextFollowUpID = 0
  /// 入力の画面で訳す先を選んだか。選んだら、訳すときに原文から決め直さない
  @ObservationIgnored private var targetChosenForInput = false
  /// 入力の途中で履歴を開いたときの下書き。履歴から「あたらしく翻訳」で戻すと入力欄に戻す
  @ObservationIgnored private var draftBeforeHistory: InputDraft?

  private struct InputDraft {
    let input: String
    let situation: String?
    let customInstruction: String
    let isCustomInstructionOpen: Bool
    let isConversationComposing: Bool
    /// 入力の画面で選んだ訳す先。選んでいなければ `nil`
    let chosenTarget: TextLanguage?
    let hasImageText: Bool
  }
  /// 入力欄に、画像から読み取った文字が入っている。その訳は履歴に残さない（iTRN-07）
  @ObservationIgnored private var inputHasImageText = false

  /// - Parameters:
  ///   - sender: 送信の口
  ///   - detector: 原文の言語の判定（端末の中）
  ///   - dictionaryTerms: 送る辞書語（CTX-03）
  ///   - copy: クリップボードへ入れる
  ///   - imageReader: 画像の中の文字の読み取り（端末の中, iTRN-11）。`nil` なら画像を翻訳を使わない
  public init(
    sender: any TranslationScreenSending, detector: any LanguageDetecting,
    dictionaryTerms: @escaping @MainActor () async -> [String],
    copy: @escaping @MainActor (String) -> Void,
    imageReader: (any TranslationImageTextReading)? = nil,
    history: (any TranslationHistoryAccess)? = nil
  ) {
    self.history = history
    self.sender = sender
    self.detector = detector
    self.dictionaryTerms = dictionaryTerms
    self.copy = copy
    self.imageReader = imageReader
    let preferences = sender.preferences()
    writingStyles = preferences.writingStyles
    showsKeyPhrases = preferences.showsKeyPhrases
    historyEnabled = preferences.historyEnabled
    historyRetention = preferences.historyRetention
    defaultTarget = preferences.lastTarget.map(TextLanguage.init(rawValue:))
    target = TextLanguage(rawValue: preferences.lastTarget ?? preferences.defaultTarget)
    keyPhrasesExpanded = preferences.keyPhrasesExpanded
    modelTier = preferences.modelTier
    style = preferences.style
    reading = preferences.reading
  }

  // MARK: - 表示

  /// 「翻訳する」を押せるか。開いている独自の指示が上限を超えていれば押せない
  public var canTranslate: Bool {
    phase == .input && !input.allSatisfy(\.isWhitespace) && !isCustomInstructionTooLong
  }

  /// 「添削する」を押せるか（iTRN-10）。添削には文体を添えないため、独自の指示の長さは見ない。リンクは添削しない
  public var canProofread: Bool {
    phase == .input && !input.allSatisfy(\.isWhitespace)
      && !Self.isLink(input)
  }

  /// 入力がリンク1つだけか（添削しない・文脈を添えない, iTRN-09・10）。URL 翻訳で受け付けない長いリンクもリンクとみなす
  static func isLink(_ text: String) -> Bool {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, !trimmed.contains(where: \.isWhitespace) else { return false }
    return TranslationPageLink(trimmed) != nil
      || trimmed.range(of: #"^https?://"#, options: [.regularExpression, .caseInsensitive]) != nil
  }

  /// 開いている独自の指示が上限（TRN-14）を超えているか。超えていれば、選んだ文体に黙って替えずに送らない
  public var isCustomInstructionTooLong: Bool {
    writingStyles.isEnabled && isCustomInstructionOpen
      && customInstruction.trimmingCharacters(in: .whitespacesAndNewlines).count
        > TranslationWritingStyle.maxInstructionCharacters
  }

  /// 「@ 文脈や訳し方を追加」の候補（macOS の翻訳ウィンドウの入力画面と同じ9つ, TRN-14）
  public static let situationPresets = [
    "主語は「私」", "主語は「私たち」", "友達とのチャットで", "職場のチャットで", "仕事のメールで",
    "ソフトウェア開発で", "顧客対応で", "先生との会話で", "問い合わせフォームで",
  ]

  /// 文脈を選ぶ・書く（iTRN-09）。空白だけなら外す。上限（TRN-09）を超える文脈は送るときに理由を出す
  public func setSituation(_ text: String?) {
    let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    situation = trimmed.isEmpty ? nil : trimmed
  }

  /// 入力欄の最後に打った「@」を取り除く。取り除いたら `true`（文脈の候補を開く合図にする, iTRN-09）
  public func consumeTrailingAtSign() -> Bool {
    guard phase == .input, let last = input.last, last == "@" || last == "＠" else { return false }
    input.removeLast()
    return true
  }

  /// 何かを送っている途中か
  public var isSending: Bool {
    phase == .translating || backTranslation?.isRunning == true
      || followUps.contains(where: \.isRunning) || isAdjusting
      || conversationReply?.isRunning == true
  }

  /// 言い直している途中か
  public var isAdjusting: Bool {
    adjustment != nil && adjustment?.problem == nil
  }

  /// 言い直し・戻し訳・続きの質問を始められるか。全体が届いた訳案があり、ほかに送っていないときだけ。
  /// 添削の結果では使わない（iTRN-10）
  public var canFollowUp: Bool {
    resultKind == .translation && !isHistoryEntry && phase == .finished && !candidates.isEmpty
      && !isSending
  }

  /// 届き終わった訳案（届いている途中の訳案と空の訳案を除く）。コピー・言い直し・質問にはこれだけを使う
  public var completedCandidates: [TranslationCandidate] {
    Self.completed(candidates, inProgress: inProgressTone)
  }

  /// 選んでいる訳案。選んでいなければ最初の訳案
  public var selectedCandidate: TranslationCandidate? {
    candidates.first { $0.tone == selectedTone } ?? completedCandidates.first ?? candidates.first
  }

  /// 「もう一度送る」を出すか（送り直すと結果が変わりうる理由のときだけ）
  public var canRetry: Bool {
    guard source != nil, case .problem(let problem) = phase else { return false }
    return [.failed, .budgetExceeded, .stopped].contains(problem)
  }

  /// 「入力に戻る」を出すか（原文・文脈が長すぎて送らなかったとき。文を残して直せるようにする）。
  /// 画像を翻訳で送れなかったときも、読み取った文字を入力欄に残して戻れる（iTRN-11）
  public var canEditInput: Bool {
    guard case .problem(let problem) = phase else { return false }
    return problem == .sourceTooLong || problem == .situationTooLong || resultKind == .image
  }

  /// 続きの質問を送れるか
  public var canAsk: Bool {
    canFollowUp && !question.allSatisfy(\.isWhitespace)
  }

  // MARK: - 訳す

  /// 入力欄の文を訳す（iTRN-01）。空白だけなら何もしない
  public func translate() {
    begin(.translation)
  }

  /// 入力欄の文を、訳さずに同じ言語のまま直す（iTRN-10）。空白だけなら何もしない
  public func proofread() {
    guard canProofread else { return }
    begin(.proofread)
  }

  /// 入力欄のやり取りを会話として、話し手ごとに訳す（iTRN-13）。空白だけ・リンクだけなら何もしない
  public func translateConversation() {
    // リンクは会話として訳さない
    guard !Self.isLink(input) else {
      inputProblem = .linkAsConversation
      return
    }
    begin(.conversation)
  }

  private func begin(_ kind: ResultKind) {
    let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
    guard phase == .input, !text.isEmpty else { return }
    // 独自の指示が上限を超えていれば、選んだ文体に黙って替えずに送らない（添削は文体を使わないため送る）
    if kind == .translation || kind == .conversation, isCustomInstructionTooLong { return }
    inputProblem = nil
    // 読み取りの途中で送ったときは、その読み取りの結果を使わずに表示を戻す
    imageReadNumber += 1
    imageReadState = .idle
    let detected = detector.detect(text)
    resultKind = kind
    // 文体は打った文を訳すときと、会話の返信を訳すときだけ添える（添削・画像には添えない, iTRN-12）
    resultWritingStyle = kind == .translation || kind == .conversation ? appliedWritingStyle : nil
    // 履歴に残すのは打った文の翻訳だけ（設定で有効なときだけ, iTRN-14）。画像から読み取った文字を含むときは残さない
    historyRecord =
      if kind == .translation, !inputHasImageText, let history, history.isEnabled {
        HistoryRecord(id: UUID(), createdAt: Date(), generation: history.currentGeneration())
      } else {
        nil
      }
    source = text
    sourceLanguage = if case .language(let language) = detected { language } else { nil }
    // 入力の画面で選んだ訳す先はそのまま使う（原文がその言語なら、送らずに別の言語を選ぶよう案内する）
    if !targetChosenForInput {
      target = Self.initialTarget(for: detected, preferences: sender.preferences())
    }
    send()
  }

  /// 訳す先を選び直す。選んだ言語は次の初期値にし、原文があれば同じ原文で訳し直す
  public func chooseTarget(_ language: TextLanguage) {
    // 今と同じ言語を選び直しても、届いた訳案があれば送り直さない
    if language == target, phase == .finished || phase == .translating { return }
    // 履歴から開いた訳案は送らずに出すだけのため、訳し直さない
    guard !isHistoryEntry else { return }
    sender.updatePreferences { $0.lastTarget = language.rawValue }
    defaultTarget = language
    target = language
    guard source != nil else {
      targetChosenForInput = true
      return
    }
    // 添削は訳す先を使わないため、送り直さない（次に訳すときの訳す先だけを変える）
    // 会話・画像は、選び直した訳す先で送り直す
    guard resultKind != .proofread else { return }
    send()
  }

  /// 失敗した・止めた翻訳を、同じ原文・同じ訳す先でもう一度送る（利用者の操作だけで送り直す）
  public func retry() {
    guard canRetry else { return }
    send()
  }

  /// 原文を入力欄に残したまま、入力に戻る（長すぎた文を直す）
  public func editInput() {
    guard canEditInput, let source else { return }
    input = source
    self.source = nil
    sourceLanguage = nil
    clearResult()
    phase = .input
  }

  /// 送っているものを止める。翻訳を止めたときは、届き終わった訳案を見せるだけにして「中断しました」にする
  /// （検証を通っていない訳案をコピー・言い直し・質問に使わない。「もう一度送る」で送り直せる）
  public func stop() {
    guard isSending else { return }
    task?.cancel()
    task = nil
    generation += 1
    if phase == .translating {
      // 書きかけの訳案は届き終わった訳案として残さない
      candidates = completedCandidates
      inProgressTone = nil
      if !candidates.contains(where: { $0.tone == selectedTone }) {
        selectedTone = candidates.first?.tone
      }
      phase = .problem(.stopped)
    }
    if isAdjusting { adjustment = nil }
    if backTranslation?.isRunning == true { backTranslation = nil }
    if conversationReply?.isRunning == true {
      conversationReply?.isRunning = false
      conversationReply?.problem = .stopped
      // 確かめていない書きかけの訳は出さない
      conversationReply?.text = ""
    }
    followUps = followUps.map {
      var followUp = $0
      if followUp.isRunning {
        followUp.isRunning = false
        followUp.problem = .stopped
      }
      return followUp
    }
  }

  /// 「あたらしく翻訳」。送っているものを止め、空の入力欄に戻す
  public func startNew() {
    let returningFromHistory = isHistoryEntry
    let draft = draftBeforeHistory
    draftBeforeHistory = nil
    task?.cancel()
    task = nil
    generation += 1
    input = ""
    question = ""
    situation = nil
    targetChosenForInput = false
    resultKind = .translation
    phase = .input
    source = nil
    sourceLanguage = nil
    resultWritingStyle = nil
    // この翻訳だけの独自の指示は、次の翻訳に持ち越さない
    customInstruction = ""
    isCustomInstructionOpen = false
    inputProblem = nil
    isHistoryEntry = false
    historyRecord = nil
    replyDraft = ""
    isConversationComposing = false
    imageReadNumber += 1
    imageReadState = .idle
    clearResult()
    guard returningFromHistory else { return }
    // 履歴の訳す先を残さず、送るときに決まる訳す先を出す
    let preferences = sender.preferences()
    target = TextLanguage(rawValue: preferences.lastTarget ?? preferences.defaultTarget)
    if let draft {
      input = draft.input
      inputHasImageText = draft.hasImageText
      situation = draft.situation
      customInstruction = draft.customInstruction
      isCustomInstructionOpen = draft.isCustomInstructionOpen
      isConversationComposing = draft.isConversationComposing
      if let chosenTarget = draft.chosenTarget {
        target = chosenTarget
        targetChosenForInput = true
      }
    }
  }

  private func clearResult() {
    candidates = []
    inProgressTone = nil
    note = nil
    selectedTone = nil
    keyPhrases = []
    readings = [:]
    adjustment = nil
    backTranslation = nil
    followUps = []
    copiedTone = nil
    conversationReply = nil
  }

  /// 原文を `target` へ訳す。前の結果と続きの質問は消す（原文か訳す先が変わったため）
  private func send() {
    guard let source else { return }
    task?.cancel()
    generation += 1
    let number = generation
    clearResult()
    keyPhrasesExpanded = sender.preferences().keyPhrasesExpanded
    phase = .translating
    let target = target
    let sourceLanguage = sourceLanguage
    let kind = resultKind
    let situation = situation
    let writingStyle = Self.writingStyle(resultWritingStyle, kind: kind, target: target)
    task = Task { [weak self] in
      guard let self else { return }
      let preferences = sender.preferences()
      let request = Self.request(
        kind, source: source, sourceLanguage: sourceLanguage, target: target,
        situation: situation, writingStyle: writingStyle,
        dictionaryTerms: await dictionaryTerms(), preferences: preferences)
      guard number == generation else { return }
      if let issue = request.issue {
        phase = .problem(TranslationScreenProblem(.request(issue)))
        return
      }
      let start = await sender.translate(request)
      guard number == generation else { return }
      switch start {
      case .unavailable(let reason):
        phase = .problem(TranslationScreenProblem(reason))
      case .started(let events):
        for await event in events {
          guard number == generation else { return }
          receive(event, readingChoice: preferences.reading)
        }
        guard number == generation, phase == .translating else { return }
        // 終わりの知らせがないまま閉じた
        inProgressTone = nil
        phase = .problem(.failed)
      }
    }
  }

  private func receive(_ event: TranslationEvent, readingChoice: TranslationReadingChoice) {
    switch event {
    case .partial(let draft):
      candidates = draft.candidates
      inProgressTone = draft.inProgress
      note = draft.note
      if selectedTone == nil { selectedTone = completedCandidates.first?.tone }
    case .finished(let result):
      candidates = result.candidates
      inProgressTone = nil
      note = result.note
      keyPhrases = result.keyPhrases
      readings = Self.readings(result.readings, choice: readingChoice)
      if selectedCandidate == nil || selectedTone == nil {
        selectedTone = candidates.first?.tone
      }
      phase = .finished
      saveHistory()
    case .failed(let failure):
      inProgressTone = nil
      phase = .problem(TranslationScreenProblem(failure))
    }
  }

  // MARK: - 訳案

  /// 最初の送信（訳す・添削する・会話・画像）の依頼を作る。添削・会話・画像は自然の1案だけを求め、
  /// キーフレーズ・ヨミガナは求めない
  static func request(
    _ kind: ResultKind, source: String, sourceLanguage: TextLanguage?, target: TextLanguage,
    situation: String?, writingStyle: String? = nil, dictionaryTerms: [String],
    preferences: TranslationPreferences
  ) -> TranslationRequest {
    // 文脈はリンクには使わない（iTRN-09）
    let situation = isLink(source) ? nil : situation
    return switch kind {
    case .translation:
      TranslationRequest(
        source: source, sourceLanguage: sourceLanguage, targetLanguage: target,
        tones: tones(preferences), dictionaryTerms: dictionaryTerms, situation: situation,
        includesKeyPhrases: preferences.showsKeyPhrases,
        translationStyle: style(preferences.style),
        includesReadings: preferences.reading != .hidden, writingStyle: writingStyle)
    case .proofread:
      // 添削は同じ言語のまま直す（macOS と同じく、判定できた原文の言語を言語の名前として送る）
      TranslationRequest(
        source: source, sourceLanguage: sourceLanguage, targetLanguage: sourceLanguage ?? target,
        tones: [.natural], dictionaryTerms: dictionaryTerms, situation: situation,
        kind: .proofread)
    case .conversation:
      TranslationRequest(
        source: source, sourceLanguage: sourceLanguage, targetLanguage: target,
        tones: [.natural], dictionaryTerms: dictionaryTerms, situation: situation,
        kind: .conversation)
    case .image:
      TranslationRequest(
        source: source, sourceLanguage: sourceLanguage, targetLanguage: target,
        tones: [.natural], dictionaryTerms: dictionaryTerms, situation: situation,
        translationStyle: style(preferences.style))
    }
  }

  /// 送る文体の指示。打った文を訳す・言い直す・会話の返信を訳すときだけ添え、日本語のときだけ使う文体は訳す先が日本語のときだけ
  static func writingStyle(
    _ style: TranslationAppliedWritingStyle?, kind: ResultKind, target: TextLanguage
  ) -> String? {
    guard let style, kind == .translation || kind == .conversation else { return nil }
    if style.japaneseOnly,
      !TranslationLanguageCheck.isAlreadyInTarget(.language(.japanese), target: target)
    {
      return nil
    }
    return style.instruction
  }

  /// 選んでいる訳案をコピーする
  public func copySelected() {
    guard let candidate = selectedCandidate, phase == .finished else { return }
    copy(candidate.text)
    copiedTone = candidate.tone
  }

  /// 解説・続きの質問の回答を、表示の形ではなく元の文のままクリップボードへ入れる（iTRN-03）。届き終わったものだけ
  public func copyNote() {
    guard phase == .finished, let note, !note.isEmpty else { return }
    copy(note)
  }

  /// 続きの質問の回答を、元の文のままクリップボードへ入れる。答え終わったものだけ
  public func copyAnswer(of id: Int) {
    guard let followUp = followUps.first(where: { $0.id == id }), !followUp.isRunning,
      followUp.problem == nil, !followUp.answer.isEmpty
    else { return }
    copy(followUp.answer)
  }

  /// キーフレーズのカードを開閉し、次の翻訳の初期値として覚える（送らない）
  public func toggleKeyPhrases() {
    keyPhrasesExpanded.toggle()
    let expanded = keyPhrasesExpanded
    sender.updatePreferences { $0.keyPhrasesExpanded = expanded }
  }

  /// チップで訳案を言い直す（TRN-06）。届き終わると訳案を置き換える。失敗しても前の訳案は残す
  public func adjust(_ chip: TranslationAdjustment) {
    guard canFollowUp, let source else { return }
    generation += 1
    let number = generation
    adjustment = Adjustment(adjustment: chip)
    backTranslation = nil
    let previous = candidates
    let target = target
    let sourceLanguage = sourceLanguage
    let situation = Self.isLink(source) ? nil : situation
    let writingStyle = Self.writingStyle(resultWritingStyle, kind: .translation, target: target)
    task = Task { [weak self] in
      guard let self else { return }
      let preferences = sender.preferences()
      let request = TranslationRequest(
        source: source, sourceLanguage: sourceLanguage, targetLanguage: target,
        tones: previous.map(\.tone), dictionaryTerms: await dictionaryTerms(),
        situation: situation, kind: .adjust(previous: previous, adjustment: chip),
        translationStyle: Self.style(preferences.style),
        includesReadings: preferences.reading != .hidden, writingStyle: writingStyle)
      guard number == generation else { return }
      var problem: TranslationScreenProblem = .failed
      switch await sender.translate(request) {
      case .unavailable(let reason):
        problem = TranslationScreenProblem(reason)
      case .started(let events):
        for await event in events {
          guard number == generation else { return }
          switch event {
          case .partial: continue
          case .finished(let result):
            candidates = result.candidates
            note = result.note
            readings = Self.readings(result.readings, choice: preferences.reading)
            copiedTone = nil
            if selectedCandidate == nil { selectedTone = candidates.first?.tone }
            adjustment = nil
            saveHistory()
            return
          case .failed(let failure):
            problem = TranslationScreenProblem(failure)
          }
        }
      }
      guard number == generation else { return }
      adjustment?.problem = problem
    }
  }

  /// 選んでいる訳案を原文の言語へ戻して確かめる（TRN-06）
  public func backTranslate() {
    guard canFollowUp, let candidate = selectedCandidate, let source else { return }
    generation += 1
    let number = generation
    adjustment = nil
    backTranslation = BackTranslation(tone: candidate.tone, text: "", isRunning: true)
    let target = target
    let sourceLanguage = sourceLanguage
    task = Task { [weak self] in
      guard let self else { return }
      let request = TranslationRequest(
        source: source, sourceLanguage: sourceLanguage, targetLanguage: target,
        dictionaryTerms: await dictionaryTerms(), kind: .backTranslate(candidate))
      guard number == generation else { return }
      var problem: TranslationScreenProblem = .failed
      switch await sender.translate(request) {
      case .unavailable(let reason):
        problem = TranslationScreenProblem(reason)
      case .started(let events):
        for await event in events {
          guard number == generation else { return }
          switch event {
          case .partial(let draft):
            backTranslation?.text = draft.backTranslation ?? ""
          case .finished(let result):
            let text = result.backTranslation ?? ""
            // 空の戻し訳は届かなかったものとして扱う（macOS と同じ）
            guard !text.allSatisfy(\.isWhitespace) else {
              problem = .failed
              break
            }
            backTranslation?.text = text
            backTranslation?.isRunning = false
            return
          case .failed(let failure):
            problem = TranslationScreenProblem(failure)
          }
        }
      }
      guard number == generation else { return }
      backTranslation?.isRunning = false
      backTranslation?.problem = problem
    }
  }

  // MARK: - 続きの質問（TRN-17）

  /// 入力欄の質問を送る。回答は届いた順に出す
  public func ask() {
    guard ask(question) else { return }
    question = ""
  }

  /// 決まった文（質問の候補）を質問として送る。入力欄の打ちかけの文は残す。送ったら `true`
  @discardableResult
  public func ask(_ question: String) -> Bool {
    let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
    guard canFollowUp, !text.isEmpty, let source else { return false }
    generation += 1
    let number = generation
    let history = followUps.filter { !$0.isRunning && $0.problem == nil && !$0.answer.isEmpty }
      .map { TranslationFollowUpExchange(question: $0.question, answer: $0.answer) }
    let request = TranslationFollowUpRequest(
      source: source, sourceLanguage: sourceLanguage, targetLanguage: target,
      candidates: candidates, note: note, history: history, question: text)
    // 文字数・往復数の上限は、予算の確認より前に画面で確かめる（送らずに理由を出す）
    let issue = request.issue
    nextFollowUpID += 1
    let id = nextFollowUpID
    if let issue {
      followUps.append(
        FollowUp(
          id: id, question: text, answer: "", isRunning: false,
          problem: TranslationScreenProblem(.request(issue))))
      return true
    }
    followUps.append(FollowUp(id: id, question: text, answer: "", isRunning: true))
    task = Task { [weak self] in
      guard let self else { return }
      var problem: TranslationScreenProblem = .failed
      switch await sender.askFollowUp(request) {
      case .unavailable(let reason):
        problem = TranslationScreenProblem(reason)
      case .started(let events):
        for await event in events {
          guard number == generation else { return }
          switch event {
          case .partial(let answer):
            updateFollowUp(id) { $0.answer = answer }
          case .finished(let answer):
            updateFollowUp(id) {
              $0.answer = answer.text
              $0.isRunning = false
            }
            saveHistory()
            return
          case .failed(let failure):
            problem = TranslationScreenProblem(failure)
          }
        }
      }
      guard number == generation else { return }
      updateFollowUp(id) {
        $0.isRunning = false
        $0.problem = problem
      }
    }
    return true
  }

  private func updateFollowUp(_ id: Int, _ change: (inout FollowUp) -> Void) {
    guard let index = followUps.firstIndex(where: { $0.id == id }) else { return }
    change(&followUps[index])
  }

  // MARK: - 履歴（iTRN-14）

  /// いまの翻訳を履歴に保存する（同じ件を置き換える）。保存できなくても翻訳は続ける
  private func saveHistory() {
    guard let history, let record = historyRecord, let source, resultKind == .translation
    else { return }
    let entry = TranslationHistoryEntry(
      id: record.id, createdAt: record.createdAt, source: source,
      sourceLanguage: sourceLanguage?.rawValue, target: target.rawValue,
      candidates: completedCandidates.map { .init(tone: $0.tone.rawValue, text: $0.text) },
      note: note, keyPhrases: keyPhrases.map(\.historyEntry),
      followUps: followUps.filter { !$0.isRunning && $0.problem == nil }
        .map { .init(question: $0.question, answer: $0.answer) })
    let previous = historyTask
    // 前の保存を待ってから保存する（古い内容で新しい内容を上書きしない）
    historyTask = Task {
      await previous?.value
      await history.record(entry, generation: record.generation)
    }
  }

  /// 履歴の一覧を読み直す
  public func loadHistory() async {
    // 訳し終えた直後でも今の件が出るよう、積んである保存を待ってから読む
    await historyTask?.value
    let changeCount = historyChangeCount
    let loaded = await history?.entries() ?? []
    guard changeCount == historyChangeCount else { return }
    historyEntries = loaded
  }

  /// 履歴を1件消す
  public func removeHistory(_ id: UUID) async {
    historyChangeCount += 1
    historyEntries.removeAll { $0.id == id }
    // 今出している件を消したら、この後の言い直し・質問でも、積んである保存でも書き戻さない
    if historyRecord?.id == id { historyRecord = nil }
    await historyTask?.value
    await history?.remove(id)
  }

  /// 履歴をすべて消す（設定の「履歴をすべて削除」）。消せたかを返す（消せなければ履歴は残っている）
  public func removeAllHistory() async -> Bool {
    historyChangeCount += 1
    historyEntries = []
    return await history?.removeAll() ?? true
  }

  /// 履歴から開く。送らずに保存した訳案・解説・キーフレーズ・続きの質問を出す（コピーだけ使える）
  public func openHistory(_ entry: TranslationHistoryEntry) {
    let candidates = entry.candidates.compactMap { candidate in
      TranslationTone(rawValue: candidate.tone).map {
        TranslationCandidate(tone: $0, text: candidate.text)
      }
    }
    guard !candidates.isEmpty else { return }
    // 入力の途中なら、打った文を「あたらしく翻訳」で戻せるように取っておく
    let draft =
      phase == .input
      ? InputDraft(
        input: input, situation: situation, customInstruction: customInstruction,
        isCustomInstructionOpen: isCustomInstructionOpen,
        isConversationComposing: isConversationComposing,
        chosenTarget: targetChosenForInput ? target : nil, hasImageText: inputHasImageText)
      : draftBeforeHistory
    startNew()
    draftBeforeHistory = draft
    isHistoryEntry = true
    resultKind = .translation
    source = entry.source
    sourceLanguage = entry.sourceLanguage.map(TextLanguage.init(rawValue:))
    target = TextLanguage(rawValue: entry.target)
    self.candidates = candidates
    selectedTone = candidates.first?.tone
    note = entry.note
    keyPhrases = entry.keyPhrases.compactMap(TranslationKeyPhrase.init(history:))
    followUps = entry.followUps.map { followUp in
      nextFollowUpID += 1
      return FollowUp(
        id: nextFollowUpID, question: followUp.question, answer: followUp.answer, isRunning: false)
    }
    phase = .finished
  }

  // MARK: - 共有から翻訳（iTRN-15）

  /// 共有拡張から受け取ったものを入力欄に入れる。画像は端末の中で文字を読み取ってから入れる。
  /// 自動では送らず、利用者が「翻訳する」を押したときだけ訳す。送っている途中・出している結果は止めて入力に戻す。
  /// 打ちかけの文（履歴を開く前のものも）は消さずに、その後ろに足す
  public func receiveShared(_ handoff: TranslationShareHandoff) async {
    switch handoff {
    case .text(let text):
      let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { return }
      prepareInputForShared()
      appendToInput(trimmed)
      sharedArrival += 1
    case .image(let data):
      guard !data.isEmpty else { return }
      prepareInputForShared()
      sharedArrival += 1
      await readImage(data, sendsAfterReading: false)
    }
  }

  private func prepareInputForShared() {
    // 長すぎて送れなかった文など、入力に戻って直せるものは残す
    if canEditInput { editInput() }
    if phase != .input { startNew() }
    // 打ちかけの文がなければ、前に選んだ文脈・独自の指示を受け取った文に添えない
    if input.allSatisfy(\.isWhitespace), !isConversationComposing { startNew() }
  }

  /// 打ちかけの文があれば、改行してその後ろに足す
  private func appendToInput(_ text: String) {
    guard !input.allSatisfy(\.isWhitespace) else {
      input = text
      return
    }
    input += (input.hasSuffix("\n") ? "" : "\n") + text
  }

  // MARK: - 設定（iTRN-16）

  /// 訳す先の既定を選ぶ（入力画面で選び直した言語と同じ値）。`nil` なら原文の言語から決める。
  /// 入力の画面なら、いまの訳す先も変える
  public func setDefaultTarget(_ language: TextLanguage?) {
    sender.updatePreferences { $0.lastTarget = language?.rawValue }
    defaultTarget = language
    guard source == nil else { return }
    target = language ?? TextLanguage(rawValue: sender.preferences().defaultTarget)
    // 入力の画面で前に選んだ訳す先より、いま選んだ既定を使う
    targetChosenForInput = false
  }

  /// キーフレーズを出すか（TRN-15）。次の翻訳から使う
  public func setShowsKeyPhrases(_ shows: Bool) {
    showsKeyPhrases = shows
    sender.updatePreferences { $0.showsKeyPhrases = shows }
  }

  /// 翻訳の履歴を残すか。オフにしても残っている履歴は自動では消さない（iTRN-14）
  public func setHistoryEnabled(_ enabled: Bool) {
    historyEnabled = enabled
    sender.updatePreferences { $0.historyEnabled = enabled }
    if !enabled {
      historyChangeCount += 1
      historyRecord = nil
      historyEntries = []
    }
  }

  /// 履歴の保持期間
  public func setHistoryRetention(_ retention: AskHistoryRetention) {
    historyRetention = retention
    sender.updatePreferences { $0.historyRetention = retention }
  }

  // MARK: - 会話の返信（iTRN-13）

  /// 「自分の返信も訳す」を送れるか。会話の訳が届き終わり、ほかに送っていないときだけ
  public var canReply: Bool {
    resultKind == .conversation && phase == .finished && !isSending
      && !replyDraft.allSatisfy(\.isWhitespace)
  }

  /// 書いた返信を、会話を言い回しの参考として添えて、会話の相手の言語に訳す（返信1回につき1回送る）
  public func replyToConversation() {
    let draft = replyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
    guard canReply, let source else { return }
    generation += 1
    let number = generation
    // 相手の言語は会話の言語。判定できなければ、日本語を選んだときの訳す先にする（macOS と同じ）
    let target =
      sourceLanguage ?? TextLanguage(rawValue: sender.preferences().targetForJapanese)
    conversationReply = ConversationReply(target: target, text: "", isRunning: true)
    let writingStyle = Self.writingStyle(resultWritingStyle, kind: .conversation, target: target)
    task = Task { [weak self] in
      guard let self else { return }
      let request = TranslationRequest(
        source: draft, sourceLanguage: detectedLanguage(draft), targetLanguage: target,
        tones: [.natural], dictionaryTerms: await dictionaryTerms(), situation: situation,
        kind: .conversationReply(conversation: source), writingStyle: writingStyle)
      guard number == generation else { return }
      var problem: TranslationScreenProblem = .failed
      if let issue = request.issue {
        problem = TranslationScreenProblem(.request(issue))
      } else {
        switch await sender.translate(request) {
        case .unavailable(let reason):
          problem = TranslationScreenProblem(reason)
        case .started(let events):
          for await event in events {
            guard number == generation else { return }
            switch event {
            case .partial(let draft):
              conversationReply?.text = draft.candidates.first?.text ?? ""
            case .finished(let result):
              let text = result.candidates.first?.text ?? ""
              guard !text.allSatisfy(\.isWhitespace) else { break }
              conversationReply?.text = text
              conversationReply?.isRunning = false
              return
            case .failed(let failure):
              problem = TranslationScreenProblem(failure)
            }
          }
        }
      }
      guard number == generation else { return }
      conversationReply?.text = ""
      conversationReply?.isRunning = false
      conversationReply?.problem = problem
    }
  }

  /// 返信の訳をコピーする。届き終わっていなければ何もしない
  public func copyConversationReply() {
    guard let reply = conversationReply, !reply.isRunning, reply.problem == nil, !reply.text.isEmpty
    else { return }
    copy(reply.text)
    conversationReply?.isCopied = true
  }

  private func detectedLanguage(_ text: String) -> TextLanguage? {
    if case .language(let language) = detector.detect(text) { language } else { nil }
  }

  // MARK: - 画像を翻訳（iTRN-11）

  /// 画像を翻訳を使えるか（読み取りの口があるときだけ）
  public var canReadImages: Bool { imageReader != nil }

  /// 画像の中の文字を端末の中で読み取り、読み取った文を訳す。画像そのものは送らない。
  /// 読み取った文字は入力欄にも入れ、送れなかったときは入力に戻って直せるようにする
  public func translateImage(_ data: Data) async {
    await readImage(data, sendsAfterReading: true)
  }

  /// 画像の文字を端末の中で読み取り、入力欄に入れる。`sendsAfterReading` なら続けて訳す。
  /// 共有から受け取った画像（iTRN-15）は入れるだけで送らない
  private func readImage(_ data: Data, sendsAfterReading: Bool) async {
    guard let imageReader, phase == .input else { return }
    imageReadNumber += 1
    let number = imageReadNumber
    guard data.count <= TranslationImageReadState.maxBytes else {
      imageReadState = .problem(.tooLarge)
      return
    }
    imageReadState = .reading
    let lines: [String]
    do {
      lines = try await imageReader.readLines(in: data)
    } catch {
      guard number == imageReadNumber else { return }
      imageReadState = .problem(.unreadable)
      return
    }
    guard number == imageReadNumber, phase == .input else { return }
    let text = lines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
      .joined(separator: "\n")
    guard !text.isEmpty else {
      imageReadState = .problem(.noText)
      return
    }
    imageReadState = .idle
    // 打ちかけの文・会話の入力があるときは後ろに足すだけにして、確かめてから送れるようにする（macOS と同じ）
    let hasDraft = !input.allSatisfy(\.isWhitespace) || isConversationComposing
    appendToInput(text)
    inputHasImageText = true
    if sendsAfterReading, !hasDraft { begin(.image) }
  }

  /// 画像を翻訳の結果を、読み取った文と訳の組にする。訳は行の対応を保つとは限らないため、
  /// 行の数で推し量らずに全体を1組にする
  public var imagePairs: [(source: String, translation: String)] {
    guard resultKind == .image, let source, let translation = completedCandidates.first?.text
    else { return [] }
    return [(source, translation)]
  }

  /// 画像を翻訳の訳をすべてコピーする
  public func copyAllImageTranslation() {
    copySelected()
  }

  /// 「別の画像」。今の結果を消して入力に戻る（画像を選び直す）
  public func chooseAnotherImage() {
    startNew()
  }

  // MARK: - 文体を調整（iTRN-12）

  /// 打った文を訳すときに添える文体。「文体を調整」がオフなら `nil`。独自の指示を書いていれば、選んだ文体より優先する
  public var appliedWritingStyle: TranslationAppliedWritingStyle? {
    guard writingStyles.isEnabled else { return nil }
    let instruction = customInstruction.trimmingCharacters(in: .whitespacesAndNewlines)
    if isCustomInstructionOpen, !instruction.isEmpty,
      instruction.count <= TranslationWritingStyle.maxInstructionCharacters
    {
      return TranslationAppliedWritingStyle(name: "独自の指示", instruction: instruction)
    }
    return writingStyles.selectedStyle.map(TranslationAppliedWritingStyle.init)
  }

  /// 文体を調整のオン・オフ
  public func setWritingStylesEnabled(_ enabled: Bool) {
    updateWritingStyles { $0.isEnabled = enabled }
  }

  /// 文体を選ぶ。選んでいる文体をもう一度押すと外す
  public func selectWritingStyle(_ id: String) {
    updateWritingStyles { $0.selectedID = $0.selectedID == id ? nil : id }
    isCustomInstructionOpen = false
  }

  /// 独自の指示を、また使えるように独自のスタイルとして保存する。保存できたら `true`
  @discardableResult
  public func saveCustomInstruction() -> Bool {
    let instruction = customInstruction.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !instruction.isEmpty else { return false }
    let style = TranslationWritingStyle(
      name: Self.styleName(from: instruction), instruction: instruction, color: .green)
    var settings = writingStyles
    guard settings.save(style) else { return false }
    settings.selectedID = style.id
    updateWritingStyles { $0 = settings }
    customInstruction = ""
    isCustomInstructionOpen = false
    return true
  }

  /// 独自のスタイルを追加・編集する（「文体を管理」）。保存できたら `true`
  @discardableResult
  public func saveWritingStyle(_ style: TranslationWritingStyle) -> Bool {
    var settings = writingStyles
    guard settings.save(style) else { return false }
    updateWritingStyles { $0 = settings }
    return true
  }

  /// 独自のスタイルを複製する（名前に「のコピー」を付ける）。複製できたら `true`
  @discardableResult
  public func duplicateWritingStyle(_ id: String) -> Bool {
    guard let original = writingStyles.allStyles.first(where: { $0.id == id }) else { return false }
    let suffix = "のコピー"
    let limit = TranslationWritingStyle.maxNameCharacters - suffix.count
    let copy = TranslationWritingStyle(
      name: String(original.name.prefix(limit)) + suffix, instruction: original.instruction,
      japaneseOnly: original.japaneseOnly, color: original.color)
    return saveWritingStyle(copy)
  }

  /// 独自のスタイルを消す
  public func deleteWritingStyle(_ id: String) {
    updateWritingStyles { $0.delete(id: id) }
  }

  /// 文体を非表示にする・非表示を解除する
  public func setWritingStyleHidden(_ hidden: Bool, id: String) {
    updateWritingStyles { $0.setHidden(hidden, id: id) }
  }

  private func updateWritingStyles(_ change: (inout TranslationWritingStyleSettings) -> Void) {
    var settings = writingStyles
    change(&settings)
    writingStyles = settings
    sender.updatePreferences { $0.writingStyles = settings }
  }

  /// 指示の先頭から、文体の名前を作る（1行目の先頭から、名前の上限まで。macOS と同じ）
  static func styleName(from instruction: String) -> String {
    let firstLine =
      instruction.split(whereSeparator: \.isNewline).first.map(String.init) ?? instruction
    let limit = TranslationWritingStyle.maxNameCharacters
    return firstLine.count > limit ? String(firstLine.prefix(limit - 1)) + "…" : firstLine
  }

  // MARK: - 調整（TRN-16）

  /// AI モデルを選ぶ。次の送信から使い、いま出ている訳案は言い直さない
  public func setModelTier(_ tier: TranslationModelTier) {
    modelTier = tier
    sender.updatePreferences { $0.modelTier = tier }
  }

  /// 翻訳スタイルを選ぶ。次の送信から使う
  public func setStyle(_ choice: TranslationStyleChoice) {
    style = choice
    sender.updatePreferences { $0.style = choice }
  }

  /// ヨミガナを選ぶ。次の送信から使う
  public func setReading(_ choice: TranslationReadingChoice) {
    reading = choice
    sender.updatePreferences { $0.reading = choice }
  }

  /// テストで、送っている途中の処理と履歴の保存が終わるまで待つ
  func waitForSending() async {
    await task?.value
    await historyTask?.value
  }

  // MARK: - 決め方

  /// 訳す先の初期値（macOS の翻訳と同じ）。直前に選んだ言語があればそれを使う。原文がその言語なら、原文の言語で決める
  /// （日本語なら「日本語を選んだときの訳す先」、ほかは「訳す先の既定」）
  static func initialTarget(
    for source: DetectedLanguage, preferences: TranslationPreferences
  ) -> TextLanguage {
    if let last = preferences.lastTarget.map(TextLanguage.init(rawValue:)),
      !TranslationLanguageCheck.isAlreadyInTarget(source, target: last)
    {
      return last
    }
    return TranslationLanguageCheck.isAlreadyInTarget(source, target: .japanese)
      ? TextLanguage(rawValue: preferences.targetForJapanese)
      : TextLanguage(rawValue: preferences.defaultTarget)
  }

  static func completed(
    _ candidates: [TranslationCandidate], inProgress: TranslationTone?
  ) -> [TranslationCandidate] {
    candidates.filter { $0.tone != inProgress && !$0.text.allSatisfy(\.isWhitespace) }
  }

  static func tones(_ preferences: TranslationPreferences) -> [TranslationTone] {
    TranslationPreferences.normalizedTones(preferences.tones)
      .compactMap(TranslationTone.init(rawValue:))
  }

  static func style(_ choice: TranslationStyleChoice) -> TranslationStyle {
    switch choice {
    case .literal: .literal
    case .natural: .natural
    }
  }

  /// ヨミガナを表示する表記にする（カタカナはひらがなで求めて端末の中で直す）
  static func readings(
    _ readings: [TranslationTone: String], choice: TranslationReadingChoice
  ) -> [TranslationTone: String] {
    switch choice {
    case .hidden: [:]
    case .hiragana: readings
    case .katakana:
      readings.mapValues { $0.applyingTransform(.hiraganaToKatakana, reverse: false) ?? $0 }
    }
  }
}

// 戻し訳・やり取りも本文を持つため、文字数だけを出す（TRN-11）
extension TranslationScreenModel.BackTranslation: CustomStringConvertible, CustomReflectable {
  public var description: String {
    "BackTranslation(tone: \(tone), textLength: \(text.count), isRunning: \(isRunning))"
  }

  public var customMirror: Mirror {
    Mirror(
      self,
      children: [
        "tone": tone, "textLength": text.count, "isRunning": isRunning,
        "problem": problem as Any,
      ],
      displayStyle: .struct)
  }
}

extension TranslationScreenModel.ConversationReply: CustomStringConvertible, CustomReflectable {
  public var description: String {
    "ConversationReply(target: \(target.rawValue), textLength: \(text.count), isRunning: \(isRunning))"
  }

  public var customMirror: Mirror {
    Mirror(
      self,
      children: [
        "target": target.rawValue, "textLength": text.count, "isRunning": isRunning,
        "problem": problem as Any,
      ],
      displayStyle: .struct)
  }
}

extension TranslationScreenModel.FollowUp: CustomStringConvertible, CustomReflectable {
  public var description: String {
    "FollowUp(id: \(id), questionLength: \(question.count), answerLength: \(answer.count), isRunning: \(isRunning))"
  }

  public var customMirror: Mirror {
    Mirror(
      self,
      children: [
        "id": id, "questionLength": question.count, "answerLength": answer.count,
        "isRunning": isRunning, "problem": problem as Any,
      ],
      displayStyle: .struct)
  }
}

// 原文・訳案・質問をログに出さないよう、文字列表現とリフレクションには段階と件数だけを出す（TRN-11）
extension TranslationScreenModel: CustomStringConvertible, CustomReflectable {
  nonisolated public var description: String { "TranslationScreenModel" }

  nonisolated public var customMirror: Mirror {
    Mirror(self, children: ["description": description])
  }
}
