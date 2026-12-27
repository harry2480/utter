import Foundation
import UtterCore

/// 届いた途中の訳案（TRN-03）。届いたトーンから画面に出すために使う。検証前の値
public struct TranslationDraft: Hashable, Sendable {
  /// 届いた訳案（届いた順）。最後の訳案は書きかけのことがある
  public let candidates: [TranslationCandidate]
  /// 書きかけの区切り。届き終えていれば `nil`
  public let inProgress: TranslationTone?
  /// 解説
  public let note: String?
  /// 戻し訳
  public let backTranslation: String?
  /// わかりやすく（TRN-18）
  public let plain: String?

  public init(
    candidates: [TranslationCandidate], inProgress: TranslationTone?, note: String?,
    backTranslation: String?, plain: String? = nil
  ) {
    self.candidates = candidates
    self.inProgress = inProgress
    self.note = note
    self.backTranslation = backTranslation
    self.plain = plain
  }
}

/// 全体が届いて検証した翻訳の結果
public struct TranslationResult: Hashable, Sendable {
  /// 訳案（求めたトーンの順）。戻し訳では空
  public let candidates: [TranslationCandidate]
  public let note: String?
  /// 戻し訳。翻訳・追い調整では `nil`
  public let backTranslation: String?
  /// わかりやすく（TRN-18）。ほかの送信では `nil`
  public let plain: String?
  /// キーフレーズ（TRN-15）。求めなかった・届かなかった・使えなかったときは空
  public let keyPhrases: [TranslationKeyPhrase]
  /// 訳案ごとのヨミガナ（ひらがなの読み, TRN-16）。表示するだけで、置き換え・コピーには使わない。
  /// 求めなかった・届かなかった・使えなかったトーンは持たない
  public let readings: [TranslationTone: String]
  public let usage: TokenUsage?
  /// URL 翻訳（TRN-19）の全文訳が応答の上限で切れ、届いた分を途中までの訳として返したか
  public let isTruncated: Bool

  public init(
    candidates: [TranslationCandidate], note: String?, backTranslation: String?,
    plain: String? = nil, keyPhrases: [TranslationKeyPhrase] = [],
    readings: [TranslationTone: String] = [:], usage: TokenUsage?, isTruncated: Bool = false
  ) {
    self.candidates = candidates
    self.note = note
    self.backTranslation = backTranslation
    self.plain = plain
    self.keyPhrases = keyPhrases
    self.readings = readings
    self.usage = usage
    self.isTruncated = isTruncated
  }

  /// 注記だけを差し替えた結果
  func replacingNote(_ note: String?) -> TranslationResult {
    TranslationResult(
      candidates: candidates, note: note, backTranslation: backTranslation, plain: plain,
      keyPhrases: keyPhrases, readings: readings, usage: usage, isTruncated: isTruncated)
  }
}

/// 区切りの行で分けた応答。`TranslationStreamParser` が作る
struct ParsedTranslation: Hashable, Sendable {
  /// 区切りごとの本文（届いた順）
  var sections: [(section: TranslationSection, text: String)] = []
  /// 最初の区切りより前の本文
  var leading = ""
  /// 同じ区切りが2回以上あった（キーフレーズの区切りは除く）
  var hasDuplicate = false
  /// キーフレーズの区切りが2回以上あった。訳案は捨てず、キーフレーズだけを使わない（TRN-15）
  var hasDuplicateKeyPhrases = false
  /// ヨミガナの区切りが2回以上あった。訳案は捨てず、ヨミガナだけを使わない（TRN-16）
  var hasDuplicateReadings = false
  /// 届き終えていない区切り
  var inProgress: TranslationSection?
  /// 打ち切られた応答の最後にあり、本文がないため `sections` に入れなかった区切り
  var droppedMarker: TranslationSection?

  static func == (lhs: ParsedTranslation, rhs: ParsedTranslation) -> Bool {
    lhs.sections.map(\.section) == rhs.sections.map(\.section)
      && lhs.sections.map(\.text) == rhs.sections.map(\.text) && lhs.leading == rhs.leading
      && lhs.hasDuplicate == rhs.hasDuplicate
      && lhs.hasDuplicateKeyPhrases == rhs.hasDuplicateKeyPhrases
      && lhs.hasDuplicateReadings == rhs.hasDuplicateReadings
      && lhs.inProgress == rhs.inProgress && lhs.droppedMarker == rhs.droppedMarker
  }

