import Testing

@testable import UtterText

struct SpokenSymbolConverterTests {
  private let converter = SpokenSymbolConverter()

  private func convert(_ text: String) -> String {
    converter.convert(text).text
  }

  // MARK: - 表

  @Test("TXT-05: 表の版は 1 で、組み込みの表がその版を持つ")
  func tableHasVersion() {
    #expect(SpokenSymbolTable.version == 1)
    #expect(SpokenSymbolTable.builtIn.version == SpokenSymbolTable.version)
  }

  @Test("TXT-05: 表のすべての記号に名前がある")
  func everySymbolHasNames() {
    let symbols = Set(SpokenSymbolTable.builtIn.entries.map(\.symbol))
    #expect(symbols == Set(SpokenSymbol.allCases))
  }

  @Test(
    "TXT-05: 英数字に挟まれた名前は記号に変え、間の空白を除く",
    arguments: SpokenSymbolTable.builtIn.entries)
  func convertsBetweenAlphanumerics(_ entry: SpokenSymbolTable.Entry) {
    #expect(convert("1 \(entry.name) 2") == "1\(entry.output)2")
    #expect(convert("1\(entry.name)2") == "1\(entry.output)2")
  }

  @Test("TXT-05: 直後が「という」「って」「の意味」「記号」などなら変えない", arguments: SpokenSymbolTable.builtIn.entries)
  func keepsWordUse(_ entry: SpokenSymbolTable.Entry) {
    // 「小なり記号」のように、印を含めて表の名前になるものは除く
    let names = Set(SpokenSymbolTable.builtIn.entries.map(\.name))
    for marker in SpokenSymbolConverter.wordUseMarkers where !names.contains(entry.name + marker) {
      let text = "a \(entry.name)\(marker)"
      #expect(convert(text) == text)
    }
    #expect(convert("a \(entry.name) という") == "a \(entry.name) という")
  }

  @Test("TXT-05: カタカナが空白なしで続く・先立つ名前は語の一部として変えない", arguments: SpokenSymbolTable.builtIn.entries)
  func keepsPartOfKatakanaWord(_ entry: SpokenSymbolTable.Entry) {
    #expect(convert("1 \(entry.name)メタル") == "1 \(entry.name)メタル")
    #expect(convert("ギター\(entry.name) 2") == "ギター\(entry.name) 2")
  }

  @Test(
    "TXT-05: 語のまま残す例",
    arguments: [
      "シャープなデザイン", "ドット柄のシャツ", "プラス思考でいこう", "スラッシュメタルが好き", "スラッシュという記号", "かっこいい車",
      "スラッシュの意味を調べる", "スラッシュって何", "ハッシュタグをつける", "大なり小なり問題がある", "冷蔵庫のチルド室", "グラフの縦棒を太くする",
      "パイプを交換する", "どっと疲れた", "コロンビアに行く", "プラスチックの箱", "50パーセントオフ", "マイナス思考", "イコールではない",
      "落ちるだろう", "満ちるだけで十分", "偉大なり", "1ドットずれる", "16ドットのフォント",
      // 語の一部として残した名前（プラス）に空白なしで続く名前も、同じ語の一部とみなす
      "スラッシュプラスチック",
    ])
  func keepsWords(_ text: String) {
    #expect(convert(text) == text)
    #expect(converter.convert(text).protectedTerms.isEmpty)
  }

  @Test(
    "TXT-05: 前後とも日本語のときは、記号以外の意味で使わない名前だけを変える",
    arguments: [
      ("東京スラッシュ大阪", "東京/大阪"), ("東京ハイフン大阪", "東京-大阪"), ("名前アンダーバー番号", "名前_番号"),
      ("宛先アットマーク会社", "宛先@会社"), ("東京ドット大阪", "東京ドット大阪"), ("東京カンマ大阪", "東京カンマ大阪"),
      ("東京コロン大阪", "東京コロン大阪"), ("東京シャープ大阪", "東京シャープ大阪"), ("東京イコール大阪", "東京イコール大阪"),
      ("東京プラス大阪", "東京プラス大阪"), ("東京パイプ大阪", "東京パイプ大阪"), ("東京アンパサンド大阪", "東京&大阪"),
      ("東京アンド記号大阪", "東京アンド記号大阪"), ("かっこ開き注意かっこ閉じ", "(注意)"), ("本当ですかクエスチョンマーク", "本当ですか？"),
      ("すごいビックリマーク", "すごい！"),
    ])
  func betweenJapanese(_ text: String, _ expected: String) {
    #expect(convert(text) == expected)
  }

