import Foundation
import UtterAI
import UtterCore
import UtterPersistence

/// 翻訳の履歴の読み書き（TRN-12）。設定を読むたびに読み直し、`TranslationHistoryStore` へ書く。
/// 履歴の全削除の世代（`removalGate`）は、設定画面の「履歴を消す」と同じものを渡す
@MainActor
final class TranslationHistoryAccessor: TranslationHistoryAccess {
  private let settings: @Sendable () -> AppSettings
  private let database: @MainActor () async throws -> UtterDatabase
  private let removalGate: InputHistoryRemovalGate
  private let now: @Sendable () -> Date

  /// - Parameter settings: 保存済みの最新の設定を読む。書き込みの中（メインスレッドの外）でも呼ぶ。
  ///   本番は `UserDefaults.standard` を読む（`UserDefaults` の読み取りはスレッドを問わない）
  init(
    settings: @escaping @Sendable () -> AppSettings,
    database: @escaping @MainActor () async throws -> UtterDatabase,
    removalGate: InputHistoryRemovalGate,
    now: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.settings = settings
    self.database = database
    self.removalGate = removalGate
    self.now = now
  }

  var isEnabled: Bool { settings().translationPreferences.historyEnabled }

  func currentGeneration() -> InputHistoryRemovalGate.Generation { removalGate.current }

  func record(
    _ entry: TranslationHistoryEntry, startDecision: SensitiveInputDecision,
    generation: InputHistoryRemovalGate.Generation
  ) async -> TranslationHistorySkipReason? {
    guard let store = await store() else { return nil }
    let settings = settings
    let date = now()
    // 設定は書き込みの中で読み直す（無効にした後に書き込まない）。保存できなくても翻訳は続ける（履歴に残らないだけ）
    let skipped = try? await Task.detached {
      try store.record(
        entry, startDecision: startDecision, generation: generation, now: date,
        historyEnabled: { settings().translationPreferences.historyEnabled },
        retention: { settings().translationPreferences.historyRetention })
    }.value
    return skipped ?? nil
  }

  func entries() async -> [TranslationHistoryEntry]? {
    guard isEnabled else { return [] }
    guard let store = await store() else { return nil }
    let limit = Self.listLimit
    return try? await Task.detached { try store.entries(limit: limit) }.value
  }

  func remove(_ id: UUID) async -> Bool {
    guard let store = await store() else { return false }
    // 消せなくても翻訳は続ける（呼び出し側が一覧に戻す）
    do {
      try await Task.detached { try store.remove(entry: id) }.value
      return true
    } catch {
      return false
    }
  }

  /// 左の一覧に出す件数の上限（保持期間で消えるまでの件数が多くても、一覧を重くしない）
  static let listLimit = 200

  private func store() async -> TranslationHistoryStore? {
    guard let database = try? await database() else { return nil }
    return TranslationHistoryStore(database: database, removalGate: removalGate)
  }
}

/// 翻訳ウィンドウに出す今月の推定費用（AI-05・AI-08）。設定画面の「AIと料金」と同じ値を、同じ形（円の予算なら円を並べる）で出す。
///
/// 月次予算・単価表がそろわない・累計を読めないときは出さない（`nil`）。送信の判定には使わない
@MainActor
final class TranslationUsageReader: TranslationUsageReading {
  private let settings: () -> AppSettings
  private let database: @MainActor () async throws -> UtterDatabase
  private let now: () -> Date
  private let calendar: Calendar

  init(
    settings: @escaping () -> AppSettings,
    database: @escaping @MainActor () async throws -> UtterDatabase,
    now: @escaping () -> Date = { Date() }, calendar: Calendar = .current
  ) {
    self.settings = settings
    self.database = database
    self.now = now
    self.calendar = calendar
  }

  func monthlyCostText() async -> String? {
    let settings = settings()
    // 今月の推定費用は、月次予算を設定したときだけ出す（TRN-14）
    guard settings.monthlyBudget != nil,
      let configuration = try? CloudCostBridge.configuration(
        for: settings, at: now(), in: calendar),
      let opened = try? await database()
    else { return nil }
    let usageStore = MonthlyUsageStore(database: opened)
    // 今月の分だけを読む小さな問い合わせのため、メインスレッドで読む（設定画面の「AIと料金」と同じ計算）
    guard
      let summary = try? CloudCostBridge.estimatedCostSummary(
        configuration: configuration, usageStore: usageStore,
        usesStatistics: settings.usageStatisticsEnabled)
    else { return nil }
    return CostDisplay(summary: summary, settings: settings).amount(summary.estimatedSpent)
  }
}
