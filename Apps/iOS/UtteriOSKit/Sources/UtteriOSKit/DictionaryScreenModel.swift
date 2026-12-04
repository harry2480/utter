import Foundation
import Observation
import UtterCore
import UtterPersistence
import UtterText

/// iOS の「辞書」タブの状態（TXT-03, #298）。辞書語（Claude への整形に添える）と置換（端末の中で行う）を足し・直し・消しする。
///
/// 辞書語には任意で読み（ひらがな）を付けられ、読みのある語はキーボードのかな漢字変換の候補に出す（iOS-IME-05, iAC-16, #285）。
/// 読み込むたびに、読みのある語の読みと表記だけを App Group に書き出す（`KeyboardUserDictionaryStore`）。
///
/// 保存は macOS と同じ `DictionaryStore`（推定費用・統計と同じデータベース）。読み書きはメインスレッドの外で行う。
/// 録音の整形は `load(database:)` で保存した辞書を読み、置換を適用して辞書語を添える（`RefinementRequestPreparer`）
@MainActor
@Observable
public final class DictionaryScreenModel {
  /// 辞書語と読み
  public private(set) var termEntries: [StoredDictionaryTerm] = []
  /// 辞書語（表記）
  public var terms: [String] { termEntries.map(\.spelling) }
  /// 置換（読み → 書き）
  public private(set) var rules: [StoredReplacementRule] = []
  /// 読み込んだか
  public private(set) var isLoaded = false
  /// 直近の操作の失敗。次の操作を始めると消す。入力値は含めない
  public private(set) var errorMessage: String?

  private let database: @Sendable () throws -> UtterDatabase
  /// キーボードに渡す辞書の書き出し先。App Group を設定していなければ `nil`
  private let keyboardDictionary: KeyboardUserDictionaryStore?
  /// 読み込みを重ねたとき、最後に始めた読み込みの結果だけを反映するための番号
  private var loadGeneration = 0
  /// 直前に始めたキーボードへの書き出し。書き出しを順に行い、古い内容で新しい内容を上書きしない
  private var keyboardExport: Task<Void, Never>?

  /// 読み込みの失敗の文言。読み込めたら消す（ほかの操作の失敗は消さない）
  static let loadFailureMessage = "辞書を読み込めませんでした。"
  /// 保存済みの置換とぶつかるときの文言
  static let conflictingRuleMessage = "ほかの置換とぶつかるため、足せません。"

  /// 保存済みの内容とぶつかるため保存しなかった
  private struct Rejection: Error {
    let message: String
  }

  /// 読みにひらがな以外があるときの文言
  static let invalidReadingMessage = "読みはひらがなで入力してください。"

  /// - Parameters:
  ///   - database: 辞書を保存するデータベース（推定費用・統計と同じ接続）
  ///   - keyboardDictionary: キーボードに渡す辞書の書き出し先（App Group）。なければ書き出さない
  public init(
    database: @escaping @Sendable () throws -> UtterDatabase,
    keyboardDictionary: KeyboardUserDictionaryStore? = nil
  ) {
    self.database = database
    self.keyboardDictionary = keyboardDictionary
  }

  /// 保存した辞書を読み込み、読みのある語をキーボードに書き出す
  public func load() async {
    loadGeneration += 1
    let generation = loadGeneration
    let database = database
    do {
      let contents = try await Task.detached {
        try DictionaryStore(database: database()).contentsWithReadings()
      }.value
      // 後から始めた読み込みがあれば、古い内容で上書きしない（画面もキーボードへの書き出しも）
      guard generation == loadGeneration else { return }
      exportToKeyboard(contents.terms)
      termEntries = contents.terms
      rules = contents.rules
      isLoaded = true
      if errorMessage == Self.loadFailureMessage { errorMessage = nil }
    } catch {
      guard generation == loadGeneration else { return }
      errorMessage = Self.loadFailureMessage
    }
  }

  /// 読みのある語をキーボードに書き出す。前の書き出しが終わってから、メインスレッドの外で書く。
  /// 書き出せなくても辞書の画面と整形は続ける（キーボードは前に書き出した語を使う）
  private func exportToKeyboard(_ terms: [StoredDictionaryTerm]) {
    guard let keyboardDictionary else { return }
    let entries = KeyboardUserDictionaryEntry.entries(from: terms)
    let previous = keyboardExport
    keyboardExport = Task {
      await previous?.value
      await Task.detached { try? keyboardDictionary.save(entries) }.value
    }
  }

  /// キーボードへの書き出しが終わるのを待つ（テスト用）
  func waitForKeyboardExport() async {
    await keyboardExport?.value
  }

  /// 辞書語を足す。空・すでにある語・ひらがなでない読みは足さない
  /// - Parameter reading: 読み（ひらがな）。空なら読みなし。読みのある語はキーボードの変換候補に出す
  /// - Returns: 足したら `true`
  @discardableResult
  public func addTerm(_ spelling: String, reading: String = "") async -> Bool {
    errorMessage = nil
    guard case (let trimmed, let reading)? = validatedTerm(spelling, reading: reading) else {
      return false
    }
    guard !terms.contains(trimmed) else {
      errorMessage = "同じ語がすでにあります。"
      return false
    }
    let duplicate = "同じ語がすでにあります。"
    return await perform("辞書語を保存できませんでした。") { store in
      do {
        try store.addTerm(trimmed, reading: reading)
      } catch DictionaryStoreError.duplicateSpelling {
        // 画面の一覧が古い（読み込めていない）ときも、保存済みの語を読みなしのまま「足せた」としない
        throw Rejection(message: duplicate)
      }
    }
  }

  /// 辞書語 `original` の表記と読みを直す。並びの位置は変えない
  /// - Parameter reading: 読み（ひらがな）。空なら読みなし
  /// - Returns: 直したら `true`
  @discardableResult
  public func updateTerm(_ original: String, spelling: String, reading: String) async -> Bool {
    errorMessage = nil
    guard case (let trimmed, let reading)? = validatedTerm(spelling, reading: reading) else {
      return false
    }
    guard trimmed == original || !terms.contains(trimmed) else {
      errorMessage = "同じ語がすでにあります。"
      return false
    }
    let duplicate = "同じ語がすでにあります。"
    let notFound = "直す語が見つかりません。"
    return await perform("辞書語を保存できませんでした。") { store in
      do {
        try store.updateTerm(original, spelling: trimmed, reading: reading)
      } catch DictionaryStoreError.duplicateSpelling {
        throw Rejection(message: duplicate)
      } catch DictionaryStoreError.termNotFound {
        throw Rejection(message: notFound)
      }
    }
  }

  /// 前後の空白を除いた表記と読み（読みが空なら `nil`）。空の表記・ひらがなでない読みは失敗を出して `nil`。
  /// 読みの検証は UtterText の `DictionaryTerm` と同じ
  private func validatedTerm(_ spelling: String, reading: String) -> (String, String?)? {
    let trimmed = spelling.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedReading = reading.trimmingCharacters(in: .whitespacesAndNewlines)
      .precomposedStringWithCanonicalMapping
    do {
      let term = try DictionaryTerm(trimmed, reading: trimmedReading)
      return (term.spelling, term.reading)
    } catch {
      switch error {
      case .invalidReading: errorMessage = Self.invalidReadingMessage
      default: errorMessage = "語を入力してください。"
      }
      return nil
    }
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