  @Test(
    "TXT-05: 表の条件（マイナスは数字の前、パーセントは数字の後、ピリオド・プラスは英数字の間）",
    arguments: [
      ("気温はマイナス5度", "気温は-5度"), ("マイナスの値", "マイナスの値"), ("50パーセント", "50%"),
      ("五十パーセント", "五十パーセント"), ("パーセント", "パーセント"), ("v1 ピリオド 2", "v1.2"),
      ("文の終わりにピリオド", "文の終わりにピリオド"), ("1 プラス 2", "1+2"), ("プラス 2", "プラス 2"),
      ("C プラス プラス", "C++"), ("i プラス プラス します", "i++ します"), ("プラス プラス", "プラス プラス"),
      ("1 ドット 5", "1.5"),
    ])
  func conditions(_ text: String, _ expected: String) {
    #expect(convert(text) == expected)
  }

  @Test(
    "TXT-05, #339: 普通の語にもなる名前が英数字に空白なしで続き、後ろが日本語か文の端なら変えない",
    arguments: [
      "PVCパイプを交換する", "PVCパイプ", "PVCパイプ。", "PVCパイプ を交換する", "3コロン", "4Kシャープのテレビ", "3Dドット絵を描く",
      "Cシャープで書く", "A4カンマ区切り",
    ])
  func keepsNameAttachedToAlphanumericWord(_ text: String) {
    #expect(convert(text) == text)
    #expect(converter.convert(text).protectedTerms.isEmpty)
  }

  @Test(
    "TXT-05, #339: 後ろが ? ! の名前でも文の端と同じに扱い、英数字に続く普通の語は変えない",
    arguments: [
      ("これはPVCパイプはてなマーク", "これはPVCパイプ？"), ("PVCパイプ ビックリマーク", "PVCパイプ ！"),
      ("答えは3コロン ビックリマーク", "答えは3コロン ！"),
    ])
  func keepsNameAttachedToAlphanumericWordBeforeSentenceEnd(_ text: String, _ expected: String) {
    #expect(convert(text) == expected)
  }

  @Test(
    "TXT-05, #339: 英数字に空白なしで続く名前も、後ろが英数字・記号か、記号以外の意味で使わない名前なら変える",
    arguments: [
      ("mainドットswift", "main.swift"), ("Cプラスプラスで書く", "C++で書く"), ("srcスラッシュ", "src/"),
      ("aパイプ パイプ b", "a||b"), ("PVC パイプ grep", "PVC|grep"),
      ("Sourcesスラッシュmainドットswift を開く", "Sources/main.swift を開く"),
      ("OKビックリマーク", "OK!"),
      // 英数字との間に空白があるときは今までどおり変える（STT が空白を入れるかは未確認。docs の規則5）
      ("PVC パイプを交換する", "PVC|を交換する"),
    ])
  func convertsNameAttachedToAlphanumericWord(_ text: String, _ expected: String) {
    #expect(convert(text) == expected)
  }

  @Test(
    "TXT-05, #339: 同じ名前が長く続いても、端の英数字から並び全体へ広げる",
    arguments: [3000])
  func longRunsOfNames(_ count: Int) {
    let dots = String(repeating: "ドット ", count: count)
    let periods = String(repeating: ".", count: count)
    // 右の端の英数字から左へ広げる
    #expect(convert("あ " + dots + "b") == "あ " + periods + "b")
    // 左の端の英数字から右へ広げる
    #expect(convert("a " + dots + "あ") == "a" + periods + " あ")
    // 英数字に接しない並びは変えない（前後とも日本語）
    #expect(convert("あ " + dots + "い") == "あ " + dots + "い")
    // 英数字に挟まれた C プラス プラス … の並び
    let pluses = String(repeating: " プラス", count: count)
    #expect(convert("C" + pluses) == "C" + String(repeating: "+", count: count))
  }

