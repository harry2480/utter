import Testing

@testable import UtterText

struct SpokenLetterConverterTests {
  private let converter = SpokenLetterConverter()

  /// 英字の変換だけ
  private func letters(_ text: String) -> String {
    converter.convert(text).text
  }

  /// 英字の変換の後に記号の変換（整形の入力の準備と同じ順番）
  private func convert(_ text: String, settings: SpokenSymbolSettings = SpokenSymbolSettings())
    -> String
  {
    let letters = SpokenLetterConverter(settings: settings).convert(text)
    return SpokenSymbolConverter(settings: settings)
      .convert(letters.text, preserving: letters.preservedRanges).text
  }

  // MARK: - 表

  @Test("TXT-05: 表は A〜Z のすべてに読みを持ち、読みは重ならない")
  func tableCoversAlphabet() {
    let letters = Set(SpokenLetterTable.readings.keys)
    #expect(letters == Set("ABCDEFGHIJKLMNOPQRSTUVWXYZ"))
    let readings = SpokenLetterTable.readings.values.flatMap { $0 }
    #expect(Set(readings).count == readings.count)
  }

  @Test(
    "TXT-05: 長い読みから順に試して、かたまり全体を分解する",
    arguments: [
      ("エイチティーエムエル", "HTML"),
      ("エイエイチ", "AH"),
      ("ダブリューダブリュ", "WW"),
      ("エッチエー", "HA"),
    ])
  func decomposesWithBacktracking(_ reading: String, _ expected: String) {
    #expect(SpokenLetterTable.letters(in: Array(reading)[...]).map { String($0) } == expected)
  }

  // MARK: - 段階1（ドットの直後）

  @Test(
    "TXT-05: 「ドット」の直後に読みが2文字以上続くと小文字の拡張子になる",
    arguments: [
      ("ドットジーエス", ".gs"),
      ("ドットエイチティーエムエル", ".html"),
      ("ファイルはドットジェイエスです", "ファイルは.jsです"),
      ("main ドットピーワイ", "main.py"),
      ("ドット ジーエス", ".gs"),
      ("main どっとジーエス", "main.gs"),
      ("file2 ドットシー", "file2.c"),
      ("index ドットエイチティーエムエル を開く", "index.html を開く"),
      ("エーダブリューエスドットジェイエス", "AWS.js"),
    ])
  func convertsExtension(_ text: String, _ expected: String) {
    #expect(convert(text) == expected)
  }

  @Test(
    "TXT-05: 「ドット」の直後の1文字は、直前が英数字のときだけ変える",
    arguments: [
      ("main ドットシー", "main.c"),
      ("util ドットエイチ", "util.h"),
      ("mainドットシー", "main.c"),
      ("ドットシー", "ドットシー"),
      ("これはドットシーです", "これはドットシーです"),
    ])
  func convertsSingleLetterAfterAlphanumeric(_ text: String, _ expected: String) {
    #expect(convert(text) == expected)
  }

  // MARK: - 段階2（単独の略語）

  @Test(
    "TXT-05: カタカナのかたまり全体が読み3文字以上に分解できるときだけ大文字にする",
    arguments: [
      ("エーダブリューエス", "AWS"),
      ("エーダブリューエスにデプロイする", "AWSにデプロイする"),
      ("ユーエスビーを挿す", "USBを挿す"),
      ("エイチティーエムエルとシーエスエス", "HTMLとCSS"),
      ("ディーブイディー", "DVD"),
      ("エスエヌエスで共有", "SNSで共有"),
    ])
  func convertsAcronym(_ text: String, _ expected: String) {
    #expect(convert(text) == expected)
  }

  @Test(
    "TXT-05: 普通のカタカナ語・2文字だけの並び・繰り返し・「ドット」を使う日本語の文は変えない",
    arguments: [
      // 一部だけが読みに分解できる語
      "エースで4番", "シーズを探す", "ビールを飲む", "テストを書く", "エアーを入れる", "アイスを食べる", "ケースに入れる",
      "データを送る", "エイトビート", "ケーキを焼く", "オーケストラ", "ジーパンをはく", "エムサイズ", "ティーシャツ",
      // 2文字だけの並び
      "エーアイを使う", "ピーシーを買う", "オーケーです", "アイティー企業", "シーディーを借りる",
      // 同じ並びの繰り返し・語のまま残す語
      "ピーピーピーと鳴る", "オーケーオーケー", "エイエイオー",
      // 「ドット」を使う日本語の文
      "ドット絵を描く", "ドットの大きさ", "1ドットずれる", "ドットコムの時代", "ドットアイコン", "ドット柄のシャツ", "水玉ドットがかわいい",
      "ファイルドットジーエス", "ファイルドット ジーエス",
      // 直前が英数字でない「どっと」は副詞とみなす
      "アクセスがどっとエスエヌエスから来た", "人がどっとエーティーエムに並ぶ", "どっとジーエス",
      // 数だけの並びの後の「ドット」は画素の数とみなす
      "16ドット エムエス ゴシック", "16ドットエムエス",
      // 中黒などカタカナのブロックの文字の後の「ドット」は語の一部とみなす
      "・ドットジーエス", "・ドット エーダブリューエス",
      // 読みに分解できない部分が残るかたまり
      "エーダブリューエスコンソール", "ドットジーエスファイル",
      // 中黒で区切った読みはかたまりとみなさない
      "エー・ビー・シー",
    ])
  func keepsOrdinaryWords(_ text: String) {
    #expect(convert(text) == text)
  }

