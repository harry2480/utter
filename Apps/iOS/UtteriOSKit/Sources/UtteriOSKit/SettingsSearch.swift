import Foundation

/// 設定画面の検索（iOS-10）。項目の名前と、その先の画面にある設定の名前から探す。
///
/// 大文字・小文字、全角・半角、ひらがな・カタカナの違いは見ない（「apiきー」で「API キー」が見つかる）。
/// 空白で区切った語は、すべてを含む項目だけを出す
public struct SettingsSearchEntry<ID: Hashable & Sendable>: Sendable, Identifiable {
  public let id: ID
  /// 一覧に出す名前
  public let title: String
  /// 名前のほかに探す語（その先の画面にある設定の名前など）
  public let keywords: [String]

  public init(id: ID, title: String, keywords: [String] = []) {
    self.id = id
    self.title = title
    self.keywords = keywords
  }

  /// 検索の語に合うか。語が空なら合う
  public func matches(_ query: String) -> Bool {
    let terms = query.split(whereSeparator: \.isWhitespace).map { Self.normalize(String($0)) }
    guard !terms.isEmpty else { return true }
    let haystack = ([title] + keywords).map(Self.normalize)
    return terms.allSatisfy { term in haystack.contains { $0.contains(term) } }
  }

  /// 比べるための形にする。空白を取り、ひらがなをカタカナに、全角を半角に、大文字を小文字にそろえる
  static func normalize(_ text: String) -> String {
    let katakana = text.applyingTransform(.hiraganaToKatakana, reverse: false) ?? text
    let folded = katakana.folding(
      // 濁点・半濁点は区別する（「ハ」で「バ」「パ」まで出さない）
      options: [.caseInsensitive, .widthInsensitive],
      locale: Locale(identifier: "ja_JP"))
    return folded.filter { !$0.isWhitespace }
  }
}

extension Array {
  /// 検索の語に合う項目だけを、並びを変えずに返す
  public func matching<ID>(_ query: String) -> [SettingsSearchEntry<ID>]
  where Element == SettingsSearchEntry<ID> {
    filter { $0.matches(query) }
  }
}
