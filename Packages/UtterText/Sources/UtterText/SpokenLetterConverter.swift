/// カタカナで話した英字の読みを英字にする（TXT-05）。記号の名前の変換（`SpokenSymbolConverter`）より前に行う。
///
/// 迷う形は語のまま残す。カタカナが続くかたまりごとに、かたまり全体を読みに分解できるときだけ変える。
/// かたまりの中の「ドット」では区切り、区切った各部分を次の規則で判定する。1つでも変えられない部分があれば、かたまり全体を変えない。
/// 1. 「ドット」の直後（段階1）: 読みが2文字以上なら小文字にする（ドットジーエス → ドットgs → 記号の変換で `.gs`）。
///    1文字（ドットシー）は「ドット」の直前（空白を除く）が英数字のときだけ変える（main ドットシー → `main.c`）
/// 2. 「ドット」の後でない部分（段階2）: 読みが3文字以上なら大文字にする（エーダブリューエス → `AWS`）。
///    2文字だけの並び（エーアイ。表の `shortWords` は除く）、同じ読みの繰り返し（ピーピーピー、オーケーオーケー）、表の `keptWords` は変えない
///
/// かたまりの前に空白を挟んで「ドット」「どっと」があるときは、かたまりの先頭も「ドット」の直後とみなす（ドット ジーエス）。
/// 記号の変換でその「ドット」が `.` にならない形は拡張子の起点にせず、かたまり全体を変えない。
/// 直前がカタカナ・中黒（ファイルドットジーエス、・ドットジーエス）、直前が数だけの並び（16ドット エムエス）、
/// 直前が英数字でない「どっと」（人がどっとエーティーエムに並ぶ）、保護する範囲に重なる「ドット」がこれに当たる。
/// 記号の変換でドットを個別にオフにしたときは、「ドット」で区切らず、「ドット」の直後ともみなさない。
/// 保護する範囲（呼び出し側が渡す範囲・辞書語・URL・コード）に重なるかたまりは変えない。オン・オフは記号の変換の全体の設定に従う。
///
/// 外部依存はない。発話本文はログ・エラーに出さない。
public struct SpokenLetterConverter: Sendable {
  public let settings: SpokenSymbolSettings
  private let extractor: ProtectedSpanExtractor
  /// ドットの名前（条件なしで変えるもの）。カタカナの名前はかたまりの中の区切りにも使う
  private let dotNames: [[Character]]
  private let katakanaDotNames: [[Character]]

  /// - Parameters:
  ///   - settings: 記号の変換の設定。全体がオフなら英字も変えない
  ///   - table: ドットの名前を取る記号の表
  ///   - dictionaryTerms: 変えずに残す辞書語
  public init(
    settings: SpokenSymbolSettings = SpokenSymbolSettings(),
    table: SpokenSymbolTable = .builtIn,
    dictionaryTerms: [String] = []
  ) {
    self.settings = settings
    extractor = ProtectedSpanExtractor(dictionaryTerms: dictionaryTerms)
    dotNames = table.entries
      .filter { $0.symbol == .dot && $0.condition == .none && !$0.name.isEmpty }
      .map { Array($0.name) }
      .sorted { $0.count > $1.count }
    katakanaDotNames = dotNames.filter { $0.allSatisfy(\.isKatakanaWordCharacter) }
  }

  /// 英字の読みを英字にする。
  ///
  /// - Parameter preservedRanges: 変えない範囲（置換ルールで置き換えた範囲など）。`text` の範囲で渡す
  public func convert(
    _ text: String, preserving preservedRanges: [Range<String.Index>] = []
  ) -> SpokenLetterConversion {
    let unchanged = SpokenLetterConversion(
      text: text, preservedRanges: preservedRanges, protectedTerms: [])
    guard settings.isEnabled, !text.isEmpty else { return unchanged }
    let characters = Array(text)
    let protected = protectedFlags(in: text, count: characters.count, preserving: preservedRanges)

    var replacements: [Replacement] = []
    var position = 0
    while position < characters.count {
      guard characters[position].isKatakanaWordCharacter else {
        position += 1
        continue
      }
      var end = position
      while end < characters.count, characters[end].isKatakanaWordCharacter {
        end += 1
      }
      if !protected[position..<end].contains(true) {
        replacements += convertRun(position..<end, in: characters, protected: protected)
      }
      position = end
    }
    guard !replacements.isEmpty else { return unchanged }
    return render(
      text, characters: characters, replacements: replacements, preserving: preservedRanges)
  }
}

