/// 製品名と同じ読みの語の、普通の使い方（TXT-06）。直前・直後がこれに当たるときは、ほかの手がかりがあっても変えない。
///
/// 1文字だけの短い手がかりは、製品名の普通の文（スラックで日程を決める）にも当たるため避け、助詞まで含めて書く。
/// 音声認識は語の間に空白を入れたり、動詞をひらがなで返したりする。空白の有無は判定で吸収し、ひらがなの形は表に並べる。
enum ProductNameUsage {
  private struct Usage {
    var before: [String] = []
    var after: [String] = []
  }

  /// どの名前でも変えない形。中黒でつながる語と、会社名の一部
  private static let common = Usage(
    before: ["・", "･", "東京", "日本", "株式会社", "合同会社"],
    after: ["・", "･", "株式会社", "合同会社", "ジャパン"])

  private static let usages: [String: Usage] = [
    "Dropbox": Usage(before: ["宅配の", "宅配"]),
    "React": Usage(after: ["する", "した", "して", "しな", "しま", "され"]),
    "Slack": Usage(
      before: ["スケジュールに", "日程に", "工程に", "計画に", "納期に", "作業に"],
      after: ["を持た", "を持つ", "を持っ", "を設け", "をもた", "をもつ", "をもっ", "をもうけ", "変数"]),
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