  // MARK: - 空白と全角・半角

  @Test(
    "TXT-05: 英数字・記号との間の空白を除き、日本語と接する側の空白は残す",
    arguments: [
      ("src スラッシュ app", "src/app"), ("user アットマーク example ドット com", "user@example.com"),
      ("ドット ドット スラッシュ src", "../src"), ("main アンダーバー test ドット swift を開く", "main_test.swift を開く"),
      ("東京 スラッシュ 大阪", "東京 / 大阪"), ("1 カンマ 000", "1,000"),
      ("かっこ開き a かっこ閉じ", "(a)"), ("角かっこ開き 0 角かっこ閉じ", "[0]"), ("波かっこ開き 波かっこ閉じ", "{}"),
    ])
  func spaces(_ text: String, _ expected: String) {
    #expect(convert(text) == expected)
  }

  @Test(
    "TXT-05, #339: 英数字の後のカンマ・セミコロンに英字が続くときは、後ろの空白を残す（コロンとターミナルでは残さない）",
    arguments: [
      ("Hello カンマ world", "Hello, world"), ("a カンマ b カンマ c", "a, b, c"),
      ("first セミコロン second", "first; second"),
      ("x1 カンマ y1", "x1, y1"), ("a カンマ 1", "a,1"), ("1 カンマ 000", "1,000"), ("a カンマ カンマ b", "a,,b"),
      ("key コロン value", "key:value"), ("std コロン コロン vector", "std::vector"),
    ])
  func spaceAfterCommaInEnglish(_ text: String, _ expected: String) {
    #expect(convert(text) == expected)
  }

  @Test("TXT-05, #339: 英文の区切りの空白を残したときは、空白で保護する語を切る")
  func protectedTermsSplitAtSpaceAfterComma() {
    let conversion = converter.convert("Hello カンマ world")
    #expect(conversion.text == "Hello, world")
    #expect(conversion.protectedTerms == ["Hello,"])
    let command = SpokenSymbolConverter(options: .init(preservesCommands: true))
    #expect(command.convert("echo a カンマ b").text == "echo a,b")
    #expect(command.convert("echo a カンマ b").protectedTerms == ["a,b"])
  }

  @Test(
    "TXT-05, #339: 英字の後の空白に続く $ は、ターミナル以外でも前の空白を残す",
    arguments: [
      ("echo ドルマーク HOME", "echo $HOME"), ("price ドルマーク 5", "price $5"), ("1 ドルマーク 2", "1$2"),
      ("ドルマーク HOME", "$HOME"),
    ])
  func spaceBeforeDollar(_ text: String, _ expected: String) {
    #expect(convert(text) == expected)
  }

  @Test(
    "TXT-05: ? ! は直前が日本語の文字なら全角、それ以外は半角",
    arguments: [
      ("本当ですか クエスチョンマーク", "本当ですか ？"), ("OK ビックリマーク", "OK!"), ("why クエスチョンマーク", "why?"),
      ("えっビックリマークビックリマーク", "えっ！！"), ("クエスチョンマーク", "?"),
      // 全角にした ! は文の区切りとして働くため、隣の名前を変える根拠にしない
      ("すごいビックリマーク シャープな音", "すごい！ シャープな音"),
      // 半角になる ! は記号として隣を変える
      ("OK ビックリマーク シャープ", "OK!#"),
    ])
  func questionAndExclamation(_ text: String, _ expected: String) {
    #expect(convert(text) == expected)
  }