/// 変換の結果。
public struct SpokenLetterConversion: Hashable, Sendable {
  public let text: String
  /// 呼び出し側が渡した変えない範囲を、変換後の `text` の範囲に直したもの
  public let preservedRanges: [Range<String.Index>]
  /// 変えた英字を含む語（前後に続く空白以外の ASCII の文字を含む）。出現順で重複なし。保護対象（TXT-02）として整形と検証に渡す
  public let protectedTerms: [String]

  public init(text: String, preservedRanges: [Range<String.Index>], protectedTerms: [String]) {
    self.text = text
    self.preservedRanges = preservedRanges
    self.protectedTerms = protectedTerms
  }
}

// 発話本文をログに出さないよう、文字列表現とリフレクションには文字数と件数だけを出す。
extension SpokenLetterConversion: CustomStringConvertible, CustomReflectable {
  public var description: String {
    "SpokenLetterConversion(length: \(text.count), protectedTerms: \(protectedTerms.count))"
  }

  public var customMirror: Mirror {
    Mirror(self, children: ["length": text.count, "protectedTerms": protectedTerms.count])
  }
}

// MARK: - 判定

extension SpokenLetterConverter {
  /// 置き換える範囲（文字の位置）と英字
  fileprivate struct Replacement {
    let range: Range<Int>
    let letters: String
  }

  /// かたまりを「ドット」で区切った部分
  private struct Segment {
    let range: Range<Int>
    /// 直前の「ドット」の先頭の位置。「ドット」の後でなければ `nil`
    let dotStart: Int?
  }

  /// カタカナのかたまりを変える範囲。変えられない部分が1つでもあれば空。
  private func convertRun(
    _ run: Range<Int>, in characters: [Character], protected: [Bool]
  ) -> [Replacement] {
    let dotConverts = settings.converts(.dot)
    var segments: [Segment] = []
    var dotStart: Int?
    switch precedingDot(before: run.lowerBound, in: characters, protected: protected) {
    case .none: dotStart = nil
    // ドットの変換がオフなら拡張子にはしない（後ろのかたまりは、独立した略語としてなら変える）
    case .extensionStart(let start): dotStart = dotConverts ? start : nil
    // 拡張子の起点にしない「ドット」の後のかたまりは、略語としても変えない（人がどっとエーティーエム → `.ATM` にしない）。
    // ドットの変換がオフでも同じ（人がどっとATM にしない）
    case .blocked: return []
    }
    var segmentStart = run.lowerBound
    var position = run.lowerBound
    while position < run.upperBound {
      // かたまりの中の「ドット」は、直前の部分も英字に変える（変えられなければかたまり全体を変えない）ので区切りにする
      if dotConverts,
        let name = katakanaDotNames.first(where: {
          position + $0.count <= run.upperBound
            && characters[position..<(position + $0.count)].elementsEqual($0)
        })
      {
        // かたまりの先頭の「ドット」は、かたまりの外の直前の文字で拡張子の起点にしてよいかを決める
        if position == run.lowerBound,
          !startsExtension(
            dot: position..<(position + name.count), isKatakanaName: true, in: characters,
            protected: protected)
        {
          return []
        }
        segments.append(Segment(range: segmentStart..<position, dotStart: dotStart))
        dotStart = position
        position += name.count
        segmentStart = position
      } else {
        position += 1
      }
    }
    segments.append(Segment(range: segmentStart..<run.upperBound, dotStart: dotStart))

    var replacements: [Replacement] = []
    for segment in segments where !segment.range.isEmpty {
      guard let letters = SpokenLetterTable.letters(in: characters[segment.range]) else {
        return []
      }
      if let dotStart = segment.dotStart {
        guard letters.count >= 2 || followsAlphanumeric(dotStart, run: run, in: characters) else {
          return []
        }
        replacements.append(
          Replacement(range: segment.range, letters: String(letters).lowercased()))
      } else {
        let word = String(characters[segment.range])
        guard letters.count >= 3 || isShortWord(segment.range, in: characters),
          !Self.isRepetition(letters),
          !SpokenLetterTable.keptWords.contains(word)
        else { return [] }
        replacements.append(Replacement(range: segment.range, letters: String(letters)))
      }
    }
    return replacements
  }

