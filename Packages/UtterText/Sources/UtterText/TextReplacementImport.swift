import Foundation

/// macOS のテキスト置換（日本語入力のユーザ辞書と同じもの）を書き出したファイルから、辞書語を取り出す（TXT-03）。
///
/// システム設定の「キーボード」→「テキスト置換」で項目を選んで Finder へドラッグすると、`phrase`（変換後の表記）と
/// `shortcut`（入力する読み）を持つ辞書の配列が property list で書き出される。OS の保存先は公開されていないため、
/// 利用者が書き出したこのファイルだけを読む（非公開の保存先・API は使わない）。
///
/// - 読みがひらがな（`DictionaryTerm.isValidReading`）の項目だけを、読みつきの辞書語にする。英字の略語など
///   （例: `omw` → `On my way!`）は音声入力の辞書語として意味がないため取り込まない
/// - 定型文・略語の展開・連絡先とみなす項目（表記に改行・文末の記号・`@` がある、数字が3つ以上ある、
///   20文字を超える、読みで始まって読みより長い（「あり」→「ありがとうございます」）もの）は、辞書語ではないため取り込まない。
///   読みが同じ語を辞書語の表記に直すクラウド整形（TXT-03）で、発話を定型文に置き換えないため
/// - 表記と読みは NFC にそろえ、前後の空白は除く。表記が空の項目は取り込まない
/// - 同じ表記が複数あれば、先に書き出された方を使う
/// - 読みと表記はログにもエラーにも出さない（件数だけを返す）
public struct TextReplacementImport: Hashable, Sendable {
  /// 取り込む辞書語（読みつき）。書き出された順
  public let terms: [DictionaryTerm]
  /// 読みがひらがなでないため取り込まなかった項目の数
  public let skippedNonReadingCount: Int
  /// 定型文・略語の展開・連絡先とみなして取り込まなかった項目の数
  public let skippedPhraseCount: Int
  /// 表記が空・同じ表記の重複・形の違う項目のため取り込まなかった項目の数
  public let skippedInvalidCount: Int

  /// 辞書語として取り込む表記の長さの上限
  static let maximumSpellingLength = 20

  /// 書き出したファイルの中身を読む
  /// - Throws: property list として読めない、または項目の配列でなければ `.unreadable`
  public init(propertyList data: Data) throws(TextReplacementImportError) {
    guard
      let object = try? PropertyListSerialization.propertyList(from: data, format: nil),
      let items = object as? [Any]
    else { throw .unreadable }
    var terms: [DictionaryTerm] = []
    var seen: Set<String> = []
    var nonReading = 0
    var phrases = 0
    var invalid = 0
    for item in items {
      guard let entry = item as? [String: Any],
        let phrase = entry["phrase"] as? String,
        let shortcut = entry["shortcut"] as? String
      else {
        invalid += 1
        continue
      }
      let spelling = phrase.precomposedStringWithCanonicalMapping
        .trimmingCharacters(in: .whitespacesAndNewlines)
      let reading = shortcut.precomposedStringWithCanonicalMapping
        .trimmingCharacters(in: .whitespacesAndNewlines)
      guard DictionaryTerm.isValidReading(reading) else {
        nonReading += 1
        continue
      }
      if Self.isPhrase(spelling, reading: reading) {
        phrases += 1
        continue
      }
      guard !spelling.isEmpty, seen.insert(spelling).inserted,
        let term = try? DictionaryTerm(spelling, reading: reading)
      else {
        invalid += 1
        continue
      }
      terms.append(term)
    }
    self.terms = terms
    skippedNonReadingCount = nonReading
    skippedPhraseCount = phrases
    skippedInvalidCount = invalid
  }

  /// 辞書語ではなく、定型文・略語の展開・連絡先とみなす表記か
  static func isPhrase(_ spelling: String, reading: String) -> Bool {
    if spelling.count > maximumSpellingLength { return true }
    if spelling.contains(where: { $0.isNewline || sentenceMarks.contains($0) }) { return true }
    if spelling.filter(\.isNumber).count >= 3 { return true }
    return spelling.count > reading.count && spelling.hasPrefix(reading)
  }

  /// 文末の記号とメールアドレスの記号
  private static let sentenceMarks: Set<Character> = ["。", "．", "！", "？", "!", "?", "@", "＠"]
}

/// 書き出したファイルを読めないときのエラー。中身は含めない
public enum TextReplacementImportError: Error, Hashable, Sendable {
  case unreadable
}

// 読みと表記をログに出さないよう、文字列表現とリフレクションには件数だけを出す。
extension TextReplacementImport: CustomStringConvertible, CustomReflectable {
  public var description: String {
    "TextReplacementImport(terms: \(terms.count), skippedNonReading: \(skippedNonReadingCount), "
      + "skippedPhrase: \(skippedPhraseCount), skippedInvalid: \(skippedInvalidCount))"
  }

  public var customMirror: Mirror {
    Mirror(self, children: ["description": description])
  }
}
