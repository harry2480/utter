import Foundation
import UtterText

/// クラウド整形の応答が整形結果として使えるかを判定する（4.1節, TXT-04）。
///
/// 判定はルールベースで、モデルによる判定は行わない。そのため次は検出できない。
/// - 疑問符も「〜ですか」などもない質問への回答
/// - 発話の後ろに足された回答（発話の文字が応答に残っている場合）
public struct RefinementValidator: Sendable {
  public let configuration: RefinementValidationConfiguration

  public init(
    configuration: RefinementValidationConfiguration = RefinementValidationConfiguration()
  ) {
    self.configuration = configuration
  }

  /// 応答に問題があれば最初に見つかった理由を返し、問題がなければ `nil` を返す。
  public func validate(
    _ refined: String,
    for request: RefinementRequest
  ) -> RefinementValidationFailure? {
    let original = request.text
    let refinedCharacters = Self.contentCharacters(of: refined)
    let originalCharacters = Self.contentCharacters(of: original)

    if refined.allSatisfy(\.isWhitespace) {
      return .empty
    }
    if Self.containsAddedPhrase(
      configuration.preamblePhrases, in: refined, original: original, prefixOnly: true)
      || Self.containsAddedPhrase(
        configuration.refusalPhrases, in: refined, original: original, prefixOnly: false)
    {
      return .preambleOrRefusal
    }
    if Self.isQuestion(original) && !Self.isQuestion(refined) {
      return .questionAnswered
    }
    let checker = ProtectionChecker(dictionaryTerms: request.termsToPreserve)
    if !checker.violations(original: original, refined: refined).isEmpty {
      return .protectedContentChanged
    }
    // 英字への書き換えの判定は発話の文字だけで行い、読みで補った辞書語の文字は別の重なりにだけ使う
    // （補った英字を発話にあった英字とみなすと、カタカナから英字への書き換えを弾いてしまう）
    if let overlap = Self.transliterationAwareOverlap(
      of: refinedCharacters, in: originalCharacters),
      overlap < configuration.minimumOverlap,
      !Self.isReadingConversion(
        original: original, refined: refined, refinedCharacters: refinedCharacters,
        request: request, minimumOverlap: configuration.minimumOverlap)
    {
      return .unrelatedContent
    }
    if originalCharacters.count >= configuration.minimumLengthForRatio {
      let ratio = Double(refinedCharacters.count) / Double(originalCharacters.count)
      if !configuration.lengthRatioRange.contains(ratio) {
        return .lengthRatioOutOfRange
      }
    }
    return nil
  }

  /// 整形前にない定型句が応答にあるか。英字の大文字小文字は区別しない。`EditValidator` と共用する。
  static func containsAddedPhrase(
    _ phrases: [String],
    in refined: String,
    original: String,
    prefixOnly: Bool
  ) -> Bool {
    let refined = String(refined.drop(while: \.isWhitespace)).lowercased()
    let original = original.lowercased()
    return phrases.contains { phrase in
      let phrase = phrase.lowercased()
      let found = prefixOnly ? refined.hasPrefix(phrase) : refined.contains(phrase)
      return found && !original.contains(phrase)
    }
  }

  /// 文末を閉じる記号。疑問かどうかの判定では無視する
  private static let closingCharacters: Set<Character> = [
    "。", "、", ".", ",", "！", "!", "」", "』", "）", ")", "\"", "”", "'", "’", "…", "〜", "~",
  ]
  /// 疑問の「か」の直前に来る文字（「ですか」「でしょうか」「ないか」「のか」「するか」「したか」「ませんか」）
  private static let questionParticlePredecessors: Set<Character> = [
    "す", "う", "い", "の", "る", "た", "ん",
  ]

  /// 文末が疑問符か、「ですか」などの疑問の「か」で終わるか。
  ///
  /// 「明らか」「とか」「何か」のような「か」で終わる語は疑問とみなさない。
  private static func isQuestion(_ text: String) -> Bool {
    let body = text.reversed().drop { $0.isWhitespace || closingCharacters.contains($0) }
    guard let last = body.first else {
      return false
    }
    if last == "？" || last == "?" {
      return true
    }
    guard last == "か", let predecessor = body.dropFirst().first else {
      return false
    }
    return questionParticlePredecessors.contains(predecessor)
  }

  /// 読みから辞書語の表記に直した整形として、発話と重なるか（TXT-03）。
  ///
  /// 発話の中の読みを辞書語の表記に置き換えた文を整形前とみなし、英字への書き換えも含めて重なりを測る
  /// （マイクロソフトのあべ → Microsoftの阿部）
  private static func isReadingConversion(
    original: String, refined: String, refinedCharacters: [Character],
    request: RefinementRequest, minimumOverlap: Double
  ) -> Bool {
    originalsWithTermsSpokenByReading(original, refined: refined, request: request).contains {
      converted in
      guard
        let overlap = transliterationAwareOverlap(
          of: refinedCharacters, in: contentCharacters(of: converted))
      else { return false }
      return overlap >= minimumOverlap
    }
  }

