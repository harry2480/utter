import Foundation
import Testing
import UtterAI
import UtterCore
import UtterPersistence
import UtterSpeech
import UtterText

@testable import UtteriOSKit

/// 話しながら入れる録音の、本体アプリ側（iOS-13, iAC-22）。クラウドは Stub で、送信の回数を数える。
@MainActor
struct StreamedDictationTests {
  private let directory = TemporaryDirectory()
  private let defaults: TemporaryDefaults
  private let recorder = FakeRecorder()
  private let date = Date(timeIntervalSince1970: 1_800_000_000)

  init() throws { defaults = try TemporaryDefaults() }

  private var store: SharedResultStore { SharedResultStore(directory: directory.url) }

  private func dictation(_ mode: RefinementMode = .natural) -> StreamedDictation {
    StreamedDictation(
      preparer: RefinementRequestPreparer(dictionary: nil, spokenSymbols: SpokenSymbolSettings()),
      refiner: LocalBasicRefiner(), mode: mode)
  }

  /// 同意・API キー・予算がそろい、ほかの録音なら Claude へ送る状態のモデル
  private func model(
    _ steps: [StubSpeechRecognizer.Step], provider: StubAIProvider
  ) throws -> RecordingSessionModel {
    let settings = AppSettingsStore(defaults: defaults.defaults)
    try settings.save(AppSettings(refinementEngine: .cloudAI))
    try ConsentSettingsController(store: settings).setGranted(
      true, for: CloudFixtures.claudeConsent)
    let keys = StubAPIKeyStore()
    try keys.save(APIKey("sk-ant-test"))
    let budget = StubBudgetSource(
      budget: try CloudFixtures.generousBudget(month: YearMonth(year: 2027, month: 1)))
    let date = date
    let model = RecordingSessionModel(
      recorder: recorder, recognizer: StubSpeechRecognizer(steps: steps),
      cloudRefinement: CloudRefinement(
        settingsStore: settings, apiKeyStore: keys, budgetSource: budget,
        makeProvider: { _, _ in provider }, date: { date }, sensitivity: { .allowedInput }),
      storage: SharedResultStorage(store: store, sharing: .appGroup), copier: RecordingCopier(),
      sleep: { _ in try await Task.sleep(for: .seconds(3600)) }, date: { date })
    model.refinesLiveTranscript = true
    return model
  }

  @Test("iOS-13, TXT-06: 前後の語がそろわない部分ごとの処理では、製品名を変えない")
  func keepsProductNamesInChunks() {
    var dictation = dictation()
    dictation.append(confirmed: "東京")
    dictation.append(confirmed: "エレクトロンの株価")
    #expect(dictation.text == "東京エレクトロンの株価")
  }

  @Test("iOS-13: 確定した部分ごとにフィラーを除いて後ろに足し、文の終わりを補わない")
  func appendsProcessedChunks() {
    var dictation = dictation()
    dictation.append(confirmed: "えーと明日の会議は")
    #expect(dictation.text == "明日の会議は")
    dictation.append(confirmed: "10時からです")
    #expect(dictation.text == "明日の会議は10時からです")
  }

  @Test("iOS-13: 英語の語の間の空白を、部分の境目でも残す")
  func keepsSpacesBetweenChunks() {
    var dictation = dictation()
    dictation.append(confirmed: "open the")
    dictation.append(confirmed: " new file")
    #expect(dictation.text == "open the new file")
  }

  @Test(
    "iOS-13: 部分の境目の句読点を残し、文の初めには置かず、続けて重ねない",
    arguments: [
      (["明日は、", "休みます"], "明日は、休みます"), (["明日は", "、休みます"], "明日は、休みます"),
      (["Hello,", " world"], "Hello, world"), (["休みます", "。", "次に"], "休みます。次に"),
      (["、明日は、", "、休みます。", "、次に"], "明日は、休みます。次に"),
      (["明日は、", "えーと、", "休みます"], "明日は、休みます"),
    ])
  func keepsPunctuationBetweenChunks(_ chunks: [String], _ expected: String) {
    var dictation = dictation()
    for chunk in chunks { dictation.append(confirmed: chunk) }
    #expect(dictation.text == expected)
  }

  @Test("iOS-13: Raw では何も変えない")
  func rawKeepsText() {
    var dictation = dictation(.raw)
    dictation.append(confirmed: "えーと 明日 ")
    #expect(dictation.text == "えーと 明日 ")
  }

  @Test("iOS-13: 完了したら、まだ足していない末尾だけを足す。全体が確定した部分と食い違っても、足した文字は変えない")
  func finishAddsOnlyRemainder() {
    var matching = dictation()
    matching.append(confirmed: "明日の会議は")
    matching.finish(completed: "明日の会議は10時です", provisional: "10時")
    #expect(matching.text == "明日の会議は10時です")

    var differing = dictation()
    differing.append(confirmed: "明日の会議は")
    differing.finish(completed: "あすの会議は10時です", provisional: "10時です")
    #expect(differing.text == "明日の会議は10時です")
  }

  @Test("iAC-22: 話しながら入れる録音は、確定した部分だけをキーボードに渡し、結果はその続きになり、Claude へ送らない")
  func streamsWithoutCloud() async throws {
    let provider = StubAIProvider(behavior: .respond("整形した文。"))
    let model = try model(
      [
        .confirmed("えーと明日の会議は"), .partial("10時"), .delay(.milliseconds(300)),
        .completed("えーと明日の会議は10時です"),
      ], provider: provider)
    let writer = LiveWriter()
    let capture = RecordingStandbyCapture(
      model: model, liveWriter: writer, streamsDictation: { true })
    let sessionID = SessionID()

    capture.beginCapture(sessionID)
    #expect(
      await waitUntilAsync {
        let latest = await writer.latest
        return latest?.streamedText == "明日の会議は" && latest?.transcript.hasSuffix("10時") == true
      })
    #expect(await capture.finishCapture(sessionID) == nil)

    let saved = try #require(try await store.load(sessionID: sessionID))
    #expect(saved.text == "明日の会議は10時です")
    #expect(await provider.callCount == 0)
  }

  @Test("iOS-13: 選んでいないとき・Compose では、入れてよい文字を渡さない", arguments: [true, false])
  func doesNotStreamOtherwise(_ composes: Bool) async throws {
    let model = try model([.confirmed("明日の会議は")], provider: StubAIProvider(behavior: .echo))
    model.refinesLiveTranscript = false
    let writer = LiveWriter()
    let capture = RecordingStandbyCapture(
      model: model, liveWriter: writer, streamsDictation: { composes })
    let sessionID = SessionID()

    capture.beginCapture(sessionID, purpose: composes ? .compose : .dictation)
    #expect(await waitUntilAsync { await writer.latest?.transcript == "明日の会議は" })
    #expect(await writer.latest?.streamedText == nil)
    capture.abandonCapture(sessionID)
  }
}

private actor LiveWriter: StandbyLiveCaptureWriting {
  private(set) var latest: StandbyLiveCapture?
  func saveLiveCapture(_ live: StandbyLiveCapture) { latest = live }
  func clearLiveCapture() { latest = nil }
}