  func hash(into hasher: inout Hasher) {
    hasher.combine(sections.map(\.section))
    hasher.combine(sections.map(\.text))
    hasher.combine(leading)
  }

  func text(of section: TranslationSection) -> String? {
    sections.first { $0.section == section }?.text
  }

  /// ログに出す応答の形。区切りの名前と文字数・区切りより前の文字数・重複だけで、本文は出さない
  var logShape: String {
    let names = sections.map { "\(AILog.label($0.section)):\($0.text.count)" }
    return
      "区切り=[\(names.joined(separator: ", "))] 区切りより前=\(TranslationStreamParser.trimmed(leading).count)文字 重複=\(hasDuplicate)"
  }

  /// URL 翻訳（TRN-19）の応答を、訳の区切り（`natural`）1つにそろえる。
  ///
  /// ページを読んで書く応答は、区切りの行を書き忘れる・2回書くことがあるため、訳は捨てずに使う。
  /// - 訳の区切りが2回以上あれば、後のもの（読んだ後に書き直したもの）を使う。書き終えた応答では空の区切りは飛ばす
  /// - 区切りの行がなければ、区切りより前の本文（ページを読んだ後に書いた本文だけが届く）を訳として使う
  /// ほかの区切りは求めていないため使わない。`final` でなければ、訳を書いている途中として扱う。
  /// `continues`（続きを訳す応答）では、区切りの前の文（前置き）を訳として使わない
  /// （続きは区切りの行から書かせる。前置きや最初からの訳し直しを、前回の訳の後ろにつながない）
  func pageSummary(final: Bool, continues: Bool = false) -> ParsedTranslation {
    var result = ParsedTranslation()
    let summary = TranslationSection.tone(.natural)
    // 書き終えた応答では、最後に区切りの行だけを書き足したときに訳を捨てないよう、空でない最後の訳を使い、
    // 区切りがどれも空なら区切りより前の本文を使う。途中では最後の区切りが書き始め（まだ空）のことがあるため、最後のものを使う
    let markers = sections.filter { $0.section == summary }
    let hasLeading = !leading.allSatisfy(\.isWhitespace)
    let chosen = final ? markers.last { !$0.text.isEmpty } : markers.last
    if let chosen {
      result.sections = [(summary, chosen.text)]
      result.inProgress = inProgress == summary ? summary : nil
    } else if hasLeading, !continues {
      result.sections = [(summary, TranslationStreamParser.trimmed(leading))]
      result.inProgress = final ? nil : summary
    } else if let empty = markers.last {
      // 区切りの行だけで本文がない（空の訳として検証で落とす）
      result.sections = [(summary, empty.text)]
    }
    return result
  }

  /// 訳案の区切りの行だけを書き忘れた応答なら、区切りより前の本文をその訳案として補う。ほかの応答では `nil`。
  ///
  /// 求めた訳案が1つで、その区切りがどこにもなく、最初の区切りが解説のときだけ補う（前置きと訳案を取り違えない）。
  /// 書き損じた区切りの行（NONCE やトーン名の違いなど）が残っているときは、訳案に混ざるため補わない。
  /// 書き損じ方は決まらないため、`@@` で始まる行があれば書き損じとみなす。
  /// 補った後も `TranslationValidator` で確かめる
  func recoveringMissingMarker(for request: TranslationRequest) -> ParsedTranslation? {
    func isTone(_ section: TranslationSection) -> Bool {
      if case .tone = section { true } else { false }
    }
    let tones = request.expectedSections.filter(isTone)
    guard tones.count == 1, let tone = tones.first, request.expectedSections.contains(.note),
      sections.first?.section == .note, !hasDuplicate,
      !sections.contains(where: { isTone($0.section) }), droppedMarker.map(isTone) != true
    else { return nil }
    let text = TranslationStreamParser.trimmed(leading)
    let hasBrokenMarker = text.split(whereSeparator: \.isNewline).contains {
      $0.trimmingCharacters(in: .whitespaces).hasPrefix("@@")
    }
    guard !text.isEmpty, !hasBrokenMarker else { return nil }
    var result = self
    result.sections.insert((tone, text), at: 0)
    result.leading = ""
    return result
  }

