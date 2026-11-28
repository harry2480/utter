/// フィラーの除去（TXT-02）。Local Basic の整形（`BasicFormatter`）と、クラウド整形の後の仕上げに使う。
///
/// 意味を変えないことを優先し、フィラーかどうか迷う形は残す。
///
/// - **紛れのないフィラー**（えーと・えっと・うーん・んー・あー・えー など）は、文頭・空白・句読点の後に限らず、
///   句読点のない文の途中でも除く。ただし次のときは残す
///   - 直後が文末記号・閉じ括弧（えー！、「えー」）、小さい仮名（えーっ）
///   - 直前が開き括弧（「えーと、…」は引用とみなす）
///   - 文の途中で、直前の仮名を伸ばした形に読めるとき（へえー、まあー、ふうーん、うんー）
///   - 「あー」の直後がひらがな（ああいう の意味の「あーいう」、ため息の「あーあ」）
/// - **普通の語にもなるもの**（あの・その・まあ・なんか・っていうか・ええと・あのう・そのう）は、
///   文頭・空白・句読点の後、または除いたフィラーの直後にあり、かつ直後が読点か、除けるフィラー（同じ語の繰り返しは除く）の
///   ときだけ除く。「あの人」「その件」「まあまあ」「なんか変」「っていうかさ」は残す
/// - **英語のフィラー**（um / umm / uh / uhm）は、文頭・空白・句読点の後で、小文字か先頭だけ大文字の独立した語のときだけ除く
///
/// フィラーに続く空白と読点はフィラーと一緒に除く。保護対象（数字・URL・コード・辞書語）の中は変えない。
/// 発話本文はログ・エラーに出さない。
public struct FillerRemover: Sendable {
  /// 除く対象の範囲。
  public enum Scope: Hashable, Sendable {
    /// 紛れのないフィラーと、フィラーだと分かる位置にある普通の語にもなるもの（Local Basic）
    case all
    /// 紛れのないフィラーだけ。普通の語にもなるものは位置によらず残す（クラウド整形の後の仕上げ向け）
    case unambiguousOnly
  }

  public let scope: Scope
  /// 英語のフィラーも除くか。ターミナル向け（コマンド保護, CTX-01）では `false` にする
  public let includesLatin: Bool
  public let extractor: ProtectedSpanExtractor

  public init(dictionaryTerms: [String] = [], scope: Scope = .all, includesLatin: Bool = true) {
    self.init(
      extractor: ProtectedSpanExtractor(dictionaryTerms: dictionaryTerms), scope: scope,
      includesLatin: includesLatin)
  }

  init(extractor: ProtectedSpanExtractor, scope: Scope, includesLatin: Bool) {
    self.extractor = extractor
    self.scope = scope
    self.includesLatin = includesLatin
  }

  /// 保護対象を変えずにフィラーを除く。保護対象を目印に置き換えられない入力はそのまま返す。
  ///
  /// 句読点・空白の補正はフィラーに続くものを除くだけで、それ以外は呼び出し側が行う。
  public func removingFillers(from text: String) -> String {
    guard let mask = ProtectedTextMask(text, extractor: extractor) else { return text }
    return mask.unmask(removingFillers(fromMasked: mask.text))
  }

  /// 保護対象を目印に置き換え済みのテキストからフィラーを除く（`BasicFormatter` が使う）。
  func removingFillers(fromMasked text: String) -> String {
    let characters = Array(text)
    var result: [Character] = []
    var index = 0
    var afterRemoval = false
    while index < characters.count {
      let atBoundary = afterRemoval || Self.isBoundary(after: result.last)
      if let end = fillerEnd(in: characters, at: index, before: result, atBoundary: atBoundary) {
        index = end
        while index < characters.count,
          (characters[index].isWhitespace && !characters[index].isNewline)
            || characters[index].isFillerComma
        {
          index += 1
        }
        // 行末・文末の前に残った空白は除く（「Swift えーと」→「Swift」）
        if index == characters.count || characters[index].isNewline
          || characters[index].isFillerTerminator
        {
          while let last = result.last, last.isWhitespace, !last.isNewline {
            result.removeLast()
          }
        }
        afterRemoval = true
        continue
      }
      afterRemoval = false
      result.append(characters[index])
      index += 1
    }
    return String(result)
  }
}

