/// 製品名と同じ読みの語の、普通の使い方（TXT-06）。直前・直後がこれに当たるときは、ほかの手がかりがあっても変えない。
///
/// 1文字だけの短い手がかりは、製品名の普通の文（クロードで画像を作る）にも当たるため避け、助詞まで含めて書く。
/// 音声認識は語の間に空白を入れたり、動詞をひらがなで返したりする。空白の有無は判定で吸収し、ひらがなの形は表に並べる。
enum ProductNameUsage {
  private struct Usage {
    var before: [String] = []
    var after: [String] = []
  }

  /// どの名前でも変えない形。中黒でつながる語と、会社名の一部
  private static let common = Usage(
    before: ["・", "･", "東京", "日本", "株式会社", "合同会社", "有限会社"],
    after: ["・", "･", "株式会社", "合同会社", "有限会社", "ジャパン"])

  private static let usages: [String: Usage] = [
    "Claude": Usage(
      after: ["さん", "氏", "の絵", " コード", " オーパス", " ソネット", " ハイク"]),
    "Cursor": Usage(
      before: ["マウスの", "マウス", "エディタの", "エディターの", "入力欄の", "画面の"],
      after: [
        "を動", "を移", "を合", "を置", "を当", "を乗", "を外", "を戻", "を右", "を左", "を上", "を下", "を表示", "を消",
        "が動", "が移", "が合", "が当", "が乗", "が消", "が見", "が飛", "が出", "がず", "が点", "で選", "で指", "で囲", "で動",
        "をうご", "をあわせ", "をもど", "がうご", "がきえ", "がみえ", "がとぶ", "がとん", "に合", "の位置", "の形", "の色", "の表示",
        "の動", "の移動", "の前", "の後", "の点滅", "移動", "位置", "キー",
      ]),
    "Dropbox": Usage(before: ["宅配の", "宅配"]),
    "Gemini": Usage(after: ["座"]),
    "Linear": Usage(after: ["新幹線", "中央", "鉄道", "の駅", "の開業", "補間", "な動", "な関", "な変"]),
    "Python": Usage(after: ["柄", "革", "の柄", "の革"]),
    "Railway": Usage(after: ["の駅", "の電車", "に乗っ", "に乗る", "にのっ", "にのる"]),
    "React": Usage(after: ["する", "した", "して", "しな", "しま", "され"]),
    "Ruby": Usage(after: ["の指輪", "の宝石", "の色", "のネックレス", "婚", "色"]),
    "Rust": Usage(before: ["の"], after: ["の"]),
    "Slack": Usage(
      before: ["スケジュールに", "日程に", "工程に", "計画に", "納期に", "作業に"],
      after: ["を持た", "を持つ", "を持っ", "を設け", "をもた", "をもつ", "をもっ", "をもうけ", "変数"]),
    "Stripe": Usage(
      before: ["縦の", "横の", "背景の"],
      after: ["柄", "模様", "状", "の柄", "の模様", "の背景", "のシャツ", "のネクタイ", "のスーツ", "の生地", "の線", "で塗", "で描"]),
    "Swift": Usage(after: ["に乗っ", "に乗る", "にのっ", "にのる", "を運転", "の車", "の新車", " ユーアイ", " UI"]),
    "Zoom": Usage(
      before: ["画面の", "カメラの", "写真の", "画像の", "地図の"],
      after: [
        // 「しか」「さえ」「すら」は製品名にも続くため、活用の形まで書く
        "した", "して", "しな", "しま", "しよ", "しつ", "しす", "しそ", "しに", "しや", "しづ", "しき", "しろ", "しは", "し、",
        "し始", "し続", "し過", "し直", "する", "すれ", "すん", "され", "させ", "せず", "せよ", "倍率", "機能", "レンズ", "の倍率",
        "が効", "がきか", "で撮", "でとる", "でとっ", "で拡大", "で見",
        "で表示", "で写", "を解除",
        "を戻",
      ]),
  ]

  /// 名前の並び（`first`…`last`）の前後の文から、普通の使い方とみなせるか
  static func isOrdinary(
    first: String, last: String, before: Substring, after: Substring
  ) -> Bool {
    let before = [String(before), withoutSpaces(before.suffix(window))]
    let after = [String(after), withoutSpaces(after.prefix(window))]
    return [common, usages[first]].compactMap { $0?.before }.joined()
      .contains { cue in before.contains { $0.hasSuffix(cue) } }
      || [common, usages[last]].compactMap { $0?.after }.joined()
        .contains { cue in after.contains { $0.hasPrefix(cue) } }
  }

  /// 前後の語を見る文字数。表のどの語よりも長くする
  private static let window = 16

  private static func withoutSpaces(_ text: Substring) -> String {
    String(text.filter { $0 != " " && $0 != "\u{3000}" })
  }
}
