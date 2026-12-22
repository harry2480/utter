import Foundation
import Testing
import UtterAI
import UtterPersistence
import UtterText

@testable import UtteriOSKit

/// 翻訳タブの状態（iTRN-01・04〜07）。送信は Stub に置き換え、ネットワークに出ない
@MainActor
struct TranslationScreenModelTests {
  private let sender = StubTranslationScreenSender()
  private let copied = CopiedTexts()

  private static let natural = TranslationCandidate(tone: .natural, text: "ありがとう。")
  private static let polite = TranslationCandidate(tone: .polite, text: "ありがとうございます。")
  private static let result = TranslationResult(
    candidates: [natural, polite], note: "お礼の言い方です。", backTranslation: nil, usage: nil)

  private func model(detected: DetectedLanguage = .language(.english)) -> TranslationScreenModel {
    let copied = copied
    return TranslationScreenModel(
      sender: sender, detector: StubLanguageDetector(detected),
      dictionaryTerms: { ["utter"] }, copy: { copied.texts.append($0) })
  }

  private func translated(_ model: TranslationScreenModel) async {
    model.input = "  Thanks.\n"
    model.translate()
    await model.waitForSending()
  }

  // MARK: 訳す

  @Test("iTRN-01・03: 前後の空白を除いて1回だけ送り、辞書語だけを添える（スタイル区分は送らない）")
  func translatesInput() async {
    sender.events = { _ in
      [
        .partial(
          TranslationDraft(
            candidates: [Self.natural], inProgress: .polite, note: nil, backTranslation: nil)),
        .finished(Self.result),
      ]
    }
    let model = model()

    await translated(model)

    #expect(sender.requests.count == 1)
    let request = sender.requests.first
    #expect(request?.source == "Thanks.")
    #expect(request?.sourceLanguage == .english)
    #expect(request?.targetLanguage == .japanese)
    #expect(request?.style == nil)
    #expect(request?.dictionaryTerms == ["utter"])
    #expect(model.phase == .finished)
    #expect(model.candidates == [Self.natural, Self.polite])
    #expect(model.selectedTone == .natural)
    #expect(model.note == "お礼の言い方です。")
  }

  // MARK: 入力画面（iTRN-08〜10）

  @Test("iTRN-09: 選んだ文脈を状況として添え、言い直しにも添える。「あたらしく翻訳」で外す")
  func sendsSituation() async {
    sender.events = { _ in [.finished(Self.result)] }
    let model = model()
    model.setSituation("  仕事のメールで ")

    await translated(model)
    model.adjust(.shorter)
    await model.waitForSending()

    #expect(sender.requests.map(\.situation) == ["仕事のメールで", "仕事のメールで"])
    model.startNew()
    #expect(model.situation == nil)
  }

  @Test("iTRN-09: 空白だけの文脈は外す。候補は macOS と同じ9つ")
  func clearsBlankSituation() {
    let model = model()
    model.setSituation("職場のチャットで")
    model.setSituation("   ")

    #expect(model.situation == nil)
    #expect(TranslationScreenModel.situationPresets.count == 9)
  }

  @Test("iTRN-09: 入力欄の最後の @ を取り除いて候補を開く合図にする。@ で終わらなければ何もしない")
  func consumesTrailingAtSign() {
    let model = model()
    model.input = "Hello @"
    #expect(model.consumeTrailingAtSign())
    #expect(model.input == "Hello ")
    #expect(!model.consumeTrailingAtSign())
    model.input = "メール＠"
    #expect(model.consumeTrailingAtSign())
    #expect(model.input == "メール")
  }

  @Test("TRN-09: 文脈が長すぎるときは送らずに理由を出し、入力に戻って直せる")
  func rejectsLongSituation() async {
    let model = model()
    model.setSituation(String(repeating: "あ", count: TranslationLimits.maxSituationCharacters + 1))

    await translated(model)

    #expect(sender.requests.isEmpty)
    #expect(model.phase == .problem(.situationTooLong))
    #expect(model.canEditInput)
  }

