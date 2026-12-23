import Foundation
import Testing
import UtterCore

@testable import UtterPersistence

struct AppSettingsTests {
  private func decode(_ json: String) throws -> AppSettings {
    try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
  }

  private func roundTrip(_ settings: AppSettings) throws -> AppSettings {
    try JSONDecoder().decode(AppSettings.self, from: try JSONEncoder().encode(settings))
  }

  private func grantedConsent() -> ConsentState {
    var consentState = ConsentState()
    consentState.grant(.transmission(.textRefinement(.claude)))
    consentState.grant(.transmission(.speechRecognition))
    return consentState
  }

  private func priceTable() throws -> PriceTableSetting {
    PriceTableSetting(
      currencyCode: "usd",
      updatedOn: CalendarDay(year: 2026, month: 10, day: 1),
      prices: [
        try #require(
          ModelPriceSetting(
            model: "model-a", inputPerMillionTokens: Decimal(string: "0.8")!,
            outputPerMillionTokens: Decimal(4)))
      ])
  }

  // MARK: - 既定値

  @Test("AC-06: 既定値ですべて未同意で初期化される")
  func defaultConsentIsNotGranted() {
    let consentState = AppSettings().consentState

    for scope in ConsentScope.allCases {
      #expect(consentState.status(of: scope) == .notGranted)
    }
  }

  @Test("7章: 履歴は既定で無効")
  func historyDisabledByDefault() {
    #expect(AppSettings().historyEnabled == false)
  }

  @Test("AI-08: 使用量と費用の統計は既定で記録し、ない保存値・読めない値も記録するで読み、オフは保存・復元できる")
  func usageStatisticsDefaultsToEnabled() throws {
    #expect(AppSettings().usageStatisticsEnabled)
    #expect(try decode(#"{"version": 2}"#).usageStatisticsEnabled)
    #expect(try decode(#"{"version": 2, "usageStatisticsEnabled": "no"}"#).usageStatisticsEnabled)
    #expect(try decode(#"{"historyEnabled": true}"#).usageStatisticsEnabled)
    #expect(
      try roundTrip(AppSettings(usageStatisticsEnabled: false)).usageStatisticsEnabled == false)
  }

  @Test("iOS-HIST-03: 履歴の保存期間は既定で30日で、ない・知らない・読めない保存値も30日で読み、選んだ期間は保存・復元できる")
  func historyRetentionDefaultsToThirtyDays() throws {
    #expect(AppSettings().historyRetention == .thirtyDays)
    #expect(try decode(#"{"version": 2}"#).historyRetention == .thirtyDays)
    #expect(
      try decode(#"{"version": 2, "historyRetention": "forever"}"#).historyRetention == .thirtyDays)
    #expect(try decode(#"{"version": 2, "historyRetention": 7}"#).historyRetention == .thirtyDays)
    #expect(try decode(#"{"historyEnabled": true}"#).historyRetention == .thirtyDays)
    for retention in InputHistoryRetention.allCases {
      #expect(try roundTrip(AppSettings(historyRetention: retention)).historyRetention == retention)
    }
    // 保存期間を読めなくても、ほかの項目（履歴の有効・統計）は読める
    let settings = try decode(
      #"{"version": 2, "historyEnabled": true, "historyRetention": null, "usageStatisticsEnabled": false}"#
    )
    #expect(settings.historyEnabled)
    #expect(settings.usageStatisticsEnabled == false)
  }

  @Test("7章: macOS の履歴の保存期間は既定で無期限で、ない・知らない保存値も無期限で読む（30日の historyRetention は引き継がない）")
  func macHistoryRetentionDefaultsToUnlimited() throws {
    #expect(AppSettings().macHistoryRetention == .unlimited)
    #expect(
      try decode(#"{"version": 2, "historyRetention": "thirtyDays"}"#).macHistoryRetention
        == .unlimited)
    #expect(
      try decode(#"{"version": 2, "macHistoryRetention": "forever"}"#).macHistoryRetention
        == .unlimited)
    for retention in InputHistoryRetention.allCases {
      #expect(
        try roundTrip(AppSettings(macHistoryRetention: retention)).macHistoryRetention == retention)
    }
  }

  @Test("ASK-08: 質問の履歴は既定で残さず、保持期間は7日。ない・知らない・読めない保存値も既定で読み、選んだ値は保存・復元できる")
  func askHistoryDefaults() throws {
    #expect(AppSettings().askHistoryEnabled == false)
    #expect(AppSettings().askHistoryRetention == .sevenDays)
    #expect(try decode(#"{"version": 2}"#).askHistoryEnabled == false)
    #expect(try decode(#"{"version": 2, "askHistoryEnabled": "yes"}"#).askHistoryEnabled == false)
    #expect(
      try decode(#"{"version": 2, "askHistoryRetention": "forever"}"#).askHistoryRetention
        == .sevenDays)
    // 版 1 の保存値は質問の履歴を残さない
    #expect(try decode(#"{"historyEnabled": true}"#).askHistoryEnabled == false)
    for retention in AskHistoryRetention.allCases {
      let settings = try roundTrip(
        AppSettings(askHistoryEnabled: true, askHistoryRetention: retention))
      #expect(settings.askHistoryEnabled)
      #expect(settings.askHistoryRetention == retention)
    }
    // 入力履歴の設定とは別に持つ
    #expect(try roundTrip(AppSettings(historyEnabled: true)).askHistoryEnabled == false)
  }

  @Test("REC-05: 最大録音時間の既定値は状態機械の既定値（暫定5分）とそろう")
  func defaultRecordingDurationMatchesSessionConfiguration() {
    #expect(AppSettings().maxRecordingDuration == 300)
    #expect(
      AppSettings.defaultMaxRecordingDuration
        == Double(SessionConfiguration.defaultMaxRecordingDuration.components.seconds))
  }

  @Test("AI-05: 単価表と月次予算は既定で未設定で、どのモデルの単価も返さない")
  func priceTableAndBudgetAreUnsetByDefault() {
    let settings = AppSettings()

    #expect(settings.priceTable == .empty)
    #expect(settings.priceTable.currencyCode == nil)
    #expect(settings.priceTable.updatedOn == nil)
    #expect(settings.priceTable.price(for: AppSettings.defaultRefinementModel) == nil)
    #expect(settings.monthlyBudget == nil)
  }

  @Test("AI-03: 整形の処理系は既定で Local Basic（クラウドへ送らない）")
  func refinementEngineDefaultsToLocalBasic() {
    #expect(AppSettings().refinementEngine == .localBasic)
  }

  @Test("REC-01, REC-02: 録音の操作方式は既定で Toggle、録音ショートカットは未設定")
  func recordingDefaults() {
    let settings = AppSettings()

    #expect(settings.recordingTrigger == .toggle)
    #expect(settings.recordingShortcut == nil)
  }

  @Test("TRN-03, CTX-03, #441: 翻訳の設定は既定（日本語以外→日本語・日本語→英語・全トーン・スタイルを添える・置き換えた後に閉じる）で、保存・復元できる")
  func translationPreferencesRoundTrip() throws {
    let defaults = AppSettings().translationPreferences
    #expect(defaults.defaultTarget == "ja")
    #expect(defaults.targetForJapanese == "en")
    #expect(defaults.tones == TranslationPreferences.allTones)
    #expect(defaults.usesAppStyle)
    #expect(defaults.closesAfterReplace)
    #expect(defaults.lastTarget == nil)

    var settings = AppSettings()
    settings.translationPreferences = TranslationPreferences(
      defaultTarget: "ko", targetForJapanese: "zh-Hans", tones: ["casual", "natural"],
      usesAppStyle: false, closesAfterReplace: false, lastTarget: "es")
    let decoded = try roundTrip(settings).translationPreferences
    #expect(decoded.defaultTarget == "ko")
    #expect(decoded.targetForJapanese == "zh-Hans")
    // 表示する順は決まった順にそろえる
    #expect(decoded.tones == ["natural", "casual"])
    #expect(!decoded.usesAppStyle)
    #expect(!decoded.closesAfterReplace)
    #expect(decoded.lastTarget == "es")
  }

  @Test("TRN-03, CTX-03, #441: 翻訳の設定のない・読めない項目は、項目ごとに既定値で読み、ほかの項目は残す")
  func translationPreferencesFallback() throws {
    let missing = try decode(#"{"version": 2, "historyEnabled": true}"#)
    #expect(missing.translationPreferences == TranslationPreferences())
    #expect(missing.historyEnabled)

    let broken = try decode(
      #"{"version": 2, "translationPreferences": {"defaultTarget": " ", "targetForJapanese": "ko", "tones": ["unknown"], "usesAppStyle": "no", "closesAfterReplace": false, "lastTarget": 3}}"#
    ).translationPreferences
    #expect(broken.defaultTarget == "ja")
    #expect(broken.targetForJapanese == "ko")
    #expect(broken.tones == TranslationPreferences.allTones)
    #expect(broken.usesAppStyle)
    #expect(!broken.closesAfterReplace)
    #expect(broken.lastTarget == nil)

    let notObject = try decode(#"{"version": 2, "translationPreferences": 1}"#)
    #expect(notObject.translationPreferences == TranslationPreferences())
  }

  @Test("TRN-16: 調整パネルの設定は既定で高速・自然・表示しない・Enter で送信で、保存・復元できる")
  func translationAdjustPreferencesRoundTrip() throws {
    let defaults = AppSettings().translationPreferences
    #expect(defaults.modelTier == .fast)
    #expect(defaults.accurateModel == TranslationPreferences.defaultAccurateModel)
    #expect(defaults.style == .natural)
    #expect(defaults.reading == .hidden)
    #expect(!defaults.sendsOnEnter)

    var settings = AppSettings()
    settings.translationPreferences = TranslationPreferences(
      tones: ["natural"], modelTier: .accurate, accurateModel: "  claude-opus-5-5 ",
      style: .literal, reading: .katakana, sendsOnEnter: true)
    let decoded = try roundTrip(settings).translationPreferences
    #expect(decoded.modelTier == .accurate)
    #expect(decoded.accurateModel == "claude-opus-5-5")
    #expect(decoded.style == .literal)
    #expect(decoded.reading == .katakana)
    #expect(decoded.sendsOnEnter)
    // ほかの項目は残す
    #expect(decoded.tones == ["natural"])
  }

  @Test("TRN-19: ページを読む確認の済みは既定で済んでおらず、保存して読み戻せる。古い設定では済んでいない")
  func pageReadingConfirmedRoundTrip() throws {
    #expect(!AppSettings().translationPreferences.pageReadingConfirmed)
    var settings = AppSettings()
    settings.translationPreferences.pageReadingConfirmed = true
    #expect(try roundTrip(settings).translationPreferences.pageReadingConfirmed)
    let old = try decode(#"{"version": 2, "translationPreferences": {"defaultTarget": "ko"}}"#)
    #expect(!old.translationPreferences.pageReadingConfirmed)
  }

  @Test("TRN-16: 調整パネルの設定のない・読めない項目は、項目ごとに既定値で読む。高精度のモデル名は空なら既定に戻す")
  func translationAdjustPreferencesFallback() throws {
    let old = try decode(
      #"{"version": 2, "translationPreferences": {"defaultTarget": "ko"}}"#
    ).translationPreferences
    #expect(old.defaultTarget == "ko")
    #expect(old.modelTier == .fast)
    #expect(old.style == .natural)
    #expect(old.reading == .hidden)
    #expect(!old.sendsOnEnter)

    let broken = try decode(
      #"{"version": 2, "translationPreferences": {"modelTier": "turbo", "accurateModel": "  ", "style": 1, "reading": "romaji", "sendsOnEnter": true}}"#
    ).translationPreferences
    #expect(broken.modelTier == .fast)
    #expect(broken.accurateModel == TranslationPreferences.defaultAccurateModel)
    #expect(broken.style == .natural)
    #expect(broken.reading == .hidden)
    #expect(broken.sendsOnEnter)

    var preferences = TranslationPreferences()
    preferences.accurateModel = "   "
    #expect(preferences.accurateModel == TranslationPreferences.defaultAccurateModel)
  }

  @Test("TRN-16: 高速は整形用モデル名、高精度は高精度のモデル名を使う")
  func translationResolvedModel() {
    var preferences = TranslationPreferences(accurateModel: "claude-opus-5-5")
    #expect(preferences.resolvedModel(refinementModel: "claude-haiku-5-5") == "claude-haiku-5-5")
    preferences.modelTier = .accurate
    #expect(preferences.resolvedModel(refinementModel: "claude-haiku-5-5") == "claude-opus-5-5")
  }

  @Test("TRN-06, TRN-09, #442: 直近の状況は新しい順に5件まで覚え、同じ文は先頭へ移し、空・200文字を超える文は足さない")
  func translationRecentSituations() throws {
    var preferences = TranslationPreferences()
    func remember(_ situation: String) -> Bool { preferences.rememberSituation(situation) }
    #expect(preferences.recentSituations.isEmpty)

    #expect(remember("  上司あて  "))
    #expect(remember("同僚あて"))
    #expect(preferences.recentSituations == ["同僚あて", "上司あて"])
    // 同じ文は先頭へ移す。先頭のままなら変えない
    #expect(remember("上司あて"))
    #expect(preferences.recentSituations == ["上司あて", "同僚あて"])
    #expect(!remember("上司あて"))
    // 空・空白だけ・上限を超える文は足さない
    #expect(!remember(" \n"))
    #expect(!remember(String(repeating: "あ", count: 201)))
    #expect(remember(String(repeating: "あ", count: 200)))

    for index in 1...6 { preferences.rememberSituation("状況\(index)") }
    #expect(preferences.recentSituations == ["状況6", "状況5", "状況4", "状況3", "状況2"])

    var settings = AppSettings()
    settings.translationPreferences = preferences
    #expect(
      try roundTrip(settings).translationPreferences.recentSituations
        == preferences.recentSituations)
  }

  @Test("TRN-06, #442: 保存された直近の状況は、読むときも空・上限超え・重複を除いて5件までにし、読めなければ空にする")
  func translationRecentSituationsDecoding() throws {
    let long = String(repeating: "い", count: 201)
    let decoded = try decode(
      #"{"version": 2, "translationPreferences": {"recentSituations": ["a", " ", "a", "\#(long)", "b", "c", "d", "e", "f"]}}"#
    ).translationPreferences
    #expect(decoded.recentSituations == ["a", "b", "c", "d", "e"])

    let broken = try decode(
      #"{"version": 2, "translationPreferences": {"recentSituations": [1, 2], "lastTarget": "es"}}"#
    ).translationPreferences
    #expect(broken.recentSituations.isEmpty)
    #expect(broken.lastTarget == "es")
  }

  @Test("TRN-11, #442: 文字列表現・リフレクションには直近の状況の本文を出さず、件数だけを出す")
  func translationRecentSituationsAreRedacted() {
    var settings = AppSettings()
    settings.translationPreferences.rememberSituation("社外秘の相手あて")
    let texts = [
      String(describing: settings), String(reflecting: settings),
      String(describing: settings.translationPreferences),
      String(reflecting: settings.translationPreferences),
      Mirror(reflecting: settings.translationPreferences).children.map { "\($0.value)" }
        .joined(),
    ]
    for text in texts {
      #expect(!text.contains("社外秘"))
    }
    #expect(String(describing: settings.translationPreferences).contains("recentSituations: 1"))
  }

  @Test("ASK-03, CTX-03, #446: 気軽に聞くの設定は既定（整形用モデル名・スタイルを添える）で、保存・復元できる")
  func askPreferencesRoundTrip() throws {
    let defaults = AppSettings().askPreferences
    #expect(defaults.model == nil)
    #expect(defaults.resolvedModel(refinementModel: "refine") == "refine")
    #expect(defaults.usesAppStyle)

    var settings = AppSettings()
    settings.askPreferences = AskPreferences(model: " ask-model ", usesAppStyle: false)
    let decoded = try roundTrip(settings).askPreferences
    // 前後の空白は除く
    #expect(decoded.model == "ask-model")
    #expect(decoded.resolvedModel(refinementModel: "refine") == "ask-model")
    #expect(!decoded.usesAppStyle)
    // 空のモデル名は整形用モデル名を使う
    #expect(AskPreferences(model: "  ").model == nil)
  }

  @Test("ASK-03, #446: 気軽に聞くの設定のない・読めない項目は、項目ごとに既定値で読み、ほかの項目は残す")
  func askPreferencesFallback() throws {
    let missing = try decode(#"{"version": 2, "historyEnabled": true}"#)
    #expect(missing.askPreferences == AskPreferences())
    #expect(missing.historyEnabled)

    let broken = try decode(
      #"{"version": 2, "askPreferences": {"model": 3, "usesAppStyle": "no", "attachesSelectionAutomatically": true}}"#
    ).askPreferences
    #expect(broken.model == nil)
    #expect(broken.usesAppStyle)
    // なくした「選択テキストを自動で添える」（ASK-11）の保存済みの値は読み捨て、ほかの項目は読む
    let legacy = try decode(
      #"{"version": 2, "askPreferences": {"model": "m", "attachesSelectionAutomatically": true}}"#
    ).askPreferences
    #expect(legacy == AskPreferences(model: "m"))
    #expect(try roundTrip(AppSettings()).askPreferences == AskPreferences())

    let notObject = try decode(#"{"version": 2, "askPreferences": 1}"#)
    #expect(notObject.askPreferences == AskPreferences())
  }

  @Test("TRN-01, ASK-01: 翻訳・気軽に聞くは既定でオフ・未割り当てで、保存・復元でき、ない・読めない値はオフ・未割り当てで読む")
  func translationAndAskDefaults() throws {
    let defaults = AppSettings()
    #expect(!defaults.translationEnabled)
    #expect(defaults.translationShortcut == nil)
    #expect(!defaults.askEnabled)
    #expect(defaults.askShortcut == nil)

    let translation = KeyCombination(key: .space, modifiers: [.control, .shift])
    let ask = KeyCombination(key: .space, modifiers: [.command, .shift])
    let decoded = try roundTrip(
      AppSettings(
        translationEnabled: true, translationShortcut: translation, askEnabled: true,
        askShortcut: ask))
    #expect(decoded.translationEnabled)
    #expect(decoded.translationShortcut == translation)
    #expect(decoded.askEnabled)
    #expect(decoded.askShortcut == ask)

    let stored = try decode(#"{"version": 2, "historyEnabled": true}"#)
    #expect(!stored.translationEnabled)
    #expect(stored.translationShortcut == nil)
    #expect(!stored.askEnabled)
    #expect(stored.askShortcut == nil)
    #expect(stored.historyEnabled)

    let broken = try decode(
      #"{"version": 2, "translationEnabled": "yes", "askShortcut": {"key": "", "modifiers": 0}, "historyEnabled": true}"#
    )
    #expect(!broken.translationEnabled)
    #expect(broken.askShortcut == nil)
    #expect(broken.historyEnabled)
  }

  @Test("AC-14: Edit Mode のショートカットは既定で未割り当て（Edit Mode を使わない）")
  func editModeShortcutDefaultsToUnassigned() {
    #expect(AppSettings().editModeShortcut == nil)
  }

  @Test("AC-14: Edit Mode のショートカットを保存・復元でき、ない保存値・読めない値は未割り当てで読む")
  func editModeShortcutRoundTripsAndMigrates() throws {
    let shortcut = KeyCombination(key: .space, modifiers: [.option, .control])
    let decoded = try roundTrip(
      AppSettings(
        recordingShortcut: KeyCombination(key: .space, modifiers: [.option]),
        editModeShortcut: shortcut))
    #expect(decoded.editModeShortcut == shortcut)
    #expect(decoded.recordingShortcut == KeyCombination(key: .space, modifiers: [.option]))

    // Edit Mode のショートカットを足す前に保存した版 2 の値は、ほかの項目を変えずに未割り当てで読む
    let stored = try decode(
      """
      {
        "version": 2,
        "historyEnabled": true,
        "recordingShortcut": {"key": "space", "modifiers": 2}
      }
      """)
    #expect(stored.editModeShortcut == nil)
    #expect(stored.historyEnabled)
    #expect(stored.recordingShortcut == KeyCombination(key: .space, modifiers: [.option]))

    let broken = try decode(
      #"{"version": 2, "historyEnabled": true, "editModeShortcut": {"key": "", "modifiers": 0}}"#)
    #expect(broken.editModeShortcut == nil)
    #expect(broken.historyEnabled)
  }

  @Test("4章, #188: クラウド STT は既定で無効（ローカルのエンジン）")
  func cloudSpeechRecognitionDefaultsToDisabled() {
    #expect(!AppSettings().cloudSpeechRecognitionEnabled)
  }

  @Test("4章, #188: クラウド STT の選択を保存・復元でき、ない保存値・読めない値は無効で読む")
  func cloudSpeechRecognitionRoundTripsAndMigrates() throws {
    let decoded = try roundTrip(AppSettings(cloudSpeechRecognitionEnabled: true))
    #expect(decoded.cloudSpeechRecognitionEnabled)

    // クラウド STT の項目を足す前に保存した版 2 の値は、ほかの項目を変えずに無効で読む
    let stored = try decode(#"{"version": 2, "historyEnabled": true}"#)
    #expect(!stored.cloudSpeechRecognitionEnabled)
    #expect(stored.historyEnabled)

    let broken = try decode(
      #"{"version": 2, "historyEnabled": true, "cloudSpeechRecognitionEnabled": "yes"}"#)
    #expect(!broken.cloudSpeechRecognitionEnabled)
    #expect(broken.historyEnabled)

    // 版 1 にはない項目のため、版 1 の保存値では読まない
    let version1 = try decode(#"{"version": 1, "cloudSpeechRecognitionEnabled": true}"#)
    #expect(!version1.cloudSpeechRecognitionEnabled)
  }

  @Test("TXT-05, #289: 記号の名前の変換は既定でオン、オフにした記号はなし")
  func spokenSymbolDefaults() {
    let settings = AppSettings()
    #expect(settings.spokenSymbolConversionEnabled)
    #expect(settings.disabledSpokenSymbols.isEmpty)
  }

  @Test("TXT-05, #289: 記号の名前の変換の設定を保存・復元でき、ない保存値・読めない値は既定で読む")
  func spokenSymbolSettingsRoundTripAndMigrate() throws {
    let decoded = try roundTrip(
      AppSettings(
        spokenSymbolConversionEnabled: false, disabledSpokenSymbols: ["slash", "hyphen"]))
    #expect(!decoded.spokenSymbolConversionEnabled)
    #expect(decoded.disabledSpokenSymbols == ["hyphen", "slash"])

    // 項目を足す前に保存した版 2 の値は、ほかの項目を変えずに既定で読む（版を上げない）
    let stored = try decode(#"{"version": 2, "historyEnabled": true}"#)
    #expect(stored.spokenSymbolConversionEnabled)
    #expect(stored.disabledSpokenSymbols.isEmpty)
    #expect(stored.historyEnabled)

    let broken = try decode(
      #"{"version": 2, "historyEnabled": true, "spokenSymbolConversionEnabled": "no", "disabledSpokenSymbols": "slash"}"#
    )
    #expect(broken.spokenSymbolConversionEnabled)
    #expect(broken.disabledSpokenSymbols.isEmpty)
    #expect(broken.historyEnabled)

    // 文字列でない要素だけを除き、表から消えた記号の名前も残す（変換に使うときに無視する）
    let mixed = try decode(
      #"{"version": 2, "disabledSpokenSymbols": ["slash", 1, "removedSymbol", "slash", " "]}"#)
    #expect(mixed.disabledSpokenSymbols == ["removedSymbol", "slash"])
  }

  @Test("CTX-01, #315: 無効にした区分を保存・復元し、判定器に渡す。ない値は空、知らない識別子は残して判定では無視する")
  func disabledStyleGroups() throws {
    #expect(AppSettings().disabledStyleGroups.isEmpty)
    let settings = AppSettings(disabledStyleGroups: [
      "terminal", "chat", "chat", " ", "removedGroup",
    ])
    #expect(settings.disabledStyleGroups == ["chat", "removedGroup", "terminal"])
    #expect(settings.contextStyleResolver.app.disabledGroups == [.chat, .terminal])
    #expect(try roundTrip(settings).disabledStyleGroups == ["chat", "removedGroup", "terminal"])

    // 項目を足す前に保存した版 2 の値は、ほかの項目を変えずに空で読む（版を上げない）
    let stored = try decode(#"{"version": 2, "historyEnabled": true}"#)
    #expect(stored.disabledStyleGroups.isEmpty)
    #expect(stored.historyEnabled)
    let broken = try decode(
      #"{"version": 2, "historyEnabled": true, "disabledStyleGroups": "chat"}"#)
    #expect(broken.disabledStyleGroups.isEmpty)
    #expect(broken.historyEnabled)
    let mixed = try decode(#"{"version": 2, "disabledStyleGroups": ["mail", 1]}"#)
    #expect(mixed.disabledStyleGroups == ["mail"])
  }

  @Test("#311: HUD の見た目は既定でコンパクト。保存・復元でき、ない・知らない値はコンパクトで読む")
  func hudStyleDefaultsAndMigration() throws {
    #expect(AppSettings().hudStyle == .compact)
    #expect(try roundTrip(AppSettings(hudStyle: .detailed)).hudStyle == .detailed)

    // 項目を足す前に保存した版 2 の値は、ほかの項目を変えずにコンパクトで読む（版を上げない）
    let stored = try decode(#"{"version": 2, "historyEnabled": true}"#)
    #expect(stored.hudStyle == .compact)
    #expect(stored.historyEnabled)

    let unknown = try decode(#"{"version": 2, "historyEnabled": true, "hudStyle": "huge"}"#)
    #expect(unknown.hudStyle == .compact)
    #expect(unknown.historyEnabled)
  }

  @Test("REC-03: HUD は既定で下・小さめ。保存・復元でき、ない・読めない値は既定で読む")
  func hudPlacementAndSizeDefaultsAndMigration() throws {
    #expect(AppSettings().hudPlacement == .bottom)
    #expect(AppSettings().hudSize == .small)
    let saved = try roundTrip(AppSettings(hudPlacement: .bottomTrailing, hudSize: .standard))
    #expect(saved.hudPlacement == .bottomTrailing)
    #expect(saved.hudSize == .standard)

    // 項目を足す前に保存した版 2 の値は、ほかの項目を変えずに既定で読む（版を上げない）
    let stored = try decode(#"{"version": 2, "historyEnabled": true}"#)
    #expect(stored.hudPlacement == .bottom)
    #expect(stored.hudSize == .small)
    #expect(stored.historyEnabled)

    let unknown = try decode(
      #"{"version": 2, "historyEnabled": true, "hudPlacement": "left", "hudSize": 3}"#)
    #expect(unknown.hudPlacement == .bottom)
    #expect(unknown.hudSize == .small)
    #expect(unknown.historyEnabled)
  }

  @Test("REC-07: 入力感度は既定で標準。保存・復元でき、ない・読めない・知らない値は標準で読む")
  func inputSensitivityDefaultsAndMigration() throws {
    #expect(AppSettings().inputSensitivity == .standard)
    for sensitivity in InputSensitivity.allCases {
      #expect(
        try roundTrip(AppSettings(inputSensitivity: sensitivity)).inputSensitivity == sensitivity)
    }

    // 項目を足す前に保存した版 2 の値は、ほかの項目を変えずに標準で読む（版を上げない）
    let stored = try decode(#"{"version": 2, "historyEnabled": true}"#)
    #expect(stored.inputSensitivity == .standard)
    #expect(stored.historyEnabled)
    // 版 1 の保存値も標準で読む
    #expect(try decode(#"{"historyEnabled": true}"#).inputSensitivity == .standard)

    let unknown = try decode(
      #"{"version": 2, "historyEnabled": true, "inputSensitivity": "extreme"}"#)
    #expect(unknown.inputSensitivity == .standard)
    #expect(unknown.historyEnabled)
    let broken = try decode(#"{"version": 2, "historyEnabled": true, "inputSensitivity": 4}"#)
    #expect(broken.inputSensitivity == .standard)
    #expect(broken.historyEnabled)
  }

  @Test("REC-03: 効果音は既定でオン。保存・復元でき、ない・読めない値はオンで読む")
  func sessionSoundsDefaultsAndMigration() throws {
    #expect(AppSettings().sessionSoundsEnabled)
    #expect(try !roundTrip(AppSettings(sessionSoundsEnabled: false)).sessionSoundsEnabled)

    // 項目を足す前に保存した版 2 の値は、ほかの項目を変えずにオンで読む（版を上げない）
    let stored = try decode(#"{"version": 2, "historyEnabled": true}"#)
    #expect(stored.sessionSoundsEnabled)
    #expect(stored.historyEnabled)

    let broken = try decode(
      #"{"version": 2, "historyEnabled": true, "sessionSoundsEnabled": "no"}"#)
    #expect(broken.sessionSoundsEnabled)
    #expect(broken.historyEnabled)
  }

  @Test("PET-01, #317: ペットは既定でオフ・ねこ・中・HUD の横・待機中も出す。保存・復元できる")
  func petDefaultsAndRoundTrip() throws {
    let settings = AppSettings()
    #expect(!settings.petEnabled)
    #expect(settings.petID == "cat")
    #expect(settings.petSize == .medium)
    #expect(settings.petPlacement == .besideHUD)
    #expect(!settings.petOnlyWhileActive)

    let restored = try roundTrip(
      AppSettings(
        petEnabled: true, petID: "custom-1", petSize: .large, petPlacement: .screenCorner,
        petOnlyWhileActive: true))
    #expect(restored.petEnabled)
    #expect(restored.petID == "custom-1")
    #expect(restored.petSize == .large)
    #expect(restored.petPlacement == .screenCorner)
    #expect(restored.petOnlyWhileActive)
  }

  @Test("#317: ペットの項目がない・読めない保存値は、ほかの項目を変えずに既定で読む（版を上げない）")
  func petMigrationFallsBackToDefaults() throws {
    let stored = try decode(#"{"version": 2, "historyEnabled": true}"#)
    #expect(!stored.petEnabled)
    #expect(stored.petID == AppSettings.defaultPetID)
    #expect(stored.petSize == .medium)
    #expect(stored.petPlacement == .besideHUD)
    #expect(!stored.petOnlyWhileActive)
    #expect(stored.historyEnabled)

    // 版番号のない（版 1 の）保存値も既定で読む
    let version1 = try decode(#"{"historyEnabled": true}"#)
    #expect(!version1.petEnabled)
    #expect(version1.petID == AppSettings.defaultPetID)
    #expect(version1.petSize == .medium)
    #expect(version1.petPlacement == .besideHUD)
    #expect(!version1.petOnlyWhileActive)

    let broken = try decode(
      #"""
      {"version": 2, "historyEnabled": true, "petEnabled": "yes", "petID": 3,
       "petSize": "huge", "petPlacement": "floating", "petOnlyWhileActive": 1}
      """#)
    #expect(!broken.petEnabled)
    #expect(broken.petID == AppSettings.defaultPetID)
    #expect(broken.petSize == .medium)
    #expect(broken.petPlacement == .besideHUD)
    #expect(!broken.petOnlyWhileActive)
    #expect(broken.historyEnabled)
  }

  @Test("PET-03, #331: ペットの位置は既定で持たず、保存・復元できる。ない・読めない・有限でない値は持たない")
  func petPosition() throws {
    #expect(AppSettings().petPosition == nil)
    let restored = try roundTrip(AppSettings(petPosition: PetPosition(x: -120.5, y: 300)))
    #expect(restored.petPosition == PetPosition(x: -120.5, y: 300))

    // 動かしていないときは保存値に項目を書かない
    let data = try JSONEncoder().encode(AppSettings())
    let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(object["petPosition"] == nil)

    let stored = try decode(#"{"version": 2, "historyEnabled": true}"#)
    #expect(stored.petPosition == nil)
    #expect(stored.historyEnabled)
    let broken = try decode(#"{"version": 2, "historyEnabled": true, "petPosition": {"x": "a"}}"#)
    #expect(broken.petPosition == nil)
    #expect(broken.historyEnabled)

    #expect(AppSettings(petPosition: PetPosition(x: .infinity, y: 0)).petPosition == nil)
    var settings = AppSettings(petPosition: PetPosition(x: 1, y: 2))
    settings.petPosition = PetPosition(x: 0, y: .nan)
    #expect(settings.petPosition == nil)
  }

  @Test("PET-02, #317: ペットの識別子は前後の空白を除き、空なら既定。知らない識別子は残す")
  func petIDNormalization() throws {
    #expect(AppSettings(petID: "  dog \n").petID == "dog")
    #expect(AppSettings(petID: "   ").petID == AppSettings.defaultPetID)

    var settings = AppSettings()
    settings.petID = ""
    #expect(settings.petID == AppSettings.defaultPetID)
    settings.petID = " future-pet "
    #expect(settings.petID == "future-pet")

    #expect(try decode(#"{"version": 2, "petID": "  "}"#).petID == AppSettings.defaultPetID)
    #expect(try decode(#"{"version": 2, "petID": " slime "}"#).petID == "slime")
  }

  @Test("AI-01, #50: クラウド整形の送信先は既定で Claude、ChatGPT のモデル名は既定で未選択")
  func cloudRefinementProviderDefaults() {
    let settings = AppSettings()
    #expect(settings.cloudRefinementProvider == .claude)
    #expect(settings.chatGPTRefinementModel.isEmpty)
  }

  @Test("AI-01, #50: 送信先とモデル名を保存・復元でき、ない保存値・読めない値は Claude・未選択で読む")
  func cloudRefinementProviderRoundTripsAndMigrates() throws {
    let decoded = try roundTrip(
      AppSettings(cloudRefinementProvider: .chatGPTSignIn, chatGPTRefinementModel: " model-x "))
    #expect(decoded.cloudRefinementProvider == .chatGPTSignIn)
    #expect(decoded.chatGPTRefinementModel == "model-x")

    // 項目を足す前に保存した版 2 の値は、ほかの項目を変えずに既定値で読む
    let stored = try decode(#"{"version": 2, "historyEnabled": true}"#)
    #expect(stored.cloudRefinementProvider == .claude)
    #expect(stored.chatGPTRefinementModel.isEmpty)
    #expect(stored.historyEnabled)

    let broken = try decode(
      #"{"version": 2, "cloudRefinementProvider": "unknown", "chatGPTRefinementModel": 1}"#)
    #expect(broken.cloudRefinementProvider == .claude)
    #expect(broken.chatGPTRefinementModel.isEmpty)

    // 版 1 にはない項目のため、版 1 の保存値では読まない
    let version1 = try decode(#"{"version": 1, "cloudRefinementProvider": "chatGPTSignIn"}"#)
    #expect(version1.cloudRefinementProvider == .claude)
  }

  @Test("AI-01, AI-07, #58: OpenAI API キー方式の送信先とモデル名を保存・復元でき、ない保存値・読めない値は未選択で読む")
  func openAIAPIKeyProviderRoundTripsAndMigrates() throws {
    #expect(AppSettings().openAIRefinementModel.isEmpty)

    let decoded = try roundTrip(
      AppSettings(cloudRefinementProvider: .openAIAPIKey, openAIRefinementModel: " model-y "))
    #expect(decoded.cloudRefinementProvider == .openAIAPIKey)
    #expect(decoded.openAIRefinementModel == "model-y")
    // Sign in with ChatGPT のモデル名とは別に持つ
    #expect(decoded.chatGPTRefinementModel.isEmpty)

    // 項目を足す前に保存した版 2 の値は、ほかの項目を変えずに未選択で読む
    let stored = try decode(#"{"version": 2, "cloudRefinementProvider": "chatGPTSignIn"}"#)
    #expect(stored.cloudRefinementProvider == .chatGPTSignIn)
    #expect(stored.openAIRefinementModel.isEmpty)

    let broken = try decode(#"{"version": 2, "openAIRefinementModel": 1}"#)
    #expect(broken.openAIRefinementModel.isEmpty)

    var settings = AppSettings()
    settings.openAIRefinementModel = "  model-z\n"
    #expect(settings.openAIRefinementModel == "model-z")
  }

  @Test("REC-01, REC-06, AI-04, 7章: 処理中の押下は何もしない・Esc でキャンセルする・クラウドを切り替えない・一時音声は24時間が既定")
  func issue199Defaults() {
    let settings = AppSettings()
    #expect(settings.recordingPressWhileProcessing == .ignore)
    #expect(settings.escapeCancelEnabled)
    #expect(!settings.cloudRefinementFallbackEnabled)
    #expect(settings.temporaryAudioRetentionHours == 24)
    #expect(AppSettings.defaultTemporaryAudioRetentionHours == 24)
  }

  @Test("REC-01, REC-06, AI-04, 7章: #199 で足した項目を保存・復元でき、ない保存値・読めない値は既定値で読む")
  func issue199SettingsRoundTripAndMigrate() throws {
    let decoded = try roundTrip(
      AppSettings(
        recordingPressWhileProcessing: .confirmCancel, escapeCancelEnabled: false,
        cloudRefinementFallbackEnabled: true, temporaryAudioRetentionHours: 72))
    #expect(decoded.recordingPressWhileProcessing == .confirmCancel)
    #expect(!decoded.escapeCancelEnabled)
    #expect(decoded.cloudRefinementFallbackEnabled)
    #expect(decoded.temporaryAudioRetentionHours == 72)

    // 項目を足す前に保存した版 2 の値は、ほかの項目を変えずに既定値で読む
    let stored = try decode(#"{"version": 2, "historyEnabled": true}"#)
    #expect(stored == AppSettings(historyEnabled: true))

    let broken = try decode(
      #"""
      {"version": 2, "historyEnabled": true, "recordingPressWhileProcessing": "unknown",
       "escapeCancelEnabled": "no", "cloudRefinementFallbackEnabled": "yes",
       "temporaryAudioRetentionHours": "24"}
      """#)
    #expect(broken == AppSettings(historyEnabled: true))

    // 版 1 にはない項目のため、版 1 の保存値では読まない
    let version1 = try decode(
      #"{"version": 1, "cloudRefinementFallbackEnabled": true, "temporaryAudioRetentionHours": 2}"#)
    #expect(!version1.cloudRefinementFallbackEnabled)
    #expect(version1.temporaryAudioRetentionHours == 24)
  }

  @Test(
    "7章, AC-10: 一時音声の保持期限は 1〜168 時間だけを受け付け、範囲外は既定の24時間に戻す",
    arguments: [0, -1, 169, 10_000])
  func invalidRetentionHoursReverted(hours: Int) throws {
    #expect(AppSettings(temporaryAudioRetentionHours: hours).temporaryAudioRetentionHours == 24)
    var settings = AppSettings(temporaryAudioRetentionHours: 6)
    settings.temporaryAudioRetentionHours = hours
    #expect(settings.temporaryAudioRetentionHours == 24)
    let stored = try decode(#"{"version": 2, "temporaryAudioRetentionHours": \#(hours)}"#)
    #expect(stored.temporaryAudioRetentionHours == 24)
  }

  @Test("7章, AC-10: 範囲の両端の保持期限は受け付ける", arguments: [1, 168])
  func retentionHoursBounds(hours: Int) throws {
    let decoded = try roundTrip(AppSettings(temporaryAudioRetentionHours: hours))
    #expect(decoded.temporaryAudioRetentionHours == hours)
  }

  @Test("2.2節, TXT-01: 入力モードは既定で Instant、整形モードは既定で Natural")
  func inputAndRefinementModeDefaults() {
    let settings = AppSettings()

    #expect(settings.inputMode == .instant)
    #expect(settings.refinementMode == .natural)
  }

  @Test("6章: モデル保持モードは既定でバランスモード、高速モードの保持は未許可")
  func modelRetentionDefaults() {
    let settings = AppSettings()

    #expect(settings.modelRetentionMode == .balanced)
    #expect(!settings.performanceRetentionAllowed)
  }

  @Test("AI-07: 整形用モデルの既定値は低遅延の小型モデル（Claude Haiku 5.5）")
  func defaultRefinementModelIsSmallModel() {
    #expect(AppSettings.defaultRefinementModel == "claude-haiku-5-5")
    #expect(AppSettings().refinementModel == "claude-haiku-5-5")
  }

  @Test("2.3節: 現在の版は 2")
  func currentVersionIs2() {
    #expect(AppSettings.currentVersion == 2)
    #expect(AppSettings().version == 2)
  }

  // MARK: - 保存・復元

  @Test("2.1節, 2.2節, 2.3節, 5章, 6章, 7章: すべての項目を保存・復元できる")
  func allPropertiesRoundTrip() throws {
    let budget = try #require(MonthlyBudgetSetting(limitAmount: Decimal(20), currencyCode: "USD"))
    let original = AppSettings(
      maxRecordingDuration: 600,
      recordingTrigger: .pushToTalk,
      recordingShortcut: KeyCombination(key: .space, modifiers: [.option]),
      inputMode: .realtimePreview,
      refinementMode: .structured,
      refinementEngine: .cloudAI,
      appStyleOverrides: ["com.apple.terminal": .command, "com.microsoft.word": .document],
      siteIdentificationAllowed: true,
      siteStyleOverrides: ["mail.example.com": .polite],
      refinementModel: "model-a",
      priceTable: try priceTable(),
      monthlyBudget: budget,
      consentState: grantedConsent(),
      historyEnabled: true,
      modelRetentionMode: .performance,
      performanceRetentionAllowed: true,
      excludedApps: ["com.example.Secret"])

    let decoded = try roundTrip(original)

    #expect(decoded == original)
    #expect(decoded.version == AppSettings.currentVersion)
    #expect(decoded.consentState.allows(.textRefinement(.claude)))
    #expect(decoded.consentState.allows(.speechRecognition))
    #expect(!decoded.consentState.allows(.textRefinement(.chatGPT)))
  }

  @Test(
    "REC-02: 修飾キー単独の録音ショートカットも保存・復元できる（割り当てられるかは利用時に判定する）")
  func modifierOnlyShortcutRoundTrips() throws {
    let fnOnly = try #require(KeyCombination(modifierOnly: [.function]))

    let decoded = try roundTrip(AppSettings(recordingShortcut: fnOnly))

    #expect(decoded.recordingShortcut == fnOnly)
    #expect(decoded.recordingShortcut?.isModifierOnly == true)
  }

  @Test("2.2節, TXT-01, 6章: 新しい項目は選んだ値をそれぞれ保存・復元できる")
  func newSelectionsRoundTrip() throws {
    for mode in ShortcutTriggerMode.allCases {
      #expect(try roundTrip(AppSettings(recordingTrigger: mode)).recordingTrigger == mode)
    }
    for mode in InputMode.allCases {
      #expect(try roundTrip(AppSettings(inputMode: mode)).inputMode == mode)
    }
    for mode in RefinementModeSetting.allCases {
      #expect(try roundTrip(AppSettings(refinementMode: mode)).refinementMode == mode)
    }
    for mode in ModelRetentionModeSetting.allCases {
      #expect(try roundTrip(AppSettings(modelRetentionMode: mode)).modelRetentionMode == mode)
    }
  }

  @Test("2.2節, AC-15: 入力モードの Realtime Direct は保存値 realtimeDirect で読み書きする（既定は Instant）")
  func realtimeDirectInputModeIsStored() throws {
    #expect(AppSettings().inputMode == .instant)
    #expect(InputMode.realtimeDirect.rawValue == "realtimeDirect")
    let settings = try decode(#"{"version": 2, "inputMode": "realtimeDirect"}"#)
    #expect(settings.inputMode == .realtimeDirect)
  }

  @Test(
    "2.2節, AC-15: 知らない入力モードの保存値は Instant に倒す（Realtime Direct を推測で選ばない）",
    arguments: [#""realtimeDirectV2""#, #""RealtimeDirect""#, "1", "null"])
  func unknownInputModeFallsBackToInstant(value: String) throws {
    let settings = try decode(
      #"{"version": 2, "historyEnabled": true, "inputMode": \#(value)}"#)
    #expect(settings.inputMode == .instant)
    #expect(settings.historyEnabled)
  }

  @Test("AC-06: 撤回した同意は撤回のまま復元される")
  func revokedConsentRoundTrips() throws {
    var consentState = grantedConsent()
    consentState.revoke(.transmission(.textRefinement(.claude)))

    let decoded = try roundTrip(AppSettings(consentState: consentState))

    #expect(decoded.consentState.status(of: .transmission(.textRefinement(.claude))) == .revoked)
    #expect(!decoded.consentState.allows(.textRefinement(.claude)))
  }

  @Test("AI-05: 単価は小数を丸めずに復元される")
  func priceTableKeepsDecimalPrecision() throws {
    let decoded = try roundTrip(AppSettings(priceTable: try priceTable()))
    let price = try #require(decoded.priceTable.price(for: "model-a"))

    #expect(price.inputPerMillionTokens == Decimal(string: "0.8"))
    #expect(price.outputPerMillionTokens == Decimal(4))
    #expect(decoded.priceTable.currencyCode == "USD")
    #expect(decoded.priceTable.updatedOn == CalendarDay(year: 2026, month: 10, day: 1))
  }

  // MARK: - 正規化

  @Test(
    "REC-05: 範囲（1〜3600 秒）外・非有限の最大録音時間は既定値に戻す",
    arguments: [0, -100, 0.5, 3600.5, 1e300, 1e-300, .nan, .infinity])
  func invalidRecordingDurationReverted(value: Double) {
    #expect(AppSettings(maxRecordingDuration: value).maxRecordingDuration == 300)

    var settings = AppSettings(maxRecordingDuration: 600)
    settings.maxRecordingDuration = value
    #expect(settings.maxRecordingDuration == 300)
  }

  @Test("CTX-02: アプリ別上書きは bundle ID を小文字にそろえ、空の bundle ID を除く")
  func appStyleOverridesAreNormalized() {
    var settings = AppSettings(appStyleOverrides: ["Com.Apple.Terminal": .command, "": .polite])
    #expect(settings.appStyleOverrides == ["com.apple.terminal": .command])

    settings.appStyleOverrides["COM.TINYSPECK.SLACKMACGAP"] = .concise
    #expect(settings.appStyleOverrides["com.tinyspeck.slackmacgap"] == .concise)

    let resolver = AppStyleResolver(overrides: settings.appStyleOverrides)
    #expect(resolver.style(forBundleID: "com.apple.Terminal") == .command)
  }

  @Test("AI-07: 空白だけの整形用モデル名は既定値に戻す", arguments: ["", "  ", "\n"])
  func blankRefinementModelReverted(model: String) {
    #expect(
      AppSettings(refinementModel: model).refinementModel == AppSettings.defaultRefinementModel)

    var settings = AppSettings(refinementModel: "model-a")
    settings.refinementModel = model
    #expect(settings.refinementModel == AppSettings.defaultRefinementModel)
  }

  @Test("7章: 除外アプリは入力した表記のまま持ち、空白だけの値と大文字・小文字違いの重複を除く")
  func excludedAppsAreNormalized() {
    let settings = AppSettings(excludedApps: [
      "com.example.A", " ", "COM.EXAMPLE.A", "com.example.B",
    ])

    #expect(settings.excludedApps == ["com.example.A", "com.example.B"])
    let policy = SensitiveInputPolicy(excludedApps: Set(settings.excludedApps))
    let context = SensitiveInputContext(
      secureField: .off, secureEventInput: .off, app: "com.example.a")
    #expect(policy.decide(context).reasons == [.excludedApp])
  }

  @Test("AI-05: 単価表の通貨コードは大文字にそろえ、空なら未設定")
  func priceTableCurrencyIsNormalized() {
    #expect(PriceTableSetting(currencyCode: " jpy ").currencyCode == "JPY")
    #expect(PriceTableSetting(currencyCode: "  ").currencyCode == nil)
  }

  @Test(
    "AI-05: ISO 4217 の形（英字3文字）でない通貨コードは単価表・予算とも受け付けない",
    arguments: ["US", "DOLLARS", "U$D", "１２３", "ＵＳＤ", "12A"])
  func malformedCurrencyCodeIsRejected(code: String) throws {
    #expect(PriceTableSetting(currencyCode: code).currencyCode == nil)
    #expect(MonthlyBudgetSetting(limitAmount: 1, currencyCode: code) == nil)
    let json = #"{"version": 1, "monthlyBudget": {"limitAmount": 1, "currencyCode": "\#(code)"}}"#
    #expect(try decode(json).monthlyBudget == nil)
  }

  @Test("AI-05: 通貨が未設定の単価表は、載っているモデルでも単価を返さない")
  func priceTableWithoutCurrencyIsNotUsable() throws {
    let price = try #require(
      ModelPriceSetting(model: "m", inputPerMillionTokens: 1, outputPerMillionTokens: 1))
    let table = PriceTableSetting(currencyCode: nil, prices: [price])

    #expect(table.price(for: "m") == nil)
  }

  @Test("AI-05: 同じモデルの単価が重複したら、どれが正しいか決められないため単価表から除く")
  func duplicateModelPricesAreRemoved() throws {
    let a1 = try #require(
      ModelPriceSetting(model: "a", inputPerMillionTokens: 1, outputPerMillionTokens: 1))
    let a2 = try #require(
      ModelPriceSetting(model: "a", inputPerMillionTokens: 2, outputPerMillionTokens: 2))
    let b = try #require(
      ModelPriceSetting(model: "b", inputPerMillionTokens: 3, outputPerMillionTokens: 3))
    let table = PriceTableSetting(currencyCode: "USD", prices: [a1, b, a2])

    #expect(table.prices == [b])
    #expect(table.price(for: "a") == nil)
  }

  @Test("AI-05: 空のモデル名・負・非数の単価は作れない")
  func invalidModelPriceIsRejected() {
    #expect(
      ModelPriceSetting(model: "", inputPerMillionTokens: 1, outputPerMillionTokens: 1) == nil)
    #expect(
      ModelPriceSetting(model: "m", inputPerMillionTokens: -1, outputPerMillionTokens: 1) == nil)
    #expect(
      ModelPriceSetting(model: "m", inputPerMillionTokens: 1, outputPerMillionTokens: -1) == nil)
    #expect(
      ModelPriceSetting(model: "m", inputPerMillionTokens: .nan, outputPerMillionTokens: 1) == nil)
  }

  @Test("AI-05: 単価表の更新日は月・日の範囲外を作れない")
  func invalidCalendarDayIsRejected() {
    #expect(CalendarDay(year: 2026, month: 13, day: 1) == nil)
    #expect(CalendarDay(year: 2026, month: 0, day: 1) == nil)
    #expect(CalendarDay(year: 2026, month: 1, day: 32) == nil)
    #expect(CalendarDay(year: 2026, month: 1, day: 0) == nil)
  }

  @Test("AI-04, AI-05: 月次予算は 0（費用をかけない）を許し、負・非数・通貨なしは作れない")
  func monthlyBudgetValidation() {
    #expect(MonthlyBudgetSetting(limitAmount: 0, currencyCode: "JPY")?.limitAmount == 0)
    #expect(MonthlyBudgetSetting(limitAmount: 100, currencyCode: " usd ")?.currencyCode == "USD")
    #expect(MonthlyBudgetSetting(limitAmount: -1, currencyCode: "JPY") == nil)
    #expect(MonthlyBudgetSetting(limitAmount: .nan, currencyCode: "JPY") == nil)
    #expect(MonthlyBudgetSetting(limitAmount: 100, currencyCode: " ") == nil)
  }

  // MARK: - 壊れた値・未知の版

  @Test("2.3節: 不足した値は既定値で復元される")
  func missingValuesRevertToDefaults() throws {
    #expect(try decode(#"{"version": 1}"#) == AppSettings())
    #expect(try decode(#"{"version": 2}"#) == AppSettings())
  }

  @Test("2.3節: 版番号がない保存値は版 1 として読み、現在の版に移行する")
  func missingVersionIsReadAsVersion1() throws {
    let settings = try decode(#"{"maxRecordingDuration": 600}"#)

    #expect(settings.version == AppSettings.currentVersion)
    #expect(settings.maxRecordingDuration == 600)
  }

  @Test("2.3節, AC-06: 版 1 の保存値は値を保ったまま版 2 に移行し、追加した項目は既定値になる")
  func version1MigratesToVersion2() throws {
    let budget = try #require(MonthlyBudgetSetting(limitAmount: Decimal(20), currencyCode: "USD"))
    let version1 = AppSettings(
      maxRecordingDuration: 600,
      refinementEngine: .cloudAI,
      appStyleOverrides: ["com.apple.terminal": .command],
      refinementModel: "claude-3-5-sonnet-20241022",
      priceTable: try priceTable(),
      monthlyBudget: budget,
      consentState: grantedConsent(),
      historyEnabled: true,
      excludedApps: ["com.example.Secret"])
    // 版 1 で保存した形（版 2 で追加した項目がなく、version が 1）。単価の小数を丸めないよう文字列で組み立てる
    func json<T: Encodable>(_ value: T) throws -> String {
      String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
    }
    let stored = """
      {
        "version": 1,
        "maxRecordingDuration": 600,
        "refinementEngine": "cloudAI",
        "appStyleOverrides": \(try json(version1.appStyleOverrides)),
        "refinementModel": "claude-3-5-sonnet-20241022",
        "priceTable": \(try json(version1.priceTable)),
        "monthlyBudget": \(try json(budget)),
        "consentState": \(try json(version1.consentState)),
        "historyEnabled": true,
        "excludedApps": ["com.example.Secret"]
      }
      """

    let migrated = try decode(stored)

    var expected = version1
    expected.refinementModel = AppSettings.defaultRefinementModel
    #expect(migrated == expected)
    #expect(migrated.version == 2)
    #expect(migrated.consentState.allows(.textRefinement(.claude)))
    #expect(migrated.recordingTrigger == .toggle)
    #expect(migrated.recordingShortcut == nil)
    #expect(migrated.inputMode == .instant)
    #expect(migrated.refinementMode == .natural)
    #expect(migrated.modelRetentionMode == .balanced)
    #expect(!migrated.performanceRetentionAllowed)
  }

  @Test("AI-07: 版 1 の旧既定モデル名（提供終了）は新しい既定値に移行し、利用者が選んだモデル名は保つ")
  func version1DefaultModelIsMigrated() throws {
    let oldDefault = try decode(
      #"{"version": 1, "refinementModel": "claude-3-5-sonnet-20241022"}"#)
    let chosen = try decode(#"{"version": 1, "refinementModel": "model-a"}"#)

    #expect(oldDefault.refinementModel == AppSettings.defaultRefinementModel)
    #expect(chosen.refinementModel == "model-a")
  }

  @Test("AI-07: 版 2 で保存したモデル名は、旧既定値と同じでも書き換えない（利用者が選んだ値）")
  func version2ModelIsKept() throws {
    let settings = try decode(
      #"{"version": 2, "refinementModel": "claude-3-5-sonnet-20241022"}"#)

    #expect(settings.refinementModel == "claude-3-5-sonnet-20241022")
  }

  @Test("2.3節, 6章: 版 1 の保存値に版 2 の項目があっても読まない（版 1 にない許可を作らない）")
  func version1IgnoresVersion2Fields() throws {
    let settings = try decode(
      """
      {
        "version": 1,
        "historyEnabled": true,
        "recordingTrigger": "pushToTalk",
        "recordingShortcut": {"key": "space", "modifiers": 2},
        "editModeShortcut": {"key": "space", "modifiers": 6},
        "inputMode": "realtimePreview",
        "refinementMode": "raw",
        "modelRetentionMode": "performance",
        "performanceRetentionAllowed": true
      }
      """)

    #expect(settings == AppSettings(historyEnabled: true))
  }

  @Test(
    "2.3節, AC-06: 未知の版は既定値で復元し、同意は未同意に倒す",
    arguments: ["3", "999", "0", "-1", "\"1\"", "\"2\"", "null", "1.5", "2.5"])
  func unknownVersionRevertsToDefaults(version: String) throws {
    let stored = try JSONEncoder().encode(
      AppSettings(
        maxRecordingDuration: 600, recordingTrigger: .pushToTalk,
        recordingShortcut: KeyCombination(key: .space, modifiers: [.option]),
        inputMode: .realtimePreview, refinementMode: .raw, refinementEngine: .cloudAI,
        consentState: grantedConsent(), historyEnabled: true, modelRetentionMode: .performance,
        performanceRetentionAllowed: true))
    var object = try #require(JSONSerialization.jsonObject(with: stored) as? [String: Any])
    object["version"] = try JSONSerialization.jsonObject(
      with: Data(version.utf8), options: .fragmentsAllowed)
    let json = String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)

    let settings = try decode(json)

    #expect(settings == AppSettings())
    #expect(!settings.consentState.allows(.textRefinement(.claude)))
  }

  @Test("2.3節: 型が合わない値は、その項目だけ既定値に戻す", arguments: [1, 2])
  func mismatchedTypesRevertPerField(version: Int) throws {
    let settings = try decode(
      """
      {
        "version": \(version),
        "maxRecordingDuration": "long",
        "refinementEngine": "unknownEngine",
        "appStyleOverrides": ["not", "a", "map"],
        "refinementModel": 42,
        "priceTable": "free",
        "monthlyBudget": {"limitAmount": "a lot", "currencyCode": "USD"},
        "historyEnabled": "yes",
        "excludedApps": "com.example.app"
      }
      """)

    #expect(settings == AppSettings())
  }

  @Test("2.1節, 2.2節, TXT-01, 6章: 版 2 で追加した項目も、型が合わなければその項目だけ既定値に戻す")
  func mismatchedVersion2FieldsRevertPerField() throws {
    let settings = try decode(
      """
      {
        "version": 2,
        "recordingTrigger": "hold",
        "recordingShortcut": {"key": "", "modifiers": 0},
        "inputMode": "direct",
        "refinementMode": 1,
        "modelRetentionMode": "turbo",
        "performanceRetentionAllowed": "yes"
      }
      """)

    #expect(settings == AppSettings())
  }

  @Test("2.1節, 6章: 版 2 の壊れた項目があっても、ほかの項目は復元される")
  func validVersion2FieldsSurviveBrokenNeighbours() throws {
    let settings = try decode(
      """
      {
        "version": 2,
        "historyEnabled": true,
        "recordingTrigger": "pushToTalk",
        "recordingShortcut": {"key": "space", "modifiers": 64},
        "inputMode": "realtimePreview",
        "refinementMode": "structured",
        "modelRetentionMode": "performance",
        "performanceRetentionAllowed": null
      }
      """)

    #expect(settings.historyEnabled)
    #expect(settings.recordingTrigger == .pushToTalk)
    // 定義にない修飾キーを含むショートカットは未設定に戻す（割り当てを推測で作らない）
    #expect(settings.recordingShortcut == nil)
    #expect(settings.inputMode == .realtimePreview)
    #expect(settings.refinementMode == .structured)
    #expect(settings.modelRetentionMode == .performance)
    #expect(!settings.performanceRetentionAllowed)
  }

  @Test("2.3節: 型が合わない項目があっても、ほかの項目は復元される", arguments: [1, 2])
  func validFieldsSurviveBrokenNeighbours(version: Int) throws {
    let settings = try decode(
      """
      {
        "version": \(version),
        "maxRecordingDuration": "long",
        "refinementEngine": "cloudAI",
        "historyEnabled": true
      }
      """)

    #expect(settings.maxRecordingDuration == 300)
    #expect(settings.refinementEngine == .cloudAI)
    #expect(settings.historyEnabled)
  }

  @Test(
    "AC-06: 壊れた同意状態は未同意に倒す（版 1・版 2）",
    arguments: [1, 2],
    [
      #"null"#,
      #""granted""#,
      #"{"statuses": "granted"}"#,
      #"{"statuses": [{"transmission": {"_0": {"textRefinement": {"_0": "claude"}}}}, "maybe"]}"#,
    ])
  func corruptedConsentStateRevertsToNotGranted(version: Int, consent: String) throws {
    let settings = try decode(
      #"{"version": \#(version), "historyEnabled": true, "consentState": \#(consent)}"#)

    for scope in ConsentScope.allCases {
      #expect(settings.consentState.status(of: scope) == .notGranted)
    }
    #expect(settings.historyEnabled)
  }

  @Test("REC-05: 復元時も0以下の録音時間は既定値に戻す")
  func invalidRecordingDurationRevertedOnDecode() throws {
    #expect(try decode(#"{"version": 1, "maxRecordingDuration": 0}"#).maxRecordingDuration == 300)
    #expect(try decode(#"{"version": 1, "maxRecordingDuration": -5}"#).maxRecordingDuration == 300)
    #expect(
      try decode(#"{"version": 1, "maxRecordingDuration": 1e300}"#).maxRecordingDuration == 300)
    #expect(
      try decode(#"{"version": 1, "maxRecordingDuration": 1e-300}"#).maxRecordingDuration == 300)
  }

  @Test("REC-05: 範囲内の最大録音時間は状態機械の設定に変換できる", arguments: [1.0, 300, 3600])
  func recordingDurationConvertsToSessionConfiguration(value: Double) throws {
    let settings = AppSettings(maxRecordingDuration: value)
    let configuration = try SessionConfiguration(
      maxRecordingDuration: .seconds(settings.maxRecordingDuration))

    #expect(settings.maxRecordingDuration == value)
    #expect(configuration.maxRecordingDuration == .seconds(value))
  }

  @Test("2.3節, AC-06: #76 の形式で保存された値は移行せず、読める項目と同意だけを復元する")
  func legacyFormatIsNotMigrated() throws {
    var consentState = ConsentState()
    consentState.grant(.transmission(.textRefinement(.claude)))
    let consent = String(decoding: try JSONEncoder().encode(consentState), as: UTF8.self)
    let settings = try decode(
      """
      {
        "version": 1,
        "maxRecordingDuration": 600,
        "refinementMode": "cloudAI",
        "appStyleOverrides": [{"rawValue": "com.apple.Terminal"}, {"command": {}}],
        "refinementModel": "model-a",
        "pricePerMillionTokens": {"model-a": 3.0},
        "priceTableUpdatedAt": 0,
        "monthlyBudget": 25.0,
        "consentState": \(consent),
        "historyEnabled": true
      }
      """)

    #expect(settings.consentState.allows(.textRefinement(.claude)))
    #expect(settings.maxRecordingDuration == 600)
    #expect(settings.refinementModel == "model-a")
    #expect(settings.historyEnabled)
    #expect(settings.refinementEngine == .localBasic)
    #expect(settings.appStyleOverrides.isEmpty)
    #expect(settings.priceTable == .empty)
    #expect(settings.monthlyBudget == nil)
  }

  @Test("AI-05, AI-07: モデル名は前後の空白を除いて持つ")
  func modelNamesAreTrimmed() throws {
    #expect(AppSettings(refinementModel: " model-a \n").refinementModel == "model-a")
    let price = try #require(
      ModelPriceSetting(model: " model-a ", inputPerMillionTokens: 1, outputPerMillionTokens: 1))
    #expect(price.model == "model-a")
    #expect(PriceTableSetting(currencyCode: "USD", prices: [price]).price(for: "model-a") != nil)
    #expect(
      ModelPriceSetting(model: "  ", inputPerMillionTokens: 1, outputPerMillionTokens: 1) == nil)
  }

  @Test("AI-05: 更新日が未設定でも単価は返す（UtterAI の PriceTable への変換は呼び出し側が判断する）")
  func priceIsReturnedWithoutUpdateDate() throws {
    let price = try #require(
      ModelPriceSetting(model: "m", inputPerMillionTokens: 1, outputPerMillionTokens: 1))
    let table = PriceTableSetting(currencyCode: "USD", updatedOn: nil, prices: [price])

    #expect(table.price(for: "m") == price)
  }

  @Test("AI-04, AI-05: 壊れた月次予算は未設定に戻す（上限を勝手に作らない）")
  func corruptedBudgetBecomesUnset() throws {
    let negative = try decode(
      #"{"version": 1, "monthlyBudget": {"limitAmount": -10, "currencyCode": "USD"}}"#)
    let noCurrency = try decode(
      #"{"version": 1, "monthlyBudget": {"limitAmount": 10, "currencyCode": ""}}"#)

    #expect(negative.monthlyBudget == nil)
    #expect(noCurrency.monthlyBudget == nil)
  }

  @Test("AI-05: 壊れた単価の行だけを除き、ほかの行と通貨・更新日は復元する")
  func corruptedPriceRowsAreDropped() throws {
    let settings = try decode(
      """
      {
        "version": 1,
        "priceTable": {
          "currencyCode": "USD",
          "updatedOn": {"year": 2026, "month": 10, "day": 1},
          "prices": [
            {"model": "ok", "inputPerMillionTokens": 1, "outputPerMillionTokens": 2},
            {"model": "", "inputPerMillionTokens": 1, "outputPerMillionTokens": 2},
            {"model": "negative", "inputPerMillionTokens": -1, "outputPerMillionTokens": 2},
            "garbage",
            {"model": "ok2", "inputPerMillionTokens": 3, "outputPerMillionTokens": 4}
          ]
        }
      }
      """)

    #expect(settings.priceTable.prices.map(\.model) == ["ok", "ok2"])
    #expect(settings.priceTable.currencyCode == "USD")
    #expect(settings.priceTable.updatedOn == CalendarDay(year: 2026, month: 10, day: 1))
  }

  @Test("AI-05: 範囲外の更新日は未設定に戻し、単価は残す")
  func corruptedUpdateDateBecomesUnset() throws {
    let settings = try decode(
      """
      {
        "version": 1,
        "priceTable": {
          "currencyCode": "USD",
          "updatedOn": {"year": 2026, "month": 13, "day": 1},
          "prices": [{"model": "ok", "inputPerMillionTokens": 1, "outputPerMillionTokens": 2}]
        }
      }
      """)

    #expect(settings.priceTable.updatedOn == nil)
    #expect(settings.priceTable.price(for: "ok") != nil)
  }

  @Test("CTX-02: 読めないスタイルの上書きだけを除く")
  func corruptedStyleOverridesAreDropped() throws {
    let settings = try decode(
      """
      {
        "version": 1,
        "appStyleOverrides": {
          "com.apple.Terminal": {"command": {}},
          "com.example.app": {"unknownStyle": {}},
          "com.example.other": 3
        }
      }
      """)

    #expect(settings.appStyleOverrides == ["com.apple.terminal": .command])
  }

  @Test("7章: 文字列でない除外アプリだけを除く")
  func corruptedExcludedAppsAreDropped() throws {
    let settings = try decode(
      #"{"version": 1, "excludedApps": ["com.example.a", 3, null, "com.example.b"]}"#)

    #expect(settings.excludedApps == ["com.example.a", "com.example.b"])
  }

  @Test("2.3節: オブジェクトでない保存値は既定値で復元される")
  func nonObjectRevertsToDefaults() throws {
    #expect(try decode("[1, 2, 3]") == AppSettings())
    #expect(try decode(#""settings""#) == AppSettings())
  }

  // MARK: - サイト別のスタイル（CTX-02）

  @Test("CTX-02: サイト単位の識別は既定で許可せず、サイト別の上書きもない")
  func siteIdentificationIsDisabledByDefault() {
    let settings = AppSettings()

    #expect(!settings.siteIdentificationAllowed)
    #expect(settings.siteStyleOverrides.isEmpty)
    #expect(!settings.contextStyleResolver.site.needsSiteHost)
  }

  @Test("CTX-02: サイト別の上書きのキーはホスト名に正規化し、正規化できないキーは除く")
  func siteOverridesAreNormalized() {
    var settings = AppSettings(
      siteStyleOverrides: [
        "WWW.Example.com.": .polite, "example.com:8080": .technical, "": .concise,
      ])
    #expect(settings.siteStyleOverrides == ["example.com": .polite])

    settings.siteStyleOverrides["Docs.Example.com"] = .document
    #expect(settings.siteStyleOverrides["docs.example.com"] == .document)
    #expect(settings.siteStyleOverrides["Docs.Example.com"] == nil)
  }

  @Test("CTX-02: 許可があるときだけサイト別の上書きをアプリ別より優先する")
  func contextStyleResolverUsesSiteOverridesOnlyWhenAllowed() throws {
    let host = try #require(SiteHost(host: "mail.example.com"))
    var settings = AppSettings(
      appStyleOverrides: ["com.apple.Safari": .document],
      siteStyleOverrides: ["mail.example.com": .polite])

    #expect(
      settings.contextStyleResolver.style(forBundleID: "com.apple.safari", siteHost: host)
        == .document)

    settings.siteIdentificationAllowed = true
    #expect(
      settings.contextStyleResolver.style(forBundleID: "com.apple.safari", siteHost: host)
        == .polite)
    // 既定の対応表はアプリ別の上書きの下に残る（CTX-01）
    #expect(settings.contextStyleResolver.style(forBundleID: "com.apple.mail") == .polite)
  }

  @Test("CTX-02: サイト別の項目がない版 2 の保存値は、許可なし・上書きなしで読む")
  func version2WithoutSiteFieldsUsesDefaults() throws {
    let settings = try decode(#"{"version": 2, "historyEnabled": true}"#)

    #expect(settings.historyEnabled)
    #expect(!settings.siteIdentificationAllowed)
    #expect(settings.siteStyleOverrides.isEmpty)
  }

  @Test("CTX-02: 読めない許可は未許可に倒し、読めない・正規化できない上書きだけを除く")
  func corruptedSiteFieldsRevertPerEntry() throws {
    let settings = try decode(
      """
      {
        "version": 2,
        "siteIdentificationAllowed": "yes",
        "siteStyleOverrides": {
          "Example.com": {"polite": {}},
          "bad host": {"concise": {}},
          "docs.example.com": {"unknownStyle": {}}
        }
      }
      """)

    #expect(!settings.siteIdentificationAllowed)
    #expect(settings.siteStyleOverrides == ["example.com": .polite])
  }

  @Test("CTX-02: 版 1 の保存値にサイト別の項目があっても読まない")
  func version1IgnoresSiteFields() throws {
    let settings = try decode(
      #"{"version": 1, "siteIdentificationAllowed": true, "siteStyleOverrides": {"example.com": {"polite": {}}}}"#
    )

    #expect(!settings.siteIdentificationAllowed)
    #expect(settings.siteStyleOverrides.isEmpty)
  }

  // MARK: - 秘密情報

  @Test("AC-06, 7章: 保存する項目は決まったものだけで、API キー・トークンを入れる項目を持たない")
  func storedKeysAreFixed() throws {
    let budget = try #require(MonthlyBudgetSetting(limitAmount: 1, currencyCode: "USD"))
    let data = try JSONEncoder().encode(
      AppSettings(
        recordingShortcut: KeyCombination(key: .space),
        editModeShortcut: KeyCombination(key: .space, modifiers: [.command, .option]),
        translationShortcut: KeyCombination(key: .space, modifiers: [.control, .shift]),
        askShortcut: KeyCombination(key: .space, modifiers: [.command, .shift]),
        monthlyBudget: budget, petPosition: PetPosition(x: 10, y: 20)))
    let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])

    // 項目を足すときは、秘密情報（API キー・OAuth トークン）でないことを確認してからここに足す
    #expect(
      Set(object.keys) == [
        "version", "maxRecordingDuration", "recordingTrigger", "recordingShortcut",
        "recordingPressWhileProcessing", "escapeCancelEnabled",
        "editModeShortcut", "translationEnabled", "translationShortcut", "translationPreferences",
        "askEnabled",
        "askShortcut", "askPreferences", "inputMode", "cloudSpeechRecognitionEnabled",
        "refinementMode", "refinementEngine", "cloudRefinementProvider", "chatGPTRefinementModel",
        "openAIRefinementModel", "cloudRefinementFallbackEnabled", "appStyleOverrides",
        "siteIdentificationAllowed",
        "siteStyleOverrides", "refinementModel",
        "priceTable", "monthlyBudget", "consentState", "historyEnabled", "historyRetention",
        "macHistoryRetention",
        "askHistoryEnabled", "askHistoryRetention",
        "keyboardHistoryEnabled", "customInstruction", "yenDisplayEnabled", "yenPerDollar",
        "yenPerDollarPublishedOn",
        "usageStatisticsEnabled", "modelRetentionMode",
        "performanceRetentionAllowed", "temporaryAudioRetentionHours",
        "disabledStyleGroups", "hudStyle", "hudPlacement", "hudSize", "sessionSoundsEnabled",
        "inputSensitivity",
        "petEnabled", "petID", "petSize",
        "petPlacement",
        "petOnlyWhileActive", "petPosition", "spokenSymbolConversionEnabled",
        "disabledSpokenSymbols", "excludedApps",
      ])
    #expect(Set(object.keys) == Set(AppSettings.CodingKeys.allCases.map(\.stringValue)))
  }

  @Test("#298, CTX-03: 文字列表現にカスタム指示とサイト別の上書きのホスト名を含めず、文字数・件数だけを出す")
  func redactsCustomInstructionAndSiteHosts() throws {
    let settings = AppSettings(
      siteStyleOverrides: ["secret-host.example": .polite], customInstruction: "秘密の指示")
    let outputs = [
      String(describing: settings),
      String(reflecting: settings),
      String(describing: Mirror(reflecting: settings).children.map(\.value)),
    ]
    for output in outputs {
      #expect(!output.contains("秘密"))
      #expect(!output.contains("secret-host"))
    }
    #expect(String(describing: settings).contains("customInstructionLength: 5"))
    #expect(String(describing: settings).contains("siteStyleOverrides: 1"))
    // 保存する項目をすべて出す（カスタム指示は文字数の項目として）。項目を足したら文字列表現にも足す
    let labels = Set(Mirror(reflecting: settings).children.compactMap(\.label))
    #expect(
      labels
        == Set(
          AppSettings.CodingKeys.allCases.map {
            $0 == .customInstruction ? "customInstructionLength" : $0.stringValue
          }))
  }

  @Test("AI-05: 自動で取った為替レートと公表日を保存して読み戻す（macOS の円の予算）")
  func exchangeRateRoundTrips() throws {
    var settings = AppSettings()
    settings.yenPerDollar = Decimal(string: "161.05")
    settings.yenPerDollarPublishedOn = CalendarDay(year: 2026, month: 12, day: 4)

    let decoded = try JSONDecoder().decode(
      AppSettings.self, from: try JSONEncoder().encode(settings))

    #expect(decoded.yenPerDollar == Decimal(string: "161.05"))
    #expect(decoded.yenPerDollarPublishedOn == CalendarDay(year: 2026, month: 12, day: 4))
    #expect(AppSettings().yenPerDollarPublishedOn == nil)
  }
}