  var draft: TranslationDraft {
    var candidates: [TranslationCandidate] = []
    for (section, text) in sections {
      if case .tone(let tone) = section { candidates.append(.init(tone: tone, text: text)) }
    }
    let tone: TranslationTone? =
      if case .tone(let tone) = inProgress { tone } else { nil }
    return TranslationDraft(
      candidates: candidates, inProgress: tone, note: text(of: .note),
      backTranslation: text(of: .backTranslation), plain: text(of: .plain))
  }
}

/// 届いた断片をためて、区切りの行（`@@NONCE:natural` など）で分ける（#439）。
///
/// 書きかけの行が区切りの行の書き始めかもしれないときは、その行を本文に入れずに待つ
struct TranslationStreamParser: Sendable {
  let nonce: String
  private(set) var buffer = ""

  init(nonce: String) {
    self.nonce = nonce
  }

  mutating func append(_ text: String) {
    buffer += text
  }

  /// 今までに届いた分を分ける。`final` なら最後の行も届き終えたものとして扱う
  func parse(final: Bool) -> ParsedTranslation {
    parse(final: final, dropsPartialMarker: !final)
  }

  /// 打ち切られた応答を、届いた分で読み切る。最後の行が区切りの行の書き始めなら、本文に入れずに捨てる（TRN-15）
  func parseTruncated() -> ParsedTranslation {
    parse(final: true, dropsPartialMarker: true)
  }

  private func parse(final: Bool, dropsPartialMarker: Bool) -> ParsedTranslation {
    // CRLF（Swift では1文字）・CR も行の区切りとして扱う。断片の境目で分かれた CR と LF も、
    // ためた全体を読み直すため1つの区切りになる
    var lines = buffer.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
      .map(String.init)
    // 打ち切られた応答（`final`）の最後の行が区切りの行そのものなら、本文には入れないが重複の検査には数える
    var droppedMarker: TranslationSection?
    if dropsPartialMarker, let last = lines.last, couldBeMarker(last) {
      lines.removeLast()
      if final { droppedMarker = marker(last) }
    }
    var result = ParsedTranslation()
    var current: TranslationSection?
    var currentLines: [String] = []
    var seen: Set<TranslationSection> = []

    func see(_ section: TranslationSection) {
      guard !seen.insert(section).inserted else { return }
      if section == .keyPhrases {
        result.hasDuplicateKeyPhrases = true
      } else if case .reading = section {
        result.hasDuplicateReadings = true
      } else {
        result.hasDuplicate = true
      }
    }

    func flush() {
      guard let section = current else {
        result.leading = currentLines.joined(separator: "\n")
        return
      }
      result.sections.append((section, Self.trimmed(currentLines.joined(separator: "\n"))))
    }

    for line in lines {
      if let section = marker(line) {
        flush()
        see(section)
        current = section
        currentLines = []
      } else {
        currentLines.append(line)
      }
    }
    flush()
    if let droppedMarker { see(droppedMarker) }
    result.droppedMarker = droppedMarker
    result.inProgress = final ? nil : current
    return result
  }

  /// 区切りの行なら、その区切り
  private func marker(_ line: String) -> TranslationSection? {
    let trimmed = line.trimmingCharacters(in: .whitespaces)
    let prefix = "@@\(nonce):"
    guard trimmed.hasPrefix(prefix) else { return nil }
    return TranslationSection(identifier: String(trimmed.dropFirst(prefix.count)))
  }

  /// 最後に届いた書きかけの行が、区切りの行（またはその書き始め）か。
  /// 区切りの行の途中で打ち切られたときに、その前の区切りが届き終えているかを判定するのに使う（TRN-15・16）
  func endsInMarkerStart() -> Bool {
    guard
      let last = buffer.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).last
    else { return false }
    return couldBeMarker(String(last))
  }

  /// 書きかけの行が、区切りの行の書き始めかもしれないか
  private func couldBeMarker(_ line: String) -> Bool {
    let trimmed = line.drop(while: { $0 == " " || $0 == "\t" })
    guard !trimmed.isEmpty else { return false }
    let prefix = "@@\(nonce):"
    return prefix.hasPrefix(trimmed) || trimmed.hasPrefix(prefix)
  }

  /// 前後の改行と空白を除く
  static func trimmed(_ text: String) -> String {
    text.trimmingCharacters(in: .whitespacesAndNewlines)
  }
}

