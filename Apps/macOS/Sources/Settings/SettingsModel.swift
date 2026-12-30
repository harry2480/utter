import Foundation
import Observation
import UtterAI
import UtterPersistence

/// 設定画面の状態（2.1〜2.3節, 5章, 6章, AC-05, AI-05, CTX-01, CTX-02）。
///
/// 入力の検証は `SettingsForm`、保存は UtterPersistence の `AppSettingsStore`（版 2）、
/// 推定費用の表示用の値は `CloudCostBridge` が作る。ここは三者をつなぎ、画面の値を変えると、少し待ってから自動で保存する（`autosaveDelay`）。
/// 問題のある項目は直すまで前の値を使い、ほかの項目だけを保存する。
/// 推定費用の累計はデータベースから読むため、メインスレッドの外で読む。
@MainActor
@Observable
final class SettingsModel {
  /// 推定費用の表示（AI-05）
  enum CostState: Equatable {
    case loading
    case summary(EstimatedCostSummary)
    /// 予算・単価表がそろわず、表示できない
    case unavailable(CloudCostBridge.Unavailable)
    /// 累計を読めない
    case unreadable
  }

  /// 編集中の値。変えたら自動で保存する。保存済みの値に戻ったら、前の保存で出た問題の表示を消す
  var form: SettingsForm {
    didSet {
      if !hasUnsavedChanges {
        issues = []
        saveFailed = false
      }
      guard !isAdoptingValues else { return }
      if isTyping { hasUncommittedText = true } else { scheduleAutosave() }
    }
  }
  /// 直前の保存で見つかった問題。その項目は前の値のまま使っている
  private(set) var issues: [SettingsIssue] = []
  /// 直前の保存に失敗した（書き込めなかった）か
  private(set) var saveFailed = false
  /// 保存済みの予算・単価表・為替レート・使用量の記録の有無が変わるたびに増える番号。画面が推定費用を読み直す契機に使う
  private(set) var costInputsVersion = 0
  private(set) var cost: CostState = .loading

  /// 「統計を消す」の状態（AI-08）
  enum UsageStatisticsRemoval: Equatable {
    case idle
    case removing
    case removed
    /// データベースを開けない・消せない
    case failed
  }

  private(set) var usageStatisticsRemoval: UsageStatisticsRemoval = .idle

  /// 履歴をオフにして消すときの、残っている履歴の削除の状態（ASK-08）
  enum AskHistoryRemoval: Equatable {
    case idle
    /// 消している途中。終わるまで履歴をオンにして保存できない（削除の前の世代で次の会話を始めない）
    case removing
    /// データベースを開けない・消せない。設定はオフのままで、もう一度消せる
    case failed
  }

  private(set) var askHistoryRemovalState: AskHistoryRemoval = .idle

  /// 翻訳パネルの「@」で直近に使った状況の件数（TRN-06, #442）。保存済みの値から読む。
  /// 状況はパネルが保存するため、画面を開いている間に増えたら `adoptExternalChanges()` で読み直す
  private(set) var recentTranslationSituationCount = 0
  /// 直前の「直近の状況を消す」が保存できなかったか
  private(set) var recentTranslationSituationsClearFailed = false

  /// 翻訳パネルの直近の状況をすべて消す（TRN-06）。編集中のほかの項目は保存しない。消せたら `true`
  @discardableResult
  func clearRecentTranslationSituations() -> Bool {
    // ほかの画面・パネルの保存を上書きしないよう、保存の直前に最新を読む
    var latest = store.load()
    latest.translationPreferences.recentSituations = []
    do {
      try store.save(latest)
    } catch {
      recentTranslationSituationsClearFailed = true
      return false
    }
    saved.translationPreferences.recentSituations = []
    recentTranslationSituationCount = 0
    recentTranslationSituationsClearFailed = false
    return true
  }

  /// 翻訳の履歴の「履歴を消す」の状態（TRN-12）
  enum TranslationHistoryRemoval: Equatable {
    case idle
    case removing
    /// 消した
    case removed
    /// データベースを開けない・消せない。もう一度消せる
    case failed
  }

  private(set) var translationHistoryRemovalState: TranslationHistoryRemoval = .idle

  /// 翻訳の履歴をすべて消す（TRN-12）。設定の値は変えない。消している途中なら何もしない
  func removeTranslationHistory() async {
    guard translationHistoryRemovalState != .removing else { return }
    translationHistoryRemovalState = .removing
    translationHistoryRemovalState = await removeTranslationHistoryAction() ? .removed : .failed
  }