  /// 2文字でも英字にする略語か。人名・会社名（ユーアイさん）と、空白で切れた製品名の一部（スイフト ユーアイ）は除く
  private func isShortWord(_ range: Range<Int>, in characters: [Character]) -> Bool {
    let before = String(characters[..<range.lowerBound])
    let after = String(characters[range.upperBound...])
    let previousWord = before.trimmingCharacters(in: .whitespaces)
    return SpokenLetterTable.shortWords.contains(String(characters[range]))
      && !previousWord.hasSuffix("スイフト") && !before.hasSuffix("会社")
      && !["さん", "様", "株式会社", "合同会社", "有限会社"].contains(where: after.hasPrefix)
  }

  /// かたまりの前（空白を除く）の「ドット」
  private enum PrecedingDot {
    /// 「ドット」がない
    case none
    /// 拡張子の起点にする「ドット」（先頭の位置）
    case extensionStart(Int)
    /// 「ドット」はあるが、拡張子の起点にしない
    case blocked
  }

  /// かたまりの前（空白を除く）にある「ドット」と、それを拡張子の起点にしてよいか。
  private func precedingDot(before start: Int, in characters: [Character], protected: [Bool])
    -> PrecedingDot
  {
    var end = start
    while end > 0, characters[end - 1].isSpace {
      end -= 1
    }
    guard
      let name = dotNames.first(where: {
        end - $0.count >= 0 && characters[(end - $0.count)..<end].elementsEqual($0)
      })
    else { return .none }
    let dot = (end - name.count)..<end
    let isKatakanaName = katakanaDotNames.contains(name)
    return startsExtension(
      dot: dot, isKatakanaName: isKatakanaName, in: characters, protected: protected)
      ? .extensionStart(dot.lowerBound) : .blocked
  }

  /// 「ドット」を拡張子の起点にしてよいか。記号の変換でその「ドット」が `.` になる形だけを起点にする。
  /// - 保護する範囲に重なる「ドット」は起点にしない
  /// - 直前がカタカナ（中黒などを含む）なら、記号の変換で語の一部とみなされるため起点にしない（ファイルドット、・ドット）
  /// - 直前（空白を除く）が数だけの並びなら画素の数とみなして起点にしない（16ドット エムエス ゴシック）。`file2` のような語の末尾の数字は除く
  /// - ひらがなの「どっと」は副詞にもなる（どっと疲れた・どっとエスエヌエスから来た）ため、直前（空白を除く）が英数字のときだけ起点にする
  private func startsExtension(
    dot: Range<Int>, isKatakanaName: Bool, in characters: [Character], protected: [Bool]
  ) -> Bool {
    guard !protected[dot].contains(true) else { return false }
    if dot.lowerBound > 0, characters[dot.lowerBound - 1].isKatakanaBlockCharacter { return false }
    var previous = dot.lowerBound - 1
    while previous >= 0, characters[previous].isSpace {
      previous -= 1
    }
    guard previous >= 0 else { return isKatakanaName }
    if characters[previous].isNumber {
      var start = previous
      while start > 0, characters[start - 1].isNumber {
        start -= 1
      }
      if start == 0 || !characters[start - 1].isASCIIAlphanumeric { return false }
    }
    return isKatakanaName || characters[previous].isASCIIAlphanumeric
  }

  /// 「ドット」の直前（空白を除く）が英数字か。かたまりの中の「ドット」なら、直前の部分を英字に変えているので英数字とみなす
  private func followsAlphanumeric(_ dotStart: Int, run: Range<Int>, in characters: [Character])
    -> Bool
  {
    if dotStart > run.lowerBound {
      // 直前の部分が空（ドットドットシー）なら英数字ではない
      return characters[dotStart - 1].isKatakanaWordCharacter
        && !katakanaDotNames.contains { name in
          dotStart - name.count >= run.lowerBound
            && characters[(dotStart - name.count)..<dotStart].elementsEqual(name)
        }
    }
    var position = dotStart - 1
    while position >= 0, characters[position].isSpace {
      position -= 1
    }
    return position >= 0 && characters[position].isASCIIAlphanumeric
  }