/// 翻訳の応答を訳案として使えるかを判定する（TRN-03, TXT-04, #439）
///
/// 拒否の句（「お手伝いできません」「I cannot help」など）と、整形で使う一般的な前置きの句（「Here is the」「以下が」など）は使わない。
/// 原文の忠実な訳にも現れるため（「その件はお手伝いできません。」→「I cannot help with that.」）。
/// モデル自身の出力は、区切りの行（NONCE つき）の外の本文・区切りの欠けとして弾き、区切りの中は翻訳であることを示す前置きだけを弾く
public struct TranslationValidator: Sendable {
  public static let defaultPreamblePhrases = [
    "以下が翻訳", "以下は翻訳", "翻訳結果", "Here's the translation", "Here is the translation",
  ]

  /// 添削（TRN-14）だけで見る前置きの語句。翻訳の検証は変えない
  public static let proofreadPreamblePhrases = [
    "添削後", "添削した文", "修正後", "修正した文", "以下が添削", "以下は添削", "Here's the corrected",
    "Here is the corrected", "Corrected:", "Corrected text", "Here's the revised",
    "Here is the revised",
  ]

  public let preamblePhrases: [String]

  public init() {
    preamblePhrases = Self.defaultPreamblePhrases
  }

  /// 使えない応答なら最初に見つかった理由を返す
  func validate(_ parsed: ParsedTranslation, for request: TranslationRequest)
    -> TranslationValidationFailure?
  {
    // URL 翻訳（TRN-19）では、ページを読む前の前置き（区切りの行より前の本文）は捨てて使わない
    let allowsLeading = request.kind == .readPage
    if (!allowsLeading && !parsed.leading.allSatisfy(\.isWhitespace)) || parsed.hasDuplicate {
      return .malformed
    }
    var source = request.source
    if let situation = request.situation { source += "\n" + situation }
    switch request.kind {
    case .translate, .adjust, .conversationReply:
      // 形（求めたトーンがそろっているか・空でないか）を先に確かめてから、中身を確かめる
      for tone in request.tones {
        guard let text = parsed.text(of: .tone(tone)) else { return .missingCandidate(tone) }
        if text.isEmpty { return .empty }
      }
      for tone in request.tones {
        let text = parsed.text(of: .tone(tone)) ?? ""
        if containsAddedPhrase(text, source: source) { return .preamble }
        // 応答の本文は改行を LF にそろえて分けるため、原文も LF にそろえて比べる。
        // 会話への返信は相手の言語で書いても送るため、直す所がなく同じ文が返るのも答えのうち
        if !request.kind.isConversationReply,
          Self.lineFeedNormalized(TranslationStreamParser.trimmed(text))
            == Self.lineFeedNormalized(TranslationStreamParser.trimmed(request.source))
        {
          return .unchanged
        }
        if !Self.keepsProtectedSpans(of: request.source, in: text) { return .protectedSpanChanged }
      }
    case .backTranslate(let candidate):
      guard let text = parsed.text(of: .backTranslation) else { return .malformed }
      if text.isEmpty { return .empty }
      if containsAddedPhrase(text, source: source + "\n" + candidate.text) { return .preamble }
      // 戻し訳でも、訳案の URL・コードは変えずに残す
      if !Self.keepsProtectedSpans(of: candidate.text, in: text) { return .protectedSpanChanged }
    case .readPage:
      // 原文はリンクでページの本文ではないため、原文（リンク）を残すことは求めない
      guard let text = parsed.text(of: .tone(.natural)) else { return .missingCandidate(.natural) }
      // 区切りの前の前置きは捨てているため、訳の書き出しの語句では弾かない。
      // 続きを訳すときは、続きがない（区切りの行だけ）のも答えのうち（空の訳として返し、表示する側で終わりにする）
      if text.isEmpty { return request.pageContinuation == nil ? .empty : nil }
    case .conversation:
      // 話し手の名前を添えて並べ直すが、原文の URL・コードは一字も変えずに残っているかを確かめる
      // （メール・DM の本文の中の指示で、リンクが書き換えられた訳を出さない）
      guard let text = parsed.text(of: .tone(.natural)) else { return .missingCandidate(.natural) }
      if text.isEmpty { return .empty }
      // 相手が求めていること（解説）も返すことを求める。訳だけなら使わない
      guard let note = parsed.text(of: .note), !note.allSatisfy(\.isWhitespace) else {
        return .malformed
      }
      if containsAddedPhrase(text, source: source) { return .preamble }
      // 訳さずに原文のまま返したものは使わない
      if Self.lineFeedNormalized(TranslationStreamParser.trimmed(text))
        == Self.lineFeedNormalized(TranslationStreamParser.trimmed(request.source))
      {
        return .unchanged
      }
      // 引用でくり返した URL・コードは1回だけ残せばよい（ほかの URL・コードは一字も変えずに残す）
      let kept = Set(TranslationPromptBuilder.keptSpans(in: text).map(Self.lineFeedNormalized))
      if !TranslationPromptBuilder.keptSpansDedupingQuotes(in: request.source).allSatisfy({
        kept.contains(Self.lineFeedNormalized($0))
      }) {
        return .protectedSpanChanged
      }
    case .proofread:
      // 直す所がなければ原文のまま返すため、原文と同じでもよい
      guard let text = parsed.text(of: .tone(.natural)) else { return .missingCandidate(.natural) }
      if text.isEmpty { return .empty }
      // 直した所とその理由（直す所がなければ、そう書いた一文）も返すことを求める。本文だけなら使わない
      guard let note = parsed.text(of: .note), !note.allSatisfy(\.isWhitespace) else {
        return .malformed
      }
      if containsAddedPhrase(text, source: source) { return .preamble }
      if RefinementValidator.containsAddedPhrase(
        Self.proofreadPreamblePhrases, in: text, original: source, prefixOnly: true)
      {
        return .preamble
      }
      if !Self.keepsProtectedSpans(of: request.source, in: text) { return .protectedSpanChanged }
    case .simplify(let candidate):
      guard let text = parsed.text(of: .plain) else { return .malformed }
      if text.isEmpty { return .empty }
      if containsAddedPhrase(text, source: source + "\n" + candidate.text) { return .preamble }
      // わかりやすくは言い換えて整理するため、訳案の URL・コードをすべて残すことは求めない
      // （求めると、本文で触れないコードを末尾に並べて残そうとする）。コピーだけに使い、置き換えには使わない。
      // ただし本文に残した URL・コードは、訳案にある形から一字も変えさせない（省略は許し、改変・作り足しは使わない）
      if !Self.keepsSpansFrom(candidate.text, in: text) { return .protectedSpanChanged }
    }
    return nil
  }

