import Foundation

/// キーフレーズの品詞（TRN-15）。rawValue は応答の JSON で使う識別子で、変えない。知らない識別子は `other` にする
public enum TranslationPartOfSpeech: String, Hashable, Sendable, CaseIterable, Codable {
  /// 熟語・決まった言い回し
  case idiom
  case noun
  case verb
  case adjective
  case adverb
  case preposition
  case conjunction
  case pronoun
  case interjection
  case other
}

/// 訳した文の中の、覚えておくとよい語・熟語（TRN-15）。訳案と同じ1回の応答で届く。
///
/// 表示するだけで、置き換え・コピーの対象にはしない。原文・訳案から取った語を持つため、記録・ログ出力しない
/// （文字列表現・リフレクションでは件数・文字数だけを出す, TRN-11）
public struct TranslationKeyPhrase: Hashable, Sendable {
  /// 品詞ごとの意味（日本語）
  public struct Meaning: Hashable, Sendable {
    public let partOfSpeech: TranslationPartOfSpeech
    public let text: String

    public init(partOfSpeech: TranslationPartOfSpeech, text: String) {
      self.partOfSpeech = partOfSpeech
      self.text = text
    }
  }

  /// 例文と、その日本語訳
  public struct Example: Hashable, Sendable {
    public let sentence: String
    public let translation: String

    public init(sentence: String, translation: String) {
      self.sentence = sentence
      self.translation = translation
    }
  }

  /// 語・熟語
  public let phrase: String
  /// よく使う語か（「頻出」の印）
  public let isFrequent: Bool
  /// 発音記号。なければ `nil`
  public let pronunciation: String?
  /// 品詞ごとの意味（1つ以上）
  public let meanings: [Meaning]
  /// 例文。なければ `nil`
  public let example: Example?
  /// 類語
  public let synonyms: [String]

  public init(
    phrase: String, isFrequent: Bool = false, pronunciation: String? = nil, meanings: [Meaning],
    example: Example? = nil, synonyms: [String] = []
  ) {
    self.phrase = phrase
    self.isFrequent = isFrequent
    self.pronunciation = pronunciation
    self.meanings = meanings
    self.example = example
    self.synonyms = synonyms
  }
}

/// キーフレーズの個数と長さの上限（TRN-15。暫定）。応答のトークンと費用を抑えるため、超えたものは捨てる
public enum TranslationKeyPhraseLimits {
  /// 1回の翻訳で出すキーフレーズの数
  public static let maxPhrases = 5
  /// 語・熟語の文字数
  public static let maxPhraseCharacters = 60
  /// 発音記号の文字数
  public static let maxPronunciationCharacters = 80
  /// 1つの語の意味の数
  public static let maxMeanings = 3
  /// 意味1つの文字数
  public static let maxMeaningCharacters = 80
  /// 例文・例文の訳の文字数
  public static let maxExampleCharacters = 200
  /// 類語の数
  public static let maxSynonyms = 5
  /// 類語1つの文字数
  public static let maxSynonymCharacters = 40
  /// キーフレーズのために、応答の上限（max_tokens）へ足すトークン数。予算の予約（見込みの出力）にもそのまま入る
  public static let outputTokenAllowance = 1_536
}

/// キーフレーズの区切りの本文（1行に1つの JSON）を読み、上限に合うものだけを返す（TRN-15）。
///
/// キーフレーズは表示するだけのため、壊れていても訳案は捨てない。1行ずつ読み、
/// - JSON として読めない行・必須の項目（語・意味）が欠けた・長すぎる行は、その1つだけを捨てる
/// - 任意の項目（発音・例文・類語）が長すぎる・欠けているときは、その項目だけを捨てる
/// - 意味・類語・キーフレーズの数が上限を超えたら、先頭から上限までにする。同じ語は最初の1つだけにする
enum TranslationKeyPhraseParser {
  /// 応答の1行の形
  private struct Line: Decodable {
    struct Meaning: Decodable {
      let pos: String?
      let text: String?
    }

    struct Example: Decodable {
      let text: String?
      let translation: String?
    }

    let phrase: String?
    let frequent: Bool?
    let pronunciation: String?
    let meanings: [Meaning]?
    let example: Example?
    let synonyms: [String]?
  }

