import Foundation
import Observation
import UtterCore
import UtterPersistence
import UtterText

/// iOS の「辞書」タブの状態（TXT-03, #298）。辞書語（Claude への整形に添える）と置換（端末の中で行う）を足し・消しする。
///
/// 保存は macOS と同じ `DictionaryStore`（推定費用・統計と同じデータベース）。読み書きはメインスレッドの外で行う。
/// 録音の整形は `load(database:)` で保存した辞書を読み、置換を適用して辞書語を添える（`RefinementRequestPreparer`）
@MainActor
@Observable
public final class DictionaryScreenModel {
  /// 辞書語
  public private(set) var terms: [String] = []
  /// 置換（読み → 書き）
  public private(set) var rules: [StoredReplacementRule] = []
  /// 読み込んだか
  public private(set) var isLoaded = false
  /// 直近の操作の失敗。次の操作を始めると消す。入力値は含めない
  public private(set) var errorMessage: String?

  private let database: @Sendable () throws -> UtterDatabase
  /// 読み込みを重ねたとき、最後に始めた読み込みの結果だけを反映するための番号
  private var loadGeneration = 0

  /// 読み込みの失敗の文言。読み込めたら消す（ほかの操作の失敗は消さない）
  static let loadFailureMessage = "辞書を読み込めませんでした。"
  /// 保存済みの置換とぶつかるときの文言
  static let conflictingRuleMessage = "ほかの置換とぶつかるため、足せません。"

  /// 保存済みの内容とぶつかるため保存しなかった
  private struct Rejection: Error {
    let message: String
  }

  /// - Parameter database: 辞書を保存するデータベース（推定費用・統計と同じ接続）
  public init(database: @escaping @Sendable () throws -> UtterDatabase) {
    self.database = database
  }

  /// 保存した辞書を読み込む
  public func load() async {
    loadGeneration += 1
    let generation = loadGeneration
    let database = database
    do {
      let contents = try await Task.detached {
        try DictionaryStore(database: database()).contents()
      }.value
      // 後から始めた読み込みがあれば、古い内容で上書きしない
      guard generation == loadGeneration else { return }
      terms = contents.terms
      rules = contents.rules
      isLoaded = true
      if errorMessage == Self.loadFailureMessage { errorMessage = nil }
    } catch {
      guard generation == loadGeneration else { return }
      errorMessage = Self.loadFailureMessage
    }
  }

  /// 辞書語を足す。空・すでにある語は足さない
  /// - Returns: 足したら `true`
  @discardableResult
  public func addTerm(_ spelling: String) async -> Bool {
    errorMessage = nil
    let trimmed = spelling.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      errorMessage = "語を入力してください。"
      return false
    }
    guard !terms.contains(trimmed) else {
      errorMessage = "同じ語がすでにあります。"
      return false
    }
    return await perform("辞書語を保存できませんでした。") { try $0.addTerm(trimmed) }
  }

  /// 辞書語を消す
  public func removeTerm(_ spelling: String) async {
    errorMessage = nil
    await perform("辞書語を消せませんでした。") { try $0.removeTerm(spelling) }
  }

  /// 置換を足す。読みが空・ほかの置換とぶつかる（同じ読みなど）ときは足さない。
  ///
  /// ぶつかるかは、画面に出している一覧ではなく、保存する直前に読んだ保存済みの内容で決める
  /// （読み込みに失敗していても、保存済みの同じ読みの置換を黙って上書きしない。`saveRule` は同じ読みを上書きするため）
  /// - Returns: 足したら `true`
  @discardableResult
  public func addRule(pattern: String, replacement: String) async -> Bool {
    errorMessage = nil
    let rule = StoredReplacementRule(
      pattern: pattern.trimmingCharacters(in: .whitespacesAndNewlines),
      replacement: replacement.trimmingCharacters(in: .whitespacesAndNewlines))
    guard !rule.pattern.isEmpty else {
      errorMessage = "読みを入力してください。"
      return false
    }
    let conflict = Self.conflictingRuleMessage
    return await perform("置換を保存できませんでした。") { store in
      let stored = try store.contents()
      do {
        _ = try Self.dictionary(from: (stored.terms, stored.rules + [rule]))
      } catch {
        throw Rejection(message: conflict)
      }
      try store.saveRule(rule)
    }
  }

  /// 置換を消す
  public func removeRule(pattern: String) async {
    errorMessage = nil
    await perform("置換を消せませんでした。") { try $0.removeRule(pattern: pattern) }
  }

  /// 保存してから読み直す
  @discardableResult
  private func perform(
    _ failure: String, _ body: @escaping @Sendable (DictionaryStore) throws -> Void
  ) async -> Bool {
    let database = database
    do {
      try await Task.detached { try body(DictionaryStore(database: database())) }.value
    } catch let rejection as Rejection {
      errorMessage = rejection.message
      // 画面の一覧が古いとぶつかった理由が見えないため、保存済みの内容を読み直す
      await load()
      return false
    } catch {
      errorMessage = failure
      return false
    }
    // 保存はできたため、読み直しに失敗しても足せたものとして扱う（もう一度足させない）
    await load()
    return true
  }

  /// 保存した辞書語と置換から辞書を組み立てる（macOS の `DictionaryEditorModel.dictionary(from:)` と同じ）
  nonisolated public static func dictionary(
    from contents: (terms: [String], rules: [StoredReplacementRule])
  ) throws -> UserDictionary {
    try UserDictionary(
      terms: contents.terms.map(DictionaryTerm.init),
      rules: contents.rules.map {
        try ReplacementRule(
          pattern: $0.pattern, replacement: $0.replacement, ignoresCase: $0.ignoresCase)
      })
  }

  /// 録音の整形に使う辞書。読めない・組み立てられないときは `nil`（置換・辞書語なしで整形を続ける）。メインスレッドの外で呼ぶ
  nonisolated public static func load(
    database: @Sendable () throws -> UtterDatabase
  ) -> UserDictionary? {
    guard let contents = try? DictionaryStore(database: database()).contents() else { return nil }
    return try? dictionary(from: contents)
  }
}