  /// 発話の中の辞書語の読みを、その表記に置き換えた文（TXT-03）。置き換えた読みがなければ空。
  ///
  /// 読みはひらがなのままか、カタカナに直した形で発話に現れたときだけ置き換える。同じ読みの別の漢字（安倍 → 阿部）は、
  /// 漢字の読みを確かめられないため認めない（通常の重なりで判定し、弾かれたら整形前に戻る）。
  /// 表記の一部の文字だけを使った応答（あべ → 部屋）を通さないよう、応答に表記の全体がない語は置き換えない。
  /// すべての語を長い読みから順に置き換えた文に加え、同じ読みの語が先に読みを置き換えてしまう場合
  /// （翔／しょう と ショウ／しょう）に備えて、語ごとに元の発話から置き換えた文も返す
  private static func originalsWithTermsSpokenByReading(
    _ original: String, refined: String, request: RefinementRequest
  ) -> [String] {
    let candidates = request.termReadings
      .filter { term, reading in !reading.isEmpty && refined.contains(term) }
      .sorted { ($0.value.count, $0.key) > ($1.value.count, $1.key) }
    var results: [String] = []
    if let all = replacingReadings(of: candidates, in: original) {
      results.append(all)
    }
    if candidates.count > 1 {
      for candidate in candidates {
        if let single = replacingReadings(of: [candidate], in: original), !results.contains(single)
        {
          results.append(single)
        }
      }
    }
    return results
  }

  /// 語の読み（ひらがなとカタカナ）を、並びの順に表記へ置き換えた文。置き換えた読みがなければ `nil`
  private static func replacingReadings(
    of terms: [(key: String, value: String)], in original: String
  ) -> String? {
    var converted = original
    var replaced = false
    for (term, reading) in terms {
      let katakana = reading.applyingTransform(.hiraganaToKatakana, reverse: false) ?? reading
      for spoken in Set([reading, katakana]) where converted.contains(spoken) {
        converted = converted.replacingOccurrences(of: spoken, with: term)
        replaced = true
      }
    }
    return replaced ? converted : nil
  }

  /// 比較に使う文字（文字と数字）。空白・句読点・記号は除く。
  private static func contentCharacters(of text: String) -> [Character] {
    text.filter { $0.isLetter || $0.isNumber }.map(\.self)
  }

  /// カタカナで書き起こされた製品名・技術用語を英字に直した整形（TXT-02。クロードコード → Claude Code）を、
  /// 発話と関係の薄い内容とみなさないための重なり。
  ///
  /// 英字に直したとみなすのは、整形前にあって整形後に消えたカタカナ（長音符を含む）があり、整形前になかった英字の数が
  /// 消えたカタカナの数の 1/3〜3 倍に収まり、整形前のカタカナ以外の文字の種類が整形後にも半分以上残るときだけ（ひらがなの命令に英語で答えた・かなが1文字消えただけで長い英語を
  /// 返したなどは、書き換えとみなさない）。そのときに限り、整形前になかった英字を数えずに重なりを測る。
  /// 整形後が新しい英字だけになる場合は、整形前がカタカナだけのときだけ重なりありとみなす。
  /// 書き換えとみなさないときは、英字も含めた通常の重なりで判定する。
  static func transliterationAwareOverlap(
    of refined: [Character],
    in original: [Character]
  ) -> Double? {
    let originalSet = Set(original)
    let refinedSet = Set(refined)
    let disappearedKatakana = original.filter { Self.isKatakana($0) && !refinedSet.contains($0) }
    let isNewLatin: (Character) -> Bool = { $0.isASCII && $0.isLetter && !originalSet.contains($0) }
    let newLatin = refined.filter(isNewLatin)
    guard !disappearedKatakana.isEmpty, !newLatin.isEmpty,
      newLatin.count <= disappearedKatakana.count * Self.transliterationRatio,
      newLatin.count * Self.transliterationRatio >= disappearedKatakana.count
    else {
      return characterOverlap(of: refined, in: original)
    }
    // 文字数の比だけでは英字と変換元のカタカナの対応を確かめられないため、カタカナ以外の部分（前後の言葉）が
    // 整形後にも半分以上残っているときだけ書き換えとみなす（アイ version 5 → buy gold 5 を通さない）
    let context = originalSet.filter { !Self.isKatakana($0) }
    if !context.isEmpty,
      Double(context.filter(refinedSet.contains).count) / Double(context.count)
        < Self.minimumContextKept
    {
      return characterOverlap(of: refined, in: original)
    }
    let withoutNewLatin = refined.filter { !isNewLatin($0) }
    if withoutNewLatin.isEmpty {
      let isKatakanaOnly = !original.isEmpty && original.allSatisfy { Self.isKatakana($0) }
      return isKatakanaOnly ? 1 : characterOverlap(of: refined, in: original)
    }
    return characterOverlap(of: withoutNewLatin, in: original)
  }

  /// カタカナから英字に書き換えたとみなす、文字数の比の上限（とその逆数の下限）
  private static let transliterationRatio = 3
  /// 書き換えとみなすために、整形前のカタカナ以外の文字の種類が整形後に残っている割合の下限
  private static let minimumContextKept = 0.5