  /// 質問の履歴を残すのをやめる（ASK-08）。残っている履歴を消すかは、画面で確かめてから渡す
  func disableAskHistory(removingHistory: Bool) {
    form.askHistoryEnabled = false
    save(removingAskHistory: removingHistory)
  }

  private let store: AppSettingsStore
  private let openUsageStore: @Sendable () async throws -> MonthlyUsageStore
  /// 統計をすべて消す。消せたら `true`。予算の判定に使う月の合計は消さない
  private let removeUsageStatistics: @Sendable () async -> Bool
  /// 質問の履歴をすべて消す（ASK-08）。消せたら `true`。消す前に全削除の世代を進め、それより前に始めた保存を書き込ませない
  private let removeAskHistory: @MainActor () async -> Bool
  /// 翻訳の履歴をすべて消す（TRN-12）。消せたら `true`。消す前に全削除の世代を進め、それより前に始めた保存を書き込ませない
  private let removeTranslationHistoryAction: @MainActor () async -> Bool
  /// 履歴を消している途中の処理（テストで待つ）
  private(set) var askHistoryRemoval: Task<Void, Never>?
  /// 一度開いた保存先を使い回す（読み直すたびにデータベースを開き直さない）
  private var usageStore: MonthlyUsageStore?
  private let now: @Sendable () -> Date
  private let calendar: Calendar
  /// 画面の値を変えてから保存するまでの待ち。文字を打つたびに保存しないため。`nil` なら自動で保存しない（テスト用）
  private let autosaveDelay: Duration?
  private var autosave: Task<Void, Never>?
  private var isTyping = false
  /// 文字の欄に、まだ保存していない打ちかけの値があるか
  private var hasUncommittedText = false
  /// 保存先の値を画面に取り込んでいる途中か。利用者の操作ではないため、自動の保存を始めない
  private var isAdoptingValues = false
  /// 最後に読み込んだ・保存した設定。推定費用の表示はこの値（保存済みの値）で作る
  private var saved: AppSettings {
    didSet {
      if saved.monthlyBudget != oldValue.monthlyBudget || saved.priceTable != oldValue.priceTable
        || saved.yenPerDollar != oldValue.yenPerDollar
        || saved.yenPerDollarPublishedOn != oldValue.yenPerDollarPublishedOn
        || saved.usageStatisticsEnabled != oldValue.usageStatisticsEnabled
      {
        costInputsVersion += 1
      }
    }
  }

  /// 今の入力で実際に使われる設定。問題のある項目は前の値のまま（`SettingsForm.applying(to:)`）
  var effectiveSettings: AppSettings { form.applying(to: saved).settings }

  /// 自動で取った為替レート（例：「1 ドル = 161.05 円（2026/12/4 公表）」）。円の予算を保存していなければ `nil`
  var exchangeRateNote: String? {
    guard saved.monthlyBudget?.currencyCode == CloudCostBridge.yenCode else { return nil }
    guard let rate = saved.yenPerDollar else { return "取得中（取れるまでクラウドへは送りません）" }
    let text = "1 ドル = \(rate.formatted(.number)) 円"
    guard let day = saved.yenPerDollarPublishedOn else { return text }
    return "\(text)（\(String(day.year))/\(day.month)/\(day.day) 公表）"
  }

  /// 今月の推定費用の表示（円の予算なら円を並べる）。
  /// 読み直している間に新しい上限と前の残りを並べないよう、その費用を読んだときの設定のレートと上限を使う
  func costDisplay(for summary: EstimatedCostSummary) -> CostDisplay {
    CostDisplay(summary: summary, settings: costSettings ?? saved)
  }
  /// `cost` を読んだときの設定
  private var costSettings: AppSettings?
  /// 推定費用の読み込みの世代。古い読み込みの結果で新しい表示を上書きしない
  private var costGeneration = 0
  /// 保存先の変更を受けているか（`followStoreChanges()`）
  private var isFollowingStoreChanges = false

