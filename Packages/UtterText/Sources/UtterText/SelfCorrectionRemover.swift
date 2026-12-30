/// 合図の言葉がある言い直しから、言い直す前の語と合図を取り除く（TXT-02）。端末の中の規則だけで行う。
///
/// 意味を変えないことを優先し、言い直しかどうか迷う形は残す。言い直す前と後が同じ種類の語だと分かるときだけ変える。
///
/// - **数と単位・日付の語**（3時、いや4時 → 4時、月曜日、違う、火曜日 → 火曜日）：単位・種類が同じなら取り除く。
///   `あ`・`え` だけの合図（3時、あ、4時）は、この形のときだけ使う
/// - **名前・名詞**（田中さん、じゃなくて佐藤さん → 佐藤さん）：合図の前に読点があるときだけ。`いや`・`違う` は感想や強調にも使うため
///   （無理、いや、絶対できる）、敬称・最後の文字・助詞・カタカナか英字どうしのどれかがそろうときだけにする
/// - **同じ語句の繰り返し**（明日の、明日の会議 → 明日の会議）：助詞で終わる語句が、読点を挟んで続くとき
///
/// 音声認識は間を置いても読点を付けないことがあるため、読点のない「じゃなくて」も、日付・数と敬称の付いた名前は、
/// 後ろに助詞が続くとき（月曜日じゃなくて火曜日に送ります）に取り除く。「です」などが続く形（3時じゃなくて4時です）は対比として残す。
/// 合図の前後を文の終わりとみなして「。」を付けること（3時違う違う。4時から）もあるため、同じ範囲で「。」も間とみなす。
///
/// 発話本文はログ・エラーに出さない。
public struct SelfCorrectionRemover: Sendable {
  public init() {}

  public func remove(from text: String) -> String {
    var result = text
    // 続けて言い直した分（赤、じゃなくて青、じゃなくて緑）は、前から1つずつ取り除く
    var searched = result.startIndex
    while let match = result[searched...].firstMatch(of: Self.cue) {
      let before = result[..<match.range.lowerBound]
      let after = result[match.range.upperBound...]
      if let start = retractedStart(before: before, cue: match.output, after: after) {
        let offset = result.distance(from: result.startIndex, to: start)
        result.removeSubrange(start..<match.range.upperBound)
        searched = result.index(result.startIndex, offsetBy: offset)
      } else {
        searched = match.range.upperBound
      }
    }
    let replaced = result
    return replaced.replacing(Self.repeated) { match in
      // 「明日の、日の出」の「日の」は、前の語の途中から一致しただけ
      replaced[..<match.range.lowerBound].firstMatch(of: Self.trailingWordCharacter) == nil
        ? match.output.phrase : match.output.0
    }
  }

