/// フィラーの除去（TXT-02）。Local Basic の整形（`BasicFormatter`）と、クラウド整形の後の仕上げ（`Scope.hesitationsOnly`）に使う。
///
/// 意味を変えないことを優先し、フィラーかどうか迷う形は残す。
/// 長音・波線（ー〜～~ｰ）は同じ文字とみなし、連続は1つとみなして照合する（えーーと、う～ん、えｰと）。
///
/// - **紛れのないフィラー**（えーと・えっと・うーん・んー・あー・えー など）は、文頭・空白・句読点の後で除く。
///   `removesMidSentence` のときは、句読点のない文の途中でも除く。ただし次のときは残す
///   - 直後が文末記号・省略記号・閉じ括弧・引用符（えー！、「えー」、えー…）か小さい仮名（えーっ）
///   - 直前が開き括弧・引用符（「えーと、…」“えー” 'えー' は引用とみなす）
///   - 「えー」「あー」など長音で終わる短い形の直後が「ん」（えーん、あーん）。文頭の「あー」の直後がひらがな（あーいう、あーあ）
///   - 文の途中で、直前が語に付いた助詞のひらがな（を・は・が・に・で・と・も・の）でも仮名以外でもないとき
///     （いえーい、それはこえー話、へえー、ゆーえー）。「ん」で始まる形は直前がカタカナでも残す（それほんーとに）
///   - 文の途中で、長音で終わる短い形の直後がひらがな（こえーよ）
/// - **普通の語にもなるもの**（あの・その・まあ・なんか・っていうか・ええと・あのう・そのう）は、
///   文頭・空白・句読点の後、または除いたフィラーの直後にあり、かつ直後が読点か、除けるフィラー（同じ語の繰り返しは除く）の
///   ときだけ除く。「あの人」「その件」「まあまあ」「なんか変」「っていうかさ」は残す
/// - **英語のフィラー**（um / umm / uh / uhm）は、文頭・空白・句読点の後で、小文字か先頭だけ大文字の独立した語のときだけ除く。
///   相づちの「uh huh」は残す
///
/// フィラーに続く空白と読点はフィラーと一緒に除く。保護対象（数字・URL・コード・辞書語）の中は変えない。
/// 発話本文はログ・エラーに出さない。
public struct FillerRemover: Sendable {
  /// 除く対象の範囲。
  public enum Scope: Hashable, Sendable {
    /// 紛れのないフィラーと、フィラーだと分かる位置にある普通の語にもなるもの（Local Basic）
    case all
    /// 紛れのないフィラーだけ。普通の語にもなるものは位置によらず残す（コマンド保護向け）
    case unambiguousOnly
    /// 紛れのないフィラーのうち、言いよどみの形だけ（クラウド整形の後の仕上げ向け, #291）。
    /// 感嘆・相づち・方言にもなる長音で終わる短い形（えー・あー・んー）、長音つきの指示語（あのー・そのー。そのー件）と、
    /// 普通の語にもなるものは位置によらず残す（クラウドが文脈で判断して残した語とみなす）
    case hesitationsOnly
  }

  public let scope: Scope
  /// 英語のフィラーも除くか。ターミナル向け（コマンド保護, CTX-01）では `false` にする
  public let includesLatin: Bool
  /// 句読点のない文の途中のフィラーも除き、除いた後に行末・文末の前に残った空白も除くか。
  /// `false` のときは文頭・空白・句読点の後のフィラーだけを除き、それ以外の空白は変えない（コマンド保護, CTX-01）
  public let removesMidSentence: Bool
  public let extractor: ProtectedSpanExtractor

  public init(
    dictionaryTerms: [String] = [], scope: Scope = .all, includesLatin: Bool = true,
    removesMidSentence: Bool = true
  ) {
    self.init(
      extractor: ProtectedSpanExtractor(dictionaryTerms: dictionaryTerms), scope: scope,
      includesLatin: includesLatin, removesMidSentence: removesMidSentence)
  }

