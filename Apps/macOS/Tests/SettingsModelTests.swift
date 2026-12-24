import Foundation
import Testing
import UtterAI
import UtterCore
import UtterPersistence

/// テストごとに専用の suite の UserDefaults を作り、終わったら消す
final class TestDefaults {
  let defaults: UserDefaults
  let name: String

  init() throws {
    name = "utter-mac-tests-\(UUID().uuidString)"
    defaults = try #require(UserDefaults(suiteName: name))
  }

  deinit {
    defaults.removePersistentDomain(forName: name)
  }
}

@MainActor
struct SettingsModelTests {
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

  private func makeModel(autosaveDelay: Duration? = nil) -> SettingsModel {
    let usageStore = self.usageStore
    let now = self.now
    return SettingsModel(
      store: store, openUsageStore: { usageStore }, now: { now }, calendar: calendar,
      autosaveDelay: autosaveDelay)
  }

  @Test("AC-15, AC-03: 「話しながら入れる」にして保存した後でも、戻せば「話した言葉を表示する」が元に戻る", arguments: [true, false])
  func spokenWordsSurviveSavingWhileInsertingDirectly(showsSpokenWords: Bool) throws {
    try store.save(AppSettings(inputMode: showsSpokenWords ? .realtimePreview : .instant))
    let model = makeModel()

    model.form.insertsWhileSpeaking = true
    #expect(model.save())
    #expect(store.load().inputMode == .realtimeDirect)

    model.form.insertsWhileSpeaking = false
    #expect(model.form.showsSpokenWords == showsSpokenWords)
    #expect(model.save())
    #expect(store.load().inputMode == (showsSpokenWords ? .realtimePreview : .instant))
  }

  @Test("TRN-06, #442: 直近の状況は件数を出し、「消す」で編集中の値を保存せずに消す。画面を開いている間にパネルが足した分も消す")
  func clearRecentTranslationSituations() throws {
    var settings = AppSettings()
    settings.translationPreferences.recentSituations = ["上司あて"]
    settings.translationPreferences.lastTarget = "es"
    try store.save(settings)
    let model = makeModel()
    #expect(model.recentTranslationSituationCount == 1)

    // パネルが状況を足した（保存先が変わった）
    settings.translationPreferences.rememberSituation("同僚あて")
    try store.save(settings)
    model.adoptExternalChanges()
    #expect(model.recentTranslationSituationCount == 2)

    // 編集中の値は保存しない
    model.form.translationClosesAfterReplace = false
    #expect(model.clearRecentTranslationSituations())

    let saved = store.load().translationPreferences
    #expect(saved.recentSituations.isEmpty)
    #expect(saved.lastTarget == "es")
    #expect(saved.closesAfterReplace)
    #expect(model.recentTranslationSituationCount == 0)
    #expect(model.hasUnsavedChanges)

    // 後で保存しても、消した状況は戻らない
    #expect(model.save())
    #expect(store.load().translationPreferences.recentSituations.isEmpty)
    #expect(!store.load().translationPreferences.closesAfterReplace)
  }

  @Test("TRN-06, #442: 保存しても、画面を開いている間にパネルが足した直近の状況を消さない")
  func saveKeepsRecentTranslationSituations() throws {
    let model = makeModel()
    var settings = store.load()
    settings.translationPreferences.rememberSituation("上司あて")
    try store.save(settings)

    model.form.translationClosesAfterReplace = false
    #expect(model.save())

    #expect(store.load().translationPreferences.recentSituations == ["上司あて"])
    #expect(model.recentTranslationSituationCount == 1)
  }