  init(
    store: AppSettingsStore,
    openUsageStore: @escaping @Sendable () async throws -> MonthlyUsageStore,
    removeUsageStatistics: @escaping @Sendable () async -> Bool = { false },
    removeAskHistory: @escaping @MainActor () async -> Bool = { true },
    removeTranslationHistory: @escaping @MainActor () async -> Bool = { true },
    now: @escaping @Sendable () -> Date = { Date() },
    calendar: Calendar = .current,
    autosaveDelay: Duration? = nil
  ) {
    self.store = store
    self.openUsageStore = openUsageStore
    self.removeUsageStatistics = removeUsageStatistics
    self.removeAskHistory = removeAskHistory
    self.removeTranslationHistoryAction = removeTranslationHistory
    self.now = now
    self.calendar = calendar
    self.autosaveDelay = autosaveDelay
    let settings = store.load()
    saved = settings
    form = SettingsForm(settings: settings)
    recentTranslationSituationCount = settings.translationPreferences.recentSituations.count
  }

  /// 編集中の値が、最後に読み込んだ・保存した値と違うか（保存を待っている、または問題があって保存していない項目がある）
  var hasUnsavedChanges: Bool {
    !form.hasSameValues(as: SettingsForm(settings: saved))
  }

  private func cancelPendingSave() {
    autosave?.cancel()
    autosave = nil
    hasUncommittedText = false
  }

  private func scheduleAutosave() {
    guard let autosaveDelay else { return }
    autosave?.cancel()
    autosave = Task { [weak self] in
      try? await Task.sleep(for: autosaveDelay)
      guard !Task.isCancelled else { return }
      self?.save()
    }
  }

  /// 文字の欄の1文字ごとの変更。打ち終える（`saveImmediately()`）か、ほかの項目を変えるまで保存しない。
  /// 予算を消して打ち直す途中や、除外アプリの bundle ID を直す途中の値で、上限や除外が外れないようにする
  func type(_ change: () -> Void) {
    // 先に変えたほかの項目を、打ちかけの値と一緒に保存しない
    if autosave != nil { save() }
    isTyping = true
    defer { isTyping = false }
    change()
  }

  /// 待っている保存・打ちかけの文字があれば、すぐに保存する（文字を打ち終えたとき・画面を閉じるとき・アプリを終えるとき）
  func saveImmediately() {
    guard autosave != nil || hasUncommittedText else { return }
    save()
  }

  /// ほかのアプリに移ったときの保存。値をコピーしに行く途中で上限や除外が外れないよう、打ちかけの文字は打ち終えるまで保存しない
  func applicationResignedActive() {
    guard !hasUncommittedText else { return }
    saveImmediately()
  }

  /// 保存先の値を画面に取り込む（自動の保存を始めない）
  private func adopt(_ change: () -> Void) {
    isAdoptingValues = true
    defer { isAdoptingValues = false }
    change()
  }

  /// 保存済みの値を読み直す。画面を開くたびに呼び、ほかの画面（同意など）で変わった値も反映する
  func reload() {
    cancelPendingSave()
    saved = store.load()
    adopt { form = SettingsForm(settings: saved) }
    recentTranslationSituationCount = saved.translationPreferences.recentSituations.count
    recentTranslationSituationsClearFailed = false
    issues = []
    saveFailed = false
    // 前に開いたときの「統計を消す」の結果は出し直さない（消している途中ならそのまま）
    if usageStatisticsRemoval != .removing { usageStatisticsRemoval = .idle }
  }

  /// 設定を出している画面の数。#324 で設定のウィンドウと本体ウィンドウの2つに出していた名残で、今は本体ウィンドウの「設定」だけ（#325）
  private(set) var visibleScreenCount = 0

  /// 設定の画面が表示されたときに呼ぶ。ほかに表示中の画面がなければ保存済みの値を読み直す（`reload()`。
  /// 閉じて開き直したり、ほかの画面に移って戻ったりしたら、問題があって保存していない入力と問題の表示を捨てる）。
  /// ほかの画面が表示中なら、そこで入力中の値と問題の表示を残し、メニューで変えた値だけを取り込む（`adoptExternalChanges()`）。
  ///
  /// 設定を出す画面が2つになっても、片方を開いたときにもう片方の入力を消さない
  func screenAppeared() {
    if visibleScreenCount == 0 {
      reload()
    } else {
      adoptExternalChanges()
    }
    visibleScreenCount += 1
  }

  /// 設定の画面が隠れたとき（ウィンドウを閉じた・本体ウィンドウでほかの画面に移った）に呼ぶ
  func screenDisappeared() {
    saveImmediately()
    visibleScreenCount = max(0, visibleScreenCount - 1)
  }

  /// ほかの画面で保存された値（文体・整形の実行先・録音ショートカット・為替レートなど）を取り込む（#197）。
  ///
  /// この画面で編集中の項目は編集中の値のままにし、編集していない項目だけを保存先の値にする。
  /// 開いたままの画面で値を変えて保存しても、メニューで変えた値を画面を開いた時点の値に戻さない
  func adoptExternalChanges() {
    adopt { mergeExternalChanges() }
  }

