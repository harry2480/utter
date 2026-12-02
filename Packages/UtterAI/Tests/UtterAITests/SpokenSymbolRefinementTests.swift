import Testing
import UtterCore
import UtterText

@testable import UtterAI

/// 話した記号の名前の変換の、整形の入力の準備・Local Basic・クラウド整形の検証への組み込み（TXT-05, AC-21）。
struct SpokenSymbolRefinementTests {
  private func makeDictionary() throws -> UserDictionary {
    try UserDictionary(
      terms: [DictionaryTerm("スラッシュメタル"), DictionaryTerm("ハイフン")],
      rules: [
        ReplacementRule(pattern: "くろーど", replacement: "Claude"),
        ReplacementRule(pattern: "どっとこむ", replacement: "ドット"),
      ])
  }

  private func prepare(
    _ transcript: String, mode: RefinementMode = .natural, style: RefinementStyle = .standard,
    settings: SpokenSymbolSettings = SpokenSymbolSettings()
  ) throws -> RefinementRequest {
    RefinementRequestPreparer(dictionary: try makeDictionary(), spokenSymbols: settings)
      .prepare(transcript: transcript, mode: mode, style: style)
  }

  @Test("TXT-05: 置換ルールを適用した後に記号の名前を記号にし、記号を含む語を保護する語にする")
  func convertsAfterReplacements() throws {
    let request = try prepare("くろーど スラッシュ app を開いて user アットマーク example ドット com に送る")

    #expect(request.text == "Claude/app を開いて user@example.com に送る")
    #expect(request.protectedTerms == ["Claude/app", "user@example.com"])
    #expect(request.dictionaryTerms == ["スラッシュメタル", "ハイフン"])
  }

  @Test("TXT-05, TXT-03: 置換ルールの結果と辞書語は変えない")
  func keepsReplacementsAndTerms() throws {
    // 置換で「ドット」になった語、辞書語の「ハイフン」「スラッシュメタル」は記号にしない
    let request = try prepare("a どっとこむ b と c ハイフン d とスラッシュメタル")

    #expect(request.text == "a ドット b と c ハイフン d とスラッシュメタル")
    #expect(request.protectedTerms.isEmpty)
  }

  @Test("TXT-05: Raw モードでは変えない")
  func rawIsUnchanged() throws {
    let request = try prepare("src スラッシュ app", mode: .raw)

    #expect(request.text == "src スラッシュ app")
    #expect(request.protectedTerms.isEmpty)
  }

  @Test("TXT-05: 全体と記号ごとのオフは設定の値で渡す")
  func settings() throws {
    let off = try prepare("src スラッシュ app", settings: SpokenSymbolSettings(isEnabled: false))
    #expect(off.text == "src スラッシュ app")

    let slashOff = try prepare(
      "src スラッシュ app ドット swift", settings: SpokenSymbolSettings(disabledSymbols: [.slash]))
    #expect(slashOff.text == "src スラッシュ app.swift")
  }

  @Test("TXT-05, CTX-01: ターミナルではオプションの - の前の空白を残す")
  func commandStyle() throws {
    let request = try prepare("git commit ハイフン m", style: .command)
    // 辞書語「ハイフン」は変えないため、辞書なしで確かめる
    let withoutTerms = RefinementRequestPreparer(dictionary: nil)
      .prepare(transcript: "git commit ハイフン m", mode: .natural, style: .command)

    #expect(request.text == "git commit ハイフン m")
    #expect(withoutTerms.text == "git commit -m")
    #expect(withoutTerms.style == .command)
  }

  @Test("TXT-05: 英字の読みを記号の名前より先に変え、直した英字の隣の「ドット」を記号にする")
  func convertsLettersBeforeSymbols() throws {
    let request = try prepare("エーダブリューエスの設定は config ドットジェイソン でなく main ドットジーエス に書く")

    #expect(request.text == "AWSの設定は config ドットジェイソン でなく main.gs に書く")
    #expect(request.protectedTerms == ["AWS", "main.gs", "gs"])
  }

