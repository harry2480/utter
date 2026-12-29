import Foundation

/// 普通の語にもなる名前（`AmbiguousProductName`）を、同じ発話の中の語から製品名とみなせるか（TXT-06）。
///
/// 次のどれかに当たるときだけ製品名とみなす。
/// 1. その名前の手がかりの語がある（ストライプと「決済」）
/// 2. 「と」「や」などで、確かな製品名と並んでいる（カーソルとクロードコード）か、3つ以上の名前が並んでいる
/// 3. ほかの製品名と開発の話題の語が、合わせて2種類以上ある
///
/// 画面の部品などの普通の意味が開発の話でも出る名前（ズーム・ストライプ・カーソル・ラスト）は、3 に加えて
/// ほかの確かな製品名があり、道具としての言い方（カーソル「で」書く）が続くときに限る。ラストは 2 でも言い方を見る。
/// 認識の時点で英字になっている製品名は、確かな製品名として数える。
struct ProductNameContext {
  /// 発話に出てくる製品名
  private struct Mention {
    let range: Range<String.Index>
    let names: Set<String>
    /// `names` のうち、普通の語にはならない名前
    let certainNames: Set<String>

    var isCertain: Bool { names == certainNames }
  }

  private static let minimumContext = 2
  private static let minimumListed = 3
  /// 並べていると確かに分かる区切り
  private static let conjunctions: Set<String> = ["と", "や", "か", "も", "とか"]
  /// 3つ以上続くときだけ、並べているとみなす区切り
  private static let looseSeparators: Set<String> = ["", "、", ",", "，"]

  private let text: String
  /// 出現順
  private let mentions: [Mention]
  private let topics: Set<String>

  init(text: String, runs: [ProductNameRun]) {
    self.text = text
    // 普通の語にもなる名前がなければ、文脈は使わない
    guard runs.contains(where: \.isAmbiguous) else {
      mentions = []
      topics = []
      return
    }
    let spoken = runs.map {
      Mention(
        range: $0.range, names: Set($0.names.map(\.baseName)),
        certainNames: Set($0.names.filter { !$0.isAmbiguous }.map(\.baseName)))
    }
    mentions = (spoken + Self.writtenMentions(in: text)).sorted {
      $0.range.lowerBound < $1.range.lowerBound
    }
    topics = AmbiguousProductName.topicWords.intersection(
      text.katakanaRuns.map { String(text[$0]) }
    )
    .union(AmbiguousProductName.topicPhrases.filter(text.contains))
  }

  /// かたまりを正式な表記にしてよいか
  func supports(_ run: ProductNameRun) -> Bool {
    guard run.isAmbiguous else { return true }
    // 認識が語の間に入れる空白は無視して比べる
    let following = String(text[run.range.upperBound...].filter { !$0.isWhitespace })
    let isListed = isListed(run)
    return run.names.allSatisfy { entry in
      guard entry.isAmbiguous,
        let definition = AmbiguousProductName.builtIn.first(where: { $0.name == entry.name })
      else { return true }
      if definition.cues.contains(where: text.contains) { return true }
      let isUsed = definition.usage.contains(where: following.hasPrefix)
      if isListed, isUsed || !definition.needsUsageInList { return true }

      // 同じかたまりにある別の名前（ルビーリアクトの React）も数える
      let others = mentions.reduce(into: Set<String>()) { $0.formUnion($1.names) }
        .subtracting([entry.name])
      guard others.union(topics).count >= Self.minimumContext else { return false }
      let hasCertain = mentions.contains { !$0.certainNames.subtracting([entry.name]).isEmpty }
      return definition.usage.isEmpty || (isUsed && hasCertain)
    }
  }

  private func isListed(_ run: ProductNameRun) -> Bool {
    guard let position = mentions.firstIndex(where: { $0.range == run.range }) else { return false }
    if [position - 1, position].contains(where: { left in
      guard let separator = separator(after: left), Self.conjunctions.contains(separator) else {
        return false
      }
      return mentions[left == position ? position + 1 : left].isCertain
    }) {
      return true
    }
    var first = position
    while isJoined(after: first - 1) { first -= 1 }
    var last = position
    while isJoined(after: last) { last += 1 }
    let names = mentions[first...last].reduce(into: Set<String>()) { $0.formUnion($1.names) }
    return names.count >= Self.minimumListed
  }

  private func isJoined(after position: Int) -> Bool {
    guard let separator = separator(after: position) else { return false }
    return Self.conjunctions.contains(separator) || Self.looseSeparators.contains(separator)
  }

  /// `position` 番目の名前と次の名前の間の文字（前後の空白を除く）。次がなければ `nil`
  private func separator(after position: Int) -> String? {
    guard position >= 0, position + 1 < mentions.count else { return nil }
    return text[mentions[position].range.upperBound..<mentions[position + 1].range.lowerBound]
      .trimmingCharacters(in: .whitespaces)
  }

  /// 認識の時点で英字になっている製品名。長い名前を優先し、重なりは捨てる
  private static func writtenMentions(in text: String) -> [Mention] {
    let names =
      (ProductNameTable.readings.keys + AmbiguousProductName.builtIn.map(\.name))
      .sorted { $0.count > $1.count }
    var mentions: [Mention] = []
    for name in names {
      var start = text.startIndex
      while let range = text.range(of: name, range: start..<text.endIndex) {
        start = range.upperBound
        let neighbors = [text[..<range.lowerBound].last, text[range.upperBound...].first]
        guard !neighbors.contains(where: { $0.map { $0.isASCII && $0.isLetter } ?? false }),
          !mentions.contains(where: { $0.range.overlaps(range) })
        else { continue }
        mentions.append(Mention(range: range, names: [name], certainNames: [name]))
      }
    }
    return mentions
  }
}
