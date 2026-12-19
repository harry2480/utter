import Foundation
import NaturalLanguage

/// NaturalLanguage（`NLLanguageRecognizer`）による言語の判定（TRN-03, #440）。端末の中だけで判定し、外部へ送らない。
///
/// - URL・コードは言語の手がかりにならない（英字に寄せてしまう）ため、除いてから判定する
/// - 文字（数字・記号・空白を除く）が `minimumLetters` 未満なら判定しない（`unknown`）
/// - 用字（ラテン文字・漢字と仮名・ハングル・そのほか）のうち最も多いものが、文字の `minimumScriptShare` 未満なら、
///   複数の言語が混ざっているとみなして判定しない（`NLLanguageRecognizer` は用字の混ざった文でも高い確からしさを返すことがあるため）。
///   ただし、仮名が十分にある日本語の文に英字の用語が多いだけなら日本語とする（`isJapaneseWithLatinTerms`）
/// - いちばん確からしい言語の確からしさが `minimumConfidence` 未満なら判定しない
/// - 中国語は用字（簡体字・繁体字）まで返す
public struct NaturalLanguageDetector: LanguageDetecting {
  /// 判定する最小の文字数
  public let minimumLetters: Int
  /// 判定する最小の確からしさ（0〜1）
  public let minimumConfidence: Double
  /// 最も多い用字が文字に占める最小の割合（0〜1）
  public let minimumScriptShare: Double

  public init(
    minimumLetters: Int = 2, minimumConfidence: Double = 0.6, minimumScriptShare: Double = 0.7
  ) {
    self.minimumLetters = minimumLetters
    self.minimumConfidence = minimumConfidence
    self.minimumScriptShare = minimumScriptShare
  }

  public func detect(_ text: String) -> DetectedLanguage {
    let content = Self.removingUnhelpfulSpans(text)
    let letters = content.unicodeScalars.filter { CharacterSet.letters.contains($0) }
    guard letters.count >= minimumLetters else { return .unknown }
    let counts = Dictionary(grouping: letters, by: Script.init).mapValues(\.count)
    guard let dominant = counts.values.max() else { return .unknown }
    guard Double(dominant) >= Double(letters.count) * minimumScriptShare else {
      return isJapaneseWithLatinTerms(Array(letters), counts: counts)
        ? .language(.japanese) : .unknown
    }

    let recognizer = NLLanguageRecognizer()
    recognizer.processString(content)
    guard
      let (language, confidence) = recognizer.languageHypotheses(withMaximum: 1).first,
      confidence >= minimumConfidence, language != .undetermined
    else { return .unknown }
    return .language(Self.textLanguage(language))
  }

  /// 用字が混ざっていても日本語とみなす文か。開発の文章のように、日本語の文の中に英字の識別子・用語が多く、
  /// ラテン文字が文字の3割を超える文を「判定しない」にしないため。
  /// 仮名は日本語にしか現れないので、仮名が `minimumKanaForMixedJapanese` 文字以上あり、漢字と仮名が文字の3割以上で、
  /// 用字が漢字・仮名と英字だけ（ハングル・キリル文字などを含まない）なら日本語とする。
  /// さらに、英字の語の間に日本語が2か所以上に分かれて現れること（「の」「を」などで英字の語をつなぐ日本語の文の形）を求め、
  /// 「Please translate ありがとうございます」のように英文に日本語を引用しただけの文は判定しない。
  /// 「Thanks! ありがとう」のような短い混ざった文も、これまでどおり判定しない
  func isJapaneseWithLatinTerms(_ letters: [Unicode.Scalar], counts: [Script: Int]) -> Bool {
    guard Set(counts.keys).isSubset(of: [.hanAndKana, .latin]) else { return false }
    let kana = letters.filter(Self.isKana).count
    let hanAndKana = counts[.hanAndKana] ?? 0
    return kana >= Self.minimumKanaForMixedJapanese
      && Double(hanAndKana) >= Double(letters.count) * 0.3
      && Self.japaneseRuns(in: letters) >= 2
  }

  /// 英字で区切られた、漢字・仮名の続きの数
  static func japaneseRuns(in letters: [Unicode.Scalar]) -> Int {
    var runs = 0
    var inJapanese = false
    for letter in letters {
      let japanese = Script(letter) == .hanAndKana
      if japanese, !inJapanese { runs += 1 }
      inJapanese = japanese
    }
    return runs
  }

  /// 混ざった文を日本語とみなす最小の仮名の数
  static let minimumKanaForMixedJapanese = 8

  static func isKana(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar.value {
    case 0x3040...0x30FF, 0x31F0...0x31FF, 0xFF66...0xFF9F: true
    default: false
    }
  }

  /// 混ざり具合を見るための用字のまとまり。日本語は漢字と仮名を混ぜて書くため、同じまとまりにする
  enum Script: Hashable {
    case latin
    case hanAndKana
    case hangul
    case other

    init(_ scalar: Unicode.Scalar) {
      switch scalar.value {
      case 0x0041...0x024F, 0x1E00...0x1EFF: self = .latin
      case 0x3040...0x30FF, 0x31F0...0x31FF, 0xFF66...0xFF9F, 0x3400...0x4DBF, 0x4E00...0x9FFF,
        0xF900...0xFAFF:
        self = .hanAndKana
      // 字母・互換字母・拡張字母・音節・半角のハングル
      case 0x1100...0x11FF, 0x3130...0x318F, 0xA960...0xA97F, 0xAC00...0xD7AF, 0xD7B0...0xD7FF,
        0xFFA0...0xFFDC:
        self = .hangul
      default: self = .other
      }
    }
  }

  /// URL・コードを除いた文
  static func removingUnhelpfulSpans(_ text: String) -> String {
    let spans = ProtectedSpanExtractor().extract(from: text).filter {
      switch $0.kind {
      case .url, .codeBlock, .inlineCode: true
      case .dictionaryTerm, .number: false
      }
    }
    var result = text
    for span in spans.sorted(by: { $0.range.lowerBound > $1.range.lowerBound }) {
      result.replaceSubrange(span.range, with: " ")
    }
    return result
  }

  static func textLanguage(_ language: NLLanguage) -> TextLanguage {
    switch language {
    case .japanese: .japanese
    case .english: .english
    case .korean: .korean
    case .simplifiedChinese: .simplifiedChinese
    case .traditionalChinese: .traditionalChinese
    case .spanish: .spanish
    default: TextLanguage(rawValue: language.rawValue)
    }
  }
}