  @Test("iTRN-10: 添削は自然の1案と解説だけを求め、キーフレーズ・ヨミガナは求めない。言い直し・質問は出さない")
  func proofreads() async {
    sender.events = { _ in
      [
        .finished(
          TranslationResult(
            candidates: [TranslationCandidate(tone: .natural, text: "Thanks a lot.")],
            note: "語順を直しました。", backTranslation: nil, usage: nil))
      ]
    }
    let model = model()
    model.input = "Thanks lot a."

    model.proofread()
    await model.waitForSending()

    let request = sender.requests.first
    #expect(request?.kind == .proofread)
    #expect(request?.tones == [.natural])
    #expect(request?.includesKeyPhrases == false)
    #expect(request?.includesReadings == false)
    #expect(model.resultKind == .proofread)
    #expect(model.phase == .finished)
    #expect(model.selectedCandidate?.text == "Thanks a lot.")
    #expect(!model.canFollowUp)
    model.copySelected()
    #expect(copied.texts == ["Thanks a lot."])
  }

  @Test("iTRN-10: 添削の結果で訳す先を変えても送り直さない。あたらしく翻訳で訳す種類に戻る")
  func proofreadIgnoresTargetChange() async {
    sender.events = { _ in [.finished(Self.result)] }
    let model = model()
    model.input = "Thanks."
    model.proofread()
    await model.waitForSending()

    model.chooseTarget(.english)
    await model.waitForSending()

    #expect(sender.requests.count == 1)
    model.startNew()
    #expect(model.resultKind == .translation)
  }

  @Test("iTRN-01: 空白だけなら送らない")
  func ignoresBlankInput() async {
    let model = model()
    model.input = "  \n"

    #expect(!model.canTranslate)
    model.translate()
    await model.waitForSending()

    #expect(sender.requests.isEmpty)
    #expect(model.phase == .input)
  }

  @Test("iTRN-02: 送れなかった理由を出す。同意がないときは送り直しを出さない")
  func showsProblemWithoutRetryForConsent() async {
    sender.unavailable = .consentNotGranted
    let model = model()

    await translated(model)
    #expect(model.phase == .problem(.consentNotGranted))
    #expect(!model.canRetry)
    model.retry()
    await model.waitForSending()
    #expect(sender.translateCount == 1)
  }

  @Test("iTRN-02: 訳案を得られなかったときは、押したときだけ送り直す")
  func retriesFailureOnlyOnRequest() async {
    sender.events = { _ in [.failed(.stream(.truncated))] }
    let model = model()

    await translated(model)
    #expect(model.phase == .problem(.failed))
    #expect(model.canRetry)
    #expect(sender.translateCount == 1)

    sender.events = { _ in [.finished(Self.result)] }
    model.retry()
    await model.waitForSending()
    #expect(sender.translateCount == 2)
    #expect(model.phase == .finished)
  }

  @Test("TRN-03: 原文が訳す先の言語なら送らず、別の言語を選ぶと訳す。選んだ言語は次の初期値にする")
  func alreadyInTargetThenChooseTarget() async {
    var preferences = TranslationPreferences()
    preferences.lastTarget = "en"
    preferences.defaultTarget = "en"
    preferences.targetForJapanese = "en"
    sender.storedPreferences = preferences
    let model = model(detected: .language(.english))
    model.input = "Thanks."

    // 原文が英語なので、直前の英語ではなく既定（英語）になり、送らない
    model.translate()
    await model.waitForSending()
    #expect(model.phase == .problem(.alreadyInTarget))
    #expect(sender.translateCount == 0)

    model.chooseTarget(.japanese)
    await model.waitForSending()
    #expect(sender.requests.last?.targetLanguage == .japanese)
    #expect(sender.storedPreferences.lastTarget == "ja")
    #expect(model.phase == .finished)
  }

  @Test("iTRN-01: 中断すると、書きかけの訳案は捨てて届き終わった訳案を見せるだけにし、もう一度送れる")
  func stopDropsCandidateInProgress() async {
    sender.hangs = true
    sender.pending = [
      .partial(
        TranslationDraft(
          candidates: [Self.natural, TranslationCandidate(tone: .polite, text: "ありがと")],
          inProgress: .polite, note: nil, backTranslation: nil))
    ]
    let model = model()
    model.input = "Thanks."
    model.translate()
    await sender.waitUntilSending()
    while model.candidates.count < 2 { await Task.yield() }
    model.selectedTone = .polite

    model.stop()

    // 検証を通っていない訳案は、コピー・言い直し・質問に使わない
    #expect(model.phase == .problem(.stopped))
    #expect(model.candidates == [Self.natural])
    #expect(model.selectedTone == .natural)
    #expect(!model.canFollowUp)
    #expect(model.canRetry)
    model.copySelected()
    #expect(copied.texts.isEmpty)
  }