  @Test(
    "TXT-05: 発話が記号の名前だけなら変える（表の条件は守る）",
    arguments: [
      ("スラッシュ", "/"), ("ドット", "."), ("シャープ", "#"), ("ドット ドット", ".."), ("パーセント", "パーセント"),
      ("プラス", "プラス"),
    ])
  func namesOnly(_ text: String, _ expected: String) {
    #expect(convert(text) == expected)
  }

  @Test("TXT-05, CTX-01: オプション・パスの始まりの記号の前の空白は、-- かコマンド保護のときに残す")
  func optionHyphen() {
    #expect(convert("npm install ハイフン ハイフン save") == "npm install --save")
    // 後ろのハイフンが書き起こされた `-` でも、オプションとみなして前の空白を残す
    #expect(convert("npm install ハイフン -save") == "npm install --save")
    #expect(convert("ls ハイフン la") == "ls-la")
    #expect(convert("090 ハイフン 1234") == "090-1234")
    let command = SpokenSymbolConverter(options: .init(preservesCommands: true))
    #expect(command.convert("ls ハイフン la").text == "ls -la")
    #expect(command.convert("cd src スラッシュ app").text == "cd src/app")
    #expect(command.convert("090 ハイフン 1234").text == "090-1234")
    #expect(command.convert("cd ドット ドット スラッシュ src").text == "cd ../src")
    #expect(command.convert("git add ドット").text == "git add .")
    #expect(command.convert("python main ドット py").text == "python main.py")
    #expect(command.convert("echo ドルマーク HOME").text == "echo $HOME")
    #expect(command.convert("rm アスタリスク ドット txt").text == "rm *.txt")
    #expect(command.convert("cd チルダ スラッシュ work").text == "cd ~/work")
    #expect(convert("cd ドット ドット スラッシュ src") == "cd../src")
  }

  // MARK: - 保護

  @Test("TXT-05, TXT-02: 変えた記号を含む語を保護対象として返す")
  func protectedTerms() {
    let conversion = converter.convert(
      "src スラッシュ app と user アットマーク example ドット com、東京スラッシュ大阪ですかクエスチョンマーク")

    #expect(conversion.text == "src/app と user@example.com、東京/大阪ですか？")
    #expect(conversion.protectedTerms == ["src/app", "user@example.com", "/"])
  }

  @Test("TXT-05, TXT-03: 渡した範囲（置換ルールの結果）と辞書語は変えない")
  func preservesRangesAndDictionaryTerms() throws {
    let text = "a スラッシュ b"
    let range = try #require(text.range(of: "スラッシュ"))
    #expect(converter.convert(text, preserving: [range]).text == text)

    let withTerm = SpokenSymbolConverter(dictionaryTerms: ["ハイフン"])
    #expect(withTerm.convert("a ハイフン b スラッシュ c").text == "a ハイフン b/c")
  }

  @Test("TXT-05, TXT-02: URL・コードの中は変えない")
  func preservesCode() {
    #expect(convert("`a スラッシュ b`") == "`a スラッシュ b`")
    #expect(convert("```\na スラッシュ b\n```") == "```\na スラッシュ b\n```")
  }

  // MARK: - 設定

  @Test("TXT-05: 全体をオフにすると変えない")
  func disabled() {
    let off = SpokenSymbolConverter(settings: SpokenSymbolSettings(isEnabled: false))
    #expect(off.convert("src スラッシュ app").text == "src スラッシュ app")
    #expect(off.convert("src スラッシュ app").protectedTerms.isEmpty)
  }

