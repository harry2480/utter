import Testing

@testable import UtterText

struct FillerRemoverTests {
  private let remover = FillerRemover()
  private let formatter = BasicFormatter()

  // MARK: 紛れのないフィラー

  @Test(
    "TXT-02: 紛れのないフィラーは文頭・句読点の後で除く",
    arguments: [
      ("えーと明日は休みです", "明日は休みです"),
      ("えー、明日は休みです", "明日は休みです"),
      ("あーっと、資料を送ります", "資料を送ります"),
      ("う〜ん、どうしよう", "どうしよう"),
      ("んーと、三時です", "三時です"),
      ("あーーー疲れた。えーっと帰ります", "疲れた。帰ります"),
    ])
  func removesUnambiguousFillersAtBoundary(_ input: String, _ expected: String) {
    #expect(remover.removingFillers(from: input) == expected)
  }

  @Test(
    "TXT-02: 紛れのないフィラーは句読点・空白がなくても文の途中で除く",
    arguments: [
      ("これはえーとテストです", "これはテストです"),
      ("明日うーん雨かもしれない", "明日雨かもしれない"),
      ("会議はえっと三時からです", "会議は三時からです"),
      ("資料をんーと送ります", "資料を送ります"),
      ("今日はえー晴れです", "今日は晴れです"),
      ("明日はえーと、休みます", "明日は休みます"),
      ("予定はあーっと来週です", "予定は来週です"),
      ("それがあー違うんです", "それが違うんです"),
      ("次の sprint はえーと二週間です", "次の sprint は二週間です"),
    ])
  func removesUnambiguousFillersMidSentence(_ input: String, _ expected: String) {
    #expect(remover.removingFillers(from: input) == expected)
  }

  @Test(
    "TXT-02: 連続するフィラーはまとめて除く",
    arguments: [
      ("えーとあのー明日は休みです", "明日は休みです"),
      ("えーえーと資料です", "資料です"),
      ("これはえーとうーんテストです", "これはテストです"),
      ("あの、えーと、その、明日です", "明日です"),
    ])
  func removesConsecutiveFillers(_ input: String, _ expected: String) {
    #expect(remover.removingFillers(from: input) == expected)
  }

  @Test(
    "TXT-02: 感嘆・引用・別の語の一部に読める形は残す",
    arguments: [
      "えー！本当？",
      "「えー」と言った",
      "「えーと、明日」と書いた",
      "えーっ本当に",
      "えーｯ本当に",
      "へえーそうなんだ",
      "まあーいいか",
      "ふうーんそうなの",
      "うんーわかった",
      "あーいう人が好き",
      "あーあ失敗した",
      "ねーえーどうするの",
      "はあー疲れた",
      "了解。はあー疲れた",
      "ぱあーっと遊ぼう",
      "いいなあー",
      "えーん泣く",
      "えー…そうかな",
      "えー‥",
      "あーあ♪",
    ])
  func keepsInterjectionsAndQuotes(_ input: String) {
    #expect(remover.removingFillers(from: input) == input)
  }

  @Test(
    "TXT-02: 文の途中で語の一部に読める形は残す（直前が助詞・仮名以外でない、短い形の直後がひらがな）",
    arguments: ["いえーい", "こえーよ", "それはこえー話", "うえーん", "それほんーとに", "ゆーえー"])
  func keepsWordPartsMidSentence(_ input: String) {
    #expect(remover.removingFillers(from: input) == input)
    #expect(formatter.natural(input) == input + "。")
  }

  @Test(
    "TXT-02: 括弧・引用符の中のフィラーは引用とみなして残す",
    arguments: [
      "“えー”と言った", "‘えーと’と書く", "〈えーと〉", "《えー》", "［えー］", "[えーと]", "｛えー｝",
      "{えー}", "〔えー〕", "echo 'えー'", "\"えーと\"と言った", "'えー と",
    ])
  func keepsQuotedFillers(_ input: String) {
    #expect(remover.removingFillers(from: input) == input)
  }

  @Test(
    "TXT-02: 長音・波線の種類と連続の違いは同じとみなす",
    arguments: [
      ("えーーと明日です", "明日です"),
      ("う～ん、どうかな", "どうかな"),
      ("えｰと明日です", "明日です"),
      ("え〜と明日です", "明日です"),
      ("うーーーん難しい", "難しい"),
      ("あの〜、すみません", "すみません"),
      ("これはえ~とテストです", "これはテストです"),
    ])
  func normalizesProlongationMarks(_ input: String, _ expected: String) {
    #expect(remover.removingFillers(from: input) == expected)
  }

  @Test("TXT-02: 数千字の入力でも落ちない（先読みは再帰しない）")
  func longInput() {
    let spaced = String(repeating: "あの ", count: 3000)
    let commas = String(repeating: "あの、", count: 3000)

    #expect(remover.removingFillers(from: spaced) == spaced)
    #expect(remover.removingFillers(from: commas).isEmpty)
    // Natural は先に日本語の間の空白を詰めるため、文の途中の「あの」は残る
    #expect(formatter.natural(spaced + "えーと明日") == String(repeating: "あの", count: 3000) + "明日。")
  }

