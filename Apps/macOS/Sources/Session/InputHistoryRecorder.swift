import Foundation
import UtterCore
import UtterPersistence

/// 挿入した本文を入力履歴に保存する（7章, AC-12）。MVP 外の先行実装で、履歴は既定で無効。
///
/// 設定で履歴が有効で、保存の直前の入力先が機密入力でない（判定できる）ときだけ `InputHistoryStore.record` で保存する。
/// 履歴の有効・無効は `InputHistoryStore` の書き込みの中でもう一度読むため、無効化と全削除の後に書き込まれることはない。
/// データベースは履歴が有効なときだけ開く。保存に失敗してもセッションには影響させず、本文はログに出さない。
@MainActor
final class InputHistoryRecorder: SessionHistoryRecording {
  private let settingsStore: AppSettingsStore
  private let historyEnabled: @Sendable () -> Bool
  private let retention: @Sendable () -> InputHistoryRetention
  private let database: @MainActor () async throws -> UtterDatabase
  private let now: @Sendable () -> Date
  private let didSave: @MainActor () -> Void

  /// - Parameters:
  ///   - settingsStore: 除外アプリと履歴の有効・無効を読む保存先。入力履歴の画面と同じものを渡す
  ///   - historyEnabled: 保存の書き込みの中で最新の「履歴が有効か」を読む。`settingsStore` と同じ保存先を読む
  ///   - retention: 期限切れの削除の書き込みの中で最新の保存期間を読む。`settingsStore` と同じ保存先を読む
  ///   - database: 入力履歴を保存するデータベース。入力履歴の画面と同じものを渡す
  ///   - now: 保存日時
  ///   - didSave: 録音で1件保存した後に呼ぶ。既定は開いているホームの最近の入力に読み直させる知らせ（#328。本文は載せない）
  init(
    settingsStore: AppSettingsStore,
    historyEnabled: @escaping @Sendable () -> Bool,
    retention: @escaping @Sendable () -> InputHistoryRetention,
    database: @escaping @MainActor () async throws -> UtterDatabase,
    now: @escaping @Sendable () -> Date = { Date() },
    didSave: @escaping @MainActor () -> Void = {
      NotificationCenter.default.post(name: .utterInputHistorySaved, object: nil)
    }
  ) {
    self.settingsStore = settingsStore
    self.historyEnabled = historyEnabled
    self.retention = retention
    self.database = database
    self.now = now
    self.didSave = didSave
  }

  /// `UserDefaults.standard` の設定を読む本番の構成。除外アプリと履歴の有効・無効を同じ保存先から読む
  static func standard(
    database: @escaping @MainActor () async throws -> UtterDatabase
  ) -> InputHistoryRecorder {
    InputHistoryRecorder(
      settingsStore: AppSettingsStore(defaults: .standard),
      // 書き込みの中で最新の設定を読む（UserDefaults の読み取りはスレッドを問わない）
      historyEnabled: { AppSettingsStore(defaults: .standard).load().historyEnabled },
      retention: { AppSettingsStore(defaults: .standard).load().macHistoryRetention },
      database: database)
  }

  func record(
    _ text: String, session: SessionID,
    sensitivity: @escaping @MainActor () -> SensitiveInputContext
  ) async {
    if await save(text, session: session, sensitivity: sensitivity) == .saved {
      didSave()
    }
  }

  /// 起動時に、保存期間を過ぎた履歴を消す（7章）。履歴が無効・期間が無期限（既定）なら、データベースを開かない。
  /// 消せなくても起動は続ける（次の保存のとき・入力履歴のウインドウを開いたときにも消す）
  func removeExpired() async {
    let settings = settingsStore.load()
    guard settings.historyEnabled, settings.macHistoryRetention != .unlimited,
      let database = try? await database()
    else { return }
    let store = InputHistoryStore(database: database)
    let retention = retention
    let date = now()
    _ = try? await Task.detached { try store.removeExpired(retention: retention, now: date) }.value
  }

  /// 保存した結果。本文は含まない
  enum Outcome: Hashable, Sendable {
    case saved
    case skipped(InputHistorySkipReason)
    /// データベースを開けない・書き込めない
    case failed
  }

  /// 本文を保存し、保存したか・しなかった理由を返す
  func save(
    _ text: String, session: SessionID,
    sensitivity: @escaping @MainActor () -> SensitiveInputContext
  ) async -> Outcome {
    let settings = settingsStore.load()
    guard settings.historyEnabled else { return .skipped(.disabled) }
    // `record` は書き込みのキューの中で同期的に判定を求めるため、保存の直前のここで判定した値を渡す
    let decision = SensitiveInputPolicy(excludedApps: Set(settings.excludedApps))
      .decide(sensitivity())
    guard decision.allowsHistory else { return .skipped(.sensitiveInput) }
    guard let database = try? await database() else { return .failed }
    let store = InputHistoryStore(database: database)
    let historyEnabled = historyEnabled
    let date = now()
    let retention = retention
    return await Task.detached { () -> Outcome in
      // 保存の前に、保存期間を過ぎた履歴を消す。消せなくても保存は続ける（次の機会に消す）
      _ = try? store.removeExpired(retention: retention, now: date)
      do {
        let skipped = try store.record(
          text, session: session, at: date, historyEnabled: historyEnabled,
          sensitivity: { decision })
        return skipped.map(Outcome.skipped) ?? .saved
      } catch {
        return .failed
      }
    }.value
  }
}

extension Notification.Name {
  /// 録音で入力履歴に1件保存した。本文・セッションは載せない
  static let utterInputHistorySaved = Notification.Name("UtterInputHistorySaved")
}
