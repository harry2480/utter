import Foundation
import Observation
import UtterCore
import UtterPersistence

/// ホームの「最近の入力」の状態（WIN-04, AC-12, #328）。
///
/// 入力履歴（7章）が有効なときだけ、新しい順に数件を出す。入力先のアプリ名は履歴に持たないため出さない（CTX-03）。
/// コピーと削除は画面から行う。記録・送信はしない
enum HomeRecentInputsState: Equatable, Sendable {
  /// 読み込み中（開いた直後・画面を離れた後）
  case loading
  /// 入力履歴が無効
  case historyDisabled
  /// 入力履歴が有効。新しい順で、空なら履歴がまだない
  case recent([HomeRecentInput])
  /// データベースを読めなかった
  case failed

  /// 出す件数
  static let limit = 5

  init(status: HomeRecentInputsStatus, calendar: Calendar) {
    switch status {
    case .historyDisabled:
      self = .historyDisabled
    case .recent(let entries):
      self = .recent(
        entries.prefix(Self.limit).map { HomeRecentInput(entry: $0, calendar: calendar) })
    }
  }
}

/// 「最近の入力」の読み込みの結果
enum HomeRecentInputsStatus: Sendable {
  case historyDisabled
  /// 新しい順の履歴
  case recent([InputHistoryEntry])
}

/// 「最近の入力」の1件。日時と本文だけを持つ
struct HomeRecentInput: Equatable, Sendable, Identifiable {
  let id: SessionID
  /// 入力した日時（例：「12月2日 9:05」）
  let timeText: String
  let text: String

  init(entry: InputHistoryEntry, calendar: Calendar) {
    id = entry.sessionID
    text = entry.text
    let components = calendar.dateComponents([.month, .day, .hour, .minute], from: entry.createdAt)
    let minute = String(format: "%02d", components.minute ?? 0)
    timeText = "\(components.month ?? 0)月\(components.day ?? 0)日 \(components.hour ?? 0):\(minute)"
  }

  /// VoiceOver で1件として読む文
  var accessibilityLabel: String {
    "\(timeText)、\(text)"
  }
}

// 本文をログに出さないよう、文字列表現とリフレクションには日時と文字数だけを出す
extension HomeRecentInput: CustomStringConvertible, CustomReflectable {
  var description: String {
    "HomeRecentInput(time: \(timeText), length: \(text.count))"
  }

  var customMirror: Mirror {
    Mirror(self, children: ["timeText": timeText, "length": text.count])
  }
}

/// ホームの「最近の入力」の読み込み（WIN-04, AC-12, #328）。
///
/// 画面を出している間（`open()` から `close()` まで）だけ、入力履歴の設定と履歴を読む。
/// 画面を離れたら本文を手放し、離れた後に終わった読み込み・離れた後に始まった読み込み・取り消した読み込みの結果は出さない
/// （モデルはアプリで1つ残るため、次に開いたときに古い本文を出さない）。1件ずつ削除できる。記録・送信はしない
@MainActor
@Observable
final class HomeRecentInputsModel {
  private(set) var state: HomeRecentInputsState = .loading
  /// 直近の削除に失敗したか。次の削除を始めるか、画面を離れると消す
  private(set) var removeFailed = false

  private let calendar: Calendar
  private let removeEntry: @MainActor (SessionID) async -> Bool
  private let load: @MainActor () async throws -> HomeRecentInputsStatus
  /// 画面を出しているか
  private var isOpen = false
  /// 読み込みを重ねたとき・閉じたとき、最後に始めた読み込みの結果だけを出すための番号
  private var generation = 0
  /// 削除を重ねたとき・閉じたとき、最後に始めた削除の失敗だけを出すための番号
  private var removalGeneration = 0

  /// - Parameters:
  ///   - calendar: 日時の表記に使う暦
  ///   - removeEntry: 履歴の1件を削除し、削除できたかを返す
  ///   - load: 入力履歴の設定と、新しい順の履歴を読む
  init(
    calendar: Calendar,
    removeEntry: @escaping @MainActor (SessionID) async -> Bool = { _ in false },
    load: @escaping @MainActor () async throws -> HomeRecentInputsStatus
  ) {
    self.calendar = calendar
    self.removeEntry = removeEntry
    self.load = load
  }

  /// 画面を出したとき（`onAppear`）。この後の `reload()` から読む
  func open() {
    isOpen = true
  }

  /// 読み直す。読み直す間は前の結果を出したままにする。
  /// 画面を出していないとき・取り消した Task の中では読まず、結果を書く時点でもそうなら書かない
  func reload() async {
    guard isOpen, !Task.isCancelled else { return }
    generation += 1
    let current = generation
    let next: HomeRecentInputsState
    do {
      next = HomeRecentInputsState(status: try await load(), calendar: calendar)
    } catch {
      next = .failed
    }
    guard isOpen, current == generation, !Task.isCancelled else { return }
    state = next
  }

  /// 1件を履歴から削除して読み直す。画面を離れても削除は最後まで行う
  func remove(_ id: SessionID) async {
    guard isOpen else { return }
    removeFailed = false
    removalGeneration += 1
    let current = removalGeneration
    let removed = await removeEntry(id)
    if !removed, current == removalGeneration { removeFailed = true }
    await reload()
  }

  /// 画面を離れたとき（`onDisappear`）。本文を手放し、読み込み中の結果も出さない
  func close() {
    isOpen = false
    generation += 1
    state = .loading
    removalGeneration += 1
    removeFailed = false
  }
}

extension HomeRecentInputsModel {
  /// 本番の読み方。入力履歴の有効・無効は読むたびに `settingsStore` から確かめ、無効ならデータベースを開かない。
  /// 履歴はメインスレッドの外で読む
  ///
  /// - Parameters:
  ///   - settingsStore: 入力履歴のウインドウと同じ設定の保存先
  ///   - openDatabase: アプリで1つだけ開くデータベースを取る
  ///   - calendar: 日時の表記に使う暦
  ///   - removeEntry: 履歴の1件を削除し、削除できたかを返す
  static func standard(
    settingsStore: AppSettingsStore,
    openDatabase: @escaping @MainActor () async throws -> UtterDatabase,
    calendar: Calendar,
    removeEntry: @escaping @MainActor (SessionID) async -> Bool = { _ in false }
  ) -> HomeRecentInputsModel {
    HomeRecentInputsModel(calendar: calendar, removeEntry: removeEntry) {
      let settings = settingsStore.load()
      guard settings.historyEnabled else { return .historyDisabled }
      // 保存期間を過ぎて、まだ消していない件は出さない
      let cutoff = settings.macHistoryRetention.cutoff(at: Date())
      let store = InputHistoryStore(database: try await openDatabase())
      return try await Task.detached(priority: .userInitiated) {
        let entries = try store.entries(limit: HomeRecentInputsState.limit)
        return .recent(
          cutoff.map { cutoff in entries.filter { $0.createdAt >= cutoff } } ?? entries)
      }.value
    }
  }
}
