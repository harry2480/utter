import Foundation
import Testing
import UtterAI
import UtterCore
import UtterPersistence
import UtterText

/// キーフレーズ（TRN-15）のアプリ側の流れ。設定・要求・画面のモデル・言い直し・履歴の保存と開き直し・開閉。
/// AX・ウィンドウ・クラウド AI・データベースは Stub に置き換え、ネットワークに出ない
@MainActor
struct TranslationKeyPhraseFlowTests {
  private static let target = InsertionTargetID(rawValue: "translated")
  private static let app = "com.example.chat"
  private static let value = "Hello. Thanks."

  let log = InsertionLog()
  let field = FakeTextField(
    value: TranslationKeyPhraseFlowTests.value,
    selection: FieldSnapshot.Selection(location: 7, length: 7))
  let inspector = StubInspector(
    targets: [
      FocusedInsertionTarget(
        id: TranslationKeyPhraseFlowTests.target, app: TranslationKeyPhraseFlowTests.app,
        secureField: .off)
    ],
    recorded: TranslationKeyPhraseFlowTests.target)
  let presenter = StubTranslationPresenter()
  let sender = StubTranslationRequestSender()
  let history = StubTranslationHistory()

  private static let natural = TranslationCandidate(tone: .natural, text: "ありがとう。")
  private static let polite = TranslationCandidate(tone: .polite, text: "ありがとうございます。")
  private static let thanks = TranslationKeyPhrase(
    phrase: "thanks", isFrequent: true, pronunciation: "/θæŋks/",
    meanings: [.init(partOfSpeech: .interjection, text: "ありがとう")],
    example: .init(sentence: "Thanks a lot.", translation: "どうもありがとう。"),
    synonyms: ["thank you", "cheers"])

  init() {
    sender.events = { request in
      [
        .partial(
          TranslationDraft(
            candidates: [Self.natural], inProgress: .natural, note: nil, backTranslation: nil)),
        .finished(
          TranslationResult(
            candidates: [Self.natural, Self.polite], note: "解説", backTranslation: nil,
            keyPhrases: request.includesKeyPhrases ? [Self.thanks] : [], usage: nil)),
      ]
    }
  }

  private func coordinator() -> TranslationCoordinator {
    TranslationCoordinator(
      inspector: inspector, field: StubEditField(field: field, target: Self.target, log: log),
      permissions: StubPermissions(), clock: StubClock(log: log),
      detector: StubLanguageDetector(.language(.english)), presenter: presenter, sender: sender,
      speaker: StubTranslationSpeaker(), history: history,
      now: { Date(timeIntervalSince1970: 1_800_000_000) })
  }

  private func translated(_ coordinator: TranslationCoordinator) async {
    #expect(coordinator.begin() == nil)
    await coordinator.waitForTranslation()
    #expect(coordinator.content?.phase == .finished)
  }

  // MARK: 設定と要求

  @Test("TRN-15: 設定がオン（既定）なら最初の翻訳でキーフレーズを求め、届き終わってから出す")
  func requestsAndShowsKeyPhrases() async {
    #expect(sender.storedPreferences.showsKeyPhrases)
    let coordinator = coordinator()
    await translated(coordinator)

    #expect(sender.requests.count == 1)
    #expect(sender.requests.first?.includesKeyPhrases == true)
    #expect(coordinator.content?.keyPhrases == [Self.thanks])
    #expect(coordinator.content?.showsKeyPhrases == true)
    // 途中（訳案が届いている間）はキーフレーズのカードを出さない
    let partial = presenter.panels.first { $0.phase == .translating && !$0.candidates.isEmpty }
    #expect(partial?.showsKeyPhrases == false)
  }

  @Test("TRN-15: 設定がオフなら要求にキーフレーズを含めず（費用を減らす）、カードも出さない")
  func settingOffExcludesKeyPhrases() async {
    sender.storedPreferences.showsKeyPhrases = false
    let coordinator = coordinator()
    await translated(coordinator)

    #expect(sender.requests.first?.includesKeyPhrases == false)
    #expect(coordinator.content?.keyPhrases.isEmpty == true)
    #expect(coordinator.content?.showsKeyPhrases == false)
  }

  // MARK: 画面のモデル

  @Test("TRN-15: キーフレーズが0個・訳案が届き終わっていない・失敗したときは、カードを出さない")
  func showsCardOnlyWhenFinishedWithPhrases() {
    var content = TranslationPanelContent(
      source: "Thanks.", sourceLanguage: .english, target: .japanese)
    content.phase = .finished
    #expect(!content.showsKeyPhrases)

    content.keyPhrases = [Self.thanks]
    #expect(content.showsKeyPhrases)
    content.phase = .translating
    #expect(!content.showsKeyPhrases)
    content.phase = .problem(.failed)
    #expect(!content.showsKeyPhrases)
    content.phase = .alreadyInTarget
    #expect(!content.showsKeyPhrases)
  }

  @Test("TRN-15: カードは既定で閉じる。開閉すると画面に反映し、次の翻訳の初期値として覚える。送らない")
  func togglesAndRemembersExpansion() async {
    let coordinator = coordinator()
    await translated(coordinator)
    #expect(coordinator.content?.keyPhrasesExpanded == false)

    coordinator.toggleKeyPhrases()
    #expect(coordinator.content?.keyPhrasesExpanded == true)
    #expect(presenter.panels.last?.keyPhrasesExpanded == true)
    #expect(sender.rememberedKeyPhrasesExpanded == [true])
    #expect(sender.requests.count == 1)

    // 次の翻訳は開いた状態で始める
    await translated(coordinator)
    #expect(coordinator.content?.keyPhrasesExpanded == true)
  }