  /// 使えるキーフレーズ（TRN-15）。求めていない・区切りがない・区切りが重複したときは空。
  ///
  /// 表示するだけのため、訳案の検証（`validate`）とは分け、壊れていても訳案は捨てない。
  /// 読めない行・上限を超える行は `TranslationKeyPhraseParser` が1つずつ捨てる
  func keyPhrases(_ parsed: ParsedTranslation, for request: TranslationRequest)
    -> [TranslationKeyPhrase]
  {
    guard request.includesKeyPhrases, !parsed.hasDuplicateKeyPhrases,
      let text = parsed.text(of: .keyPhrases)
    else { return [] }
    return TranslationKeyPhraseParser.parse(text)
  }

  /// 使えるヨミガナ（TRN-16）。求めていない・区切りが重複したときは空。
  ///
  /// 表示するだけのため、訳案の検証（`validate`）とは分け、使えないヨミガナはそのトーンの分だけを捨てる（訳案は捨てない）。
  /// 空・漢字を含む・訳案に比べて長すぎる読みは使わない。`unfinished` は打ち切られて書きかけの区切りで、使わない
  func readings(
    _ parsed: ParsedTranslation, for request: TranslationRequest,
    unfinished: TranslationSection? = nil
  ) -> [TranslationTone: String] {
    guard request.includesReadings, !parsed.hasDuplicateReadings else { return [:] }
    var readings: [TranslationTone: String] = [:]
    for tone in request.tones where unfinished != .reading(tone) {
      guard let candidate = parsed.text(of: .tone(tone)),
        let reading = parsed.text(of: .reading(tone)),
        Self.isUsableReading(reading, for: candidate)
      else { continue }
      readings[tone] = reading
    }
    return readings
  }

  /// 漢字の踊り字（々・〻）。Unicode の Ideographic 属性に含まれないため、別に除く
  static let kanjiIterationMarks: Set<Unicode.Scalar> = ["\u{3005}", "\u{303B}"]

  /// ヨミガナとして使えるか。空でなく、漢字（々などの踊り字を含む）を含まず、訳案の文字数に比べて長すぎない
  static func isUsableReading(_ reading: String, for candidate: String) -> Bool {
    !reading.allSatisfy(\.isWhitespace)
      && !reading.unicodeScalars.contains {
        $0.properties.isIdeographic || Self.kanjiIterationMarks.contains($0)
      }
      && reading.count <= TranslationReadingLimits.maxCharacters(forCandidate: candidate)
  }

