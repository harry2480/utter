import Foundation
import Observation
import UtterPersistence
import UtterText

/// 辞書の編集画面の状態（TXT-03, AC-07）。
///
/// 編集と検証は UtterText の `DictionaryEditor`、保存は UtterPersistence の `DictionaryStore` が持つ。
/// ここは両者をつなぎ、編集が保存できたときだけ画面の内容を進める。保存はメインスレッドの外で行う。
/// 辞書語・置換ルールの値はログにもエラー文言にも出さない。
@MainActor
@Observable
final class DictionaryEditorModel {
  enum State: Equatable {
    case loading
    case loaded(DictionaryEditor)
    /// 読み込めない。編集はできない
    case failed(LoadFailure)
  }

  enum LoadFailure: Error, Equatable {
    /// 保存先を開けない・読み出せない
    case unreadable
    /// 保存された内容から辞書を組み立てられない（競合するルールなど）。開き直しても直らないため、上書きしない
    case inconsistent
  }

  private(set) var state: State = .loading
  /// 直前の操作が失敗した理由。利用者の入力は含めない
  private(set) var errorMessage: String?
  /// 直前のテキスト置換の取り込みの結果（件数だけ）
  private(set) var importMessage: String?
  /// 読み込み中・保存中は次の読み込みや編集を受け付けない。読み込みと保存が交錯して、保存した内容が画面から巻き戻るのを防ぐ
  private(set) var isBusy = false

  private let openStore: @Sendable () async throws -> DictionaryStore
  private var store: DictionaryStore?

  init(openStore: @escaping @Sendable () async throws -> DictionaryStore) {
    self.openStore = openStore
  }

  var editor: DictionaryEditor? {
    if case .loaded(let editor) = state { editor } else { nil }
  }

  /// 保存された辞書を読み込む。画面を開くたびに呼び、ほかの経路で変わった内容も読み直す
  func load() async {
    guard !isBusy else { return }
    isBusy = true
    defer { isBusy = false }
    let store = self.store
    let openStore = self.openStore
    let result = await Task.detached {
      () -> Result<(DictionaryStore, UserDictionary), LoadFailure> in
      let opened: DictionaryStore
      let contents: (terms: [StoredDictionaryTerm], rules: [StoredReplacementRule])
      do {
        if let store {
          opened = store
        } else {
          opened = try await openStore()
        }
        contents = try opened.contentsWithReadings()
      } catch {
        return .failure(.unreadable)
      }
      do {
        return .success((opened, try Self.dictionary(withReadings: contents)))
      } catch {
        return .failure(.inconsistent)
      }
    }.value
    switch result {
    case .success(let (opened, dictionary)):
      self.store = opened
      state = .loaded(DictionaryEditor(dictionary: dictionary))
      errorMessage = nil
    case .failure(let failure):
      state = .failed(failure)
      errorMessage = nil
    }
  }

  /// 直前の操作の失敗の表示を消す（本体ウィンドウの辞書画面で一覧を切り替えたとき, #314）
  func clearError() {
    errorMessage = nil
  }

  @discardableResult
  func addTerm(_ spelling: String) async -> Bool {
    await apply { editor throws(DictionaryEditError) in try editor.addTerm(spelling) }
  }

  @discardableResult
  func updateTerm(at index: Int, to spelling: String) async -> Bool {
    // macOS の画面には読みの入力欄がないため、表記を直しても読みは引き継ぐ（取り込んだ読みを黙って消さない）
    await apply { editor throws(DictionaryEditError) in
      let reading = editor.terms.indices.contains(index) ? editor.terms[index].reading : nil
      try editor.updateTerm(at: index, to: spelling, reading: reading)
    }
  }

  @discardableResult
  func removeTerm(at index: Int) async -> Bool {
    await apply { editor throws(DictionaryEditError) in try editor.removeTerm(at: index) }
  }

  @discardableResult
  func addRule(pattern: String, replacement: String, ignoresCase: Bool) async -> Bool {
    await apply { editor throws(DictionaryEditError) in
      try editor.addRule(pattern: pattern, replacement: replacement, ignoresCase: ignoresCase)
    }
  }

