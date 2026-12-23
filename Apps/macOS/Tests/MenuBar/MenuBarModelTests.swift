import Foundation
import Testing
import UtterAI
import UtterCore
import UtterPersistence

@MainActor
struct MenuBarModelTests {
  private let suite: TestDefaults
  private let usageStore: MonthlyUsageStore
  private let calendar: Calendar
  /// 2026-10-25 12:00（Asia/Tokyo）
  private let now: Date

  init() throws {
    suite = try TestDefaults()
    usageStore = MonthlyUsageStore(database: try UtterDatabase.inMemory())
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "Asia/Tokyo"))
    self.calendar = calendar
    now = try #require(
      calendar.date(from: DateComponents(year: 2026, month: 10, day: 25, hour: 12)))
  }

  private var store: AppSettingsStore { AppSettingsStore(defaults: suite.defaults) }

  private func makeModel() -> MenuBarModel {
    MenuBarModel(store: store)
  }

  private func makeSettingsModel() -> SettingsModel {
    let usageStore = self.usageStore
    let now = self.now
    return SettingsModel(
      store: store, openUsageStore: { usageStore }, now: { now }, calendar: calendar)
  }

  private func consent(_ transmissions: CloudTransmission...) -> ConsentState {
    var consent = ConsentState()
    for transmission in transmissions {
      consent.grant(.transmission(transmission))
    }
    return consent
  }

  // MARK: 状態

  @Test(
    "#197: メニューの先頭にセッションの状態を出す",
    arguments: [
      (SessionPhase.idle, "待機中"),
      (.recording, "録音中"),
      (.recognizing, "文字にしています"),
      (.refining, "文章を整えています"),
      (.inserting, "入力しています"),
      (.error(.recording), "録音できませんでした"),
      (.error(.recognition), "文字にできませんでした"),
      (.error(.refinement), "文章を整えられませんでした"),
      (.error(.insertion), "入力できませんでした"),
    ])
  func phaseTitle(_ phase: SessionPhase, _ expected: String) {
    #expect(MenuBarModel.phaseTitle(phase) == expected)
  }

  @Test(
    "#307: メニューバーのアイコンはくまの顔で、録音中だけ別の絵にする",
    arguments: [
      (SessionPhase.idle, "MenuBarBear"),
      (.recording, "MenuBarBearRecording"),
      (.recognizing, "MenuBarBear"),
      (.refining, "MenuBarBear"),
      (.inserting, "MenuBarBear"),
      (.error(.recording), "MenuBarBear"),
    ])
  func menuBarIconName(_ phase: SessionPhase, _ expected: String) {
    #expect(MenuBarModel.menuBarIconName(phase) == expected)
  }

  @Test(
    "#307: メニューバーのアイコンは録音中だけ「録音中」と読み上げる",
    arguments: [
      (SessionPhase.idle, ""),
      (.recording, "録音中"),
      (.recognizing, ""),
      (.error(.recording), ""),
    ])
  func menuBarIconAccessibilityValue(_ phase: SessionPhase, _ expected: String) {
    #expect(MenuBarModel.menuBarIconAccessibilityValue(phase) == expected)
  }

  @Test("#307: 「View on GitHub」はリポジトリの URL を開く")
  func repositoryURL() {
    #expect(MenuBarModel.repositoryURL?.absoluteString == "https://github.com/harry2480/utter")
  }

  // MARK: 文体

  @Test(
    "TXT-01: 文体（Raw / Natural / Structured）を保存する",
    arguments: RefinementModeSetting.allCases)
  func selectRefinementMode(_ mode: RefinementModeSetting) {
    let model = makeModel()

    #expect(model.select(refinementMode: mode))

    #expect(store.load().refinementMode == mode)
    #expect(model.settings.refinementMode == mode)
  }

  @Test("CTX-01: 前面のアプリの自動スタイルを、設定画面のアプリ別の上書きを含めて判定する")
  func autoStyleUsesAppOverrides() throws {
    try store.save(AppSettings(appStyleOverrides: ["com.example.editor": .technical]))
    let model = makeModel()

    #expect(model.autoStyle(forBundleID: "com.example.editor") == .technical)
    #expect(model.autoStyle(forBundleID: "com.example.unknown") == .standard)
    #expect(model.autoStyle(forBundleID: nil) == .standard)

    let app = MenuBarModel.FrontmostApp(bundleID: "com.example.editor", name: "Editor")
    model.updateFrontmostApp(app)
    #expect(model.frontmostApp == app)
  }

  // MARK: 整形の実行先

  @Test("AC-06: 同意のない送信先を選ぶと、保存して同意の画面へ案内し、同意は変えない")
  func providerWithoutConsentRequiresConsent() {
    let model = makeModel()

    #expect(model.select(provider: .claude) == .consentRequired)

    let loaded = store.load()
    #expect(loaded.refinementEngine == .cloudAI)
    #expect(loaded.cloudRefinementProvider == .claude)
    #expect(!loaded.consentState.allows(.textRefinement(.claude)))
    #expect(model.provider == .claude)
    #expect(!model.hasConsent(for: .claude))
  }

  @Test("AC-06: 同意のある送信先は、そのまま保存する")
  func providerWithConsentIsSaved() throws {
    try store.save(AppSettings(consentState: consent(.textRefinement(.chatGPT))))
    let model = makeModel()

    #expect(model.select(provider: .chatGPTSignIn) == .saved)

    let loaded = store.load()
    #expect(loaded.refinementEngine == .cloudAI)
    #expect(loaded.cloudRefinementProvider == .chatGPTSignIn)
    // Claude への同意は ChatGPT への同意にならない
    #expect(!model.hasConsent(for: .claude))
  }

  @Test("AI-03: Local Basic は同意なしで選べ、クラウドの送信先は変えない（設定画面と同じ）")
  func localBasicKeepsCloudProvider() throws {
    try store.save(
      AppSettings(refinementEngine: .cloudAI, cloudRefinementProvider: .chatGPTSignIn))
    let model = makeModel()

    #expect(model.select(provider: .localBasic) == .saved)

    let loaded = store.load()
    #expect(loaded.refinementEngine == .localBasic)
    #expect(loaded.cloudRefinementProvider == .chatGPTSignIn)
    #expect(model.provider == .localBasic)
  }

  @Test("#58, AC-06: OpenAI API キー方式を選んで保存し、ChatGPT への同意がなければ同意の画面へ案内する")
  func selectsOpenAIAPIKey() throws {
    try store.save(AppSettings(refinementEngine: .localBasic, cloudRefinementProvider: .claude))
    let model = makeModel()

    #expect(model.select(provider: .openAIAPIKey) == .consentRequired)

    let loaded = store.load()
    #expect(loaded.refinementEngine == .cloudAI)
    #expect(loaded.cloudRefinementProvider == .openAIAPIKey)
    #expect(model.provider == .openAIAPIKey)
    // 同意はここで変えない
    #expect(loaded.consentState == ConsentState())

    // Sign in with ChatGPT と同じ送信先（OpenAI）への同意で足りる
    var consented = loaded
    consented.consentState.grant(.transmission(.textRefinement(.chatGPT)))
    try store.save(consented)
    #expect(makeModel().select(provider: .openAIAPIKey) == .saved)
  }

  @Test("TXT-01: 文体の短い名前を、メニューの幅に収まる言い方にする")
  func refinementModeNames() {
    #expect(
      RefinementModeSetting.allCases.map { MenuBarModel.refinementModeName($0) }
        == ["そのまま", "自然に", "整理して"])
  }

  @Test("AC-06: ポップアップの項目名は文章を整える場所の名前だけにする")
  func providerNames() {
    #expect(MenuBarModel.providerName(.localBasic) == "この Mac の中")
    #expect(MenuBarModel.providerName(.claude) == "Claude")
    #expect(MenuBarModel.providerName(.chatGPTSignIn) == "ChatGPT")
    #expect(MenuBarModel.providerName(.openAIAPIKey) == "ChatGPT（API キー）")
    let sending = RefinementProviderChoice.allCases.filter { MenuBarModel.sendsText($0) }
    #expect(sending == [.claude, .chatGPTSignIn, .openAIAPIKey])
  }

  @Test(
    "AC-06: 選択中の実行先の注記は、Local Basic なら出さず、同意があれば送信先を、なければ同意が要ることを示す",
    arguments: [
      (RefinementProviderChoice.localBasic, true, String?.none),
      (.localBasic, false, nil),
      (.claude, true, "文字を Claude へ送信します"),
      (.claude, false, "送信には同意が必要です"),
      (.chatGPTSignIn, true, "文字を ChatGPT へ送信します"),
      (.chatGPTSignIn, false, "送信には同意が必要です"),
      (.openAIAPIKey, true, "文字を OpenAI へ送信します"),
      (.openAIAPIKey, false, "送信には同意が必要です"),
    ])
  func providerNote(_ choice: RefinementProviderChoice, _ hasConsent: Bool, _ expected: String?) {
    #expect(MenuBarModel.providerNote(choice, hasConsent: hasConsent) == expected)
  }

  @Test("AC-06: 注記は保存済みの実行先と同意から決める")
  func providerNoteFollowsSavedSettings() throws {
    #expect(makeModel().providerNote == nil)

    let model = makeModel()
    #expect(model.select(provider: .claude) == .consentRequired)
    #expect(model.providerNote == "送信には同意が必要です")

    try store.save(
      AppSettings(
        refinementEngine: .cloudAI, cloudRefinementProvider: .claude,
        consentState: consent(.textRefinement(.claude))))
    #expect(model.reload())
    #expect(model.providerNote == "文字を Claude へ送信します")
  }

  // MARK: 設定画面との同期

  @Test("#197: 設定画面で保存した値を、メニューで読み直す")
  func menuReloadsSettingsWindowChanges() {
    let model = makeModel()
    let settings = makeSettingsModel()
    settings.form.inputMode = .realtimePreview
    settings.form.refinementMode = .structured
    #expect(settings.save())

    #expect(model.reload())

    #expect(model.settings.inputMode == .realtimePreview)
    #expect(model.settings.refinementMode == .structured)
    // 変わっていなければ読み直さない
    #expect(!model.reload())
  }

  @Test("#197: メニューで変えた値を、開いたままの設定画面に取り込み、設定画面の保存で戻さない")
  func settingsWindowAdoptsMenuChanges() {
    let settings = makeSettingsModel()
    let model = makeModel()

    #expect(model.select(refinementMode: .raw))
    #expect(model.select(provider: .claude) == .consentRequired)
    settings.adoptExternalChanges()

    #expect(settings.form.refinementMode == .raw)
    #expect(settings.form.provider == .claude)

    settings.form.recordingTrigger = .pushToTalk
    #expect(settings.save())
    let loaded = store.load()
    #expect(loaded.refinementMode == .raw)
    #expect(loaded.refinementEngine == .cloudAI)
    #expect(loaded.recordingTrigger == .pushToTalk)
  }

  @Test("#197: 設定画面で編集中の項目は、メニューで変えた値で上書きしない")
  func settingsWindowKeepsEditedValues() {
    let settings = makeSettingsModel()
    settings.form.refinementMode = .raw
    let model = makeModel()

    #expect(model.select(refinementMode: .structured))
    #expect(model.select(provider: .claude) == .consentRequired)
    settings.adoptExternalChanges()

    #expect(settings.form.refinementMode == .raw)
    #expect(settings.form.provider == .claude)
  }

  @Test("#197: 設定画面の保存は、開いた後にメニューで変えた値を、編集していなければ残す")
  func settingsSaveKeepsMenuChangesWithoutAdopting() {
    let settings = makeSettingsModel()
    let model = makeModel()
    #expect(model.select(refinementMode: .raw))

    // 通知を受ける前に保存しても、メニューで変えた値を戻さない
    #expect(settings.save())

    #expect(store.load().refinementMode == .raw)
  }
}