// MARK: - 語の一覧

extension FillerRemover {
  /// 紛れのないフィラー（TXT-02）。長いものから照合し、後に続く長音（ー〜~）も含める。
  ///
  /// 「あのー」「そのー」のように長音つきの指示語は紛れのないフィラーとして扱う。
  /// 長音つきの指示語に名詞が続く発話（そのー件）は、指示語ごと除かれる（AI-03 の限界）。
  static let unambiguousFillers: [String] = [
    "えーっと", "えーと", "えっと", "えー",
    "あーっと", "あー",
    "あのー", "あの〜", "そのー", "その〜",
    "うーんと", "うーん", "う〜んと", "う〜ん",
    "んーと", "んー",
  ].sorted { $0.count > $1.count }

  /// 普通の語にもなるフィラー。フィラーだと分かる位置（文頭などで、直後が読点か別のフィラー）でだけ除く。
  ///
  /// 「ええと」は相づちの「ええ」に続く語（ええとても）と、「あのう」「そのう」は「あの上」「そのうち」と
  /// 区別できないため、こちらに含める。
  static let contextualFillers: [String] = [
    "っていうか", "ええと", "あのう", "そのう", "なんか", "まあ", "あの", "その",
  ].sorted { $0.count > $1.count }

  /// 英語のフィラー。小文字か先頭だけ大文字のときに限る（UH などの略語は除かない）
  static let latinFillers: [String] = ["umm", "uhm", "um", "uh"]

  /// 直後がひらがなだと残す紛れのないフィラー（あーいう、あーあ）
  private static let keptBeforeHiragana: Set<String> = ["あー"]
}

// MARK: - 照合

extension FillerRemover {
  /// フィラーの直前とみなす位置か（文頭・空白・文末記号・読点・閉じ括弧の後）。開き括弧は含めない
  private static func isBoundary(after previous: Character?) -> Bool {
    guard let previous else { return true }
    return previous.isWhitespace || previous.isFillerTerminator || previous.isFillerComma
  }

  /// `index` から始まる、除けるフィラーの終端。除けなければ `nil`。
  ///
  /// - Parameters:
  ///   - preceding: `index` の前に残っている文字（直前の仮名を伸ばした形かを見る）
  ///   - atBoundary: 文頭・空白・句読点の後、または除いたフィラーの直後か
  private func fillerEnd(
    in characters: [Character], at index: Int, before preceding: [Character], atBoundary: Bool
  ) -> Int? {
    if let end = unambiguousFillerEnd(
      in: characters, at: index, before: preceding, atBoundary: atBoundary)
    {
      return end
    }
    guard atBoundary else { return nil }
    if includesLatin, let end = Self.latinFillerEnd(in: characters, at: index) {
      return end
    }
    guard scope == .all else { return nil }
    return contextualFillerEnd(in: characters, at: index)
  }

  private func unambiguousFillerEnd(
    in characters: [Character], at index: Int, before preceding: [Character], atBoundary: Bool
  ) -> Int? {
    guard let filler = Self.unambiguousFillers.first(where: { Self.matches($0, characters, index) })
    else { return nil }
    var end = index + filler.count
    while end < characters.count, characters[end].isProlongation {
      end += 1
    }
    if end < characters.count {
      let next = characters[end]
      if next.isFillerTerminator || next.isSmallKana { return nil }
      if Self.keptBeforeHiragana.contains(filler), next.isHiragana { return nil }
    }
    if !atBoundary {
      guard let previous = preceding.last, !previous.isOpeningBracket else { return nil }
      if Self.extendsPreviousKana(filler, preceding: preceding) { return nil }
    } else if preceding.last?.isOpeningBracket == true {
      return nil
    }
    return end
  }