  /// 書きかけで打ち切られた行は JSON として読めないため、ほかの読めない行と同じく捨てる
  static func parse(_ text: String) -> [TranslationKeyPhrase] {
    let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
    var result: [TranslationKeyPhrase] = []
    var seen: Set<String> = []
    for line in lines {
      guard result.count < TranslationKeyPhraseLimits.maxPhrases else { break }
      guard let phrase = phrase(from: String(line)),
        seen.insert(phrase.phrase.lowercased()).inserted
      else { continue }
      result.append(phrase)
    }
    return result
  }

  private static func phrase(from line: String) -> TranslationKeyPhrase? {
    let json = trimmed(line)
    guard json.hasPrefix("{"),
      let decoded = try? JSONDecoder().decode(Line.self, from: Data(json.utf8))
    else { return nil }
    guard let phrase = usable(decoded.phrase, limit: TranslationKeyPhraseLimits.maxPhraseCharacters)
    else { return nil }
    let meanings = (decoded.meanings ?? []).compactMap { meaning -> TranslationKeyPhrase.Meaning? in
      guard
        let text = usable(meaning.text, limit: TranslationKeyPhraseLimits.maxMeaningCharacters)
      else { return nil }
      let partOfSpeech =
        meaning.pos.flatMap { TranslationPartOfSpeech(rawValue: trimmed($0).lowercased()) }
        ?? .other
      return TranslationKeyPhrase.Meaning(partOfSpeech: partOfSpeech, text: text)
    }
    // 意味の1つでも長すぎるなら、応答が崩れているとみなしてその語を捨てる
    guard !meanings.isEmpty, meanings.count == (decoded.meanings ?? []).count else { return nil }
    let example: TranslationKeyPhrase.Example? = decoded.example.flatMap { example in
      guard
        let sentence = usable(example.text, limit: TranslationKeyPhraseLimits.maxExampleCharacters),
        let translation = usable(
          example.translation, limit: TranslationKeyPhraseLimits.maxExampleCharacters)
      else { return nil }
      return TranslationKeyPhrase.Example(sentence: sentence, translation: translation)
    }
    var synonymSeen: Set<String> = [phrase.lowercased()]
    let synonyms = (decoded.synonyms ?? [])
      .compactMap { usable($0, limit: TranslationKeyPhraseLimits.maxSynonymCharacters) }
      .filter { synonymSeen.insert($0.lowercased()).inserted }
    return TranslationKeyPhrase(
      phrase: phrase, isFrequent: decoded.frequent ?? false,
      pronunciation: usable(
        decoded.pronunciation, limit: TranslationKeyPhraseLimits.maxPronunciationCharacters),
      meanings: Array(meanings.prefix(TranslationKeyPhraseLimits.maxMeanings)),
      example: example,
      synonyms: Array(synonyms.prefix(TranslationKeyPhraseLimits.maxSynonyms)))
  }

  /// 前後の空白を除き、空でなく、改行を含まず、上限以内なら返す
  private static func usable(_ value: String?, limit: Int) -> String? {
    guard let value else { return nil }
    let text = trimmed(value)
    guard !text.isEmpty, text.count <= limit, !text.contains(where: \.isNewline) else {
      return nil
    }
    return text
  }

  private static func trimmed(_ text: String) -> String {
    text.trimmingCharacters(in: .whitespacesAndNewlines)
  }
}

// 原文・訳案から取った語をログに出さないよう、文字列表現とリフレクションには数・文字数だけを出す（TRN-11）
extension TranslationKeyPhrase: CustomStringConvertible, CustomReflectable {
  public var description: String {
    "TranslationKeyPhrase(phraseLength: \(phrase.count), meanings: \(meanings.count), "
      + "hasExample: \(example != nil), synonyms: \(synonyms.count))"
  }

  public var customMirror: Mirror {
    Mirror(
      self,
      children: [
        "phraseLength": phrase.count, "meanings": meanings.count, "hasExample": example != nil,
        "synonyms": synonyms.count,
      ])
  }
}

extension TranslationKeyPhrase.Meaning: CustomStringConvertible, CustomReflectable {
  public var description: String {
    "Meaning(partOfSpeech: \(partOfSpeech.rawValue), length: \(text.count))"
  }

  public var customMirror: Mirror {
    Mirror(self, children: ["partOfSpeech": partOfSpeech, "length": text.count])
  }
}

extension TranslationKeyPhrase.Example: CustomStringConvertible, CustomReflectable {
  public var description: String {
    "Example(sentenceLength: \(sentence.count), translationLength: \(translation.count))"
  }

  public var customMirror: Mirror {
    Mirror(
      self, children: ["sentenceLength": sentence.count, "translationLength": translation.count])
  }
}