  // MARK: 言い直し・訳し直し

  @Test("TRN-15: 言い直し・戻し訳ではキーフレーズを求めず、前のキーフレーズを残す")
  func adjustKeepsKeyPhrases() async {
    let coordinator = coordinator()
    await translated(coordinator)

    sender.events = { request in
      switch request.kind {
      case .backTranslate:
        [
          .finished(
            TranslationResult(
              candidates: [], note: nil, backTranslation: "Thank you.", usage: nil))
        ]
      default:
        [
          .finished(
            TranslationResult(
              candidates: [Self.natural, Self.polite], note: "短く", backTranslation: nil,
              usage: nil))
        ]
      }
    }
    coordinator.adjust(.shorter)
    await coordinator.waitForTranslation()
    #expect(sender.requests.last?.includesKeyPhrases == false)
    #expect(coordinator.content?.keyPhrases == [Self.thanks])
    #expect(coordinator.content?.showsKeyPhrases == true)

    coordinator.toggleBackTranslation(.natural)
    await coordinator.waitForTranslation()
    #expect(sender.requests.last?.includesKeyPhrases == false)
    #expect(coordinator.content?.keyPhrases == [Self.thanks])
  }

  @Test("TRN-15: 訳す先を変えて訳し直すと前のキーフレーズを消して求め直す。訳し直しに失敗したら出さない")
  func retranslateReplacesKeyPhrases() async {
    let coordinator = coordinator()
    await translated(coordinator)
    let shown = presenter.panels.count

    sender.events = { _ in [.failed(.stream(.provider(.networkUnavailable)))] }
    coordinator.chooseTarget(.korean)
    await coordinator.waitForTranslation()

    #expect(sender.requests.last?.includesKeyPhrases == true)
    #expect(sender.requests.last?.targetLanguage == .korean)
    // 訳し直しを始めた時点で、前のキーフレーズを外す
    let retranslating = presenter.panels.dropFirst(shown)
    #expect(!retranslating.isEmpty)
    #expect(retranslating.allSatisfy { $0.keyPhrases.isEmpty && !$0.showsKeyPhrases })
    #expect(coordinator.content?.phase == .problem(.failed))
  }

  // MARK: 履歴

  @Test("TRN-15 / TRN-12: キーフレーズも履歴に保存し、開き直すと送らずに出す")
  func historyRoundTrip() async {
    let coordinator = coordinator()
    await translated(coordinator)
    await coordinator.waitForHistory()

    let stored = history.stored.first
    #expect(stored?.keyPhrases == [Self.thanks.historyEntry])
    #expect(
      stored?.keyPhrases.first
        == TranslationHistoryEntry.KeyPhrase(
          phrase: "thanks", isFrequent: true, pronunciation: "/θæŋks/",
          meanings: [.init(partOfSpeech: "interjection", text: "ありがとう")],
          example: .init(sentence: "Thanks a lot.", translation: "どうもありがとう。"),
          synonyms: ["thank you", "cheers"]))

    coordinator.startNew()
    let requests = sender.requests.count
    coordinator.openHistory(stored?.id ?? UUID())
    #expect(sender.requests.count == requests)
    #expect(coordinator.content?.sourceKind == .history)
    #expect(coordinator.content?.keyPhrases == [Self.thanks])
    #expect(coordinator.content?.showsKeyPhrases == true)
  }

  @Test("TRN-15: キーフレーズのない履歴（前の版で保存したもの）は、カードを出さずに訳案だけ開き直す。知らない品詞は「その他」")
  func historyWithoutKeyPhrases() async {
    let old = TranslationHistoryEntry(
      createdAt: Date(timeIntervalSince1970: 1_700_000_000), source: "See you.",
      sourceLanguage: "en", target: "ja", candidates: [.init(tone: "natural", text: "またね。")],
      note: nil)
    let unknownPart = TranslationHistoryEntry(
      createdAt: Date(timeIntervalSince1970: 1_700_000_100), source: "Bye.",
      sourceLanguage: "en", target: "ja", candidates: [.init(tone: "natural", text: "じゃあね。")],
      note: nil,
      keyPhrases: [
        .init(
          phrase: "bye", isFrequent: false, pronunciation: nil,
          meanings: [.init(partOfSpeech: "future-part", text: "さようなら")], example: nil,
          synonyms: []),
        .init(
          phrase: "", isFrequent: false, pronunciation: nil, meanings: [], example: nil,
          synonyms: []),
      ])
    history.seed(old)
    history.seed(unknownPart)
    let coordinator = coordinator()
    coordinator.openWindow()
    await coordinator.waitForHistory()

    coordinator.openHistory(old.id)
    #expect(coordinator.content?.phase == .finished)
    #expect(coordinator.content?.showsKeyPhrases == false)

    coordinator.openHistory(unknownPart.id)
    #expect(coordinator.content?.keyPhrases.map(\.phrase) == ["bye"])
    #expect(coordinator.content?.keyPhrases.first?.meanings.first?.partOfSpeech == .other)
    #expect(sender.requests.isEmpty)
  }

  @Test("TRN-11: 画面の内容の文字列表現にキーフレーズの本文を出さない")
  func redactsPanelContent() {
    var content = TranslationPanelContent(
      source: "秘密の原文", sourceLanguage: .japanese, target: .english)
    content.keyPhrases = [Self.thanks]
    let outputs = [
      String(describing: content), "\(Mirror(reflecting: content).children.map(\.value))",
    ]
    for output in outputs {
      #expect(!output.contains("thanks"))
      #expect(!output.contains("秘密"))
    }
  }
}
