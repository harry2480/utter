/// 話した記号の名前を記号にする（TXT-05）。
///
/// 迷う形は語のまま残す。規則（名前の前後の空白を除いた隣の文字で判定する）:
/// 1. 前か後ろが英数字・記号（変えた記号を含む）のとき、または発話が記号の名前だけのときは変える（表の条件があればそれに従う）
/// 2. 前後とも日本語の文字（文の端・改行・和文の句読点を含む）のときは、表で `convertsBetweenJapanese` の名前だけ変える
/// 3. 次のときは変えない
///    - 名前に空白なしでカタカナが続く・先立つ（スラッシュメタル、ハッシュタグ）
///    - 普通の語にもなる名前（`convertsBetweenJapanese` でない名前）が英数字に空白なしで続き、後ろが日本語の文字か文の端（PVCパイプ、3コロン）
///    - 直後が「という」「と言う」「って」「の意味」「の読み」「とは」「記号」（スラッシュという記号）
///    - 表の `keptPhrases`（大なり小なり）・保護する範囲（呼び出し側が渡す範囲・辞書語・URL・コード）に重なる
///    - 設定でオフにした記号
///
/// 空白と全角・半角:
/// - 変えた記号と、英数字・記号との間の空白は除く（`src / app` → `src/app`）。日本語と接する側の空白は残し、`BasicFormatter` の規則に任せる
/// - ただし、英字の後の空白に続く `--` は、オプションとみなして前の空白を残す（`npm install --save`）。英字の後の空白に続く `$` も、
///   変数・金額の始まりとみなして前の空白を残す（`echo $HOME`、`price $5`）。
///   `preservesCommands` のときは、英字の後の空白に続く `-` と、直後が英数字でない `.` `~` `/` `*` も、
///   コマンドの引数の始まりとみなして前の空白を残す（`ls -la`、`cd ../src`、`git add .`。`main.py` は詰める）
/// - 英数字の後のカンマ・セミコロンに英字が続くときは、英文の区切りとみなして後ろの空白を残す（`Hello, world`）。
///   `preservesCommands` のときは残さない。コロンは語の中でも使う（`a:hover`、`host:path`）ため残さない
/// - 記号は半角にする。`?` `!` は直前が日本語の文字なら全角にする
///
/// 外部依存はない。発話本文はログ・エラーに出さない。
public struct SpokenSymbolConverter: Sendable {
  public struct Options: Hashable, Sendable {
    /// ターミナル向け（CTX-01）。コマンドの引数の始まりに見える記号（`-`、直後が英数字でない `.` `~` `/` `*`）の前の空白を残し、
    /// カンマ・セミコロンの後の空白は残さない
    public var preservesCommands: Bool

    public init(preservesCommands: Bool = false) {
      self.preservesCommands = preservesCommands
    }
  }

  public let settings: SpokenSymbolSettings
  public let table: SpokenSymbolTable
  public let options: Options
  private let extractor: ProtectedSpanExtractor
  /// 先頭文字ごとに、名前の長い順に並べた行
  private let entriesByFirstCharacter: [Character: [SpokenSymbolTable.Entry]]

  /// - Parameters:
  ///   - settings: 全体と記号ごとのオン・オフ。既定はすべてオン
  ///   - dictionaryTerms: 変えずに残す辞書語
  public init(
    settings: SpokenSymbolSettings = SpokenSymbolSettings(),
    table: SpokenSymbolTable = .builtIn,
    dictionaryTerms: [String] = [],
    options: Options = Options()
  ) {
    self.settings = settings
    self.table = table
    self.options = options
    extractor = ProtectedSpanExtractor(dictionaryTerms: dictionaryTerms)
    entriesByFirstCharacter = Dictionary(
      grouping: table.entries.filter { !$0.name.isEmpty }, by: { $0.name.first! }
    ).mapValues { $0.sorted { $0.name.count > $1.name.count } }
  }

