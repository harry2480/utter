/// 文の言語（BCP 47 の言語タグ）。翻訳（TRN-03）の原文の言語と訳す先に使う。
///
/// 端末の中の判定（`LanguageDetecting`）が返す値で、外部へ送らない。
public struct TextLanguage: Hashable, Sendable, RawRepresentable, CustomStringConvertible {
  public let rawValue: String

  public init(rawValue: String) {
    self.rawValue = rawValue
  }

  public static let japanese = TextLanguage(rawValue: "ja")
  public static let english = TextLanguage(rawValue: "en")
  public static let korean = TextLanguage(rawValue: "ko")
  /// 中国語（簡体字）
  public static let simplifiedChinese = TextLanguage(rawValue: "zh-Hans")
  /// 中国語（繁体字）
  public static let traditionalChinese = TextLanguage(rawValue: "zh-Hant")
  public static let spanish = TextLanguage(rawValue: "es")

  public var description: String { rawValue }
}

/// 言語の判定の結果（#440）
public enum DetectedLanguage: Hashable, Sendable {
  case language(TextLanguage)
  /// 短すぎる・複数の言語が混ざっている・文字がないなどで判定できない
  case unknown
}

/// 文の言語を端末の中で判定する（TRN-03, #440）。本番は `NaturalLanguageDetector`、テストは `StubLanguageDetector`。
///
/// 外部へ送らない。判定した文と結果をログに出さない。
public protocol LanguageDetecting: Sendable {
  func detect(_ text: String) -> DetectedLanguage
}

/// 翻訳を送る前の言語の確認（TRN-03, #440）
public enum TranslationLanguageCheck {
  /// 原文がすでに訳す先の言語か。そうなら送らない（費用もかからない）。判定できない（`unknown`）ときは `false` で、送ってよい
  public static func isAlreadyInTarget(_ source: DetectedLanguage, target: TextLanguage) -> Bool {
    guard case .language(let language) = source else { return false }
    return language.baseLanguage == target.baseLanguage
      && (language.script == nil || target.script == nil || language.script == target.script)
  }
}

extension TextLanguage {
  /// 比べるための部分。BCP 47 のタグは大文字小文字を区別しないため小文字にし、`_` の区切りも受け付ける
  private var subtags: [Substring] {
    rawValue.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" })
  }

  /// 言語の部分（`zh-Hans` の `zh`）。小文字
  var baseLanguage: Substring {
    subtags.first ?? ""
  }

  /// 用字の部分（`zh-Hans` の `hans`）。小文字。なければ `nil`
  ///
  /// BCP 47 では用字は言語（と最大3つの拡張言語）のすぐ後ろにしか置けない。
  /// それより後ろ（地域・変種・拡張・`x-` の私用部分）の4文字は用字として扱わない
  var script: Substring? {
    var rest = subtags.dropFirst()
    var extlangs = 0
    while extlangs < 3, let next = rest.first, next.count == 3, next.allSatisfy(\.isLetter) {
      rest = rest.dropFirst()
      extlangs += 1
    }
    guard let candidate = rest.first, candidate.count == 4, candidate.allSatisfy(\.isLetter)
    else { return nil }
    return candidate
  }
}

/// テスト用の言語の判定。決めた結果を返す
public struct StubLanguageDetector: LanguageDetecting {
  public let result: @Sendable (String) -> DetectedLanguage

  public init(_ result: DetectedLanguage) {
    self.result = { _ in result }
  }

  public init(_ result: @escaping @Sendable (String) -> DetectedLanguage) {
    self.result = result
  }

  public func detect(_ text: String) -> DetectedLanguage {
    result(text)
  }
}