  @Test("iTRN-01・TRN-03: 入力の画面で選んだ訳す先で訳す。原文がその言語なら送らない")
  func usesTargetChosenOnInput() async {
    var preferences = TranslationPreferences()
    preferences.defaultTarget = "ko"
    sender.storedPreferences = preferences
    let model = model(detected: .language(.english))
    model.chooseTarget(.english)
    #expect(sender.translateCount == 0)
    model.input = "Thanks."

    model.translate()
    await model.waitForSending()

    #expect(model.target == .english)
    #expect(model.phase == .problem(.alreadyInTarget))
    #expect(sender.translateCount == 0)

    // あたらしく翻訳したら、原文から決め直す
    model.startNew()
    model.input = "Thanks."
    model.translate()
    await model.waitForSending()
    #expect(sender.requests.last?.targetLanguage == .korean)
  }

  @Test("iTRN-01: 長すぎる文は送らず、文を残したまま入力に戻って直せる")
  func editsTooLongSource() async {
    let model = model()
    let long = String(repeating: "a", count: TranslationLimits.maxSourceCharacters + 1)
    model.input = long
    model.translate()
    await model.waitForSending()
    #expect(model.phase == .problem(.sourceTooLong))
    #expect(sender.translateCount == 0)
    #expect(!model.canRetry)

    model.editInput()

    #expect(model.phase == .input)
    #expect(model.input == long)
  }

  @Test("iTRN-01: 届き終わった後に同じ言語を選び直しても、送り直さない")
  func sameTargetDoesNotResend() async {
    let model = model()
    await translated(model)

    model.chooseTarget(model.target)
    await model.waitForSending()

    #expect(sender.translateCount == 1)
  }

  @Test("iTRN-01: 中断すると届いた訳案を残し、あたらしく翻訳で入力に戻る")
  func stopAndStartNew() async {
    sender.hangs = true
    let model = model()
    model.input = "Thanks."
    model.translate()
    await sender.waitUntilSending()

    model.stop()
    #expect(model.phase == .problem(.stopped))

    model.startNew()
    #expect(model.phase == .input)
    #expect(model.input.isEmpty)
    #expect(model.candidates.isEmpty)
    #expect(model.source == nil)
  }

  // MARK: 訳案

  @Test("iTRN-01: 選んでいる訳案をコピーする（置き換えない）")
  func copiesSelectedCandidate() async {
    let model = model()
    await translated(model)

    model.selectedTone = .polite
    model.copySelected()

    #expect(copied.texts == ["ありがとうございます。"])
    #expect(model.copiedTone == .polite)
  }

  @Test("iTRN-04 / TRN-15: キーフレーズを求め、カードの開閉を次の初期値として覚える（送らない）")
  func keyPhrasesExpansionIsRemembered() async {
    let model = model()
    #expect(!model.keyPhrasesExpanded)
    await translated(model)
    #expect(sender.requests.first?.includesKeyPhrases == true)

    model.toggleKeyPhrases()

    #expect(model.keyPhrasesExpanded)
    #expect(sender.storedPreferences.keyPhrasesExpanded)
    #expect(sender.translateCount == 1)
  }

  @Test("iTRN-04 / TRN-06: チップで言い直すと訳案を置き換える。失敗しても前の訳案は残す")
  func adjustsCandidates() async {
    let model = model()
    await translated(model)

    let shorter = TranslationCandidate(tone: .natural, text: "どうも。")
    sender.events = { _ in
      [
        .finished(
          TranslationResult(candidates: [shorter], note: nil, backTranslation: nil, usage: nil))
      ]
    }
    model.adjust(.shorter)
    await model.waitForSending()
    guard case .adjust(let previous, let chip)? = sender.requests.last?.kind else {
      Issue.record("言い直しを送らなかった")
      return
    }
    #expect(previous == [Self.natural, Self.polite])
    #expect(chip == .shorter)
    #expect(model.candidates == [shorter])
    #expect(model.adjustment == nil)

    sender.events = { _ in [.failed(.stream(.truncated))] }
    model.adjust(.morePolite)
    await model.waitForSending()
    #expect(model.candidates == [shorter])
    #expect(model.adjustment?.problem == .failed)
  }

