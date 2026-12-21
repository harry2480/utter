import AppKit
import Foundation
import Testing
import UtterAI
import UtterCore
import UtterPersistence
import UtterText

/// 翻訳ウィンドウの調整パネル（TRN-16）のアプリ側の流れ。設定の保存・要求への反映・いまの訳案を言い直さないこと・
/// ヨミガナの表示・Enter の切り替え。AX・ウィンドウ・クラウド AI は Stub に置き換え、ネットワークに出ない
@MainActor
struct TranslationAdjustPanelFlowTests {
  private static let target = InsertionTargetID(rawValue: "translated")
  private static let app = "com.example.chat"
  private static let value = "Hello. Thanks."

  let log = InsertionLog()
  let field = FakeTextField(
    value: TranslationAdjustPanelFlowTests.value,
    selection: FieldSnapshot.Selection(location: 7, length: 7))
  let inspector = StubInspector(
    targets: [
      FocusedInsertionTarget(
        id: TranslationAdjustPanelFlowTests.target, app: TranslationAdjustPanelFlowTests.app,
        secureField: .off)
    ],
    recorded: TranslationAdjustPanelFlowTests.target)
  let presenter = StubTranslationPresenter()
  let sender = StubTranslationRequestSender()

  private static let natural = TranslationCandidate(tone: .natural, text: "ありがとう。")
  private static let polite = TranslationCandidate(tone: .polite, text: "ありがとうございます。")

  init() {
    sender.storedPreferences.tones = ["natural", "polite"]
    sender.events = { request in
      [
        .finished(
          TranslationResult(
            candidates: [Self.natural, Self.polite], note: "解説", backTranslation: nil,
            readings: request.includesReadings
              ? [.natural: "ありがとう。", .polite: "ありがとうございます。"] : [:],
            usage: nil))
      ]
    }
  }

  private func coordinator() -> TranslationCoordinator {
    TranslationCoordinator(
      inspector: inspector, field: StubEditField(field: field, target: Self.target, log: log),
      permissions: StubPermissions(), clock: StubClock(log: log),
      detector: StubLanguageDetector(.language(.english)), presenter: presenter, sender: sender,
      speaker: StubTranslationSpeaker(), now: { Date(timeIntervalSince1970: 1_800_000_000) })
  }

  private func translated(_ coordinator: TranslationCoordinator) async {
    #expect(coordinator.begin() == nil)
    await coordinator.waitForTranslation()
    #expect(coordinator.content?.phase == .finished)
  }

  @Test("TRN-16: 既定（自然・表示しない）では、自然のスタイルで求め、ヨミガナは求めない")
  func defaultsInRequest() async {
    let coordinator = coordinator()
    await translated(coordinator)

    #expect(sender.requests.first?.translationStyle == .natural)
    #expect(sender.requests.first?.includesReadings == false)
    #expect(coordinator.content?.readings.isEmpty == true)
    // ウィンドウを開いたときに、保存済みの値をパネルに出す
    #expect(presenter.adjustOptions.last == TranslationAdjustOptions())
  }

  @Test("TRN-16: 調整パネルで選んだ値は保存し、いまの訳案は言い直さず（送らず）、次の翻訳から要求に入れる")
  func optionsApplyFromNextTranslation() async {
    let coordinator = coordinator()
    await translated(coordinator)
    let before = coordinator.content
    let panelsBefore = presenter.panels.count

    var options = coordinator.adjustOptions
    options.modelTier = .accurate
    options.style = .literal
    options.reading = .katakana
    options.sendsOnEnter = true
    coordinator.setAdjustOptions(options)
    await coordinator.waitForTranslation()

    // 保存した（ほかの設定は残す）
    #expect(sender.rememberedAdjustOptions == [options])
    #expect(sender.storedPreferences.modelTier == .accurate)
    #expect(sender.storedPreferences.style == .literal)
    #expect(sender.storedPreferences.reading == .katakana)
    #expect(sender.storedPreferences.sendsOnEnter)
    #expect(sender.storedPreferences.tones == ["natural", "polite"])
    #expect(presenter.adjustOptions.last == options)
    // いまの訳案は言い直さない
    #expect(sender.requests.count == 1)
    #expect(coordinator.content == before)
    #expect(presenter.panels.count == panelsBefore)

    // 次の翻訳（訳す先の切り替え）から使う
    coordinator.chooseTarget(.japanese)
    await coordinator.waitForTranslation()
    #expect(sender.requests.count == 2)
    #expect(sender.requests.last?.translationStyle == .literal)
    #expect(sender.requests.last?.includesReadings == true)
    // ヨミガナは選んだ表記（カタカナ）で出し、訳案の本文は変えない
    #expect(coordinator.content?.readings[.natural] == "アリガトウ。")
    #expect(coordinator.content?.candidates == [Self.natural, Self.polite])
  }