  /// 言い直す前の語の始まり。言い直しと言えなければ `nil`
  private func retractedStart(before: Substring, cue: CueOutput, after: Substring)
    -> String.Index?
  {
    let isInterjection = cue.word == nil
    let hasPeriod = cue.0.contains("。")
    // 「3時。あ、4時に」は別の文かもしれないので、`あ`・`え` だけの合図では「。」を間とみなさない
    let hasPause = cue.pause.contains { (isInterjection ? "、，," : "、，,。").contains($0) }
    let isContrast =
      cue.word.map { $0.hasPrefix("じゃなく") || $0.hasPrefix("じゃない") || $0.hasPrefix("ではなく") } ?? false
    if isInterjection, !hasPause { return nil }
    // 「会議は3時じゃない。4時に始まる」は、言い直しではなく2つの文
    if cue.word?.hasPrefix("じゃない") == true, hasPeriod { return nil }
    // 読点のない「じゃなくて」は、後の語に助詞が続くときだけ言い直しとみなす
    let needsParticle = isContrast && !hasPause
    // 「月曜はいや、火曜はいい」の「いや」は合図ではない
    let particle = before.firstMatch(of: Self.trailingParticle)?.output.1 ?? ""
    if !hasPause, ["は", "が", "も"].contains(particle) { return nil }
    let target = before.dropLast(particle.count)

    if let found = quantityStart(in: target, after: after, particle: particle)
      ?? dateStart(in: target, after: after, particle: particle)
      ?? dateQuantityStart(in: target, after: after, particle: particle)
    {
      return needsParticle && !Self.continuesWithParticle(found.rest) ? nil : found.start
    }
    // 単位が違う数（3時、じゃなくて4人）は、名詞としても取り除かない
    if after.prefixMatch(of: Self.quantity) != nil,
      target.firstMatch(of: Self.trailingQuantities) != nil
    {
      return nil
    }
    // 読点のない名詞は、どこまでが言い直しか決められない。
    // 「。」をまたぐ名詞は、別の文の語かもしれない（これは無理。いや、絶対できる）ので、敬称の付いた名前だけにする
    if !hasPause || hasPeriod {
      guard !isInterjection, !(hasPeriod && cue.word?.hasPrefix("いや") == true),
        let previous = target.firstMatch(of: Self.trailingPerson),
        !Self.isInsideWord(previous.range.lowerBound, in: target),
        let next = after.prefixMatch(of: Self.leadingPerson),
        Self.follows(particle, in: after[next.range.upperBound...]),
        Self.continuesWithParticle(after[next.range.upperBound...])
      else { return nil }
      return previous.range.lowerBound
    }
    guard hasPause, !isInterjection else { return nil }
    // 「見積書、訂正版」「資料、間違えた箇所」は後ろの語の一部。名詞では、合図の後にも読点があるときだけ使う
    if let word = cue.word, ["訂正", "間違えた", "違った"].contains(word),
      cue.0.last.map({ "、，,。".contains($0) }) != true
    {
      return nil
    }
    let isStrong = !["いや", "違う", "ちゃう"].contains { cue.word?.hasPrefix($0) == true }
    return nounStart(in: target, after: after, particle: particle, isStrong: isStrong)
  }

  /// 数と単位。言い直した後と同じ単位の数から後ろを取り除く（3時30分、いや4時 → 4時、5月3日、いや4日 → 5月4日）
  private func quantityStart(in target: Substring, after: Substring, particle: Substring)
    -> (start: String.Index, rest: Substring)?
  {
    guard let next = after.prefixMatch(of: Self.quantity),
      Self.follows(particle, in: after[next.range.upperBound...]),
      let run = target.firstMatch(of: Self.trailingQuantities)
    else { return nil }
    return run.output.matches(of: Self.quantity)
      .last { $0.output.unit == next.output.unit }
      .flatMap { Self.isInsideNumber($0.range.lowerBound, in: target) ? nil : $0 }
      .map { ($0.range.lowerBound, after[next.range.upperBound...]) }
  }

  /// 日付の語。種類（日・週・月・年・曜日・午前午後）が同じときだけ
  private func dateStart(in target: Substring, after: Substring, particle: Substring)
    -> (start: String.Index, rest: Substring)?
  {
    for kind in Self.dateKinds {
      guard let next = kind.first(where: after.hasPrefix),
        Self.follows(particle, in: after.dropFirst(next.count)),
        let previous = kind.first(where: target.hasSuffix)
      else { continue }
      return (
        target.index(target.endIndex, offsetBy: -previous.count), after.dropFirst(next.count)
      )
    }
    return nil
  }

  /// 日付の語と数（午前3時、いや午後4時 → 午後4時）。日付の語の種類が同じときだけ
  private func dateQuantityStart(in target: Substring, after: Substring, particle: Substring)
    -> (start: String.Index, rest: Substring)?
  {
    guard let run = target.firstMatch(of: Self.trailingQuantities) else { return nil }
    let head = target[..<run.range.lowerBound]
    for kind in Self.dateKinds {
      guard let next = kind.first(where: after.hasPrefix),
        let previous = kind.first(where: head.hasSuffix),
        let quantity = after.dropFirst(next.count).prefixMatch(of: Self.quantity),
        Self.follows(particle, in: after[quantity.range.upperBound...])
      else { continue }
      return (
        head.index(head.endIndex, offsetBy: -previous.count), after[quantity.range.upperBound...]
      )
    }
    return nil
  }

