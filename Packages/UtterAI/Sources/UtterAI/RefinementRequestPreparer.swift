import UtterCore
import UtterText

/// STT テキストから整形プロバイダーへの入力を組み立てる（TXT-03, TXT-05, CTX-01, CTX-02, CTX-03）。
///
/// ユーザー辞書の置換ルールを適用し、話した英字の読みを英字に、記号の名前を記号にし、辞書語を添え、前面アプリの bundle ID からスタイル区分を決める。
/// bundle ID はスタイルの判定にだけ使い、組み立てた `RefinementRequest` には含めない（CTX-03）。
/// クラウド整形でもローカルへの退避でも、同じ置換・変換後の本文が使われる。
public struct RefinementRequestPreparer: Sendable {
  /// ユーザー辞書。読めなかったときなどは `nil`（置換・辞書語なし）
  public let dictionary: UserDictionary?
  public let styleResolver: AppStyleResolver
  /// 記号の名前を記号にする変換の設定（TXT-05。既定はすべてオン）。英字の読みの変換も全体のオン・オフに従う
  public let spokenSymbols: SpokenSymbolSettings
  /// 定義順に重複を除いた辞書語
  private let dictionaryTerms: [String]

  public init(
    dictionary: UserDictionary?,
    styleResolver: AppStyleResolver = AppStyleResolver(),
    spokenSymbols: SpokenSymbolSettings = SpokenSymbolSettings()
  ) {
    self.dictionary = dictionary
    self.styleResolver = styleResolver
    self.spokenSymbols = spokenSymbols
    var seen: Set<String> = []
    dictionaryTerms = (dictionary?.terms ?? []).map(\.spelling).filter { seen.insert($0).inserted }
  }

  /// 整形の入力を組み立てる。スタイルは前面アプリの bundle ID から決める。
  ///
  /// - Parameters:
  ///   - transcript: STT テキスト
  ///   - mode: 整形モード
  ///   - frontmostBundleID: 前面アプリの bundle ID。特定できなければ `nil`（スタイルは `standard`）
  public func prepare(
    transcript: String, mode: RefinementMode, frontmostBundleID: String?
  ) -> RefinementRequest {
    prepare(
      transcript: transcript, mode: mode, style: styleResolver.style(forBundleID: frontmostBundleID)
    )
  }

  /// 整形の入力を、呼び出し側で決めたスタイル（サイト別のスタイルなど）で組み立てる。
  ///
  /// - Raw モードでは置換ルールも記号の名前・英字の読みの変換も適用せず、STT 結果をそのまま使う。置換は要件に明記がないため、
  ///   整形しないモードとして手を加えない側に倒した判断（記号は TXT-05 で明記）。Natural / Structured から Raw の結果へ退避する場合は、
  ///   置換・変換後の本文になる
  /// - 置換ルールを適用した後に英字の読みを英字にし（`SpokenLetterConverter`）、その後に記号の名前を記号にする。
  ///   英字を先に直すので、直した英字の隣の「ドット」が `.` になる。置換結果と辞書語は変えない。ターミナル（`command`）では
  ///   オプションの `-` の前の空白を残す。英字の変換のオン・オフは記号の変換の全体の設定に従う
  /// - 記号・英字を含むようになった語は `protectedTerms` に入れ、Local Basic と応答の検証で保護する（TXT-02）
  /// - 辞書語は定義順に、重複を除いて入れる
  public func prepare(
    transcript: String, mode: RefinementMode, style: RefinementStyle = .standard
  ) -> RefinementRequest {
    guard mode != .raw else {
      return RefinementRequest(
        text: transcript, mode: mode, style: style, dictionaryTerms: dictionaryTerms)
    }
    let replaced =
      dictionary?.applyingReplacementsWithRanges(to: transcript)
      ?? ReplacementResult(text: transcript, replacedRanges: [])
    let letters = SpokenLetterConverter(settings: spokenSymbols, dictionaryTerms: dictionaryTerms)
      .convert(replaced.text, preserving: replaced.replacedRanges)
    let converter = SpokenSymbolConverter(
      settings: spokenSymbols, dictionaryTerms: dictionaryTerms,
      options: SpokenSymbolConverter.Options(preservesCommands: style == .command))
    let converted = converter.convert(letters.text, preserving: letters.preservedRanges)
    return RefinementRequest(
      text: converted.text,
      mode: mode,
      style: style,
      dictionaryTerms: dictionaryTerms,
      protectedTerms: Self.merge(
        symbolTerms: converted.protectedTerms, letterTerms: letters.protectedTerms,
        in: converted.text))
  }

  /// 記号を含む語と英字を含む語を、本文での出現順に並べる。記号を含む語に含まれる英字の語（`.gs` の `gs`）は除く
  private static func merge(
    symbolTerms: [String], letterTerms: [String], in text: String
  ) -> [String] {
    let letterOnly = letterTerms.filter { term in
      !symbolTerms.contains { $0.contains(term) }
    }
    guard !letterOnly.isEmpty else { return symbolTerms }
    let terms = symbolTerms + letterOnly.filter { !symbolTerms.contains($0) }
    return terms.enumerated().sorted { lhs, rhs in
      let left = text.range(of: lhs.element)?.lowerBound ?? text.endIndex
      let right = text.range(of: rhs.element)?.lowerBound ?? text.endIndex
      return left != right ? left < right : lhs.offset < rhs.offset
    }.map(\.element)
  }
}
