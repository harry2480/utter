import UtterCore
import UtterText

/// 訳案のトーン（TRN-03）。rawValue は応答の区切りに使う識別子で、変えない
public enum TranslationTone: String, Hashable, Sendable, CaseIterable, Codable {
  /// 自然（主役の訳案）
  case natural
  /// ていねい
  case polite
  /// カジュアル
  case casual
  /// 直訳寄り
  case literal
}

/// 翻訳スタイル（TRN-16）。トーン（訳案ごとの言葉づかい）とは別に、すべての訳案に共通する訳し方の方針
public enum TranslationStyle: String, Hashable, Sendable, CaseIterable {
  /// 直訳。原文の構造・語順に沿い、語はできるだけ1語ずつ対応させる（語の意味は文脈から選ぶ）
  case literal
  /// 自然。訳す先の言語として自然な言い回しを優先する
  case natural
}

/// 言い直しのチップ（TRN-06）。前の訳案を材料に言い直す。訳案の下の一覧に、この順に出す
public enum TranslationAdjustment: String, Hashable, Sendable, CaseIterable {
  /// カジュアルに
  case moreCasual
  /// ていねいに
  case morePolite
  /// 淡々と
  case matterOfFact
  /// キャッチーに
  case catchy
  /// もう少し短く
  case shorter
  /// より詳しく
  case moreDetailed
  /// ネイティブらしく自然に
  case moreNative
  /// AIっぽさを消して
  case lessMachineLike
  /// 他の言い方
  case alternative
}

/// 1つの訳案
public struct TranslationCandidate: Hashable, Sendable {
  public let tone: TranslationTone
  public let text: String

  public init(tone: TranslationTone, text: String) {
    self.tone = tone
    self.text = text
  }
}

/// 翻訳の文字数の上限（TRN-09。暫定）
public enum TranslationLimits {
  /// 原文（選択テキスト）の文字数の上限
  public static let maxSourceCharacters = 5_000
  /// 「@」の状況の文字数の上限
  public static let maxSituationCharacters = 200
  /// 文体（TRN-14「文体を調整」）の指示の文字数の上限
  public static let maxWritingStyleCharacters = 300
}

/// 翻訳の1回の送信（TRN-03・06・07, #439）。最初の翻訳・追い調整・戻し訳のどれも、この1回で1回だけ送る。
///
/// 送るのは原文（戻し訳では訳案）・言語・トーン・追い調整の指示（チップ・利用者が打った状況）・スタイル区分・辞書語だけ（CTX-03）。
/// 前面のアプリの名前・ウィンドウタイトル・URL は持たない。
public struct TranslationRequest: Hashable, Sendable {
  /// 送信の種類
  public enum Kind: Hashable, Sendable {
    /// 最初の翻訳。訳す先の言語の切り替え（同じ原文で訳し直す）もこれで送る
    case translate
    /// 追い調整。前の訳案を材料に、チップ（`nil` なら状況だけ）に沿って言い直す
    case adjust(previous: [TranslationCandidate], adjustment: TranslationAdjustment?)
    /// 戻し訳。訳案を原文の言語へ戻す
    case backTranslate(TranslationCandidate)
    /// わかりやすく（TRN-18）。訳案を、訳す先の言語のまま、その分野に詳しくない人にもわかるように書き直す
    case simplify(TranslationCandidate)
    /// URL 翻訳（TRN-19）。原文はリンク1つで、Claude がそのページを読み、本文を訳す先の言語に全文訳する。
    /// 本文は自然のトーンの訳案（`natural`）として返す
    case readPage
    /// 添削（TRN-14）。原文を訳さず、同じ言語のまま誤字・文法・不自然な言い回しを直す。
    /// 直した文は自然のトーンの訳案（`natural`）として、直した所は解説として返す
    case proofread
    /// 会話を翻訳（TRN-14）。原文はメール・DM などのやり取りで、メッセージごとに話し手がわかるように訳す。
    /// 訳は自然のトーンの訳案（`natural`）として、相手が求めていることは解説として返す
    case conversation
    /// 会話の返信を訳す（TRN-14）。原文は利用者が書いた返信で、会話（`conversation`）を言い回し・ていねいさの参考にして、
    /// 会話の相手の言語（訳す先）に訳す。訳は自然のトーンの訳案（`natural`）として返す
    case conversationReply(conversation: String)

