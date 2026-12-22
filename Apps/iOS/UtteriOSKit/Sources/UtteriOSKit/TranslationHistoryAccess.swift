import Foundation
import UtterAI
import UtterCore
import UtterPersistence

/// 翻訳の履歴の読み書き（iTRN-14）。本番は `MainAppTranslationHistory`、テストは Stub
@MainActor
public protocol TranslationHistoryAccess: AnyObject {
  /// 設定で履歴が有効か
  var isEnabled: Bool { get }
  /// 全削除の世代。翻訳を始めたときに読み、保存のときに渡す
  func currentGeneration() -> InputHistoryRemovalGate.Generation
  /// 翻訳を保存する（同じ ID は置き換える）。保存できなくても翻訳は続ける
  func record(_ entry: TranslationHistoryEntry, generation: InputHistoryRemovalGate.Generation)
    async
  /// 最終更新の新しい順の履歴。無効・読めなければ空
  func entries() async -> [TranslationHistoryEntry]
  /// 履歴を1件消す。なければ・消せなければ何もしない
  func remove(_ id: UUID) async
  /// 履歴をすべて消す（設定の「履歴をすべて削除」）。消せたかを返す
  func removeAll() async -> Bool
  /// 保持期間を過ぎた履歴を消す（起動時）
  func removeExpired() async
}

/// 本体アプリの翻訳の履歴（iTRN-14）。入力履歴と同じ、本体アプリの中だけのデータベース（App Group に置かない）に保存する。
/// 設定は書き込みの中で読み直し、無効にした後・全削除の後に始まった保存を書き込まない（macOS の TRN-12 と同じ作り）
@MainActor
public final class MainAppTranslationHistory: TranslationHistoryAccess {
  /// 一覧に出す件数の上限（macOS と同じ）
  public static let listLimit = 200

  private let settings: @Sendable () -> AppSettings
  private let database: @Sendable () throws -> UtterDatabase
  private let removalGate = InputHistoryRemovalGate()
  private let now: @Sendable () -> Date

  /// - Parameters:
  ///   - settings: 保存済みの最新の設定を読む。書き込みの中（メインスレッドの外）でも呼ぶ
  ///   - database: 本体アプリの中のデータベースを開く。ディスクを読むため、メインスレッドの外で呼ぶ
  public init(
    settings: @escaping @Sendable () -> AppSettings,
    database: @escaping @Sendable () throws -> UtterDatabase,
    now: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.settings = settings
    self.database = database
    self.now = now
  }

  public var isEnabled: Bool { settings().translationPreferences.historyEnabled }

  public func currentGeneration() -> InputHistoryRemovalGate.Generation { removalGate.current }

  public func record(
    _ entry: TranslationHistoryEntry, generation: InputHistoryRemovalGate.Generation
  ) async {
    let settings = settings
    let date = now()
    let store = store
    // 本体アプリの入力欄で打った文のため、パスワード欄などの判定はない（許可として渡す）。
    // アプリが空だと判定不能として保存を拒否されるため、自アプリを表す固定の名前を渡す
    let decision = SensitiveInputPolicy().decide(
      SensitiveInputContext(secureField: .off, secureEventInput: .off, app: "utter"))
    _ = try? await Task.detached {
      try store().record(
        entry, startDecision: decision, generation: generation, now: date,
        historyEnabled: { settings().translationPreferences.historyEnabled },
        retention: { settings().translationPreferences.historyRetention })
    }.value
  }

  public func entries() async -> [TranslationHistoryEntry] {
    guard isEnabled else { return [] }
    let store = store
    let limit = Self.listLimit
    return (try? await Task.detached { try store().entries(limit: limit) }.value) ?? []
  }

  public func remove(_ id: UUID) async {
    let store = store
    try? await Task.detached { try store().remove(entry: id) }.value
  }

  public func removeAll() async -> Bool {
    let store = store
    do {
      try await Task.detached { try store().removeAll() }.value
      return true
    } catch {
      return false
    }
  }

  public func removeExpired() async {
    let store = store
    let retention = settings().translationPreferences.historyRetention
    let date = now()
    _ = try? await Task.detached { try store().removeExpired(retention: retention, now: date) }
      .value
  }

  private var store: @Sendable () throws -> TranslationHistoryStore {
    let database = database
    let removalGate = removalGate
    return { TranslationHistoryStore(database: try database(), removalGate: removalGate) }
  }
}

// キーフレーズ（TRN-15）と、翻訳の履歴に保存する形の行き来（macOS と同じ。品詞は翻訳の識別子で保存する）
extension TranslationKeyPhrase {
  /// 履歴から開き直す。意味がない・語が空の（壊れた）ものは `nil`。知らない品詞は「その他」にする
  init?(history entry: TranslationHistoryEntry.KeyPhrase) {
    let meanings = entry.meanings.map {
      Meaning(
        partOfSpeech: TranslationPartOfSpeech(rawValue: $0.partOfSpeech) ?? .other, text: $0.text)
    }
    guard !entry.phrase.isEmpty, !meanings.isEmpty else { return nil }
    self.init(
      phrase: entry.phrase, isFrequent: entry.isFrequent, pronunciation: entry.pronunciation,
      meanings: meanings,
      example: entry.example.map { Example(sentence: $0.sentence, translation: $0.translation) },
      synonyms: entry.synonyms)
  }

  /// 履歴に保存する形
  var historyEntry: TranslationHistoryEntry.KeyPhrase {
    TranslationHistoryEntry.KeyPhrase(
      phrase: phrase, isFrequent: isFrequent, pronunciation: pronunciation,
      meanings: meanings.map { .init(partOfSpeech: $0.partOfSpeech.rawValue, text: $0.text) },
      example: example.map { .init(sentence: $0.sentence, translation: $0.translation) },
      synonyms: synonyms)
  }
}