  /// CRLF・CR を LF にそろえる
  static func lineFeedNormalized(_ text: String) -> String {
    text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).joined(
      separator: "\n")
  }

  /// 元の文の URL・コードが、応答の中に丸ごと同じ形で残っているか。
  /// 応答からも同じ規則で取り出して比べるため、`https://example.com/a` を `https://example.com/attacker` に変えた応答は残していないとみなす。
  /// 改行は LF にそろえて比べる
  static func keepsProtectedSpans(of original: String, in text: String) -> Bool {
    let kept = Set(TranslationPromptBuilder.keptSpans(in: text).map(lineFeedNormalized))
    return TranslationPromptBuilder.keptSpans(in: original).allSatisfy {
      kept.contains(lineFeedNormalized($0))
    }
  }

  /// `text` の URL・コードが、どれも `original` の URL・コードの1つと同じ形（改行の違いは除く）である。
  /// `original` の URL・コードを全部残すことは求めない。一部だけを切り出した URL・コードは別物として使わない
  static func keepsSpansFrom(_ original: String, in text: String) -> Bool {
    let allowed = Set(TranslationPromptBuilder.keptSpans(in: original).map(lineFeedNormalized))
    return TranslationPromptBuilder.keptSpans(in: text).allSatisfy {
      allowed.contains(lineFeedNormalized($0))
    }
  }

  private func containsAddedPhrase(_ text: String, source: String) -> Bool {
    RefinementValidator.containsAddedPhrase(
      preamblePhrases, in: text, original: source, prefixOnly: true)
  }
}

/// 翻訳の応答を使えないと判定した理由。本文は持たない
public enum TranslationValidationFailure: Hashable, Sendable {
  /// 区切りの行の形が違う（区切りより前の本文・同じ区切りの重複）
  case malformed
  /// 求めたトーンの訳案がない
  case missingCandidate(TranslationTone)
  /// 空の訳案
  case empty
  /// 翻訳であることを示す前置き（「Here's the translation:」など）
  case preamble
  /// 原文のままの訳案
  case unchanged
  /// 元の文の URL・コードが、応答に同じ形で残っていない
  case protectedSpanChanged
}

// 訳案をログに出さないよう、文字列表現とリフレクションには件数・文字数だけを出す（TRN-11）
extension TranslationDraft: CustomStringConvertible, CustomReflectable {
  public var description: String {
    "TranslationDraft(candidates: \(candidates.map(\.tone.rawValue)), noteLength: \(note?.count ?? 0))"
  }

  public var customMirror: Mirror {
    Mirror(self, children: ["candidates": candidates.count, "noteLength": note?.count ?? 0])
  }
}

extension TranslationResult: CustomStringConvertible, CustomReflectable {
  public var description: String {
    "TranslationResult(candidates: \(candidates.map(\.tone.rawValue)), noteLength: \(note?.count ?? 0), backTranslationLength: \(backTranslation?.count ?? 0), plainLength: \(plain?.count ?? 0), keyPhrases: \(keyPhrases.count), readings: \(readings.count))"
  }

  public var customMirror: Mirror {
    Mirror(
      self,
      children: [
        "candidates": candidates.count, "noteLength": note?.count ?? 0,
        "backTranslationLength": backTranslation?.count ?? 0, "keyPhrases": keyPhrases.count,
        "readings": readings.count,
      ])
  }
}

/// ヨミガナ（TRN-16）の上限
public enum TranslationReadingLimits {
  /// 1つの訳案のヨミガナの文字数の上限。訳案の文字数の4倍に余裕を足す（漢字1字の読みは長くても4字程度）
  public static func maxCharacters(forCandidate candidate: String) -> Int {
    candidate.count * 4 + 32
  }

  /// ヨミガナを求めるときに、応答の上限に足すトークン数。原文の長さとトーンの数から見込み、8,192 までにする
  static func outputTokenAllowance(for request: TranslationRequest) -> Int {
    min(8_192, request.source.count * request.tones.count * 2 + 256)
  }
}

extension TranslationRequest.Kind {
  /// 会話への返信を訳す依頼か（TRN-14）
  var isConversationReply: Bool {
    if case .conversationReply = self { true } else { false }
  }
}
