import UtterCore
import UtterText

/// STT テキストから整形プロバイダーへの入力を組み立てる（TXT-03, TXT-05, TXT-06, CTX-01, CTX-02, CTX-03）。
///
/// ユーザー辞書の置換ルールを適用し、カタカナの製品名を正式な表記に、話した英字の読みを英字に、記号の名前を記号にし、辞書語を添え、前面アプリの bundle ID からスタイル区分を決める。
/// bundle ID はスタイルの判定にだけ使い、組み立てた `RefinementRequest` には含めない（CTX-03）。
/// クラウド整形でもローカルへの退避でも、同じ置換・変換後の本文が使われる。
public struct RefinementRequestPreparer: Sendable {
  /// ユーザー辞書。読めなかったときなどは `nil`（置換・辞書語なし）
  public let dictionary: UserDictionary?
  public let styleResolver: AppStyleResolver
  /// 記号の名前を記号にする変換の設定（TXT-05。既定はすべてオン）。英字の読みの変換も全体のオン・オフに従う
  public let spokenSymbols: SpokenSymbolSettings
  /// 利用者が設定に書いたカスタム指示（#298）。Raw では使わない
  public let customInstruction: String?
  /// カタカナの製品名を正式な表記にするか（TXT-06）。発話の一部だけを渡すときは、会社名かどうかなどを前後の語で判定できないため `false` にする
  public var convertsProductNames = true
  /// 定義順に重複を除いた辞書語
  private let dictionaryTerms: [String]
  /// 辞書語の読み（表記 → 読み）。同じ表記が複数あれば先の語の読み
  private let termReadings: [String: String]

  public init(
    dictionary: UserDictionary?,
    styleResolver: AppStyleResolver = AppStyleResolver(),
    spokenSymbols: SpokenSymbolSettings = SpokenSymbolSettings(),
    customInstruction: String? = nil
  ) {
    self.dictionary = dictionary
    self.styleResolver = styleResolver
    self.spokenSymbols = spokenSymbols
    self.customInstruction = customInstruction
    var seen: Set<String> = []
    dictionaryTerms = (dictionary?.terms ?? []).map(\.spelling).filter { seen.insert($0).inserted }
    termReadings = Dictionary(
      (dictionary?.terms ?? []).compactMap { term in term.reading.map { (term.spelling, $0) } },
      uniquingKeysWith: { first, _ in first })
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
  /// - カタカナの製品名は最後に正式な表記にする（`ProductNameConverter`, TXT-06）。新しい英字の隣の「プラス」「どっと」を記号にしないため。
  ///   言い直しで名前を除いた整形を検証で弾かないよう、`protectedTerms` には入れない
  /// - 記号・英字を含むようになった語は `protectedTerms` に入れ、Local Basic と応答の検証で保護する（TXT-02）
  /// - 辞書語は定義順に、重複を除いて入れる
  public func prepare(
    transcript: String, mode: RefinementMode, style: RefinementStyle = .standard
  ) -> RefinementRequest {
    guard mode != .raw else {
      return RefinementRequest(
        text: transcript, mode: mode, style: style, dictionaryTerms: dictionaryTerms,
        termReadings: termReadings)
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
    // 置換ルールの結果は、同じ表記の語ごと残す（利用者が選んだ表記のため）
    let text =
      convertsProductNames
      ? ProductNameConverter(
        settings: spokenSymbols,
        dictionaryTerms: dictionaryTerms
          + replaced.replacedRanges.map { String(replaced.text[$0]) },
        termReadings: termReadings
      ).convert(converted.text)
      : converted.text
    return RefinementRequest(
      text: text,
      mode: mode,
      style: style,
      dictionaryTerms: dictionaryTerms,
      termReadings: termReadings,
      protectedTerms: Self.merge(
        symbolTerms: converted.protectedTerms, letterTerms: letters.protectedTerms,
        in: text),
      customInstruction: customInstruction)
  }

  /// 記号を含む語と英字を含む語を、本文での出現順に並べる。英字を含む語は、記号を含む語の一部（`.gs` の `gs`）でも入れる。
  /// 別の位置に同じ語が単独で出ることがあり（AWS と AWS.js）、保護対象の抽出は長い語を優先して重なりを捨てるため二重には数えない
  private static func merge(
    symbolTerms: [String], letterTerms: [String], in text: String
  ) -> [String] {
    guard !letterTerms.isEmpty else { return symbolTerms }
    let terms = symbolTerms + letterTerms.filter { !symbolTerms.contains($0) }
    return terms.enumerated().sorted { lhs, rhs in
      let left = text.range(of: lhs.element)?.lowerBound ?? text.endIndex
      let right = text.range(of: rhs.element)?.lowerBound ?? text.endIndex
      return left != right ? left < right : lhs.offset < rhs.offset
    }.map(\.element)
  }
}

// カスタム指示と辞書（利用者が書いた語・置換）をログに出さないよう、文字列表現とリフレクションには件数と文字数だけを出す。
// `String(reflecting:)` は `description` を使う（`RefinementRequest` と同じ書き方）
extension RefinementRequestPreparer: CustomStringConvertible, CustomReflectable {
  public var description: String {
    "RefinementRequestPreparer(dictionaryTerms: \(dictionaryTerms.count), replacementRules: \(dictionary?.rules.count ?? 0), customInstructionLength: \(customInstruction?.count ?? 0))"
  }

  public var customMirror: Mirror {
    Mirror(
      self,
      children: [
        "dictionaryTerms": dictionaryTerms.count,
        "replacementRules": dictionary?.rules.count ?? 0,
        "customInstructionLength": customInstruction?.count ?? 0,
      ]
    )
  }
}