  @Test("TXT-05: 変えなかった英字の名前の後の ! は半角になり、隣を変える根拠になる")
  func unconvertedASCIINameBeforeExclamation() {
    let builtIn = SpokenSymbolTable.builtIn
    let table = SpokenSymbolTable(
      version: builtIn.version,
      entries: builtIn.entries + [
        SpokenSymbolTable.Entry(
          symbol: .hyphen, name: "dash", output: "-", convertsBetweenJapanese: false)
      ],
      keptPhrases: builtIn.keptPhrases)
    let converter = SpokenSymbolConverter(
      settings: SpokenSymbolSettings(disabledSymbols: [.hyphen]), table: table)
    #expect(converter.convert("OK dash ビックリマーク シャープ").text == "OK dash!#")
    // 変えなかった日本語の名前の後では全角のまま、隣を変える根拠にしない
    #expect(
      converter.convert("すごいハイフン ビックリマーク シャープな音").text
        == "すごいハイフン ！ シャープな音")
  }

  @Test("TXT-05, #289: 保存した記号の名前から設定を作り、表から消えた記号など知らない名前は無視する")
  func settingsFromStoredNames() {
    let settings = SpokenSymbolSettings(
      isEnabled: true, disabledSymbolNames: ["slash", "removedSymbol", "hyphen"])
    #expect(settings.disabledSymbols == [.slash, .hyphen])
    #expect(!settings.converts(.slash))
    #expect(settings.converts(.dot))
    #expect(!SpokenSymbolSettings(isEnabled: false, disabledSymbolNames: []).converts(.dot))
  }

  @Test("TXT-05, #289: 記号の rawValue は保存値の形式のため変えない（変えるとオフにした記号が黙ってオンに戻る）")
  func symbolRawValuesAreStable() {
    #expect(
      SpokenSymbol.allCases.map(\.rawValue) == [
        "slash", "backslash", "hyphen", "underscore", "dot", "comma", "colon", "semicolon", "at",
        "hash", "percent", "ampersand", "equals", "plus", "asterisk", "tilde", "caret", "pipe",
        "dollar", "question", "exclamation", "backquote", "singleQuote", "doubleQuote",
        "angleBrackets", "parentheses", "squareBrackets", "curlyBrackets",
      ])
  }

  @Test("TXT-05, #289: 設定画面の一覧は、表に行がない記号を並べない")
  func symbolSummariesSkipMissingSymbols() {
    let table = SpokenSymbolTable(
      version: 1,
      entries: [
        SpokenSymbolTable.Entry(
          symbol: .slash, name: "スラッシュ", output: "/", convertsBetweenJapanese: true)
      ])
    #expect(table.symbolSummaries.map(\.symbol) == [.slash])
  }

  @Test("TXT-05, #289: 設定画面の一覧は、表に載っている記号をすべて、記号と話し方の組で並べる")
  func symbolSummaries() throws {
    let summaries = SpokenSymbolTable.builtIn.symbolSummaries
    #expect(summaries.map(\.symbol) == SpokenSymbol.allCases)
    let slash = try #require(summaries.first { $0.symbol == .slash })
    #expect(slash.outputs == ["/"])
    #expect(slash.names.contains("スラッシュ"))
    let angle = try #require(summaries.first { $0.symbol == .angleBrackets })
    #expect(angle.outputs == ["<", ">"])
    for summary in summaries {
      #expect(Set(summary.names).count == summary.names.count)
    }
  }

  @Test("TXT-05: オフにした記号だけを変えない", arguments: SpokenSymbol.allCases)
  func disabledSymbol(_ symbol: SpokenSymbol) {
    let settings = SpokenSymbolSettings(disabledSymbols: [symbol])
    let converter = SpokenSymbolConverter(settings: settings)
    for entry in SpokenSymbolTable.builtIn.entries {
      let converted = converter.convert("1 \(entry.name) 2").text
      if entry.symbol == symbol {
        #expect(converted == "1 \(entry.name) 2")
      } else {
        #expect(converted == "1\(entry.output)2")
      }
    }
  }

  @Test("TXT-05: 既定の設定はすべてオン")
  func defaultSettings() {
    let settings = SpokenSymbolSettings()
    #expect(settings.isEnabled)
    #expect(SpokenSymbol.allCases.allSatisfy(settings.converts))
  }

  @Test("発話本文を文字列表現とリフレクションに出さない")
  func doesNotExposeText() {
    let conversion = converter.convert("秘密 スラッシュ secret")
    #expect(!String(describing: conversion).contains("secret"))
    #expect(!String(reflecting: conversion).contains("secret"))
  }
}