  @Test("iTRN-04 / TRN-06: 選んでいる訳案を戻し訳する")
  func backTranslatesSelected() async {
    let model = model()
    await translated(model)
    sender.events = { _ in
      [
        .finished(
          TranslationResult(candidates: [], note: nil, backTranslation: "Thank you.", usage: nil))
      ]
    }

    model.selectedTone = .polite
    model.backTranslate()
    await model.waitForSending()

    guard case .backTranslate(let candidate)? = sender.requests.last?.kind else {
      Issue.record("戻し訳を送らなかった")
      return
    }
    #expect(candidate == Self.polite)
    #expect(sender.requests.last?.dictionaryTerms == ["utter"])
    #expect(model.backTranslation?.text == "Thank you.")
    #expect(model.backTranslation?.isRunning == false)
  }

  @Test("TRN-06: 戻し訳が空なら、届かなかったと出す")
  func emptyBackTranslationFails() async {
    let model = model()
    await translated(model)
    sender.events = { _ in
      [.finished(TranslationResult(candidates: [], note: nil, backTranslation: " ", usage: nil))]
    }

    model.backTranslate()
    await model.waitForSending()

    #expect(model.backTranslation?.problem == .failed)
    #expect(model.backTranslation?.isRunning == false)
  }

  @Test("iTRN-03: 解説と回答は、元の文のままコピーできる")
  func copiesNoteAndAnswer() async {
    let model = model()
    await translated(model)
    model.copyNote()
    #expect(copied.texts.last == "お礼の言い方です。")
    sender.answers = ["**丁寧**な言い方です。"]
    model.question = "ていねいの違いは？"
    model.ask()
    await model.waitForSending()
    let id = try? #require(model.followUps.last?.id)
    model.copyAnswer(of: id ?? -1)
    #expect(copied.texts.last == "**丁寧**な言い方です。")
  }

  @Test("iTRN-06: 質問の候補を送っても、打ちかけの質問は残す")
  func suggestionKeepsTypedQuestion() async {
    let model = model()
    await translated(model)
    sender.answers = ["答え"]
    model.question = "打ちかけ"

    #expect(model.ask("もう少し詳しく解説して"))
    await model.waitForSending()

    #expect(sender.followUpRequests.last?.question == "もう少し詳しく解説して")
    #expect(model.question == "打ちかけ")
  }

  // MARK: 続きの質問

  @Test("iTRN-06: 続きの質問は前のやり取りを添えて送り、訳し直すと消える")
  func asksFollowUpsAndClearsOnRetranslate() async {
    let model = model()
    await translated(model)
    sender.answers = ["丁寧な言い方です。", "目上の人に使います。"]

    model.question = "ていねいの違いは？"
    model.ask()
    await model.waitForSending()
    model.question = "いつ使う？"
    model.ask()
    await model.waitForSending()

    #expect(model.followUps.map(\.answer) == ["丁寧な言い方です。", "目上の人に使います。"])
    #expect(sender.followUpRequests.last?.history.map(\.question) == ["ていねいの違いは？"])
    #expect(model.question.isEmpty)

    model.chooseTarget(.english)
    #expect(model.followUps.isEmpty)
  }

  @Test("iTRN-06: 文字数の上限を超える質問は送らず、理由を出す")
  func tooLongQuestionIsNotSent() async {
    let model = model()
    await translated(model)

    #expect(
      model.ask(String(repeating: "あ", count: TranslationFollowUpLimits.maxQuestionCharacters + 1)))
    await model.waitForSending()