    /// ログ・文字列表現に出す種類の名前。前の訳案などの本文は含めない
    public var logName: String {
      switch self {
      case .translate: "translate"
      case .adjust: "adjust"
      case .backTranslate: "backTranslate"
      case .simplify: "simplify"
      case .readPage: "readPage"
      case .proofread: "proofread"
      case .conversation: "conversation"
      case .conversationReply: "conversationReply"
      }
    }
  }

  /// 原文（選択テキスト）
  public let source: String
  /// 端末の中で判定した原文の言語。判定できなければ `nil`
  public let sourceLanguage: TextLanguage?
  /// 訳す先の言語
  public let targetLanguage: TextLanguage
  /// 求めるトーン（表示する順）。戻し訳では使わない
  public let tones: [TranslationTone]
  /// 前面のアプリのスタイル区分（CTX-01）。使わない設定なら `nil`
  public let style: RefinementStyle?
  /// 利用者の辞書語（表記を保つ）
  public let dictionaryTerms: [String]
  /// 利用者が「@」で打った・選んだ状況（相手・場面など）。利用者自身の指示として送る
  public let situation: String?
  public let kind: Kind
  /// 送信先。今は Claude だけ
  public let destination: CloudAIProviderKind
  /// 訳案と同じ1回の応答で、キーフレーズ（TRN-15）も求めるか。最初の翻訳（言語の切り替えを含む）でだけ使い、
  /// 追い調整・戻し訳では求めない（原文が変わらないため、前のキーフレーズをそのまま使う）
  public let includesKeyPhrases: Bool
  /// 翻訳スタイル（TRN-16）。訳す・言い直すときに使い、戻し訳では使わない（戻し訳は直訳寄りに戻すだけ）
  public let translationStyle: TranslationStyle
  /// 訳案ごとのヨミガナ（ひらがなの読み, TRN-16）も同じ1回の応答で求めるか。
  /// 訳す先が日本語で、訳す・言い直すときだけ使う（そのほかは `false` にする）
  public let includesReadings: Bool
  /// URL 翻訳（TRN-19）の続きを訳すときの、前回までの訳の終わりの部分（`TranslationPageLimits.continuationAnchorCharacters` 文字まで）。
  /// この続きから訳させる。ページの訳そのもので、利用者が求めた続きの訳にだけ使う。ほかの送信では `nil`
  public let pageContinuation: String?
  /// 利用者が選んだ・書いた文体の指示（TRN-14「文体を調整」）。利用者自身の指示として、訳す・言い直すときだけ送る。
  /// 空・上限を超える指示と、そのほかの種類では `nil`
  public let writingStyle: String?