  /// 同じ並びの繰り返し（ピーピーピー → PPP、オーケーオーケー → OKOK）。擬音や言い重ねとみなす
  static func isRepetition(_ letters: [Character]) -> Bool {
    let count = letters.count
    guard count >= 2 else { return false }
    return (1...(count / 2)).contains { period in
      count.isMultiple(of: period)
        && letters.indices.allSatisfy { letters[$0] == letters[$0 % period] }
    }
  }

  /// 保護する範囲（呼び出し側の範囲・辞書語・URL・コード）に含まれる文字の位置。
  private func protectedFlags(
    in text: String, count: Int, preserving preservedRanges: [Range<String.Index>]
  ) -> [Bool] {
    var flags = [Bool](repeating: false, count: count)
    let spans = extractor.extract(from: text)
      .filter { [.codeBlock, .inlineCode, .url, .dictionaryTerm].contains($0.kind) }
      .map(\.range)
    for range in spans + preservedRanges
    where range.lowerBound >= text.startIndex && range.upperBound <= text.endIndex {
      let lower = text.distance(from: text.startIndex, to: range.lowerBound)
      let upper = text.distance(from: text.startIndex, to: range.upperBound)
      for position in max(0, lower)..<min(count, upper) {
        flags[position] = true
      }
    }
    return flags
  }
}

// MARK: - 組み立て

extension SpokenLetterConverter {
  private func render(
    _ text: String, characters: [Character], replacements: [Replacement],
    preserving preservedRanges: [Range<String.Index>]
  ) -> SpokenLetterConversion {
    let replacements = replacements.sorted { $0.range.lowerBound < $1.range.lowerBound }
    var output: [Character] = []
    var letterRanges: [Range<Int>] = []
    var position = 0
    for replacement in replacements {
      output += characters[position..<replacement.range.lowerBound]
      letterRanges.append(output.count..<(output.count + replacement.letters.count))
      output += replacement.letters
      position = replacement.range.upperBound
    }
    output += characters[position...]
    let newText = String(output)

    // 変えない範囲は置き換えた範囲と重ならないので、前にある置き換えの長さの差だけずらす
    func newOffset(_ offset: Int) -> Int {
      offset
        + replacements.filter { $0.range.upperBound <= offset }
        .reduce(0) { $0 + $1.letters.count - $1.range.count }
    }
    let ranges = preservedRanges.compactMap { range -> Range<String.Index>? in
      // 空の範囲は保護する位置を作らず、変換で短くなった本文の外を指しうるので捨てる
      guard !range.isEmpty, range.lowerBound >= text.startIndex, range.upperBound <= text.endIndex
      else {
        return nil
      }
      let lower = newOffset(text.distance(from: text.startIndex, to: range.lowerBound))
      let upper = newOffset(text.distance(from: text.startIndex, to: range.upperBound))
      return newText.index(
        newText.startIndex, offsetBy: lower)..<newText.index(
          newText.startIndex, offsetBy: upper)
    }

    var terms: [String] = []
    for range in letterRanges {
      var start = range.lowerBound
      while start > 0, output[start - 1].isTermCharacter {
        start -= 1
      }
      var end = range.upperBound
      while end < output.count, output[end].isTermCharacter {
        end += 1
      }
      let term = String(output[start..<end])
      if !terms.contains(term) {
        terms.append(term)
      }
    }
    return SpokenLetterConversion(text: newText, preservedRanges: ranges, protectedTerms: terms)
  }
}

// MARK: - 文字の分類

extension Character {
  /// 英字の読みのかたまりに含める文字（カタカナと長音記号。中黒は含めない）
  fileprivate var isKatakanaWordCharacter: Bool {
    guard unicodeScalars.count == 1, let scalar = unicodeScalars.first else { return false }
    return (0x30A1...0x30FA).contains(scalar.value) || (0x30FC...0x30FE).contains(scalar.value)
  }

  /// カタカナのブロックの文字（中黒・゠・ヿ を含む）
  fileprivate var isKatakanaBlockCharacter: Bool {
    unicodeScalars.allSatisfy { (0x30A0...0x30FF).contains($0.value) }
  }

  /// 改行以外の空白
  fileprivate var isSpace: Bool {
    isWhitespace && !isNewline
  }

  /// 半角の英数字
  fileprivate var isASCIIAlphanumeric: Bool {
    isASCII && (isLetter || isNumber)
  }

  /// 保護する語に含める文字（空白以外の ASCII）
  fileprivate var isTermCharacter: Bool {
    isASCII && !isWhitespace
  }
}