  // MARK: 普通の語にもなるもの

  @Test(
    "TXT-02: 普通の語にもなるものは、直後が読点か別のフィラーのときだけ除く",
    arguments: [
      ("あの、明日の件です", "明日の件です"),
      ("その、資料を送ります", "資料を送ります"),
      ("まあ、いいでしょう", "いいでしょう"),
      ("なんか、変な音がする", "変な音がする"),
      ("っていうか、明日休みです", "明日休みです"),
      ("ええと、確認します", "確認します"),
      ("あのう、すみません", "すみません"),
      ("そのう、えーと、遅れます", "遅れます"),
      ("あのえーと明日です", "明日です"),
      ("明日は、あの、雨です", "明日は、雨です"),
      ("えーとあの、明日です", "明日です"),
      // 長い候補（あのう）が続かなければ、同じ位置の短い候補（あの）で続きをたどる
      ("まあ あのうーん難しい", "難しい"),
    ])
  func removesContextualFillers(_ input: String, _ expected: String) {
    #expect(remover.removingFillers(from: input) == expected)
  }

  @Test(
    "TXT-02: 後ろに語が続く普通の語は残す",
    arguments: [
      "あの人に聞きます",
      "その件は了解です",
      "まあまあの出来です",
      "なんか変だね",
      "っていうかさ明日休み",
      "ええとても良いです",
      "そのうち行きます",
      "これはあのえーとテストです",
      "あのその件ですが",
      "これっていうか、あれ",
      "それでまあいいか",
    ])
  func keepsContextualWordsFollowedByWords(_ input: String) {
    let expected = input.replacingOccurrences(of: "えーと", with: "")
    #expect(remover.removingFillers(from: input) == expected)
  }

  @Test(
    "TXT-02: 紛れのないフィラーだけのモードでは、普通の語にもなるものは位置によらず残す",
    arguments: [
      ("あの、明日の件です", "あの、明日の件です"),
      ("まあ、えーと、いいでしょう", "まあ、いいでしょう"),
      ("これはえーとテストです", "これはテストです"),
    ])
  func unambiguousOnlyScope(_ input: String, _ expected: String) {
    let remover = FillerRemover(scope: .unambiguousOnly)

    #expect(remover.removingFillers(from: input) == expected)
  }

  @Test(
    "TXT-02, #291: 言いよどみだけのモードでは、感嘆・方言にもなる短い形と普通の語にもなるものを残す",
    arguments: [
      ("えー、マジで？", "えー、マジで？"),
      ("あー、なるほど。", "あー、なるほど。"),
      ("それはえーやん", "それはえーやん"),
      ("んー、どうだろう", "んー、どうだろう"),
      ("まあ、えーと、いいでしょう", "まあ、いいでしょう"),
      ("えーっと、うーん、明日", "明日"),
      ("そのー件は中止です", "そのー件は中止です"),
      ("あのー、えっと、明日", "あのー、明日"),
      ("これはえっとテストです", "これはテストです"),
    ])
  func hesitationsOnlyScope(_ input: String, _ expected: String) {
    let remover = FillerRemover(scope: .hesitationsOnly)

    #expect(remover.removingFillers(from: input) == expected)
  }

  // MARK: 英語のフィラー

  @Test(
    "TXT-02: 英語のフィラーは独立した語のときだけ除き、除かない設定も選べる",
    arguments: [
      ("Um, I think so", "I think so", "Um, I think so"),
      ("I uh think so", "I think so", "I uh think so"),
      ("umbrella is here", "umbrella is here", "umbrella is here"),
      ("UH students", "UH students", "UH students"),
      ("uh huh, I see", "uh huh, I see", "uh huh, I see"),
      ("Uh  huh", "Uh  huh", "Uh  huh"),
    ])
  func latinFillers(_ input: String, _ removed: String, _ kept: String) {
    #expect(remover.removingFillers(from: input) == removed)
    #expect(FillerRemover(includesLatin: false).removingFillers(from: input) == kept)
  }

  // MARK: 保護対象

  @Test(
    "TXT-02: 保護対象（数字・URL・コード・辞書語）の中のフィラーは変えない",
    arguments: [
      ("えーと `えーと a` を実行", "`えーと a` を実行"),
      ("あの、https://example.com/ano を開く", "https://example.com/ano を開く"),
      ("えーとあのー株式会社です", "えーとあのー株式会社です"),
      ("あの、10人です", "10人です"),
    ])
  func preservesProtectedSpans(_ input: String, _ expected: String) {
    let remover = FillerRemover(dictionaryTerms: ["えーとあのー株式会社"])

    #expect(remover.removingFillers(from: input) == expected)
  }

  @Test("TXT-02: 目印と同じ私用領域の文字を含む入力は変えない")
  func returnsInputWhenMaskFails() {
    let input = "えー\u{F0000}明日"

    #expect(remover.removingFillers(from: input) == input)
  }

  @Test("TXT-02: フィラーを除いて行末・文末の前に残った空白は除き、改行は残す")
  func trimsSpaceLeftBeforeLineEnd() {
    #expect(remover.removingFillers(from: "Swift えーと\n明日") == "Swift\n明日")
    #expect(remover.removingFillers(from: "Swift えーと") == "Swift")
  }