  public init(
    source: String, sourceLanguage: TextLanguage?, targetLanguage: TextLanguage,
    tones: [TranslationTone] = TranslationTone.allCases, style: RefinementStyle? = nil,
    dictionaryTerms: [String] = [], situation: String? = nil, kind: Kind = .translate,
    destination: CloudAIProviderKind = .claude, includesKeyPhrases: Bool = false,
    translationStyle: TranslationStyle = .natural, includesReadings: Bool = false,
    pageContinuation: String? = nil, writingStyle: String? = nil
  ) {
    self.source = source
    self.sourceLanguage = sourceLanguage
    self.targetLanguage = targetLanguage
    // URL 翻訳・添削・会話・会話への返信は自然のトーンの本文だけを返す。頼み方と応答の組み立てがずれないよう、指定によらず自然にする
    switch kind {
    case .readPage, .proofread, .conversation, .conversationReply: self.tones = [.natural]
    default: self.tones = tones
    }
    self.style = style
    self.dictionaryTerms = dictionaryTerms
    self.situation = situation
    self.kind = kind
    self.destination = destination
    if case .translate = kind {
      self.includesKeyPhrases = includesKeyPhrases
    } else {
      self.includesKeyPhrases = false
    }
    self.translationStyle = translationStyle
    switch kind {
    case .translate, .adjust:
      self.includesReadings =
        includesReadings
        && TranslationLanguageCheck.isAlreadyInTarget(.language(.japanese), target: targetLanguage)
    case .backTranslate, .simplify, .readPage, .proofread, .conversation, .conversationReply:
      self.includesReadings = false
    }
    if case .readPage = kind, let pageContinuation,
      !pageContinuation.allSatisfy(\.isWhitespace)
    {
      // 前回の訳の終わりは、利用者が渡したリンクと同じ送信に載るため、中のリンク（ページ由来）は除いて送る
      // （Claude が利用者の渡していないリンクを読みに行かないように）
      self.pageContinuation = String(
        pageContinuation.suffix(TranslationPageLimits.continuationAnchorCharacters)
      ).replacing(#/(?i)(?:[a-z][a-z0-9+.\-]*:\/\/|www\.)[^\s)\]>」』]*/#, with: "")
    } else {
      self.pageContinuation = nil
    }
    let writingStyle = writingStyle?.trimmingCharacters(in: .whitespacesAndNewlines)
    switch kind {
    case .translate, .adjust, .conversationReply:
      self.writingStyle =
        writingStyle.flatMap {
          $0.isEmpty || $0.count > TranslationLimits.maxWritingStyleCharacters ? nil : $0
        }
    case .backTranslate, .simplify, .readPage, .proofread, .conversation:
      self.writingStyle = nil
    }
  }

  /// 送信に要る同意（翻訳の同意。整形・Edit・質問の同意では送らない, AC-06）
  public var transmission: CloudTransmission { .translation(destination) }

  /// 送れない依頼なら理由を返す（送る前に確かめ、送らない）
  public var issue: TranslationRequestIssue? {
    if source.allSatisfy(\.isWhitespace) { return .emptySource }
    if case .readPage = kind {
      // 状況・言語の判定は使わない。読めるリンクでなければ送らない
      return pageLink == nil ? .invalidLink : nil
    }
    if source.count > TranslationLimits.maxSourceCharacters { return .sourceTooLong }
    if let situation, situation.count > TranslationLimits.maxSituationCharacters {
      return .situationTooLong
    }
    switch kind {
    case .translate:
      if tones.isEmpty { return .noTones }
      if isAlreadyInTarget { return .alreadyInTarget }
    case .adjust(let previous, _):
      if tones.isEmpty { return .noTones }
      if isAlreadyInTarget { return .alreadyInTarget }
      if previous.isEmpty { return .noPreviousCandidates }
    case .backTranslate(let candidate), .simplify(let candidate):
      if candidate.text.allSatisfy(\.isWhitespace) { return .emptyCandidate }
      if candidate.text.count > TranslationLimits.maxSourceCharacters { return .sourceTooLong }
    case .conversation:
      if isAlreadyInTarget { return .alreadyInTarget }
    case .conversationReply(let conversation):
      // 返信は訳す先（相手の言語）と同じ言語で書いても送る（言い回しを会話に合わせて整える）
      if conversation.allSatisfy(\.isWhitespace) { return .emptySource }
      if conversation.count > TranslationLimits.maxSourceCharacters { return .sourceTooLong }
    case .readPage, .proofread:
      // 添削は同じ言語のまま直すため、訳す先の言語と同じでも送る
      break
    }
    return nil
  }

  /// URL 翻訳（TRN-19）で読ませるリンク。原文がリンク1つだけでなければ `nil`
  public var pageLink: TranslationPageLink? {
    TranslationPageLink(source)
  }

  /// 端末で判定した原文の言語が、すでに訳す先の言語か（TRN-03）。判定できなかった（`nil`）ときは送ってよい
  private var isAlreadyInTarget: Bool {
    guard let sourceLanguage else { return false }
    return TranslationLanguageCheck.isAlreadyInTarget(
      .language(sourceLanguage), target: targetLanguage)
  }

  /// 応答で求める区切りの一覧（表示する順）
  var expectedSections: [TranslationSection] {
    switch kind {
    case .translate, .adjust:
      tones.map(TranslationSection.tone) + [.note]
        + (includesReadings ? tones.map(TranslationSection.reading) : [])
        + (includesKeyPhrases ? [.keyPhrases] : [])
    case .backTranslate: [.backTranslation]
    case .simplify: [.plain]
    case .readPage: [.tone(.natural)]
    case .proofread, .conversation: [.tone(.natural), .note]
    case .conversationReply: [.tone(.natural)]
    }
  }
}

/// 送らなかった依頼の理由（TRN-08・09）
public enum TranslationRequestIssue: Hashable, Sendable {
  case emptySource
  /// 原文（戻し訳では訳案）が文字数の上限を超える
  case sourceTooLong
  /// 「@」の状況が文字数の上限を超える
  case situationTooLong
  case noTones
  /// 原文がすでに訳す先の言語（TRN-03）。別の言語を選べば送れる
  case alreadyInTarget
  /// 追い調整に前の訳案がない
  case noPreviousCandidates
  /// 戻し訳の訳案が空
  case emptyCandidate
  /// URL 翻訳（TRN-19）の原文が、読めるリンク1つではない（社内の住所・長すぎるリンクなど）
  case invalidLink
}

/// 応答の区切り
enum TranslationSection: Hashable, Sendable {
  case tone(TranslationTone)
  /// 短い解説
  case note
  /// 戻し訳
  case backTranslation
  /// わかりやすく（TRN-18）
  case plain
  /// キーフレーズ（TRN-15）。1行に1つの JSON
  case keyPhrases
  /// トーンごとの訳案のヨミガナ（TRN-16）。表示するだけ
  case reading(TranslationTone)