  private func mergeExternalChanges() {
    let latest = store.load()
    if form.inputMode == saved.inputMode {
      form.inputMode = latest.inputMode
    }
    // 録音ショートカットは初回セットアップでも変えられる
    if form.recordingShortcut == saved.recordingShortcut {
      form.recordingShortcut = latest.recordingShortcut
    }
    if form.refinementMode == saved.refinementMode {
      form.refinementMode = latest.refinementMode
    }
    let savedProvider = RefinementProviderChoice(
      engine: saved.refinementEngine, cloudProvider: saved.cloudRefinementProvider)
    if form.provider == savedProvider {
      form.provider = RefinementProviderChoice(
        engine: latest.refinementEngine, cloudProvider: latest.cloudRefinementProvider)
    }
    saved.inputMode = latest.inputMode
    saved.recordingShortcut = latest.recordingShortcut
    // 為替レートは画面で編集せず、円の上限を入れた後に自動で取って保存する（AI-05）
    saved.yenPerDollar = latest.yenPerDollar
    saved.yenPerDollarPublishedOn = latest.yenPerDollarPublishedOn
    saved.refinementMode = latest.refinementMode
    saved.refinementEngine = latest.refinementEngine
    saved.cloudRefinementProvider = latest.cloudRefinementProvider
    // 翻訳ウィンドウの調整パネル（TRN-16）で変えた値も、この画面で編集していなければ取り込む
    let savedTranslation = saved.translationPreferences
    let latestTranslation = latest.translationPreferences
    if form.translationModelTier == savedTranslation.modelTier {
      form.translationModelTier = latestTranslation.modelTier
    }
    if form.translationStyle == savedTranslation.style {
      form.translationStyle = latestTranslation.style
    }
    if form.translationReading == savedTranslation.reading {
      form.translationReading = latestTranslation.reading
    }
    if form.translationSendsOnEnter == savedTranslation.sendsOnEnter {
      form.translationSendsOnEnter = latestTranslation.sendsOnEnter
    }
    saved.translationPreferences.modelTier = latestTranslation.modelTier
    saved.translationPreferences.style = latestTranslation.style
    saved.translationPreferences.reading = latestTranslation.reading
    saved.translationPreferences.sendsOnEnter = latestTranslation.sendsOnEnter
    // 翻訳パネルが足した直近の状況は画面で編集しないため、そのまま取り込む
    saved.translationPreferences.recentSituations = latest.translationPreferences.recentSituations
    recentTranslationSituationCount = latest.translationPreferences.recentSituations.count
    // 保存済みの値が変わって編集中の値と同じになったら、前の保存で出た問題の表示を消す。
    // `form` の didSet は `saved` を進める前に走るため、ここで改めて判定する
    if !hasUnsavedChanges {
      issues = []
      saveFailed = false
    }
  }

