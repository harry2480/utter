import Foundation

/// キーボードのかな漢字変換に足す語（iOS-IME-05, iAC-16, #285）。読み（ひらがな）と表記だけを持つ
public struct KeyboardUserDictionaryEntry: Codable, Hashable, Sendable {
  /// 読み（ひらがな）
  public let reading: String
  /// 表記
  public let spelling: String

  public init(reading: String, spelling: String) {
    self.reading = reading
    self.spelling = spelling
  }

  /// 保存した辞書語のうち、読みのある語だけを書き出す形にする（置換ルール・読みのない語は書き出さない）
  public static func entries(from terms: [StoredDictionaryTerm]) -> [KeyboardUserDictionaryEntry] {
    terms.compactMap { term in
      guard let reading = term.reading, !reading.isEmpty else { return nil }
      return KeyboardUserDictionaryEntry(reading: reading, spelling: term.spelling)
    }
  }
}

/// キーボードに渡す辞書の App Group のファイル（iOS-IME-05, iAC-16, #285）。
///
/// 本体アプリが辞書を読み込むたびに、読みのある語の読みと表記だけを書く（置換ルール・読みのない語・整形の設定は書かない）。
/// キーボード拡張は表示のたびに `load()` で読み、変換に使う。書き込みはアトミックに最初のロック解除までの保護で行う（iOS-IPC-04）
public struct KeyboardUserDictionaryStore: Sendable {
  /// 保存形式の版
  static let currentVersion = 1

  private let directory: URL
  private let fileProtection: SharedResultFileProtection

  /// App Group のディレクトリを使う。コンテナを取得できなければ `nil`
  public init?(
    groupIdentifier: String,
    fileProtection: SharedResultFileProtection = .completeUntilFirstUserAuthentication
  ) {
    guard
      let url = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: groupIdentifier)
    else { return nil }
    self.init(
      directory: url.appendingPathComponent("KeyboardSettings"), fileProtection: fileProtection)
  }

  /// 保存先のディレクトリを指定して初期化する（テストでは一時ディレクトリを渡す）
  public init(
    directory: URL,
    fileProtection: SharedResultFileProtection = .completeUntilFirstUserAuthentication
  ) {
    self.directory = directory
    self.fileProtection = fileProtection
  }

  private var fileURL: URL { directory.appendingPathComponent("userDictionary.json") }

  private struct File: Codable {
    var version: Int
    var entries: [KeyboardUserDictionaryEntry]
  }

  /// 書いてある語。ファイルがなければ空
  /// - Throws: 読めなければ `SharedResultStoreError.fileAccessDenied`、復号できなければ `corruptedResult`
  public func load() throws -> [KeyboardUserDictionaryEntry] {
    let data: Data
    do {
      data = try Data(contentsOf: fileURL)
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
      return []
    } catch {
      throw SharedResultStoreError.fileAccessDenied
    }
    guard let file = try? JSONDecoder().decode(File.self, from: data) else {
      throw SharedResultStoreError.corruptedResult
    }
    return file.entries
  }

  /// 語を書く（本体アプリだけ）。同じ内容がすでに書いてあれば書かない
  /// - Throws: 書けなければ `SharedResultStoreError.fileAccessDenied`
  public func save(_ entries: [KeyboardUserDictionaryEntry]) throws {
    if let current = try? load(), current == entries,
      FileManager.default.fileExists(atPath: fileURL.path)
    {
      return
    }
    do {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      let data = try JSONEncoder().encode(File(version: Self.currentVersion, entries: entries))
      try data.write(to: fileURL, options: [.atomic, fileProtection.writingOption])
    } catch {
      throw SharedResultStoreError.fileAccessDenied
    }
  }
}