  /// 文の途中のフィラーが、直前の仮名を伸ばした形に読めるか（へえー、まあー、ふうーん、うんー）。
  ///
  /// 母音に長音が続く形（あー・えーと・うーん）と「ん」で始まる形だけを見る。
  /// 直前が長音なら、その前の仮名で判定する（ねーえー）。
  /// 語に付いた助詞の「は」「が」の後の「あー」は、伸ばした形（はあー）ではなくフィラーとみなす（予定はあーっと）。
  private static func extendsPreviousKana(_ filler: String, preceding: [Character]) -> Bool {
    let characters = Array(filler)
    guard let first = characters.first,
      let previousIndex = preceding.lastIndex(where: { !$0.isProlongation })
    else { return false }
    let previous = preceding[previousIndex]
    if first == "ん" {
      return previous == "う" || previous == "ん"
    }
    guard characters.count > 1, characters[1].isProlongation, let vowel = first.kanaVowel,
      previous.kanaVowel == vowel
    else { return false }
    let isParticle =
      first == "あ" && "はが".contains(previous) && previousIndex == preceding.count - 1
      && previousIndex > 0 && !isBoundary(after: preceding[previousIndex - 1])
    return !isParticle
  }

  private static func latinFillerEnd(in characters: [Character], at index: Int) -> Int? {
    for filler in latinFillers {
      let end = index + filler.count
      guard end <= characters.count else { continue }
      let word = String(characters[index..<end])
      guard word == filler || word == filler.prefix(1).uppercased() + filler.dropFirst() else {
        continue
      }
      // 単語の途中（umbrella）、ハイフンや省略記号でつながる語（uh-oh, umm...）は除かない
      if end < characters.count,
        characters[end].isLetter || "-'.’".contains(characters[end])
          || characters[end].isFillerTerminator
      {
        continue
      }
      return end
    }
    return nil
  }

  /// 普通の語にもなるフィラーの終端。直後（空白を挟んでもよい）が読点か、除けるフィラーのときだけ返す。
  ///
  /// 同じ語が空白なしで続く形（まあまあ）は畳語とみなして残す。
  private func contextualFillerEnd(in characters: [Character], at index: Int) -> Int? {
    for filler in Self.contextualFillers where Self.matches(filler, characters, index) {
      let end = index + filler.count
      var next = end
      while next < characters.count, characters[next].isWhitespace, !characters[next].isNewline {
        next += 1
      }
      guard next < characters.count else { continue }
      if characters[next].isFillerComma {
        return end
      }
      if next == end, Self.matches(filler, characters, next) {
        continue
      }
      let rest = Array(characters[next...])
      if fillerEnd(in: rest, at: 0, before: [], atBoundary: true) != nil {
        return end
      }
    }
    return nil
  }

  private static func matches(_ word: String, _ characters: [Character], _ index: Int) -> Bool {
    let candidate = Array(word)
    return index + candidate.count <= characters.count
      && characters[index..<(index + candidate.count)].elementsEqual(candidate)
  }
}

// MARK: - 文字の分類

extension Character {
  /// 文末記号・閉じ括弧。直後に来たらフィラーとみなさない（感嘆の「えー！」、引用の「えー」）
  fileprivate var isFillerTerminator: Bool {
    "。．！？!?」』）)】".contains(self)
  }

  /// 読点。フィラーと一緒に除く
  fileprivate var isFillerComma: Bool {
    "、，,".contains(self)
  }

  fileprivate var isOpeningBracket: Bool {
    "「『（(【".contains(self)
  }

  /// 長音と波線
  fileprivate var isProlongation: Bool {
    "ー〜~".contains(self)
  }

  fileprivate var isSmallKana: Bool {
    "っゃゅょぁぃぅぇぉゎッャュョァィゥェォ".contains(self)
  }

  fileprivate var isHiragana: Bool {
    guard let scalar = unicodeScalars.first else { return false }
    return (0x3041...0x309F).contains(scalar.value)
  }

  /// ひらがなの母音（あ・い・う・え・お）。ひらがなでなければ `nil`
  fileprivate var kanaVowel: Character? {
    let rows: [(Character, String)] = [
      ("あ", "あかさたなはまやらわがざだばぱぁゃゎ"),
      ("い", "いきしちにひみりぎじぢびぴぃ"),
      ("う", "うくすつぬふむゆるぐずづぶぷぅゅ"),
      ("え", "えけせてねへめれげぜでべぺぇ"),
      ("お", "おこそとのほもよろをごぞどぼぽぉょ"),
    ]
    return rows.first { $0.1.contains(self) }?.0
  }
}