  /// 名前・名詞
  private func nounStart(
    in target: Substring, after: Substring, particle: Substring, isStrong: Bool
  ) -> String.Index? {
    guard let previous = target.firstMatch(of: Self.trailingNoun),
      !Self.isInsideNumber(previous.range.lowerBound, in: target),
      !Self.isInsideWord(previous.range.lowerBound, in: target),
      let next = after.prefixMatch(of: Self.leadingNoun),
      Self.follows(particle, in: after[next.range.upperBound...])
    else { return nil }
    var start = previous.range.lowerBound
    // 英文の途中（4語以上続く）は、どこまでが名前か決められない
    if target[start].isASCII,
      target[..<start].last(where: { $0 != " " }).map({ $0.isASCII && $0.isLetter }) == true
    {
      return nil
    }
    // 「来週会議、じゃなくて打ち合わせ」の「来週」は言い直していない
    // 後の語も同じ種類の日付の語で始まるとき（今日3時、じゃなくて明日）は、前の日付の語も言い直している
    while let kind = Self.dateKinds.first(where: { $0.contains(where: target[start...].hasPrefix) }
    ),
      let date = kind.first(where: target[start...].hasPrefix),
      !kind.contains(where: after.hasPrefix)
    {
      start = target.index(start, offsetBy: date.count)
    }
    let old = target[start...]
    let new = next.output
    // 「無理、いや、絶対無理」のような強調は残す
    guard !old.isEmpty, !new.hasSuffix(old) else { return nil }
    if isStrong { return start }
    let bothForeign = [old, new].allSatisfy { $0.wholeMatch(of: Self.foreignName) != nil }
    return bothForeign || !particle.isEmpty || old.last == new.last ? start : nil
  }

  /// 数の途中か。符号・範囲（-3度、3〜4日）や対応しない桁区切りの後ろだけを取り除くと、値が変わる
  private static func isInsideNumber(_ start: String.Index, in text: Substring) -> Bool {
    text[..<start].firstMatch(of: /(?:[0-9０-９][,，.．]?|[-−－‐–+＋±〜～~])$/) != nil
  }

  /// 12文字を超える名前の途中か
  private static func isInsideWord(_ start: String.Index, in text: Substring) -> Bool {
    text[start].isASCII && text[start].isLetter
      ? false : text[..<start].firstMatch(of: /[\p{Script=Han}ァ-ヺー々0-9]$/) != nil
  }

  /// 言い直す前の語に助詞が付いていたら、後の語にも同じ助詞が付いているか
  private static func follows(_ particle: Substring, in rest: Substring) -> Bool {
    particle.isEmpty || rest.hasPrefix(particle) || rest.hasPrefix("半" + particle)
  }

  /// 後の語に助詞が続くか。「です」「だ」や文の終わり（途中経過で続きがまだ届いていないときを含む）は当てはまらない
  private static func continuesWithParticle(_ rest: Substring) -> Bool {
    rest.prefixMatch(of: /半?(?:[をはにへ]|から|まで|より|の(?!ほう|方)|で(?![すし]|$))/) != nil
  }

  // MARK: - 規則
  // `\p{Han}` は「、」「。」「・」にも一致するため、漢字は `\p{Script=Han}` で書く

  private typealias CueOutput = (Substring, pause: Substring, word: Substring?)