    #expect(sender.followUpRequests.isEmpty)
    #expect(model.followUps.last?.problem == .questionTooLong)
    #expect(model.followUps.last?.isRunning == false)
  }

  @Test("TRN-11: 戻し訳・やり取りの文字列表現とリフレクションに本文を出さない")
  func redactsBackTranslationAndFollowUp() {
    let back = TranslationScreenModel.BackTranslation(
      tone: .natural, text: "秘密の戻し訳", isRunning: false, problem: nil)
    let followUp = TranslationScreenModel.FollowUp(
      id: 1, question: "秘密の質問", answer: "秘密の回答", isRunning: false, problem: nil)
    for value in [back as Any, followUp as Any] {
      #expect(!String(describing: value).contains("秘密"))
      #expect(!String(reflecting: value).contains("秘密"))
      #expect(
        !Mirror(reflecting: value).children.contains { String(describing: $0.value).contains("秘密") }
      )
    }
  }

  // MARK: 調整（TRN-16）

  @Test("iTRN-05: 調整で選んだ値を保存し、次の送信から使う")
  func savesAdjustPreferences() async {
    let model = model()
    model.setModelTier(.accurate)
    model.setStyle(.literal)
    model.setReading(.katakana)

    #expect(sender.storedPreferences.modelTier == .accurate)
    #expect(sender.storedPreferences.style == .literal)
    #expect(sender.storedPreferences.reading == .katakana)

    sender.events = { _ in
      [
        .finished(
          TranslationResult(
            candidates: [Self.natural], note: nil, backTranslation: nil,
            readings: [.natural: "ありがとう"], usage: nil))
      ]
    }
    await translated(model)
    #expect(sender.requests.last?.translationStyle == .literal)
    #expect(sender.requests.last?.includesReadings == true)
    #expect(model.readings[.natural] == "アリガトウ")
  }
}

/// コピーした文
@MainActor
final class CopiedTexts {
  var texts: [String] = []
}

/// 翻訳タブの送信の Stub。受け取った依頼を覚え、決めた出来事を返す
@MainActor
final class StubTranslationScreenSender: TranslationScreenSending {
  var storedPreferences = TranslationPreferences()
  var events: (TranslationRequest) -> [TranslationEvent] = { _ in
    [
      .finished(
        TranslationResult(
          candidates: [
            TranslationCandidate(tone: .natural, text: "ありがとう。"),
            TranslationCandidate(tone: .polite, text: "ありがとうございます。"),
          ], note: "お礼の言い方です。", backTranslation: nil, usage: nil))
    ]
  }
  /// 送らずに返す理由
  var unavailable: CloudTranslationUnavailable?
  /// 止めるまで閉じない（`pending` だけを返す）
  var hangs = false
  /// `hangs` のときに返す出来事
  var pending: [TranslationEvent] = []
  /// 続きの質問の回答（順に返す）
  var answers: [String] = []
  private(set) var requests: [TranslationRequest] = []
  private(set) var followUpRequests: [TranslationFollowUpRequest] = []
  private(set) var translateCount = 0
  private var sending: [CheckedContinuation<Void, Never>] = []

  func preferences() -> TranslationPreferences { storedPreferences }

  func updatePreferences(_ change: (inout TranslationPreferences) -> Void) {
    change(&storedPreferences)
  }

  func translate(_ request: TranslationRequest) async -> CloudTranslationStart<TranslationEvent> {
    translateCount += 1
    if let unavailable { return .unavailable(unavailable) }
    requests.append(request)
    for waiting in sending { waiting.resume() }
    sending = []
    if hangs {
      let pending = pending
      return .started(
        StoppableAsyncStream(
          AsyncStream { continuation in
            for event in pending { continuation.yield(event) }
          }))
    }
    let (stream, continuation) = AsyncStream.makeStream(of: TranslationEvent.self)
    for event in events(request) { continuation.yield(event) }
    continuation.finish()
    return .started(StoppableAsyncStream(stream))
  }

  func askFollowUp(_ request: TranslationFollowUpRequest) async -> CloudTranslationStart<
    TranslationFollowUpEvent
  > {
    followUpRequests.append(request)
    let answer = answers.isEmpty ? "" : answers.removeFirst()
    let (stream, continuation) = AsyncStream.makeStream(of: TranslationFollowUpEvent.self)
    continuation.yield(.partial(answer))
    continuation.yield(.finished(TranslationFollowUpAnswer(text: answer, usage: nil)))
    continuation.finish()
    return .started(StoppableAsyncStream(stream))
  }

  /// 次の送信が届くまで待つ
  func waitUntilSending() async {
    guard requests.isEmpty else { return }
    await withCheckedContinuation { sending.append($0) }
  }
}
