import Foundation

/// カタカナに書き起こされた製品名を、正式な表記にする（TXT-06）。クラウド整形の結果に左右されないよう、整形の前に端末の中で行う。
/// 記号・英字の読みの変換より後に行う（新しくできた英字を、記号の変換が「英数字の隣」と数えないようにするため）。
///
/// 迷う形は語のまま残す。カタカナが続くかたまりごとに、かたまり全体を `ProductNameTable` の名前に分解できるときだけ変える
/// （クラウドフレア → `Cloudflare`。スラックチャンネル・ユーチューバーは変えない）。次も変えない。
/// - 中黒でつながる語（クロード・モネ）、会社名の一部（東京エレクトロン・日本マイクロソフト）
/// - 普通の使い方の語（`ProductNameUsage`。スラックを持たせる・カーソルを動かす）
/// - 利用者の辞書に、同じ読みで違う表記の語がある名前（辞書を優先する, TXT-03。同じ表記の語なら変える）
/// - 辞書語・URL・コードに重なるかたまり
///
/// 版を付けて呼ぶ名前は、続く数字の読みも変える（クロードオーパスファイブ → `Claude Opus 5`）。
/// 変えた名前の前後が英数字なら、空白を1つ入れる（スラックAPI → `Slack API`）。
///
/// 普通の語にもなる名前（`AmbiguousProductName`。ズーム・ストライプ・カーソル など）は、同じ発話の中の語で決める（`ProductNameContext`）。
///
/// オン・オフは記号の名前の変換の全体の設定に従う。発話本文はログ・エラーに出さない。
public struct ProductNameConverter: Sendable {
  public let isEnabled: Bool
  private let extractor: ProtectedSpanExtractor
  /// 辞書語の読み（カタカナ）と、その読みの語の表記
  private let dictionary: [String: Set<String>]

  /// - Parameters:
  ///   - settings: 記号の変換の設定。全体がオフなら製品名も変えない
  ///   - dictionaryTerms: 変えずに残す語（辞書語・置換ルールで置き換えた結果）
  ///   - termReadings: 辞書語の読み（表記 → ひらがなの読み）。同じ読みで違う表記の名前は変えない
  public init(
    settings: SpokenSymbolSettings = SpokenSymbolSettings(),
    dictionaryTerms: [String] = [],
    termReadings: [String: String] = [:]
  ) {
    isEnabled = settings.isEnabled
    extractor = ProtectedSpanExtractor(dictionaryTerms: dictionaryTerms)
    dictionary = termReadings.reduce(into: [:]) { dictionary, term in
      let reading = term.value.applyingTransform(.hiraganaToKatakana, reverse: false) ?? term.value
      dictionary[reading, default: []].insert(term.key)
    }
  }

  /// 製品名を正式な表記にした本文
  public func convert(_ text: String) -> String {
    guard isEnabled else { return text }
    let runs = nameRuns(in: text)
    guard !runs.isEmpty else { return text }
    let context = ProductNameContext(text: text, runs: runs)
    var result = ""
    var index = text.startIndex
    for run in runs where context.supports(run) {
      result += text[index..<run.range.lowerBound]
      if result.last?.isASCIIAlphanumeric == true { result += " " }
      result += run.names.map(\.name).joined(separator: " ")
      index = run.range.upperBound
      if index < text.endIndex, text[index].isASCIIAlphanumeric { result += " " }
    }
    return result + text[index...]
  }

  /// 製品名に分解でき、普通の使い方でないカタカナのかたまり。出現順
  private func nameRuns(in text: String) -> [ProductNameRun] {
    let protected = extractor.extract(from: text)
      .filter { [.codeBlock, .inlineCode, .url, .dictionaryTerm].contains($0.kind) }
      .map { $0.kind == .url ? Self.extendingURL($0.range, in: text) : $0.range }
    return text.katakanaRuns.compactMap { range in
      guard !protected.contains(where: { $0.overlaps(range) }),
        let names = ProductNameTable.names(in: Array(text[range]), dictionary: dictionary),
        let first = names.first, let last = names.last,
        !ProductNameUsage.isOrdinary(
          first: first.baseName, last: last.baseName, before: text[..<range.lowerBound],
          after: text[range.upperBound...])
      else { return nil }
      return ProductNameRun(range: range, names: names)
    }
  }
}

extension ProductNameConverter {
  /// URL の範囲を、日本語を含むパス・クエリまで広げる。抽出は ASCII までなので（日本語の文が続く形と区別できないため）、
  /// 区切りの記号で終わる URL に続く文字は、空白・句読点・括弧の手前まで URL の続きとみなす
  private static func extendingURL(
    _ range: Range<String.Index>, in text: String
  ) -> Range<String.Index> {
    guard let last = text[range].last, "/=&#-_".contains(last) else { return range }
    let end =
      text[range.upperBound...].firstIndex {
        $0.isWhitespace || "、。，．！？「」『』（）()<>\"".contains($0)
      } ?? text.endIndex
    return range.lowerBound..<end
  }
}

/// 製品名に分解できたカタカナのかたまり
struct ProductNameRun {
  let range: Range<String.Index>
  let names: [ProductNameTable.Entry]

  var isAmbiguous: Bool { names.contains(where: \.isAmbiguous) }
}

extension String {
  /// カタカナ（長音記号を含み、中黒を含まない）が続く範囲
  var katakanaRuns: [Range<String.Index>] {
    var runs: [Range<String.Index>] = []
    var index = startIndex
    while let start = self[index...].firstIndex(where: \.isKatakanaWordCharacter) {
      let end = self[start...].firstIndex { !$0.isKatakanaWordCharacter } ?? endIndex
      runs.append(start..<end)
      index = end
    }
    return runs
  }
}

extension Character {
  fileprivate var isKatakanaWordCharacter: Bool {
    guard unicodeScalars.count == 1, let scalar = unicodeScalars.first else { return false }
    return (0x30A1...0x30FA).contains(scalar.value) || (0x30FC...0x30FE).contains(scalar.value)
  }

  /// 半角の英数字
  fileprivate var isASCIIAlphanumeric: Bool { isASCII && (isLetter || isNumber) }
}