  @discardableResult
  func updateRule(
    at index: Int, pattern: String, replacement: String, ignoresCase: Bool
  ) async -> Bool {
    await apply { editor throws(DictionaryEditError) in
      try editor.updateRule(
        at: index, pattern: pattern, replacement: replacement, ignoresCase: ignoresCase)
    }
  }

  @discardableResult
  func removeRule(at index: Int) async -> Bool {
    await apply { editor throws(DictionaryEditError) in try editor.removeRule(at: index) }
  }

  /// 取り込むファイルの大きさの上限。テキスト置換の書き出しは数千語でも数百 KB に収まる
  nonisolated static let maximumImportFileSize = 5 * 1024 * 1024

  /// テキスト置換を書き出したファイル `url` を読んで取り込む（`importTextReplacements(from:)`）。
  /// ファイルの読み込みは画面を止めないよう別のスレッドで行い、大きすぎるファイルは読まない（読む量にも上限を設ける）
  @discardableResult
  func importTextReplacements(contentsOf url: URL) async -> Bool {
    let data = await Task.detached { () -> Data? in
      let accessing = url.startAccessingSecurityScopedResource()
      defer { if accessing { url.stopAccessingSecurityScopedResource() } }
      guard
        let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
        size <= Self.maximumImportFileSize,
        let handle = try? FileHandle(forReadingFrom: url)
      else { return nil }
      defer { try? handle.close() }
      // 大きさを調べた後にファイルが書き換えられても上限を超えて読まないよう、上限より1バイト多くまでだけ読む
      guard let data = try? handle.read(upToCount: Self.maximumImportFileSize + 1),
        data.count <= Self.maximumImportFileSize
      else { return nil }
      return data
    }.value
    return await importTextReplacements(from: data ?? Data())
  }

  /// macOS のテキスト置換（日本語入力のユーザ辞書）を書き出したファイルから、読みつきの辞書語を取り込む（TXT-03）。
  ///
  /// ない表記は末尾に足し、同じ表記があれば OS 側の読みを優先して置き換える。取り込めたら読み直し、結果を
  /// `importMessage` に件数だけで出す。読めないファイル・保存できない・処理中のときは `errorMessage` に出す。
  /// 解析と保存は画面を止めないよう別のスレッドで行う
  @discardableResult
  func importTextReplacements(from data: Data) async -> Bool {
    guard !isBusy else {
      errorMessage = "辞書を保存している間は読み込めません。終わってからもう一度選んでください。"
      importMessage = nil
      return false
    }
    guard case .loaded = state, let store else { return false }
    isBusy = true
    let result = await Task.detached {
      () -> Result<(TextReplacementImport, DictionaryImportCount), ImportFailure> in
      let imported: TextReplacementImport
      do throws(TextReplacementImportError) {
        imported = try TextReplacementImport(propertyList: data)
      } catch {
        return .failure(.unreadable)
      }
      let entries = imported.terms.map {
        StoredDictionaryTerm(spelling: $0.spelling, reading: $0.reading)
      }
      do {
        return .success((imported, try store.importTerms(entries)))
      } catch {
        return .failure(.unsaved)
      }
    }.value
    isBusy = false
    switch result {
    case .failure(.unreadable):
      errorMessage = "テキスト置換の書き出したファイルとして読めませんでした。"
      importMessage = nil
      return false
    case .failure(.unsaved):
      errorMessage = "辞書を保存できませんでした。"
      importMessage = nil
      return false
    case .success(let (imported, count)):
      await load()
      guard case .loaded = state else {
        importMessage = nil
        return false
      }
      errorMessage = nil
      importMessage = Self.importMessage(for: imported, count: count)
      return true
    }
  }

  private enum ImportFailure: Error {
    case unreadable
    case unsaved
  }