  /// 記号の名前を記号にする。
  ///
  /// - Parameter preservedRanges: 変えない範囲（置換ルールで置き換えた範囲など）。`text` の範囲で渡す
  public func convert(
    _ text: String, preserving preservedRanges: [Range<String.Index>] = []
  ) -> SpokenSymbolConversion {
    let unchanged = SpokenSymbolConversion(text: text, protectedTerms: [])
    guard settings.isEnabled, !text.isEmpty else { return unchanged }
    let characters = Array(text)
    let protected = protectedFlags(in: text, count: characters.count, preserving: preservedRanges)
    let candidates = findCandidates(in: characters, protected: protected)
    guard !candidates.isEmpty else { return unchanged }
    let layout = Layout(characters: characters, candidates: candidates)
    let converted = decide(layout)
    guard converted.contains(true) else { return unchanged }
    return render(layout, converted: converted)
  }
}

/// 変換の結果。
public struct SpokenSymbolConversion: Hashable, Sendable {
  public let text: String
  /// 変えた記号を含む語（前後に続く英数字・記号を含む。`src/app`・`user@example.com`）。出現順で重複なし。
  /// 文末の `?` `!` だけの語と全角の記号は含めない。保護対象（TXT-02）として整形と検証に渡す
  public let protectedTerms: [String]

  public init(text: String, protectedTerms: [String]) {
    self.text = text
    self.protectedTerms = protectedTerms
  }
}

// 発話本文をログに出さないよう、文字列表現とリフレクションには文字数と件数だけを出す。
extension SpokenSymbolConversion: CustomStringConvertible, CustomReflectable {
  public var description: String {
    "SpokenSymbolConversion(length: \(text.count), protectedTerms: \(protectedTerms.count))"
  }

  public var customMirror: Mirror {
    Mirror(self, children: ["length": text.count, "protectedTerms": protectedTerms.count])
  }
}

// MARK: - 候補

extension SpokenSymbolConverter {
  fileprivate struct Candidate {
    let start: Int
    let end: Int
    let entry: SpokenSymbolTable.Entry
  }