  var identifier: String {
    switch self {
    case .tone(let tone): tone.rawValue
    case .note: "note"
    case .backTranslation: "back"
    case .plain: "plain"
    case .keyPhrases: "phrases"
    case .reading(let tone): "reading-\(tone.rawValue)"
    }
  }

  init?(identifier: String) {
    switch identifier {
    case "note": self = .note
    case "back": self = .backTranslation
    case "plain": self = .plain
    case "phrases": self = .keyPhrases
    default:
      if identifier.hasPrefix("reading-") {
        guard let tone = TranslationTone(rawValue: String(identifier.dropFirst("reading-".count)))
        else { return nil }
        self = .reading(tone)
        return
      }
      guard let tone = TranslationTone(rawValue: identifier) else { return nil }
      self = .tone(tone)
    }
  }
}

// 原文・状況・訳案をログに出さないよう、文字列表現とリフレクションには文字数・件数だけを出す（TRN-11）
extension TranslationRequest: CustomStringConvertible, CustomReflectable {
  public var description: String {
    "TranslationRequest(sourceLength: \(source.count), target: \(targetLanguage), tones: \(tones.map(\.rawValue)), kind: \(kindName), keyPhrases: \(includesKeyPhrases), style: \(translationStyle.rawValue), readings: \(includesReadings), writingStyleLength: \(writingStyle?.count ?? 0))"
  }

  public var customMirror: Mirror {
    Mirror(
      self,
      children: [
        "sourceLength": source.count, "target": targetLanguage.rawValue, "kind": kindName,
        "situationLength": situation?.count as Any,
        "writingStyleLength": writingStyle?.count as Any,
      ])
  }

  private var kindName: String { kind.logName }
}

extension TranslationCandidate: CustomStringConvertible, CustomReflectable {
  public var description: String {
    "TranslationCandidate(tone: \(tone.rawValue), length: \(text.count))"
  }

  public var customMirror: Mirror {
    Mirror(self, children: ["tone": tone, "length": text.count])
  }
}