  /// 保存先が変わるたびに `adoptExternalChanges()` を呼ぶ。何度呼んでも登録は1回だけ
  func followStoreChanges() {
    guard !isFollowingStoreChanges else { return }
    isFollowingStoreChanges = true
    // 設定画面はアプリの終了まで同じものを使うため、戻り値（登録の解除に使う）は持たない
    _ = NotificationCenter.default.addObserver(
      forName: UserDefaults.didChangeNotification, object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self else { return }
        self.adoptExternalChanges()
      }
    }
  }

  /// 入力を検証し、問題のない項目を保存する。問題がなく、保存もできたら true。
  ///
  /// 保存の基準には保存先の最新の値を使い、この画面で扱わない項目（同意状態など）をほかの画面の変更ごと残す。
  /// 打っている途中の入力欄を書き換えないよう、画面の値は保存した値に置き換えない
  /// - Parameter removingAskHistory: 履歴をオフにする保存のときに、残っている履歴を消すか（ASK-08）
  @discardableResult
  func save(removingAskHistory: Bool = false) -> Bool {
    cancelPendingSave()
    adoptExternalChanges()
    let latest = store.load()
    var (settings, issues) = form.applying(to: latest)
    // 消している途中に履歴をオンにすると、次の会話が削除の前の世代で始まり、保存できなくなる
    if settings.askHistoryEnabled, !latest.askHistoryEnabled, askHistoryRemovalState == .removing {
      settings.askHistoryEnabled = false
      issues.append(.askHistoryRemoving)
    }
    self.issues = issues
    if settings != latest {
      do {
        try store.save(settings)
      } catch {
        saveFailed = true
        return false
      }
    }
    saveFailed = false
    // 消すと確かめたときだけ、残っている履歴を消す（ASK-08）。オンにした直後で保存先がまだオフのままでも消す
    if removingAskHistory, !settings.askHistoryEnabled {
      startAskHistoryRemoval()
    } else if settings.askHistoryEnabled, askHistoryRemovalState == .failed {
      // 履歴を使い直すと決めたら、消せなかった知らせと再試行を下げる
      askHistoryRemovalState = .idle
    }
    saved = settings
    // 円の予算に置き換わったら、以前の予算の案内を下げる
    if form.legacyBudget != nil, SettingsForm(settings: settings).legacyBudget == nil {
      adopt { form.clearLegacyBudget() }
    }
    recentTranslationSituationCount = settings.translationPreferences.recentSituations.count
    return issues.isEmpty
  }

  /// 消せなかった履歴をもう一度消す（ASK-08）。履歴がオフのまま、前に消せなかったときだけ
  func retryAskHistoryRemoval() {
    guard askHistoryRemovalState == .failed, !store.load().askHistoryEnabled else { return }
    startAskHistoryRemoval()
  }

  /// 残っている履歴を消し始める。前の削除が終わってから消し、最後の削除の結果を状態に残す
  private func startAskHistoryRemoval() {
    askHistoryRemovalState = .removing
    pendingAskHistoryRemovals += 1
    let previous = askHistoryRemoval
    let removeAskHistory = removeAskHistory
    askHistoryRemoval = Task { [weak self] in
      await previous?.value
      let removed = await removeAskHistory()
      self?.finishAskHistoryRemoval(removed: removed)
    }
  }

  /// 並んでいる履歴の削除の数
  private var pendingAskHistoryRemovals = 0

  private func finishAskHistoryRemoval(removed: Bool) {
    pendingAskHistoryRemovals -= 1
    guard pendingAskHistoryRemovals == 0 else { return }
    askHistoryRemovalState = removed ? .idle : .failed
  }

  /// 使用量と費用の統計をすべて消す（AI-08）。画面で確かめてから呼ぶ。
  ///
  /// 予算の判定に使う今月の推定費用の累計（`monthlyUsage`）は消さないため、推定費用の表示と予算の判定は変わらない
  func removeAllUsageStatistics() async {
    guard usageStatisticsRemoval != .removing else { return }
    usageStatisticsRemoval = .removing
    usageStatisticsRemoval = await removeUsageStatistics() ? .removed : .failed
  }

  /// 指定した行の問題
  func issues(forRow id: Int) -> [SettingsIssue] {
    issues.filter { $0.rowID == id }
  }

  /// 行に属さない問題のうち、`candidates` に含まれるもの
  func issues(in candidates: Set<SettingsIssue>) -> [SettingsIssue] {
    issues.filter { candidates.contains($0) }
  }

  /// 保存済みの設定で、今月の推定費用を読み直す（AI-05）
  func refreshCost() async {
    costGeneration += 1
    let generation = costGeneration
    let settings = saved
    let configuration: CloudCostBridge.Configuration
    do throws(CloudCostBridge.Unavailable) {
      configuration = try CloudCostBridge.configuration(for: settings, at: now(), in: calendar)
    } catch {
      cost = .unavailable(error)
      return
    }
    // 読み直すたびに表示を縮めて、下の入力欄を動かさない
    if case .summary = cost {} else { cost = .loading }
    let openUsageStore = self.openUsageStore
    let usageStore = self.usageStore
    let result = await Task.detached {
      () -> (store: MonthlyUsageStore?, state: CostState) in
      let opened: MonthlyUsageStore
      do {
        if let usageStore {
          opened = usageStore
        } else {
          opened = try await openUsageStore()
        }
      } catch {
        return (nil, .unreadable)
      }
      do {
        let summary = try CloudCostBridge.estimatedCostSummary(
          configuration: configuration, usageStore: opened,
          usesStatistics: settings.usageStatisticsEnabled)
        return (opened, .summary(summary))
      } catch let reason as CloudCostBridge.Unavailable {
        return (opened, .unavailable(reason))
      } catch {
        return (opened, .unreadable)
      }
    }.value
    if let store = result.store {
      self.usageStore = store
    }
    guard generation == costGeneration else { return }
    costSettings = settings
    cost = result.state
  }
}