  /// 言い直しの合図と、前後の読点。`word` がなければ `あ`・`え` だけの合図
  private static var cue: Regex<CueOutput> {
    /(?<pause>[、，,。 ]*)(?:(?:[あえ]っ?[、，, ]*)?(?<word>じゃなくて|じゃなかった|じゃないや|じゃない|ではなくて|(?:いや)+|(?:違う)+|(?:ちゃう)+|違った|違います|間違えました|間違えた|もとい|訂正)|[あえ]っ?(?=[、，,]))[、，,。 ]*/
  }

  private static var trailingParticle: Regex<(Substring, Substring)> {
    /(から|まで|より|[をはがにでともへの])$/
  }

  private static var quantity: Regex<(Substring, unit: Substring)> {
    /(?:[0-9０-９]+(?:[,，][0-9０-９]{3})*(?:\.[0-9]+)?|[一二三四五六七八九十百千]+)(?<unit>時間|時|分間|分|秒|日間|日|月|年|週間|か月|ヶ月|万円|千円|億円|円|人|個|件|回|本|枚|台|冊|歳|階|番|号|行|倍|度|つ|%|％|パーセント|ページ|キロ|メートル)/
  }

  private static var trailingQuantities: Regex<Substring> {
    /(?:(?:[0-9０-９]+(?:[,，][0-9０-９]{3})*(?:\.[0-9]+)?|[一二三四五六七八九十百千]+)(?:時間|時|分間|分|秒|日間|日|月|年|週間|か月|ヶ月|万円|千円|億円|円|人|個|件|回|本|枚|台|冊|歳|階|番|号|行|倍|度|つ|%|％|パーセント|ページ|キロ|メートル)半?)+$/
  }

  /// 種類ごとの日付の語。前方・後方の一致で短い語を先に選ばないよう、長い語から並べる
  private static let dateKinds: [[String]] = [
    ["明後日", "一昨日", "あさって", "おととい", "あした", "きのう", "今日", "明日", "昨日"],
    ["再来週", "来週", "今週", "先週"],
    ["再来月", "来月", "今月", "先月"],
    ["再来年", "来年", "今年", "去年", "一昨年", "昨年"],
    ["月", "火", "水", "木", "金", "土", "日"].map { $0 + "曜日" }
      + ["月", "火", "水", "木", "金", "土", "日"].map { $0 + "曜" },
    ["午前", "午後"],
  ]

  /// 漢字・カタカナ・数字の並びか、3語までの英字の名前。敬称を含む
  private static var trailingNoun: Regex<Substring> {
    /(?:[\p{Script=Han}ァ-ヺー々0-9]{1,12}|[A-Za-z][A-Za-z0-9.]*(?: [A-Za-z0-9.]+){0,2})(?:さん|くん|ちゃん|さま)?$/
  }

  private static var leadingNoun: Regex<Substring> {
    /(?:[\p{Script=Han}ァ-ヺー々0-9]+|[A-Za-z][A-Za-z0-9.]*(?: [A-Za-z0-9.]+){0,2})(?:さん|くん|ちゃん|さま)?/
  }

  private static var trailingPerson: Regex<Substring> {
    /[\p{Script=Han}ァ-ヺー々]{1,12}(?:さん|くん|ちゃん|さま|様)$/
  }

  private static var leadingPerson: Regex<Substring> {
    /[\p{Script=Han}ァ-ヺー々]{1,12}(?:さん|くん|ちゃん|さま|様)/
  }

  private static var foreignName: Regex<Substring> { /[ァ-ヺー]+|[A-Za-z0-9. ]+/ }

  private static var trailingWordCharacter: Regex<Substring> { /[\p{Script=Han}ァ-ヺー々A-Za-z0-9]$/ }

  /// 助詞で終わる同じ語句の繰り返し
  private static var repeated: Regex<(Substring, phrase: Substring)> {
    /(?<phrase>[\p{Script=Han}ァ-ヺーA-Za-z0-9]{1,12}(?:さん)?(?:から|まで|[をはがにでとへの]))(?:[、，, ]+\k<phrase>)+/
  }
}