  init(
    extractor: ProtectedSpanExtractor, scope: Scope, includesLatin: Bool, removesMidSentence: Bool
  ) {
    self.extractor = extractor
    self.scope = scope
    self.includesLatin = includesLatin
    self.removesMidSentence = removesMidSentence
  }

  /// 保護対象を変えずにフィラーを除く。保護対象を目印に置き換えられない入力はそのまま返す。
  ///
  /// 句読点・空白の補正はフィラーに続くものを除くだけで、それ以外は呼び出し側が行う。
  public func removingFillers(from text: String) -> String {
    guard let mask = ProtectedTextMask(text, extractor: extractor) else { return text }
    return mask.unmask(removingFillers(fromMasked: mask.text))
  }

  /// 保護対象を目印に置き換え済みのテキストからフィラーを除く（`BasicFormatter` が使う）。
  ///
  /// - Parameter collapsedSpaces: 呼び出し側が空白を詰めた位置（その文字の前に空白があった, #338）。
  ///   紛れのないフィラーに限り、空白の後と同じく文頭とみなす。普通の語にもなるものと英語のフィラーには使わない
  func removingFillers(fromMasked text: String, collapsedSpaces: Set<Int> = []) -> String {
    let characters = Array(text)
    var result: [Character] = []
    var index = 0
    var afterRemoval = false
    // 普通の語にもなるものの先読みの結果（語の位置と長さごと）。同じ並びを何度もたどらない
    var lookahead: [Int: Bool] = [:]
    while index < characters.count {
      let context = Context(
        previous: result.last,
        beforePrevious: result.count >= 2 ? result[result.count - 2] : nil,
        atBoundary: afterRemoval || Self.isBoundary(after: result.last),
        afterCollapsedSpace: collapsedSpaces.contains(index))
      if let end = fillerEnd(
        in: characters, at: index, context: context, lookahead: &lookahead)
      {
        index = end
        while index < characters.count,
          (characters[index].isWhitespace && !characters[index].isNewline)
            || characters[index].isFillerComma
        {
          index += 1
        }
        // 行末・文末の前に残った空白は除く（「Swift えーと」→「Swift」）
        if removesMidSentence,
          index == characters.count || characters[index].isNewline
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
  /// 紛れのないフィラー（TXT-02）。長いものから照合する。「ー」は長音・波線のどれにも、その連続にも一致する。
  ///
  /// 「あのー」「そのー」のように長音つきの指示語は紛れのないフィラーとして扱う。
  /// 長音つきの指示語に名詞が続く発話（そのー件）は、指示語ごと除かれる（AI-03 の限界）。
  static let unambiguousFillers: [[Character]] = [
    "えーっと", "えーと", "えっと", "えー",
    "あーっと", "あー",
    "あのー", "そのー",
    "うーんと", "うーん",
    "んーと", "んー",
  ].map(Array.init).sorted { $0.count > $1.count }

  /// 長音つきの指示語（指示語として使った「そのー件」と区別できない）
  static let prolongedDemonstratives: Set<[Character]> = [Array("あのー"), Array("そのー")]

  /// 普通の語にもなるフィラー。フィラーだと分かる位置（文頭などで、直後が読点か別のフィラー）でだけ除く。
  ///
  /// 「ええと」は相づちの「ええ」に続く語（ええとても）と、「あのう」「そのう」は「あの上」「そのうち」と
  /// 区別できないため、こちらに含める。
  static let contextualFillers: [[Character]] = [
    "っていうか", "ええと", "あのう", "そのう", "なんか", "まあ", "あの", "その",
  ].map(Array.init).sorted { $0.count > $1.count }

  /// 英語のフィラー。小文字か先頭だけ大文字のときに限る（UH などの略語は除かない）
  static let latinFillers: [(lower: [Character], capitalized: [Character])] =
    ["umm", "uhm", "um", "uh"].map {
      (Array($0), Array($0.prefix(1).uppercased() + $0.dropFirst()))
    }

  /// 文の途中で、直前にあればフィラーを除いてよい助詞
  private static let particles: Set<Character> = ["を", "は", "が", "に", "で", "と", "も", "の"]
}

// MARK: - 照合

extension FillerRemover {
  /// 照合する位置の前の文字。
  private struct Context {
    /// 直前に残っている文字
    let previous: Character?
    /// その1つ前の文字（直前の助詞が語に付いているかを見る）
    let beforePrevious: Character?
    /// 文頭・空白・句読点の後、または除いたフィラーの直後か
    let atBoundary: Bool
    /// 呼び出し側が詰めた空白の後か（紛れのないフィラーだけが境界とみなす, #338）
    var afterCollapsedSpace = false
  }

  /// フィラーの直前とみなす位置か（文頭・空白・文末記号・読点・閉じ括弧の後）。開き括弧・引用符は含めない
  private static func isBoundary(after previous: Character?) -> Bool {
    guard let previous else { return true }
    return previous.isWhitespace || previous.isFillerTerminator || previous.isFillerComma
  }

  /// `index` から始まる、除けるフィラーの終端。除けなければ `nil`。
  private func fillerEnd(
    in characters: [Character], at index: Int, context: Context, lookahead: inout [Int: Bool]
  ) -> Int? {
    if let end = unambiguousFillerEnd(in: characters, at: index, context: context) {
      return end
    }
    guard context.atBoundary else { return nil }
    if includesLatin, let end = Self.latinFillerEnd(in: characters, at: index) {
      return end
    }
    guard scope == .all else { return nil }
    return contextualFillerEnd(in: characters, at: index, lookahead: &lookahead)
  }

  private func unambiguousFillerEnd(
    in characters: [Character], at index: Int, context: Context
  ) -> Int? {
    let atBoundary = context.atBoundary || context.afterCollapsedSpace
    guard atBoundary || removesMidSentence else { return nil }
    var match: (filler: [Character], end: Int)?
    for filler in Self.unambiguousFillers {
      if let end = Self.matchEnd(of: filler, in: characters, at: index) {
        match = (filler, end)
        break
      }
    }
    guard let (filler, matchEnd) = match else { return nil }
    var end = matchEnd
    while end < characters.count, characters[end].isProlongation {
      end += 1
    }
    if let previous = context.previous, previous.isOpeningBracket || previous.isASCIIQuote {
      return nil
    }
    let next: Character? = end < characters.count ? characters[end] : nil
    if let next, next.isFillerTerminator || next.isSmallKana || next.isASCIIQuote {
      return nil
    }
    // 長音で終わる短い形（えー・あー・んー）
    let isShort = filler.count == 2 && filler[1].isProlongation
    if scope == .hesitationsOnly, isShort || Self.prolongedDemonstratives.contains(filler) {
      return nil
    }
    if isShort, next == "ん" { return nil }
    if atBoundary {
      if isShort, filler[0] == "あ", next?.isHiragana == true { return nil }
      return end
    }
    guard let previous = context.previous else { return nil }
    if previous.isHiragana {
      // 語に付いた助詞の後だけ除く（文頭の「はあー」は伸ばした形とみなして残す）。
      // 英単語の後の空白（sprint はえーと）は語に付いているとみなす
      guard Self.particles.contains(previous), let beforePrevious = context.beforePrevious,
        !beforePrevious.isNewline, !beforePrevious.isFillerTerminator,
        !beforePrevious.isFillerComma
      else { return nil }
    } else if previous.isKatakana || previous.isProlongation || previous.isSmallKana {
      // カタカナの後は除くが、長音・小さい仮名の後と、「ん」で始まる形は残す
      guard filler[0] != "ん", !previous.isProlongation, !previous.isSmallKana else { return nil }
    }
    if isShort, next?.isHiragana == true { return nil }
    return end
  }

  private static func latinFillerEnd(in characters: [Character], at index: Int) -> Int? {
    for filler in latinFillers {
      let end = index + filler.lower.count
      guard end <= characters.count else { continue }
      let word = characters[index..<end]
      guard word.elementsEqual(filler.lower) || word.elementsEqual(filler.capitalized) else {
        continue
      }
      // 単語の途中（umbrella）、ハイフン・省略記号・引用符でつながる語（uh-oh, umm...）は除かない
      if end < characters.count,
        characters[end].isLetter || "-'.’\"".contains(characters[end])
          || characters[end].isFillerTerminator
      {
        continue
      }
      // 相づちの「uh huh」は除かない
      if filler.lower == ["u", "h"], followedByHuh(characters, from: end) {
        continue
      }
      return end
    }
    return nil
  }

  private static func followedByHuh(_ characters: [Character], from start: Int) -> Bool {
    var index = start
    while index < characters.count, characters[index].isWhitespace, !characters[index].isNewline {
      index += 1
    }
    guard index > start, index + 3 <= characters.count,
      String(characters[index..<(index + 3)]).lowercased() == "huh"
    else { return false }
    return index + 3 == characters.count || !characters[index + 3].isLetter
  }

  /// 普通の語にもなるフィラーの終端。直後（空白を挟んでもよい）が読点か、除けるフィラーのときだけ返す。
  private func contextualFillerEnd(
    in characters: [Character], at index: Int, lookahead: inout [Int: Bool]
  ) -> Int? {
    for filler in Self.contextualFillers
    where Self.matchesExactly(filler, in: characters, at: index) {
      let end = index + filler.count
      if followedBySeparatorOrFiller(
        characters, at: index, word: filler, lookahead: &lookahead)
      {
        return end
      }
    }
    return nil
  }

  /// 先読みの結果を覚えるときの鍵（語の位置と長さ）
  private static func lookaheadKey(_ index: Int, _ word: [Character]) -> Int {
    index * 8 + word.count
  }

  /// `index` にある語 `word` の後（空白を挟んでもよい）が読点か、除けるフィラーか。
  ///
  /// 普通の語にもなるものが続くときは、その先を添字で順にたどる（再帰もコピーもしない）。
  /// 同じ位置で一致する語が複数あれば長い順に試し、続かなければ短い語に戻って試す。
  /// たどった語の結果は `lookahead` に覚え、同じ並びを二度たどらない（長い入力でも線形）。
  /// 同じ語が空白なしで続く形（まあまあ）は畳語とみなし、フィラーの連続に数えない。
  private func followedBySeparatorOrFiller(
    _ characters: [Character], at index: Int, word first: [Character],
    lookahead: inout [Int: Bool]
  ) -> Bool {
    let firstKey = Self.lookaheadKey(index, first)
    if let known = lookahead[firstKey] { return known }
    // 語の後をたどる途中の状態。同じ位置で一致する候補を長い順に試し、続かなければ短い候補へ戻る
    struct Frame {
      let key: Int
      let next: Int
      let candidates: [[Character]]
      var tried = 0
    }
    var stack: [Frame] = []
    switch lookaheadStep(characters, from: index + first.count, after: first) {
    case .decided(let result):
      lookahead[firstKey] = result
      return result
    case .candidates(let next, let candidates):
      stack.append(Frame(key: firstKey, next: next, candidates: candidates))
    }
    var succeeded = false
    while var frame = stack.last {
      if succeeded || frame.tried == frame.candidates.count {
        // 続きが見つかった（succeeded）か、どの候補も続かなかった
        lookahead[frame.key] = succeeded
        stack.removeLast()
        continue
      }
      let word = frame.candidates[frame.tried]
      frame.tried += 1
      stack[stack.count - 1] = frame
      let key = Self.lookaheadKey(frame.next, word)
      if let known = lookahead[key] {
        succeeded = known
        continue
      }
      switch lookaheadStep(characters, from: frame.next + word.count, after: word) {
      case .decided(let result):
        lookahead[key] = result
        succeeded = result
      case .candidates(let next, let candidates):
        stack.append(Frame(key: key, next: next, candidates: candidates))
      }
    }
    return lookahead[firstKey] ?? false
  }

  private enum LookaheadStep {
    /// 続きが読点・除けるフィラーか（true）、どれでもない（false）と決まった
    case decided(Bool)
    /// 普通の語にもなるものが `next` で一致した。長い順に並べる
    case candidates(next: Int, [[Character]])
  }

  /// 語 `previousWord` の後（`start` から、空白を挟んでもよい）に何が続くかを1語ぶんだけ調べる。
  private func lookaheadStep(
    _ characters: [Character], from start: Int, after previousWord: [Character]
  ) -> LookaheadStep {
    var next = start
    while next < characters.count, characters[next].isWhitespace, !characters[next].isNewline {
      next += 1
    }
    guard next < characters.count else { return .decided(false) }
    if characters[next].isFillerComma {
      return .decided(true)
    }
    let context = Context(previous: characters[next - 1], beforePrevious: nil, atBoundary: true)
    if unambiguousFillerEnd(in: characters, at: next, context: context) != nil {
      return .decided(true)
    }
    if includesLatin, Self.latinFillerEnd(in: characters, at: next) != nil {
      return .decided(true)
    }
    let isAdjacent = next == start
    let candidates = Self.contextualFillers.filter { word in
      Self.matchesExactly(word, in: characters, at: next) && !(isAdjacent && word == previousWord)
    }
    return candidates.isEmpty ? .decided(false) : .candidates(next: next, candidates)
  }

  /// 長音・波線を同じ文字とみなし、連続を1つとみなして照合した終端。一致しなければ `nil`。
  private static func matchEnd(
    of pattern: [Character], in characters: [Character], at index: Int
  ) -> Int? {
    var position = index
    for expected in pattern {
      guard position < characters.count else { return nil }
      if expected.isProlongation {
        guard characters[position].isProlongation else { return nil }
        while position < characters.count, characters[position].isProlongation {
          position += 1
        }
      } else {
        guard characters[position] == expected else { return nil }
        position += 1
      }
    }
    return position
  }

  private static func matchesExactly(
    _ word: [Character], in characters: [Character], at index: Int
  ) -> Bool {
    index + word.count <= characters.count
      && characters[index..<(index + word.count)].elementsEqual(word)
  }
}

// MARK: - 文字の分類

extension Character {
  /// 文末記号・省略記号・閉じ括弧・閉じ引用符。直後に来たらフィラーとみなさない（えー！、「えー」、えー…）
  fileprivate var isFillerTerminator: Bool {
    "。．！？!?…‥♪」』）)】”’〉》］]｝}〕".contains(self)
  }

  /// 読点。フィラーと一緒に除く
  fileprivate var isFillerComma: Bool {
    "、，,".contains(self)
  }

  /// 開き括弧・開き引用符。直前にあればフィラーとみなさない
  fileprivate var isOpeningBracket: Bool {
    "「『（(【“‘〈《［[｛{〔".contains(self)
  }

  /// 開きと閉じを区別しない ASCII の引用符。直前・直後にあればフィラーとみなさない（echo 'えー'）
  fileprivate var isASCIIQuote: Bool {
    self == "\"" || self == "'"
  }

  /// 長音と波線（全角・半角）
  fileprivate var isProlongation: Bool {
    "ー〜～~ｰ".contains(self)
  }

  fileprivate var isSmallKana: Bool {
    "っゃゅょぁぃぅぇぉゎッャュョァィゥェォｯｬｭｮｧｨｩｪｫ".contains(self)
  }

  fileprivate var isHiragana: Bool {
    guard let scalar = unicodeScalars.first else { return false }
    return (0x3041...0x309F).contains(scalar.value)
  }

  fileprivate var isKatakana: Bool {
    guard let scalar = unicodeScalars.first else { return false }
    return (0x30A0...0x30FF).contains(scalar.value) || (0xFF66...0xFF9F).contains(scalar.value)
  }
}