  @Test("TRN-16: ヨミガナは置き換え・コピーに入れない")
  func readingsAreNotCopiedOrReplaced() async {
    sender.storedPreferences.reading = .hiragana
    let coordinator = coordinator()
    await translated(coordinator)
    #expect(coordinator.content?.readings[.natural] == "ありがとう。")

    coordinator.select(.polite)
    #expect(coordinator.copySelected())
    #expect(presenter.events.last == .copy("ありがとうございます。"))

    _ = await coordinator.replace()
    #expect(field.value == "Hello. ありがとうございます。")
  }

  @Test("TRN-16: 訳し直すとヨミガナを消し、その応答のものに替える。言い直しでも替える")
  func readingsFollowNewCandidates() async {
    sender.storedPreferences.reading = .hiragana
    let coordinator = coordinator()
    await translated(coordinator)
    #expect(coordinator.content?.readings.count == 2)

    sender.storedPreferences.reading = .hidden
    coordinator.adjust(.shorter)
    await coordinator.waitForTranslation()
    #expect(sender.requests.last?.includesReadings == false)
    #expect(coordinator.content?.readings.isEmpty == true)
  }

  @Test("TRN-16: 設定画面で変えた値を、開いているウィンドウのパネルに読み直して出す")
  func refreshFromSettings() async {
    let coordinator = coordinator()
    coordinator.openWindow()
    sender.storedPreferences.sendsOnEnter = true
    coordinator.refreshAdjustOptions()
    #expect(presenter.adjustOptions.last?.sendsOnEnter == true)

    // 閉じている間は出さない
    coordinator.close()
    let count = presenter.adjustOptions.count
    coordinator.refreshAdjustOptions()
    #expect(presenter.adjustOptions.count == count)
  }

  @Test(
    "TRN-16: Enter キーで送信がオンなら Enter で送り Shift+Enter で改行、オフなら Enter・Shift+Enter で改行し Ctrl+Enter で送る")
  func composeKeys() {
    let on = TranslationComposeKeys(sendsOnEnter: true)
    #expect(on.submit == [])
    #expect(on.newline == .shift)
    #expect(on.submitLabel == "Enter")
    let off = TranslationComposeKeys(sendsOnEnter: false)
    #expect(off.submit == .control)
    #expect(off.newline == [])
    #expect(off.extraNewline == [.shift])
    #expect(off.submitLabel == "Ctrl+Enter")
    #expect(off.newlineLabel == "Enter")
    #expect(off.submitLabel == "Ctrl+Enter")
    #expect(off.submitKeysLabel == "Ctrl+Enter・⌘Enter")

    // 既定はオフ（Enter で改行し、Ctrl+Enter で送る）
    let model = TranslationPanelModel()
    #expect(model.composeKeys == off)
    model.adjustOptions.sendsOnEnter = true
    #expect(model.composeKeys == on)
  }

  @Test("TRN-16: 調整パネルを開いている間の Esc はパネルを閉じるだけ。閉じるとパネルも閉じる")
  func escapeClosesAdjustPanel() {
    let model = TranslationPanelModel()
    model.isAdjustPanelOpen = true
    #expect(model.cancelSituationEditing())
    #expect(!model.isAdjustPanelOpen)
    #expect(!model.cancelSituationEditing())

    model.isAdjustPanelOpen = true
    model.reset()
    #expect(!model.isAdjustPanelOpen)
  }

  @Test("TRN-16: ヨミガナの表記。表示しないなら出さず、カタカナはひらがなを直す")
  func readingDisplay() {
    #expect(TranslationReadingChoice.hidden.display("あした") == nil)
    #expect(TranslationReadingChoice.hiragana.display("あした") == "あした")
    #expect(TranslationReadingChoice.katakana.display("あした、10じ") == "アシタ、10ジ")
  }
}