  @Test("TXT-05, TXT-02: 単独の略語と、記号を含む語の中の同じ略語をどちらも保護する")
  func protectsStandaloneLettersBesideSymbolTerms() {
    let request = RefinementRequestPreparer(dictionary: nil)
      .prepare(transcript: "エーダブリューエスの設定は エーダブリューエスドットジェイエス に書く", mode: .natural)
    let validator = RefinementValidator()

    #expect(request.text == "AWSの設定は AWS.js に書く")
    #expect(request.protectedTerms == ["AWS", "AWS.js", "js"])
    #expect(validator.validate("AWSの設定は AWS.js に書く。", for: request) == nil)
    #expect(
      validator.validate("Amazon Web Servicesの設定は AWS.js に書く。", for: request)
        == .protectedContentChanged)
  }

  @Test("TXT-05, TXT-03: 英字を変えた後ろにある置換ルールの結果は、ずらした範囲で記号の変換から守る")
  func shiftsReplacedRangesAfterLetters() throws {
    let dictionary = try UserDictionary(
      terms: [], rules: [ReplacementRule(pattern: "すらっしゅ", replacement: "スラッシュ")])
    let request = RefinementRequestPreparer(dictionary: dictionary)
      .prepare(transcript: "エーダブリューエス src すらっしゅ app", mode: .natural)

    #expect(request.text == "AWS src スラッシュ app")
    #expect(request.protectedTerms == ["AWS"])
  }

  @Test("TXT-05, TXT-03: 置換ルールの結果・辞書語・Raw モード・全体のオフでは英字の読みを変えない")
  func keepsLettersWhereSymbolsAreKept() throws {
    let dictionary = try UserDictionary(
      terms: [DictionaryTerm("エヌティーティー")],
      rules: [ReplacementRule(pattern: "えーびーしー", replacement: "エービーシー")])
    let preparer = RefinementRequestPreparer(dictionary: dictionary)

    #expect(
      preparer.prepare(transcript: "えーびーしーとエヌティーティー", mode: .natural).text == "エービーシーとエヌティーティー")
    #expect(preparer.prepare(transcript: "ユーエスビー", mode: .raw).text == "ユーエスビー")
    let off = try prepare("ユーエスビー ドットジーエス", settings: SpokenSymbolSettings(isEnabled: false))
    #expect(off.text == "ユーエスビー ドットジーエス")
  }

  @Test("TXT-05, TXT-02: Local Basic とクラウド整形の検証が、直した英字を保護する")
  func protectsConvertedLetters() {
    let request = RefinementRequestPreparer(dictionary: nil)
      .prepare(transcript: "エーダブリューエスに index ドットエイチティーエムエル を置く", mode: .natural)
    let validator = RefinementValidator()

    #expect(request.text == "AWSに index.html を置く")
    #expect(LocalBasicRefiner().refine(request) == "AWSに index.html を置く。")
    #expect(validator.validate("AWSに index.html を置く。", for: request) == nil)
    #expect(
      validator.validate("Amazon Web Servicesに index.html を置く。", for: request)
        == .protectedContentChanged)
  }

  @Test("TXT-05: 辞書がなくても記号の名前を変える")
  func withoutDictionary() {
    let request = RefinementRequestPreparer(dictionary: nil)
      .prepare(transcript: "東京スラッシュ大阪", mode: .natural, frontmostBundleID: nil)

    #expect(request.text == "東京/大阪")
    #expect(request.dictionaryTerms.isEmpty)
  }

  @Test(
    "TXT-05, AC-21: Local Basic の空白・句読点の規則が変換した記号を壊さない",
    arguments: [
      (RefinementStyle.standard, "a カンマ カンマ b カンマ", "a,,b,"),
      (.standard, "これは src スラッシュ app です", "これは src/app です。"),
      (.concise, "メールは user アットマーク example ドット com", "メールは user@example.com"),
      (.command, "ls ハイフン la スラッシュ tmp", "ls -la/tmp"),
      (.command, "cd ドット ドット スラッシュ src", "cd ../src"),
    ])
  func localBasicKeepsSymbols(_ style: RefinementStyle, _ transcript: String, _ expected: String)
    throws
  {
    let request = RefinementRequestPreparer(dictionary: nil)
      .prepare(transcript: transcript, mode: .natural, style: style)

    #expect(LocalBasicRefiner().refine(request) == expected)
  }

  @Test("TXT-05, TXT-02: クラウド整形の応答で記号を含む語が変わったら検証に落ちる")
  func validatorChecksProtectedTerms() {
    let request = RefinementRequestPreparer(dictionary: nil)
      .prepare(transcript: "src スラッシュ app を開いてください", mode: .natural, style: .standard)
    let validator = RefinementValidator()

    #expect(validator.validate("src/app を開いてください。", for: request) == nil)
    #expect(validator.validate("src スラッシュ app を開いてください。", for: request) == .protectedContentChanged)
    #expect(validator.validate("src\\app を開いてください。", for: request) == .protectedContentChanged)
  }

  @Test("TXT-05: クラウド整形の指示に「入力の記号は変えない」があり、保護する語はプロンプトに入れない")
  func promptKeepsSymbols() throws {
    let request = RefinementRequestPreparer(dictionary: nil)
      .prepare(transcript: "src スラッシュ app", mode: .natural, style: .standard)
    let prompt = try #require(RefinementPromptBuilder(makeNonce: { "n0" }).build(request))

    #expect(prompt.system.contains("入力の記号（/ \\ - _ . @ # : など）は変えない"))
    #expect(!prompt.user.contains("<terms-"))
  }
}