  /// 取り込みの結果の文言。件数だけを示し、語は含めない
  static func importMessage(
    for imported: TextReplacementImport, count: DictionaryImportCount
  ) -> String {
    var parts = ["\(count.added) 語を追加し、\(count.updatedReadings) 語の読みを更新しました。"]
    if imported.skippedNonReadingCount > 0 {
      parts.append("読みがひらがなでない \(imported.skippedNonReadingCount) 件は取り込んでいません。")
    }
    if imported.skippedPhraseCount > 0 {
      parts.append("定型文・略語の展開・連絡先とみなした \(imported.skippedPhraseCount) 件は取り込んでいません。")
    }
    if imported.skippedInvalidCount > 0 {
      parts.append("表記が空・重複などの \(imported.skippedInvalidCount) 件は取り込んでいません。")
    }
    return parts.joined()
  }

  /// 直前の取り込みの結果を消す
  func clearImportMessage() {
    importMessage = nil
  }

  /// 編集を検証して保存し、保存できたら画面の内容を進める。成功したら true
  private func apply(
    _ edit: (inout DictionaryEditor) throws(DictionaryEditError) -> Void
  ) async -> Bool {
    guard !isBusy, case .loaded(var edited) = state, let store else { return false }
    do {
      try edit(&edited)
    } catch {
      errorMessage = Self.message(for: error)
      return false
    }
    isBusy = true
    defer { isBusy = false }
    let dictionary = edited.dictionary
    do {
      try await Task.detached { try Self.save(dictionary, to: store) }.value
    } catch {
      errorMessage = "辞書を保存できませんでした。"
      return false
    }
    state = .loaded(edited)
    errorMessage = nil
    importMessage = nil
    return true
  }

  /// 保存した辞書語とルールから辞書を組み立てる。セッションの整形（`SessionRefinementPipeline`）も使う
  nonisolated static func dictionary(
    from contents: (terms: [String], rules: [StoredReplacementRule])
  ) throws -> UserDictionary {
    try UserDictionary(
      terms: contents.terms.map(DictionaryTerm.init),
      rules: contents.rules.map {
        try ReplacementRule(
          pattern: $0.pattern, replacement: $0.replacement, ignoresCase: $0.ignoresCase)
      })
  }

  /// 保存した読みつきの辞書語とルールから辞書を組み立てる。辞書語の読みはクラウド整形に添える（TXT-03, CTX-03）。
  /// ひらがなでない読みが保存されていても、辞書全体を使えなくしないよう、その語は読みなしとして扱う
  nonisolated static func dictionary(
    withReadings contents: (terms: [StoredDictionaryTerm], rules: [StoredReplacementRule])
  ) throws -> UserDictionary {
    try UserDictionary(
      terms: contents.terms.map {
        let reading = $0.reading.flatMap { DictionaryTerm.isValidReading($0) ? $0 : nil }
        return try DictionaryTerm($0.spelling, reading: reading)
      },
      rules: contents.rules.map {
        try ReplacementRule(
          pattern: $0.pattern, replacement: $0.replacement, ignoresCase: $0.ignoresCase)
      })
  }

  nonisolated private static func save(_ dictionary: UserDictionary, to store: DictionaryStore)
    throws
  {
    try store.replaceAll(
      entries: dictionary.terms.map {
        StoredDictionaryTerm(spelling: $0.spelling, reading: $0.reading)
      },
      rules: dictionary.rules.map {
        StoredReplacementRule(
          pattern: $0.pattern, replacement: $0.replacement, ignoresCase: $0.ignoresCase)
      })
  }

  /// 検証エラーの文言。位置は 1 始まりで示し、入力値は含めない
  static func message(for error: DictionaryEditError) -> String {
    switch error {
    case .emptySpelling: "辞書語を入力してください。"
    case .invalidReading: "読みはひらがなで入力してください。"
    case .duplicateSpelling(let index): "同じ辞書語が \(index + 1) 番目にあります。"
    case .emptyPattern: "置換前の読みを入力してください。"
    case .duplicatePattern(let index): "\(index + 1) 番目のルールと同じ読みに一致します。"
    case .indexOutOfRange: "対象が見つかりません。画面を開き直してください。"
    }
  }
}
