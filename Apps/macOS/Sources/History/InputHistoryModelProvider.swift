import UtterCore
import UtterPersistence

/// 入力履歴の画面の状態をアプリ全体で1つだけ作って共有する。
///
/// ウインドウを閉じても途中の操作（無効化の削除など）は続き、開き直した後の操作はその完了を待つ必要があるため、
/// ウインドウごとに作り直さない（`InputHistoryScreenModel`）。
@MainActor
final class InputHistoryModelProvider {
  private let database: AppDatabaseProvider
  private let settingsStore: AppSettingsStore
  private let onHistoryChanged: @MainActor () -> Void
  private var model: InputHistoryScreenModel?

  /// - Parameter onHistoryChanged: 履歴・履歴の設定を変えうる操作（有効化・無効化・削除など）を終えるたびに呼ぶ。
  ///   ホームの最近の入力を読み直す（#328）
  init(
    database: AppDatabaseProvider, settingsStore: AppSettingsStore,
    onHistoryChanged: @escaping @MainActor () -> Void = {}
  ) {
    self.database = database
    self.settingsStore = settingsStore
    self.onHistoryChanged = onHistoryChanged
  }

  func screenModel() async throws -> InputHistoryScreenModel {
    if let model { return model }
    let historyStore = InputHistoryStore(database: try await database.database())
    // データベースを開くのを待つ間に、ほかの呼び出しが作っていればそれを使う
    if let model { return model }
    let model = InputHistoryScreenModel(
      settingsStore: settingsStore, historyStore: historyStore,
      retentionKey: \.macHistoryRetention,
      onHistoryChanged: onHistoryChanged)
    self.model = model
    return model
  }

  /// 1件を削除し、削除できたかを返す（ホームの最近の入力, #328）。
  /// 入力履歴のウインドウと同じ状態を通すため、開いているウインドウの一覧からも消える
  func remove(session: SessionID) async -> Bool {
    guard let model = try? await screenModel() else { return false }
    return await model.remove(session: session)
  }
}