  /// 名前の位置と、各文字がどの候補に含まれるか。
  fileprivate struct Layout {
    let characters: [Character]
    let candidates: [Candidate]
    /// 文字の位置ごとの候補の番号
    let owner: [Int?]

    init(characters: [Character], candidates: [Candidate]) {
      self.characters = characters
      self.candidates = candidates
      var owner = [Int?](repeating: nil, count: characters.count)
      for (number, candidate) in candidates.enumerated() {
        for position in candidate.start..<candidate.end {
          owner[position] = number
        }
      }
      self.owner = owner
    }

    /// 空白（改行を除く）を飛ばした隣
    enum Side {
      case character(Character)
      case candidate(Int)
      /// 文の端・改行
      case boundary
    }

    func left(of candidate: Candidate) -> Side {
      var position = candidate.start - 1
      while position >= 0, characters[position].isSpace {
        position -= 1
      }
      return side(at: position)
    }

    func right(of candidate: Candidate) -> Side {
      var position = candidate.end
      while position < characters.count, characters[position].isSpace {
        position += 1
      }
      return side(at: position)
    }

    private func side(at position: Int) -> Side {
      guard characters.indices.contains(position), characters[position] != "\n" else {
        return .boundary
      }
      if let number = owner[position] { return .candidate(number) }
      return .character(characters[position])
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

  /// 先頭から走査し、各位置で最も長く一致する名前を候補にする。保護する範囲に重なる名前と、語のまま残す言い回しは除く。
  private func findCandidates(in characters: [Character], protected: [Bool]) -> [Candidate] {
    func matches(_ name: String, at position: Int) -> Bool {
      let length = name.count
      guard position + length <= characters.count else { return false }
      return zip(characters[position..<(position + length)], name).allSatisfy { $0 == $1 }
        && !protected[position..<(position + length)].contains(true)
    }

    var candidates: [Candidate] = []
    var position = 0
    while position < characters.count {
      if let phrase = table.keptPhrases.first(where: { matches($0, at: position) }) {
        position += phrase.count
        continue
      }
      if let entry = entriesByFirstCharacter[characters[position]]?.first(where: {
        matches($0.name, at: position)
      }) {
        candidates.append(
          Candidate(start: position, end: position + entry.name.count, entry: entry))
        position += entry.name.count
      } else {
        position += 1
      }
    }
    return candidates
  }
}

// MARK: - 判定

extension SpokenSymbolConverter {
  /// 語として話した印（直後に続くとき変えない）
  static let wordUseMarkers = ["という", "と言う", "って", "の意味", "の読み", "とは", "記号"]

  /// 候補ごとに変えるかを決める。
  ///
  /// 隣の候補を変えると変わる判定があるため、変えた候補から隣へ広げる。右へは左から1回、左へは右から1回走査して広げ、
  /// 候補の数に比例する回数で決める（変わらなくなるまで全体を繰り返すと、同じ名前が長く続くとき二乗になる）。
  private func decide(_ layout: Layout) -> [Bool] {
    let candidates = layout.candidates
    let partOfKatakanaWord = Self.partOfKatakanaWord(layout)
    let runs = Self.sameSymbolRuns(layout)
    let eligible = candidates.indices.map {
      !partOfKatakanaWord[$0] && isEligible($0, in: layout, runs: runs)
    }
    let isNamesOnly = layout.characters.indices.allSatisfy {
      layout.characters[$0].isWhitespace || layout.owner[$0] != nil
    }
    if isNamesOnly { return eligible }

    var converted = [Bool](repeating: false, count: candidates.count)
    // 変えた `?` `!` が全角になるか。左の候補の状態だけで決まるため、変えたときに左から順に求める
    var fullWidth = [Bool](repeating: false, count: candidates.count)
    func convert(_ number: Int) {
      converted[number] = true
      fullWidth[number] = Self.becomesFullWidth(
        number, converted: converted, fullWidth: fullWidth, in: layout)
    }
    /// 隣の候補 `number` が、変える根拠になるか。全角になる `?` `!` は日本語の文の区切りとして働くため根拠にしない
    /// （すごいびっくりマーク シャープな音 の「シャープ」を変えない）
    func isSymbolLike(_ number: Int) -> Bool {
      guard converted[number] else { return false }
      let symbol = candidates[number].entry.symbol
      return !(symbol == .question || symbol == .exclamation) || !fullWidth[number]
    }

    // 左から: 英数字・記号の文字に接する名前と前後とも日本語でも変える名前を変え、変えた候補から右へ広げる
    for number in candidates.indices where eligible[number] {
      let candidate = candidates[number]
      let left = layout.left(of: candidate)
      let right = layout.right(of: candidate)
      var touchesSymbol = candidate.entry.convertsBetweenJapanese
      for side in [left, right] {
        if case .character(let character) = side, character.isAlphanumericOrASCIISymbol {
          touchesSymbol = true
        }
      }
      if case .candidate(let previous) = left, isSymbolLike(previous) {
        touchesSymbol = true
      }
      if touchesSymbol { convert(number) }
    }
    // 右から: 変えた候補から左へ広げる。左の候補を変えても、右で変えた候補が隣を変える根拠になるかは変わらない
    // （根拠になる候補は、`?` `!` 以外か、左の候補を変えていなくても半角になる `?` `!` のため）
    for number in candidates.indices.reversed() where eligible[number] && !converted[number] {
      if case .candidate(let next) = layout.right(of: candidates[number]), isSymbolLike(next) {
        convert(number)
      }
    }
    return converted
  }

  /// 同じ記号の名前が空白だけを挟んで続く並び（C プラス プラス）。候補ごとに、並びの最初と最後の候補の番号
  private static func sameSymbolRuns(_ layout: Layout) -> [ClosedRange<Int>] {
    let candidates = layout.candidates
    var starts = [Int](repeating: 0, count: candidates.count)
    for number in candidates.indices {
      if number > 0, case .candidate(let previous) = layout.left(of: candidates[number]),
        candidates[previous].entry.symbol == candidates[number].entry.symbol
      {
        starts[number] = starts[previous]
      } else {
        starts[number] = number
      }
    }
    // 並びの最後の候補から、同じ並びの候補へ最後の番号を伝える
    var runs = starts.indices.map { $0...$0 }
    for number in candidates.indices.reversed() {
      let isLastOfRun = number == candidates.count - 1 || starts[number + 1] != starts[number]
      let end = isLastOfRun ? number : runs[number + 1].upperBound
      runs[number] = starts[number]...end
    }
    return runs
  }

  /// カタカナの語の一部（スラッシュメタル、ハッシュタグ）として変えない候補。
  ///
  /// 空白なしでカタカナが続く・先立つ候補と、そうして語の一部とした候補に空白なしで続く候補
  /// （スラッシュプラスチック の「スラッシュ」）を含める。名前だけが続く並び（スラッシュスラッシュ）は含めない。
  private static func partOfKatakanaWord(_ layout: Layout) -> [Bool] {
    let characters = layout.characters
    func neighbors(_ candidate: Candidate) -> [Int] {
      [candidate.start - 1, candidate.end].filter { characters.indices.contains($0) }
    }
    var flags = layout.candidates.map { candidate in
      neighbors(candidate).contains { layout.owner[$0] == nil && characters[$0].isKatakana }
    }
    // 語の一部とした候補から隣へ広げる。各候補は一度だけ印を付けるので、候補の数に比例する
    var pending = flags.indices.filter { flags[$0] }
    while let number = pending.popLast() {
      for position in neighbors(layout.candidates[number]) {
        guard let neighbor = layout.owner[position], !flags[neighbor] else { continue }
        flags[neighbor] = true
        pending.append(neighbor)
      }
    }
    return flags
  }

  /// 設定・語として話した印・表の条件で、変えてよい候補か。
  private func isEligible(
    _ number: Int, in layout: Layout, runs: [ClosedRange<Int>]
  ) -> Bool {
    let characters = layout.characters
    let candidate = layout.candidates[number]
    guard settings.converts(candidate.entry.symbol) else { return false }
    // 語として話した（スラッシュという記号）
    var next = candidate.end
    while next < characters.count, characters[next].isSpace {
      next += 1
    }
    let rest = characters[next...]
    if Self.wordUseMarkers.contains(where: { rest.starts(with: $0) }) {
      return false
    }
    if Self.isDotCount(candidate, in: layout)
      || Self.isPartOfAlphanumericWord(candidate, in: layout)
    {
      return false
    }

    switch candidate.entry.condition {
    case .none:
      return true
    case .beforeDigit:
      guard case .character(let character) = layout.right(of: candidate) else { return false }
      return character.isDigit
    case .afterDigit:
      guard case .character(let character) = layout.left(of: candidate) else { return false }
      return character.isDigit
    case .betweenAlphanumerics:
      // 同じ記号の名前が続く並び（C プラス プラス）は、並びの片側が英数字なら変える
      let run = runs[number]
      let left = layout.left(of: layout.candidates[run.lowerBound])
      let right = layout.right(of: layout.candidates[run.upperBound])
      func isAlphanumeric(_ side: Layout.Side) -> Bool {
        guard case .character(let character) = side else { return false }
        return character.isASCIIAlphanumericOrDigit
      }
      return run.count > 1
        ? isAlphanumeric(left) || isAlphanumeric(right)
        : isAlphanumeric(left) && isAlphanumeric(right)
    }
  }

  /// 普通の語にもなる名前（前後とも日本語のときに変えない名前）が、英数字に空白なしで続き、後ろ（空白を除く）が
  /// 日本語の文字・和文の句読点か文の端（`?` `!` の名前を含む）のときは、英数字と合わせた1つの語（PVCパイプ、4Kシャープ、3コロン）とみなして変えない（#339）。
  /// 後ろが英数字・記号なら変える（mainドットswift → `main.swift`）
  private static func isPartOfAlphanumericWord(_ candidate: Candidate, in layout: Layout) -> Bool {
    guard !candidate.entry.convertsBetweenJapanese, candidate.start > 0,
      layout.owner[candidate.start - 1] == nil,
      layout.characters[candidate.start - 1].isASCIIAlphanumericOrDigit
    else { return false }
    switch layout.right(of: candidate) {
    case .boundary: return true
    case .character(let character): return !character.isAlphanumericOrASCIISymbol
    // 文末の `?` `!` は文の端と同じに扱う（PVCパイプ はてなマーク）
    case .candidate(let next):
      let symbol = layout.candidates[next].entry.symbol
      return symbol == .question || symbol == .exclamation
    }
  }

  /// 数字の後に日本語が続くドット（1ドットずれる、16ドットのフォント）は画素の数とみなして変えない
  private static func isDotCount(_ candidate: Candidate, in layout: Layout) -> Bool {
    guard candidate.entry.symbol == .dot, candidate.entry.condition == .none,
      case .character(let left) = layout.left(of: candidate), left.isDigit,
      case .character(let right) = layout.right(of: candidate), right.isJapaneseLetter
    else { return false }
    return true
  }

  /// 変えた `?` `!` が全角になるか（組み立ての `usesFullWidth` と同じ判定を、候補の並びで行う）。
  /// 直前（空白を除く）が日本語の文字か、変えていない名前の末尾が日本語の文字か、全角になる `?` `!` なら全角。
  /// 変えていない名前は組み立てで文字のまま出るため、組み立てと同じく末尾の文字で決める。
  /// 直前の変えた `?` `!` が全角になるかは `fullWidth` に求めてあるものを使う。
  private static func becomesFullWidth(
    _ number: Int, converted: [Bool], fullWidth: [Bool], in layout: Layout
  ) -> Bool {
    switch layout.left(of: layout.candidates[number]) {
    case .character(let character):
      return character.isJapaneseLetter
    case .boundary:
      return false
    case .candidate(let previous):
      guard converted[previous] else {
        return layout.characters[layout.candidates[previous].end - 1].isJapaneseLetter
      }
      let symbol = layout.candidates[previous].entry.symbol
      guard symbol == .question || symbol == .exclamation else { return false }
      return fullWidth[previous]
    }
  }
}

// MARK: - 組み立て

extension SpokenSymbolConverter {
  /// コマンド保護のとき、直後が英数字でなければ前の空白を残す記号
  private static let pathStartSymbols: Set<SpokenSymbol> = [.dot, .tilde, .slash, .asterisk]

  private enum Token {
    case text(Character)
    /// 空白（改行を除く）の並び
    case space(String)
    /// 変えた記号
    case symbol(Character, SpokenSymbol)
  }

  private func render(_ layout: Layout, converted: [Bool]) -> SpokenSymbolConversion {
    let characters = layout.characters
    var tokens: [Token] = []
    var position = 0
    while position < characters.count {
      if let number = layout.owner[position], converted[number] {
        let candidate = layout.candidates[number]
        tokens.append(.symbol(candidate.entry.output, candidate.entry.symbol))
        position = candidate.end
      } else if characters[position].isSpace {
        var space = ""
        while position < characters.count, characters[position].isSpace {
          space.append(characters[position])
          position += 1
        }
        tokens.append(.space(space))
      } else {
        tokens.append(.text(characters[position]))
        position += 1
      }
    }

    var output: [Character] = []
    var symbolPositions: [Int] = []
    for (index, token) in tokens.enumerated() {
      switch token {
      case .text(let character):
        output.append(character)
      case .space(let space):
        if !removesSpace(at: index, in: tokens) {
          output.append(contentsOf: space)
        }
      case .symbol(let symbol, let kind):
        if kind == .question || kind == .exclamation, usesFullWidth(at: index, in: tokens, output) {
          output.append(symbol == "?" ? "？" : "！")
        } else {
          symbolPositions.append(output.count)
          output.append(symbol)
        }
      }
    }
    return SpokenSymbolConversion(
      text: String(output), protectedTerms: Self.terms(around: symbolPositions, in: output))
  }

  /// 変えた記号と、英数字・記号との間の空白を除く。オプションとみなす `-` の前の空白は残す。
  private func removesSpace(at index: Int, in tokens: [Token]) -> Bool {
    guard index > 0, index + 1 < tokens.count else { return false }
    let previous = tokens[index - 1]
    let next = tokens[index + 1]
    func isSymbol(_ token: Token) -> Bool {
      if case .symbol = token { return true }
      return false
    }
    func isSymbolLike(_ token: Token) -> Bool {
      switch token {
      case .symbol: true
      case .text(let character): character.isAlphanumericOrASCIISymbol
      case .space: false
      }
    }
    guard (isSymbol(previous) && isSymbolLike(next)) || (isSymbol(next) && isSymbolLike(previous))
    else { return false }

    // 英文の区切り（Hello, world、first; second）。英数字の後のカンマ・セミコロンに英字が続くときは、後ろの空白を残す。
    // ターミナルでは引数が分かれる（echo a,b）ため残さない（#339）
    if !options.preservesCommands, case .symbol(_, let kind) = previous,
      kind == .comma || kind == .semicolon,
      case .text(let following) = next, following.isASCII, following.isLetter
    {
      var before = index - 2
      if before >= 0, case .space = tokens[before] {
        before -= 1
      }
      if before >= 0, case .text(let character) = tokens[before],
        character.isASCIIAlphanumericOrDigit
      {
        return false
      }
    }

    // 英字の後の空白に続く記号が、コマンドの引数の始まりに見えるときは前の空白を残す
    if case .text(let character) = previous, character.isASCII, character.isLetter,
      case .symbol(_, let kind) = next
    {
      var following = index + 2
      while following < tokens.count, case .space = tokens[following] {
        following += 1
      }
      let after = following < tokens.count ? tokens[following] : nil
      var isFollowedByAlphanumeric = false
      if case .text(let character) = after, character.isASCIIAlphanumericOrDigit {
        isFollowedByAlphanumeric = true
      }
      var isFollowedByHyphen = false
      // 話したハイフンでも、書き起こされた `-` でもよい（npm install ハイフン -save）
      if case .symbol(_, .hyphen) = after {
        isFollowedByHyphen = true
      } else if case .text("-") = after {
        isFollowedByHyphen = true
      }
      // オプション（--version）
      if kind == .hyphen, isFollowedByHyphen { return false }
      // 変数・金額（echo $HOME、price $5）。英単語の後に詰めて続く `$` はまれなため、ターミナル以外でも残す（#339）
      if kind == .dollar { return false }
      if options.preservesCommands {
        // オプション（ls -la）
        if kind == .hyphen { return false }
        // パス・ワイルドカードの始まり（cd ../src、cd ~/、git add .、rm *.txt）。直後が英数字なら語の続き（main.py）とみなす
        if Self.pathStartSymbols.contains(kind), !isFollowedByAlphanumeric { return false }
      }
    }
    return true
  }

  /// 直前（空白を除く）が日本語の文字か、全角にした `?` `!` なら全角にする。
  private func usesFullWidth(at index: Int, in tokens: [Token], _ output: [Character]) -> Bool {
    var previous = index - 1
    while previous >= 0, case .space = tokens[previous] {
      previous -= 1
    }
    guard previous >= 0 else { return false }
    switch tokens[previous] {
    case .text(let character):
      return character.isJapaneseLetter
    case .symbol(_, let kind) where kind == .question || kind == .exclamation:
      return output.last(where: { !$0.isSpace }).map { "？！".contains($0) } ?? false
    default:
      return false
    }
  }

  /// 変えた記号の前後に続く ASCII の文字（空白を除く）をつなげた語。`?` `!` だけの語は除く。
  private static func terms(around positions: [Int], in output: [Character]) -> [String] {
    var terms: [String] = []
    var seen: Set<String> = []
    var covered = -1
    for position in positions where position > covered {
      var start = position
      while start > 0, output[start - 1].isTermCharacter {
        start -= 1
      }
      var end = position + 1
      while end < output.count, output[end].isTermCharacter {
        end += 1
      }
      covered = end - 1
      let term = String(output[start..<end])
      if !term.allSatisfy({ "?!".contains($0) }), seen.insert(term).inserted {
        terms.append(term)
      }
    }
    return terms
  }
}

// MARK: - 文字の分類

extension Character {
  /// 改行以外の空白
  fileprivate var isSpace: Bool {
    isWhitespace && !isNewline
  }

  /// 半角・全角の数字
  fileprivate var isDigit: Bool {
    ("0"..."9").contains(self) || ("０"..."９").contains(self)
  }

  /// 英数字か ASCII の記号
  fileprivate var isAlphanumericOrASCIISymbol: Bool {
    isASCIIAlphanumericOrDigit || (isASCII && !isWhitespace && !isLetter && !isNumber)
  }

  /// 保護する語に含める文字（空白以外の ASCII）
  fileprivate var isTermCharacter: Bool {
    isASCII && !isWhitespace
  }

  /// カタカナ（長音記号を含む）
  fileprivate var isKatakana: Bool {
    unicodeScalars.allSatisfy { (0x30A0...0x30FF).contains($0.value) }
  }

  /// ひらがな・カタカナ・漢字
  fileprivate var isJapaneseLetter: Bool {
    guard let scalar = unicodeScalars.first else { return false }
    switch scalar.value {
    case 0x3041...0x309F, 0x30A0...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF,
      0x3005:
      return true
    default:
      return false
    }
  }
}
