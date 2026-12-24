import Foundation
import Observation
import UtterAI
import UtterPersistence

/// 設定画面の状態（2.1〜2.3節, 5章, 6章, AC-05, AI-05, CTX-01, CTX-02）。
///
/// 入力の検証は `SettingsForm`、保存は UtterPersistence の `AppSettingsStore`（版 2）、
/// 推定費用の表示用の値は `CloudCostBridge` が作る。ここは三者をつなぎ、保存できたときだけ画面の内容を進める。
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

  /// 編集中の値。保存済みの値に戻ったら、前の保存で出た問題の表示を消す
  /// （「元に戻す」も「保存」も、変更がない間は押せないため、ほかに消す手段がない）
  var form: SettingsForm {
    didSet {
      if !hasUnsavedChanges {
        issues = []
        saveFailed = false
      }
    }
  }
  /// 直前の保存で見つかった問題。保存に成功するか、元に戻すと空になる
  private(set) var issues: [SettingsIssue] = []
  /// 直前の保存に失敗した（書き込めなかった）か
  private(set) var saveFailed = false
  /// 直前の「保存」が成功したことを知らせているか。画面が数秒後に `hideSavedNotice(id:)` で消す
  private(set) var showsSavedNotice = false
  /// 保存に成功するたびに増える番号。前の保存の知らせを消す処理が、新しい保存の知らせを消さないために使う
  private(set) var savedNoticeID = 0
  private(set) var cost: CostState = .loading
  /// 保存済みの予算・単価表・為替レートが変わるたびに増える番号。画面が推定費用を読み直す契機に使う
  private(set) var costInputsVersion = 0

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

  /// 質問の履歴をオフにして保存するときに、残っている履歴を消すか（ASK-08）。既定は消す。
  /// 保存済みの設定で履歴がオンのまま、画面でオフにしたときだけ使う
  var removesAskHistoryOnDisable = true

  /// 画面で履歴をオフにしていて、保存すると履歴を使わなくなるか（残っている履歴を消すかを選ぶ欄を出す）
  var isDisablingAskHistory: Bool {
    saved.askHistoryEnabled && !form.askHistoryEnabled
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
  /// 最後に読み込んだ・保存した設定。推定費用の表示はこの値（保存済みの値）で作る
  private var saved: AppSettings {
    didSet {
      if saved.monthlyBudget != oldValue.monthlyBudget || saved.priceTable != oldValue.priceTable
        || saved.yenPerDollar != oldValue.yenPerDollar
        || saved.yenPerDollarPublishedOn != oldValue.yenPerDollarPublishedOn
      {
        costInputsVersion += 1
      }
    }
  }

  /// 自動で取った為替レート（例：「1 ドル = 161.05 円（2026/12/4 公表）」）。円の予算を保存していなければ `nil`
  var exchangeRateNote: String? {
    guard saved.monthlyBudget?.currencyCode == CloudCostBridge.yenCode else { return nil }
    guard let rate = saved.yenPerDollar else { return "取得中（取れるまでクラウドへは送りません）" }
    let text = "1 ドル = \(rate.formatted(.number)) 円"
    guard let day = saved.yenPerDollarPublishedOn else { return text }
    return "\(text)（\(String(day.year))/\(day.month)/\(day.day) 公表）"
  }

  /// 今月の推定費用の表示（円の予算なら円を並べる）。保存済みの設定のレートと上限を使う
  func costDisplay(for summary: EstimatedCostSummary) -> CostDisplay {
    CostDisplay(summary: summary, settings: saved)
  }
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
    calendar: Calendar = .current
  ) {
    self.store = store
    self.openUsageStore = openUsageStore
    self.removeUsageStatistics = removeUsageStatistics
    self.removeAskHistory = removeAskHistory
    self.removeTranslationHistoryAction = removeTranslationHistory
    self.now = now
    self.calendar = calendar
    let settings = store.load()
    saved = settings
    form = SettingsForm(settings: settings)
    recentTranslationSituationCount = settings.translationPreferences.recentSituations.count
  }

  /// まだ保存していない変更があるか。編集中の値が、最後に読み込んだ・保存した値と違えば true
  var hasUnsavedChanges: Bool {
    !form.hasSameValues(as: SettingsForm(settings: saved))
  }

  /// 保存の知らせを消す。`id` が最新の保存のものでなければ何もしない
  func hideSavedNotice(id: Int) {
    guard id == savedNoticeID else { return }
    showsSavedNotice = false
  }

  /// 保存済みの値を読み直す。画面を開くたびに呼び、ほかの画面（同意など）で変わった値も反映する
  func reload() {
    saved = store.load()
    form = SettingsForm(settings: saved)
    recentTranslationSituationCount = saved.translationPreferences.recentSituations.count
    recentTranslationSituationsClearFailed = false
    issues = []
    saveFailed = false
    showsSavedNotice = false
    // 前に開いたときの「統計を消す」の結果は出し直さない（消している途中ならそのまま）
    if usageStatisticsRemoval != .removing { usageStatisticsRemoval = .idle }
  }

  /// 設定を出している画面の数。#324 で設定のウィンドウと本体ウィンドウの2つに出していた名残で、今は本体ウィンドウの「設定」だけ（#325）
  private(set) var visibleScreenCount = 0

  /// 設定の画面が表示されたときに呼ぶ。ほかに表示中の画面がなければ保存済みの値を読み直す（`reload()`。
  /// 閉じて開き直したり、ほかの画面に移って戻ったりしたら、保存していない入力と問題の表示を捨てる）。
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
    visibleScreenCount = max(0, visibleScreenCount - 1)
  }

  /// ほかの画面で保存された値（文体・整形の実行先・録音ショートカット・為替レートなど）を取り込む（#197）。
  ///
  /// この画面で編集中の項目は編集中の値のままにし、編集していない項目だけを保存先の値にする。
  /// 開いたままの画面で「保存」しても、メニューで変えた値を画面を開いた時点の値に戻さない
  func adoptExternalChanges() {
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

  /// 編集中の値を捨て、保存済みの値に戻す
  func revert() {
    form = SettingsForm(settings: saved)
    issues = []
    saveFailed = false
    showsSavedNotice = false
  }

  /// 入力を検証して保存する。成功したら true。
  ///
  /// 保存の基準には保存先の最新の値を使い、この画面で扱わない項目（同意状態など）をほかの画面の変更ごと残す
  @discardableResult
  func save() -> Bool {
    adoptExternalChanges()
    let latest = store.load()
    let settings: AppSettings
    do throws(SettingsValidationError) {
      settings = try form.applied(to: latest)
      // 消している途中に履歴をオンにすると、次の会話が削除の前の世代で始まり、保存できなくなる
      if settings.askHistoryEnabled, !latest.askHistoryEnabled, askHistoryRemovalState == .removing
      {
        throw SettingsValidationError(issues: [.askHistoryRemoving])
      }
    } catch {
      issues = error.issues
      saveFailed = false
      showsSavedNotice = false
      return false
    }
    do {
      try store.save(settings)
    } catch {
      issues = []
      saveFailed = true
      showsSavedNotice = false
      return false
    }
    // 履歴をオフにして保存したら、選んだときだけ残っている履歴を消す（ASK-08）。
    // 保存済みの値で判定し、ほかの画面で先にオフにしていたときは消さない
    if latest.askHistoryEnabled, !settings.askHistoryEnabled, removesAskHistoryOnDisable {
      startAskHistoryRemoval()
    } else if settings.askHistoryEnabled, askHistoryRemovalState == .failed {
      // 履歴を使い直すと決めたら、消せなかった知らせと再試行を下げる
      askHistoryRemovalState = .idle
    }
    removesAskHistoryOnDisable = true
    saved = settings
    form.reloadAfterSaving(settings)
    recentTranslationSituationCount = settings.translationPreferences.recentSituations.count
    issues = []
    saveFailed = false
    savedNoticeID += 1
    showsSavedNotice = true
    return true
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
    let configuration: CloudCostBridge.Configuration
    do throws(CloudCostBridge.Unavailable) {
      configuration = try CloudCostBridge.configuration(for: saved, at: now(), in: calendar)
    } catch {
      cost = .unavailable(error)
      return
    }
    cost = .loading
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
          configuration: configuration, usageStore: opened)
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
    cost = result.state
  }
}