  // MARK: BasicFormatter からの利用

  @Test(
    "TXT-02: Natural では除いた後の空白・読点の連続を整える",
    arguments: [
      ("えーと、、あの、明日は休みです", "明日は休みです。"),
      ("明日は、えーと、、休みです", "明日は、休みです。"),
      ("これはえーとテストです", "これはテストです。"),
      ("まあまあの出来です", "まあまあの出来です。"),
      ("Swift えーと と Kotlin", "Swift と Kotlin"),
    ])
  func naturalFormatting(_ input: String, _ expected: String) {
    #expect(formatter.natural(input) == expected)
  }

  @Test(
    "TXT-02: Natural では、詰めた空白の後の紛れのないフィラーも除く（#338）",
    arguments: [
      ("確認して えーと 送ります", "確認して送ります。"),
      ("確認して　えーと　送ります", "確認して送ります。"),
      ("確認して\tえっと  送ります", "確認して送ります。"),
      ("資料を して うーん 送ります", "資料をして送ります。"),
      // 空白で割れたフィラーは、詰めてから照合する
      ("えー と、資料を送ります", "資料を送ります。"),
    ])
  func removesFillerAfterCollapsedSpace(_ input: String, _ expected: String) {
    #expect(formatter.natural(input) == expected)
  }

  @Test(
    "TXT-02: 詰めた空白の後でも、残す条件（括弧・引用・感嘆・えーん・あーいう）は詰めた後の隣の文字で判定する（#338）",
    arguments: [
      ("「 えーと 」", "「えーと」"),
      ("（ えーと ）", "（えーと）"),
      ("すごい えー ！", "すごいえー！"),
      ("そうなの えー 。", "そうなのえー。"),
      ("それ あー いう感じ", "それあーいう感じ。"),
      ("これ えー ん", "これえーん。"),
    ])
  func keepsFillerLikeWordsAfterCollapsedSpace(_ input: String, _ expected: String) {
    #expect(formatter.natural(input) == expected)
  }

  @Test(
    "TXT-02: 普通の語にもなるものは、詰めた空白の後を境界とみなさない（誤除去を増やさない, #338）",
    arguments: [
      ("冷蔵庫に なんか、ある？", "冷蔵庫になんか、ある？"),
      ("これは その、赤い車です", "これはその、赤い車です。"),
      ("まあ まあ、いいんじゃない", "まあまあ、いいんじゃない。"),
    ])
  func contextualFillersIgnoreCollapsedSpace(_ input: String, _ expected: String) {
    #expect(formatter.natural(input) == expected)
  }

  @Test("TXT-02: 詰めた空白の位置は、行をまたいでも結果の文字の添字で返す（#338）")
  func collapsedSpacePositions() {
    let normalized = BasicFormatter.normalizingSpacesKeepingBoundaries("あ い\n う え ")
    #expect(normalized.text == "あい\nうえ")
    // 「い」（1）と「え」（4）の前。行頭・行末の空白は数えない
    #expect(normalized.collapsedSpaces == [1, 4])
    #expect(BasicFormatter.normalizingSpacesKeepingBoundaries("a b").collapsedSpaces.isEmpty)
  }

  @Test(
    "TXT-02: 結合文字が前の文字と結合しても、詰めた空白の位置は詰めた後の文字の添字で返す（#338）",
    arguments: [
      // 消した空白の後の濁点が「か」と結合する。その境界は残らず、「い」の前だけが境界になる
      ("か\t\u{3099} いえーい", "がいえーい。"),
      // 濁点付きの「か」の後の空白を詰める。「えーと」の前を境界として除く
      ("か\u{3099} えーと明日", "が明日。"),
    ])
  func collapsedSpacesFollowCombiningCharacters(_ input: String, _ expected: String) {
    #expect(formatter.natural(input) == expected)
  }

  @Test("TXT-02: 消した空白の後の結合文字が前の文字と結合したら、その位置は境界として返さない（#338）")
  func collapsedSpaceInsideMergedCharacter() {
    let normalized = BasicFormatter.normalizingSpacesKeepingBoundaries("か\t\u{3099} いえ")
    #expect(normalized.text == "がいえ")
    #expect(normalized.collapsedSpaces == [1])
  }

  @Test("CTX-01: コマンド保護では紛れのない日本語のフィラーを文頭・空白・句読点の後でだけ除き、英語のフィラーと空白は変えない")
  func preservesCommands() {
    let formatter = BasicFormatter(options: .init(addsSentenceEnd: false, preservesCommands: true))

    #expect(formatter.natural("えーと git  log um") == "git  log um")
    #expect(formatter.natural("ls えー -la") == "ls -la")
    // 普通の語にもなるもの・文の途中のフィラーは除かず、改行の前の空白も変えない
    #expect(formatter.natural("あの、 ls  -la") == "あの、 ls  -la")
    #expect(formatter.natural("echo これはえーとテスト") == "echo これはえーとテスト")
    #expect(formatter.natural("ls えー\npwd") == "ls \npwd")
  }
}