  /// カタカナ（長音符を含む）か
  private static func isKatakana(_ character: Character) -> Bool {
    character.unicodeScalars.allSatisfy { (0x30A0...0x30FF).contains($0.value) }
  }

  /// 整形後に現れる文字の種類のうち、整形前にも現れるものの割合。どちらかが文字を持たない場合は `nil`。
  private static func characterOverlap(
    of refined: [Character],
    in original: [Character]
  ) -> Double? {
    let refinedSet = Set(refined)
    let originalSet = Set(original)
    guard !refinedSet.isEmpty, !originalSet.isEmpty else {
      return nil
    }
    return Double(refinedSet.intersection(originalSet).count) / Double(refinedSet.count)
  }
}

/// 整形応答を使えないと判定した理由（4.1節）。本文は持たない。
public enum RefinementValidationFailure: Hashable, Sendable, CaseIterable {
  /// 空応答
  case empty
  /// STT 結果に対する文字数比が許容範囲外
  case lengthRatioOutOfRange
  /// 数字・URL・コード・辞書語が保持されていない
  case protectedContentChanged
  /// 前置き・拒否文などの整形以外の出力
  case preambleOrRefusal
  /// 質問の発話に回答した（TXT-04）
  case questionAnswered
  /// 発話と関係の薄い内容（回答・実行結果など, TXT-04）
  case unrelatedContent
}

/// 応答検証の閾値（4.1節）。
///
/// 既定値は、受け入れるべき整形の評価セットと質問文・命令文の評価セット（AC-17）で確かめた値。
/// どちらも手書きの模範出力・模擬応答のため、実際のクラウド AI の応答で再評価する（docs/精度評価.md）。
public struct RefinementValidationConfiguration: Hashable, Sendable {
  public static let defaultLengthRatioRange: ClosedRange<Double> = 0.1...2.5
  public static let defaultMinimumLengthForRatio = 10
  public static let defaultMinimumOverlap = 0.3
  /// 丁寧化で現れうる「承知しました」「申し訳ありません」単独は含めない
  public static let defaultPreamblePhrases = [
    "以下が", "以下は整形", "以下に整形", "以下のように整形", "整形しました", "整形した文章", "整形後の文章", "整形結果",
    "Here is the", "Here's the refined", "Here is your", "Here's your", "Sure, here",
    "Certainly, here",
    "As an AI",
  ]
  public static let defaultRefusalPhrases = [
    "お応えできません", "お答えできません", "お手伝いできません", "対応いたしかねます",
    "I can't help", "I cannot help", "I'm unable to", "I am unable to",
  ]

  /// 整形後と整形前の文字数比（空白・句読点・記号を除く）の許容範囲
  public let lengthRatioRange: ClosedRange<Double>
  /// 文字数比を検査する整形前の最小文字数。短い発話は丁寧化などで比が大きく振れるため検査しない
  public let minimumLengthForRatio: Int
  /// 整形後に現れる文字の種類のうち、整形前にも現れるものの割合の下限
  public let minimumOverlap: Double
  /// 整形前になく、応答の先頭にあれば整形以外の出力とみなす前置きの句
  public let preamblePhrases: [String]
  /// 整形前になく、応答のどこかにあれば整形以外の出力とみなす拒否の句
  public let refusalPhrases: [String]

  public init() {
    lengthRatioRange = Self.defaultLengthRatioRange
    minimumLengthForRatio = Self.defaultMinimumLengthForRatio
    minimumOverlap = Self.defaultMinimumOverlap
    preamblePhrases = Self.defaultPreamblePhrases
    refusalPhrases = Self.defaultRefusalPhrases
  }

  public init(
    lengthRatioRange: ClosedRange<Double> = defaultLengthRatioRange,
    minimumLengthForRatio: Int = defaultMinimumLengthForRatio,
    minimumOverlap: Double = defaultMinimumOverlap,
    preamblePhrases: [String] = defaultPreamblePhrases,
    refusalPhrases: [String] = defaultRefusalPhrases
  ) throws(RefinementValidationConfigurationError) {
    guard lengthRatioRange.lowerBound >= 0, lengthRatioRange.upperBound.isFinite else {
      throw .invalidLengthRatioRange
    }
    guard minimumLengthForRatio >= 1 else {
      throw .invalidMinimumLengthForRatio
    }
    guard (0...1).contains(minimumOverlap) else {
      throw .invalidMinimumOverlap
    }
    guard !preamblePhrases.contains(where: \.isEmpty), !refusalPhrases.contains(where: \.isEmpty)
    else {
      throw .emptyPhrase
    }
    self.lengthRatioRange = lengthRatioRange
    self.minimumLengthForRatio = minimumLengthForRatio
    self.minimumOverlap = minimumOverlap
    self.preamblePhrases = preamblePhrases
    self.refusalPhrases = refusalPhrases
  }
}

public enum RefinementValidationConfigurationError: Error, Hashable, Sendable {
  case invalidLengthRatioRange
  case invalidMinimumLengthForRatio
  case invalidMinimumOverlap
  case emptyPhrase
}