  private func costSettings(limit: Decimal = 10) throws -> AppSettings {
    AppSettings(
      refinementEngine: .cloudAI,
      priceTable: PriceTableSetting(
        currencyCode: "USD", updatedOn: CalendarDay(year: 2026, month: 10, day: 1),
        prices: [
          try #require(
            ModelPriceSetting(
              model: AppSettings.defaultRefinementModel, inputPerMillionTokens: 1,
              outputPerMillionTokens: 5))
        ]),
      monthlyBudget: MonthlyBudgetSetting(limitAmount: limit, currencyCode: "USD"))
  }

  @Test("2.3節: 保存した値を版 2 の設定として保存し、開き直しても同じ値を読む")
  func savedValuesSurviveReload() throws {
    let model = makeModel()
    model.form.recordingTrigger = .pushToTalk
    model.form.siteIdentificationAllowed = true
    model.form.addSiteStyleRow()
    model.form.siteStyleRows[0].key = "example.com"
    model.form.siteStyleRows[0].style = .technical

    #expect(model.save())
    #expect(model.issues.isEmpty)

    let loaded = store.load()
    #expect(loaded.version == 2)
    #expect(loaded.recordingTrigger == .pushToTalk)
    #expect(loaded.siteStyleOverrides == ["example.com": .technical])
    #expect(makeModel().form == model.form)
  }

  @Test("2.3節: 問題のある項目は前の値のままにし、ほかの項目だけを保存する。直したら保存する")
  func invalidInputKeepsPreviousValue() {
    let model = makeModel()
    model.form.recordingTrigger = .pushToTalk
    model.form.maxRecordingMinutes = "0"

    #expect(!model.save())
    #expect(model.issues == [.maxRecordingDuration])
    #expect(store.load().recordingTrigger == .pushToTalk)
    #expect(store.load().maxRecordingDuration == AppSettings().maxRecordingDuration)
    // 打っている途中の入力は書き換えない
    #expect(model.form.maxRecordingMinutes == "0")

    model.form.maxRecordingMinutes = "10"
    #expect(model.save())
    #expect(model.issues.isEmpty)
    #expect(store.load().maxRecordingDuration == 600)
  }

  @Test("2.3節: 値を変えると自動で保存する")
  func autosavesAfterEditing() async {
    let model = makeModel(autosaveDelay: .zero)
    model.form.recordingTrigger = .pushToTalk
    for _ in 0..<1_000 where model.hasUnsavedChanges { await Task.yield() }
    #expect(store.load().recordingTrigger == .pushToTalk)
    #expect(!model.hasUnsavedChanges)
  }

  @Test("2.3節: 画面を閉じると、待っている保存をすぐに行う。ほかの画面の変更を取り込んだだけなら保存しない")
  func savesPendingChangeWhenClosing() throws {
    let model = makeModel(autosaveDelay: .seconds(3_600))
    model.screenAppeared()
    try store.save(AppSettings(refinementMode: .raw))
    model.adoptExternalChanges()
    model.saveImmediately()

    model.form.recordingTrigger = .pushToTalk
    model.screenDisappeared()
    #expect(store.load().recordingTrigger == .pushToTalk)
    #expect(store.load().refinementMode == .raw)
  }

  @Test("AI-04: 以前のドルの月次予算は、ほかの項目を変えても残し、ボタンで消したときだけ上限なしにする")
  func legacyBudgetIsClearedOnlyByButton() throws {
    var settings = AppSettings()
    settings.monthlyBudget = MonthlyBudgetSetting(limitAmount: 100_000, currencyCode: "USD")
    try store.save(settings)
    let model = makeModel()

    model.form.recordingTrigger = .pushToTalk
    #expect(model.save())
    #expect(store.load().monthlyBudget?.currencyCode == "USD")
    #expect(model.form.legacyBudget != nil)

    model.form.clearLegacyBudget()
    #expect(model.save())
    #expect(store.load().monthlyBudget == nil)
    #expect(model.form.legacyBudget == nil)
  }

  @Test("REC-01, AI-05: 画面を開いている間に保存された録音ショートカットと為替レートを、古い値に戻さない")
  func keepsShortcutAndRateSavedElsewhere() throws {
    let model = makeModel()
    var latest = store.load()
    latest.recordingShortcut = KeyCombination(key: .space, modifiers: [.option])
    latest.yenPerDollar = 150
    try store.save(latest)

    model.form.sessionSoundsEnabled.toggle()
    #expect(model.save())
    #expect(store.load().recordingShortcut == latest.recordingShortcut)
    #expect(store.load().yenPerDollar == 150)
    #expect(model.form.recordingShortcut == latest.recordingShortcut)
  }

  @Test("AI-05: 画面を開いている間に為替レートが変わったら、費用を読み直す印を進める")
  func rateChangeRequestsCostRefresh() throws {
    let model = makeModel()
    let before = model.costInputsVersion
    var latest = store.load()
    latest.yenPerDollar = 151
    try store.save(latest)

    model.adoptExternalChanges()
    #expect(model.costInputsVersion == before + 1)

    // 費用に関わらない値だけなら読み直さない
    model.adoptExternalChanges()
    #expect(model.costInputsVersion == before + 1)
  }

  @Test("AI-04, AC-12: 予算や除外アプリを打ち直す途中の値は保存せず、打ち終えたときに保存する")
  func savesTextWhenEditingEnds() throws {
    let budget = MonthlyBudgetSetting(limitAmount: 5000, currencyCode: "JPY")
    try store.save(AppSettings(monthlyBudget: budget, excludedApps: ["com.example.bank"]))
    let model = makeModel(autosaveDelay: .seconds(3_600))

    // 打ち始める前に変えた項目は、打ちかけの値を待たずに保存する
    model.form.recordingTrigger = .pushToTalk
    model.type { model.form.excludedAppRows[0].bundleID = "com.example.ban" }
    model.applicationResignedActive()
    #expect(store.load().excludedApps == ["com.example.bank"])
    model.type { model.form.budgetLimit = "" }
    model.applicationResignedActive()
    #expect(store.load().recordingTrigger == .pushToTalk)
    #expect(store.load().monthlyBudget == budget)
    #expect(store.load().excludedApps == ["com.example.bank"])

    model.type { model.form.budgetLimit = "8000" }
    model.type { model.form.excludedAppRows[0].bundleID = "com.example.vault" }
    model.saveImmediately()
    #expect(store.load().monthlyBudget?.limitAmount == 8000)
    #expect(store.load().excludedApps == ["com.example.vault"])
  }

  @Test("2.3節: 行を足して消しただけなら、未保存の変更にしない")
  func addingAndRemovingRowIsNotUnsaved() {
    let model = makeModel()
    model.form.addSiteStyleRow()
    #expect(model.hasUnsavedChanges)
    let id = model.form.siteStyleRows[0].id
    model.form.removeSiteStyleRow(id: id)
    #expect(!model.hasUnsavedChanges)
  }

  @Test("2.3節: 消した行を同じ内容で足し直したら、未保存の変更にしない")
  func readdingSameRowIsNotUnsaved() throws {
    try store.save(AppSettings(excludedApps: ["com.example.app"]))
    let model = makeModel()
    let id = try #require(model.form.excludedAppRows.first?.id)
    model.form.removeExcludedAppRow(id: id)
    #expect(model.hasUnsavedChanges)
    let added = model.form.addExcludedApp(bundleID: "com.example.app")
    #expect(added)
    #expect(!model.hasUnsavedChanges)
  }

  @Test("2.3節: 保存に失敗した後に入力を保存済みの値へ戻したら、問題の表示を消す")
  func revertingInputByHandClearsStaleIssues() {
    let model = makeModel()
    let original = model.form.maxRecordingMinutes
    model.form.maxRecordingMinutes = "0"
    #expect(!model.save())
    #expect(!model.issues.isEmpty)

    model.form.maxRecordingMinutes = original
    #expect(!model.hasUnsavedChanges)
    #expect(model.issues.isEmpty)
    #expect(!model.saveFailed)
  }

  @Test("2.3節: メニューで変えた値を取り込んでも、未保存の変更にしない")
  func adoptedExternalChangesAreNotUnsaved() throws {
    let model = makeModel()
    try store.save(AppSettings(refinementMode: .raw))
    model.adoptExternalChanges()
    #expect(model.form.refinementMode == .raw)
    #expect(!model.hasUnsavedChanges)
  }

  @Test("2.3節: 保存に失敗した後にメニューで同じ値が保存されたら、問題の表示を消す")
  func adoptingMatchingExternalChangesClearsStaleIssues() throws {
    // 保存済みの値に検証を通らない項目があれば、メニューでも変える項目だけを変えて保存しても問題になる
    try store.save(AppSettings(excludedApps: ["not a bundle id"]))
    let model = makeModel()
    model.form.refinementMode = .raw
    #expect(!model.save())
    #expect(!model.issues.isEmpty)

    var latest = store.load()
    latest.refinementMode = .raw
    try store.save(latest)
    model.adoptExternalChanges()
    #expect(!model.hasUnsavedChanges)
    #expect(model.issues.isEmpty)
    #expect(!model.saveFailed)
  }

  @Test("2.3節: メニューの変更を取り込んでも未保存の編集が残るなら、問題の表示を消さない")
  func adoptingExternalChangesKeepsIssuesWhileEditing() throws {
    let model = makeModel()
    model.form.maxRecordingMinutes = "0"
    #expect(!model.save())
    try store.save(AppSettings(refinementMode: .raw))
    model.adoptExternalChanges()
    #expect(model.hasUnsavedChanges)
    #expect(!model.issues.isEmpty)
  }

  @Test("TRN-16: 翻訳ウィンドウの調整パネルで変えた値を、画面を開いたまま保存しても戻さない")
  func saveKeepsTranslationAdjustmentsChangedElsewhere() throws {
    let model = makeModel()
    model.form.translationStyle = .literal
    var latest = store.load()
    latest.translationPreferences.modelTier = .accurate
    latest.translationPreferences.style = .natural
    latest.translationPreferences.sendsOnEnter = true
    try store.save(latest)

    #expect(model.save())

    let loaded = store.load().translationPreferences
    #expect(loaded.modelTier == .accurate)
    #expect(loaded.sendsOnEnter)
    // この画面で編集した値は編集した値のまま
    #expect(loaded.style == .literal)
  }

  @Test("AC-06: 保存は保存先の最新の値を基準にし、ほかの画面で変えた同意を上書きしない")
  func saveKeepsConsentChangedElsewhere() throws {
    let model = makeModel()
    var consent = ConsentState()
    consent.grant(.transmission(.textRefinement(.claude)))
    try store.save(AppSettings(consentState: consent))

    model.form.inputMode = .realtimePreview
    #expect(model.save())

    let loaded = store.load()
    #expect(loaded.consentState.allows(.textRefinement(.claude)))
    #expect(loaded.inputMode == .realtimePreview)
  }

  @Test("2.3節: 読み直すと、ほかの経路で保存された値を画面に反映する")
  func reloadPicksUpExternalChanges() throws {
    let model = makeModel()
    try store.save(AppSettings(refinementMode: .raw))
    model.reload()
    #expect(model.form.refinementMode == .raw)
  }

  @Test("ほかに表示中の画面がなければ、開いたときに保存済みの値を読み直し、入力と問題の表示を捨てる（閉じて開き直す, #324）")
  func firstScreenReloads() throws {
    let model = makeModel()
    model.screenAppeared()
    model.form.maxRecordingMinutes = "0"
    #expect(!model.save())
    model.screenDisappeared()
    // メニューでは変えない項目を、ほかの経路で保存する
    try store.save(AppSettings(maxRecordingDuration: 300))

    model.screenAppeared()
    #expect(model.form == SettingsForm(settings: store.load()))
    #expect(model.form.maxRecordingMinutes != "0")
    #expect(model.issues.isEmpty)
    #expect(!model.saveFailed)
  }

  @Test("もう一方の画面が表示中なら、開いても入力と問題の表示を消さず、メニューで変えた値だけ取り込む（#324）")
  func secondScreenKeepsInput() throws {
    let model = makeModel()
    model.screenAppeared()
    model.form.maxRecordingMinutes = "0"
    #expect(!model.save())
    try store.save(AppSettings(refinementMode: .raw))

    model.screenAppeared()
    #expect(model.visibleScreenCount == 2)
    #expect(model.form.maxRecordingMinutes == "0")
    #expect(model.issues == [.maxRecordingDuration])
    #expect(model.form.refinementMode == .raw)

    // 片方を閉じても、もう片方が表示中のうちは数が残り、両方閉じたら 0 に戻る
    model.screenDisappeared()
    #expect(model.visibleScreenCount == 1)
    model.screenDisappeared()
    model.screenDisappeared()
    #expect(model.visibleScreenCount == 0)
  }

  @Test("AI-05: 今月の推定費用の累計・予算・残り・単価表の更新日を表示する")
  func costSummaryShowsCurrentMonth() async throws {
    try store.save(try costSettings(limit: 10))
    try usageStore.record(
      Decimal(string: "2.5")!, currencyCode: "USD", in: UsageMonth(year: 2026, month: 10))
    // 前月の累計と、前月の別の通貨の記録は今月の累計に含めない
    try usageStore.record(7, currencyCode: "USD", in: UsageMonth(year: 2026, month: 9))
    try usageStore.record(100, currencyCode: "JPY", in: UsageMonth(year: 2026, month: 9))
    let model = makeModel()

    await model.refreshCost()

    guard case .summary(let summary) = model.cost else {
      Issue.record("推定費用を表示していない: \(model.cost)")
      return
    }
    #expect(summary.month == (try YearMonth(year: 2026, month: 10)))
    #expect(summary.currency.code == "USD")
    #expect(summary.estimatedSpent == Decimal(string: "2.5")!)
    #expect(summary.reserved == 0)
    #expect(summary.limitAmount == 10)
    #expect(summary.estimatedRemaining == Decimal(string: "7.5")!)
    #expect(summary.priceTableUpdatedOn == (try CivilDate(year: 2026, month: 10, day: 1)))
  }

  @Test("AI-05: 累計が予算を超えても、推定の残りは 0 と表示する")
  func remainingIsNotNegative() async throws {
    try store.save(try costSettings(limit: 1))
    try usageStore.record(3, currencyCode: "USD", in: UsageMonth(year: 2026, month: 10))
    let model = makeModel()

    await model.refreshCost()

    guard case .summary(let summary) = model.cost else {
      Issue.record("推定費用を表示していない")
      return
    }
    #expect(summary.estimatedSpent == 3)
    #expect(summary.estimatedRemaining == 0)
  }

  @Test("AI-05: 予算・単価表の通貨と更新日がそろわなければ、推定費用を 0 として表示しない")
  func costUnavailableReasons() async throws {
    let model = makeModel()
    await model.refreshCost()
    #expect(model.cost == .unavailable(.priceTableIncomplete))

    try store.save(
      AppSettings(monthlyBudget: MonthlyBudgetSetting(limitAmount: 1, currencyCode: "USD")))
    model.reload()
    await model.refreshCost()
    #expect(model.cost == .unavailable(.priceTableIncomplete))

    try store.save(
      AppSettings(
        priceTable: PriceTableSetting(
          currencyCode: "JPY", updatedOn: CalendarDay(year: 2026, month: 1, day: 1)),
        monthlyBudget: MonthlyBudgetSetting(limitAmount: 1, currencyCode: "USD")))
    model.reload()
    await model.refreshCost()
    #expect(model.cost == .unavailable(.currencyMismatch))
  }

  @Test("AI-04, AI-05: 今月に別の通貨の記録があれば、0 から数え直して表示しない")
  func usageInOtherCurrencyIsNotShownAsZero() async throws {
    try store.save(try costSettings())
    try usageStore.record(500, currencyCode: "JPY", in: UsageMonth(year: 2026, month: 10))
    let model = makeModel()

    await model.refreshCost()

    #expect(model.cost == .unavailable(.usageInOtherCurrency))
  }

  @Test("AI-05: 累計を読めなければ、読めないと表示する")
  func unreadableUsage() async throws {
    try store.save(try costSettings())
    struct OpenFailure: Error {}
    let now = self.now
    let model = SettingsModel(
      store: store, openUsageStore: { throw OpenFailure() }, now: { now }, calendar: calendar)

    await model.refreshCost()

    #expect(model.cost == .unreadable)
  }

  @Test("AI-05: 円で保存した予算を、取ったレートでドルに直して推定費用の表示に使う")
  func savedBudgetIsUsedForCost() async throws {
    try store.save(AppSettings(yenPerDollar: 150))
    let model = makeModel()
    model.form.budgetLimit = "3000"
    model.form.priceUpdatedOn = CalendarDay(year: 2026, month: 10, day: 20)
    #expect(model.save())

    await model.refreshCost()

    guard case .summary(let summary) = model.cost else {
      Issue.record("推定費用を表示していない")
      return
    }
    #expect(summary.limitAmount == 20)
    #expect(summary.estimatedSpent == 0)
    #expect(model.exchangeRateNote?.hasPrefix("1 ドル = 150 円") == true)

    // 上限を変えても、読み直すまでは前の上限と前の残りをそろえて出す
    let limit = model.costDisplay(for: summary).limit
    model.form.budgetLimit = "6000"
    #expect(model.save())
    #expect(model.costDisplay(for: summary).limit == limit)
    await model.refreshCost()
    guard case .summary(let updated) = model.cost else {
      Issue.record("推定費用を表示していない")
      return
    }
    #expect(updated.limitAmount == 40)
    #expect(model.costDisplay(for: updated).limit != limit)
  }

  @Test("AI-05: 円の予算でレートをまだ取れていなければ、推定費用を出さない")
  func yenBudgetWithoutRateIsUnavailable() async throws {
    let model = makeModel()
    model.form.budgetLimit = "3000"
    model.form.priceUpdatedOn = CalendarDay(year: 2026, month: 10, day: 20)
    #expect(model.save())

    await model.refreshCost()

    #expect(model.cost == .unavailable(.exchangeRateUnavailable))
    #expect(model.exchangeRateNote?.hasPrefix("取得中") == true)
  }

  @Test("AI-04: 予算が空欄なら上限なしとして推定費用を出す")
  func unlimitedCostIsShown() async throws {
    var settings = try costSettings()
    settings.monthlyBudget = nil
    try store.save(settings)
    let model = makeModel()

    await model.refreshCost()

    guard case .summary(let summary) = model.cost else {
      Issue.record("推定費用を表示していない")
      return
    }
    #expect(summary.isUnlimited)
    #expect(model.costDisplay(for: summary).limit == nil)
    #expect(model.costDisplay(for: summary).remaining == nil)
  }

  /// 履歴を消した回数を数える。`succeeds` で消せたかを決め、`holds` の間は `release()` まで終えない
  @MainActor
  private final class AskHistoryRemovals {
    var count = 0
    var succeeds = true
    var holds = false
    private var waiting: CheckedContinuation<Void, Never>?

    func remove() async -> Bool {
      count += 1
      if holds { await withCheckedContinuation { waiting = $0 } }
      return succeeds
    }

    func release() {
      holds = false
      waiting?.resume()
      waiting = nil
    }
  }

  private func askModel(_ removals: AskHistoryRemovals) -> SettingsModel {
    let usageStore = self.usageStore
    let now = self.now
    return SettingsModel(
      store: store, openUsageStore: { usageStore },
      removeAskHistory: { await removals.remove() }, now: { now }, calendar: calendar)
  }

  @Test("TRN-12: 「履歴を消す」は設定を変えずに翻訳の履歴を消し、消せなければもう一度押せる")
  func removesTranslationHistory() async throws {
    // 既定はオフ（7章）のため、オンにしてから消し、オンのまま残ることを確かめる
    var settings = AppSettings()
    settings.translationPreferences.historyEnabled = true
    try store.save(settings)
    let usageStore = self.usageStore
    let now = self.now
    var results = [false, true]
    var calls = 0
    let model = SettingsModel(
      store: store, openUsageStore: { usageStore },
      removeTranslationHistory: {
        calls += 1
        return results.removeFirst()
      }, now: { now }, calendar: calendar)

    await model.removeTranslationHistory()
    #expect(model.translationHistoryRemovalState == .failed)
    await model.removeTranslationHistory()
    #expect(model.translationHistoryRemovalState == .removed)
    #expect(calls == 2)
    #expect(store.load().translationPreferences.historyEnabled)
  }

  @Test("ASK-08: 履歴を消している途中は、履歴をオンにして保存できない。消し終えたらオンにできる")
  func reenablingWaitsForRemoval() async throws {
    try store.save(AppSettings(askHistoryEnabled: true))
    let removals = AskHistoryRemovals()
    removals.holds = true
    let model = askModel(removals)
    model.disableAskHistory(removingHistory: true)
    while removals.count == 0 { await Task.yield() }
    #expect(model.askHistoryRemovalState == .removing)

    model.form.askHistoryEnabled = true
    #expect(!model.save())
    #expect(model.issues == [.askHistoryRemoving])
    #expect(!store.load().askHistoryEnabled)

    removals.release()
    await model.askHistoryRemoval?.value
    #expect(model.askHistoryRemovalState == .idle)
    #expect(model.save())
    #expect(store.load().askHistoryEnabled)
  }

  @Test("ASK-08: 履歴を消せなかったら知らせ、設定はオフのまま、もう一度消せる")
  func removalFailureCanRetry() async throws {
    try store.save(AppSettings(askHistoryEnabled: true))
    let removals = AskHistoryRemovals()
    removals.succeeds = false
    let model = askModel(removals)
    model.disableAskHistory(removingHistory: true)
    await model.askHistoryRemoval?.value
    #expect(model.askHistoryRemovalState == .failed)
    #expect(!store.load().askHistoryEnabled)

    // ほかの項目を保存しても、消せなかった知らせは残る
    model.form.askEnabled = true
    #expect(model.save())
    #expect(model.askHistoryRemovalState == .failed)

    removals.succeeds = true
    model.retryAskHistoryRemoval()
    await model.askHistoryRemoval?.value
    #expect(removals.count == 2)
    #expect(model.askHistoryRemovalState == .idle)
  }

  @Test("ASK-08: 履歴をオフにして消すを選んだら、残っている履歴を消す")
  func disablingAskHistoryRemoves() async throws {
    try store.save(AppSettings(askHistoryEnabled: true))
    let removals = AskHistoryRemovals()
    let model = askModel(removals)
    model.disableAskHistory(removingHistory: true)
    await model.askHistoryRemoval?.value

    #expect(removals.count == 1)
    #expect(!store.load().askHistoryEnabled)
  }

  @Test("ASK-08: 履歴をオンにした直後で保存する前でも、消すを選んだら残っている履歴を消す")
  func disablingUnsavedAskHistoryRemoves() async {
    let removals = AskHistoryRemovals()
    let model = askModel(removals)
    model.form.askHistoryEnabled = true
    model.disableAskHistory(removingHistory: true)
    await model.askHistoryRemoval?.value

    #expect(removals.count == 1)
    #expect(!store.load().askHistoryEnabled)
  }

  @Test("ASK-08: 履歴をオフにするときに残すを選んだら、消さない")
  func disablingAskHistoryKeeps() async throws {
    try store.save(AppSettings(askHistoryEnabled: true))
    let removals = AskHistoryRemovals()
    let model = askModel(removals)

    model.disableAskHistory(removingHistory: false)
    await model.askHistoryRemoval?.value

    #expect(removals.count == 0)
    #expect(!store.load().askHistoryEnabled)
  }

  @Test("ASK-08: 履歴がオフのまま・オンにする保存では消さない")
  func askHistoryNotRemovedOtherwise() async throws {
    let removals = AskHistoryRemovals()
    let model = askModel(removals)

    model.form.askEnabled = true
    #expect(model.save())
    model.form.askHistoryEnabled = true
    #expect(model.save())
    await model.askHistoryRemoval?.value

    #expect(removals.count == 0)
  }
}