  // MARK: - 変えない範囲・設定

  @Test("TXT-05: 辞書語・コードは変えない")
  func keepsProtectedSpans() {
    let withTerm = SpokenLetterConverter(dictionaryTerms: ["エーダブリューエス"])
    #expect(withTerm.convert("エーダブリューエスを使う").text == "エーダブリューエスを使う")
    #expect(letters("`エーダブリューエス` を使う") == "`エーダブリューエス` を使う")
    #expect(letters("```\nエーダブリューエス\n```") == "```\nエーダブリューエス\n```")
  }

  @Test("TXT-05: 呼び出し側が渡した範囲は変えず、変換後の本文の範囲に直して返す")
  func keepsAndShiftsPreservedRanges() throws {
    let text = "エーダブリューエスとエヌティーティー"
    let range = try #require(text.range(of: "エヌティーティー"))
    let result = converter.convert(text, preserving: [range])

    #expect(result.text == "AWSとエヌティーティー")
    let shifted = try #require(result.preservedRanges.first)
    #expect(result.text[shifted] == "エヌティーティー")
  }

  @Test("TXT-05: 「ドット」が変えない範囲なら、その直後を拡張子とみなさない")
  func protectedDotIsNotExtension() throws {
    let text = "ドットジーエス"
    let range = try #require(text.range(of: "ドット"))
    #expect(converter.convert(text, preserving: [range]).text == text)
  }

  @Test("TXT-05: 記号の変換の全体をオフにすると英字も変えない。ドットだけオフなら拡張子は変えず、略語は変える")
  func followsSymbolSettings() {
    let off = SpokenSymbolSettings(isEnabled: false)
    #expect(convert("エーダブリューエス ドットジーエス", settings: off) == "エーダブリューエス ドットジーエス")

    let dotOff = SpokenSymbolSettings(disabledSymbols: [.dot])
    #expect(convert("エーダブリューエス ドットジーエス", settings: dotOff) == "AWS ドットジーエス")
    // 拡張子の起点にしない「どっと」の後は、ドットだけオフでも略語として変えない
    #expect(convert("人がどっとエーティーエムに並ぶ", settings: dotOff) == "人がどっとエーティーエムに並ぶ")
  }

  @Test("TXT-05: 空の保護範囲は捨て、変換後の本文の外を指す範囲を返さない")
  func dropsEmptyPreservedRanges() {
    let text = "エーダブリューエス"
    let empty = text.index(text.startIndex, offsetBy: 8)..<text.index(text.startIndex, offsetBy: 8)
    let result = converter.convert(text, preserving: [empty])
    #expect(result.text == "AWS")
    #expect(result.preservedRanges.isEmpty)
  }

  // MARK: - 保護対象・文字列表現

  @Test("TXT-05, TXT-02: 変えた英字を含む語を保護する語にする")
  func protectedTerms() {
    #expect(converter.convert("エーダブリューエスとユーエスビー").protectedTerms == ["AWS", "USB"])
    #expect(converter.convert("main ドットシー").protectedTerms == ["c"])
    #expect(converter.convert("テストです").protectedTerms.isEmpty)
  }

  @Test("TXT-05: 文字列表現に本文を出さない")
  func descriptionHidesText() {
    let result = converter.convert("エーダブリューエス")
    #expect(!String(describing: result).contains("AWS"))
    #expect(!String(reflecting: result).contains("AWS"))
  }

  @Test("TXT-05: 2文字の略語のうち、ほかの意味で使わない語（ユーアイ）は英字にする")
  func convertsShortWords() {
    #expect(converter.convert("入力中のユーアイは消す").text == "入力中のUIは消す")
  }

  @Test(
    "TXT-05: ユーアイが人名・会社名や、空白で切れた製品名の一部なら変えない",
    arguments: [
      "ユーアイさんに連絡", "ユーアイ株式会社", "ユーアイ合同会社に連絡", "ユーアイ有限会社に連絡", "合同会社ユーアイに連絡",
      "スイフト ユーアイで画面を作る", "スイフト  ユーアイで画面を作る", "スイフト　ユーアイで画面を作る",
    ])
  func keepsShortWordsInNames(_ text: String) {
    #expect(converter.convert(text).text == text)
  }
}
