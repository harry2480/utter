import UtterAI
import UtterPersistence
import UtterText

/// 翻訳タブ（12.10節）の文言。原文・訳案・質問は埋め込まない（TRN-11）
public enum TranslationScreenText {
  /// 選べる訳す先の言語（表示する順。macOS の翻訳と同じ）
  public static let languageChoices: [TextLanguage] = [
    .japanese, .english, .simplifiedChinese, .traditionalChinese, .korean, .spanish,
    TextLanguage(rawValue: "fr"), TextLanguage(rawValue: "de"),
  ]

  /// 言語の表示名。一覧にない言語は言語タグのまま出す
  public static func name(of language: TextLanguage) -> String {
    switch language.rawValue.lowercased() {
    case "ja": "日本語"
    case "en": "英語"
    case "zh-hans": "中国語（簡体字）"
    case "zh-hant": "中国語（繁体字）"
    case "ko": "韓国語"
    case "es": "スペイン語"
    case "fr": "フランス語"
    case "de": "ドイツ語"
    default: language.rawValue
    }
  }

  /// 判定した原文の言語の表示
  public static func sourceLanguageName(_ language: TextLanguage?) -> String {
    language.map(name(of:)) ?? "言語を判定できません"
  }

  /// トーンの表示名
  public static func name(of tone: TranslationTone) -> String {
    switch tone {
    case .natural: "自然"
    case .polite: "ていねい"
    case .casual: "カジュアル"
    case .literal: "直訳寄り"
    }
  }

  /// 言い直しのチップの表示名（TRN-06。macOS の翻訳ウィンドウと同じ）
  public static func name(of adjustment: TranslationAdjustment) -> String {
    switch adjustment {
    case .moreCasual: "カジュアルに"
    case .morePolite: "ていねいに"
    case .matterOfFact: "淡々と"
    case .catchy: "キャッチーに"
    case .shorter: "もう少し短く"
    case .moreDetailed: "より詳しく"
    case .moreNative: "ネイティブらしく自然に"
    case .lessMachineLike: "AIっぽさを消して"
    case .alternative: "他の言い方は？"
    }
  }

  /// AI モデルの表示名（TRN-16）
  public static func name(of tier: TranslationModelTier) -> String {
    switch tier {
    case .fast: "高速"
    case .accurate: "高精度"
    }
  }

  /// 翻訳スタイルの表示名（TRN-16）
  public static func name(of style: TranslationStyleChoice) -> String {
    switch style {
    case .literal: "直訳"
    case .natural: "自然"
    }
  }

  /// ヨミガナの表示名（TRN-16）
  public static func name(of reading: TranslationReadingChoice) -> String {
    switch reading {
    case .hidden: "表示しない"
    case .hiragana: "ひらがな"
    case .katakana: "カタカナ"
    }
  }

  /// 品詞の表示名（TRN-15）
  public static func name(of partOfSpeech: TranslationPartOfSpeech) -> String {
    switch partOfSpeech {
    case .idiom: "熟語"
    case .noun: "名詞"
    case .verb: "動詞"
    case .adjective: "形容詞"
    case .adverb: "副詞"
    case .preposition: "前置詞"
    case .conjunction: "接続詞"
    case .pronoun: "代名詞"
    case .interjection: "間投詞"
    case .other: "その他"
    }
  }

  /// 送れなかった・訳せなかった理由（TRN-08）
  public static func text(for problem: TranslationScreenProblem) -> String {
    switch problem {
    case .consentNotGranted:
      "翻訳の送信に同意していないため、送信しませんでした。設定の「送信の同意」で「翻訳」に同意すると使えます。"
    case .apiKeyNotSet:
      "Claude API キーが保存されていないため、送信しませんでした。翻訳には Claude API キーが要ります。"
    case .apiKeyUnavailable: "Claude API キーを読み出せないため、送信しませんでした。"
    case .apiKeyRejected: "Claude API キーが受け付けられませんでした。保存したキーを確かめてください。"
    case .budgetExceeded: "月次予算の上限に達するため、送信しませんでした。"
    case .budgetUnavailable:
      "予算の上限を確かめられないため、送信しませんでした。月次予算と単価表を確かめてください。"
    case .configurationUnavailable: "送信の設定（モデル名）を使えないため、送信しませんでした。"
    case .sourceTooLong:
      "文が長すぎるため、送信しませんでした（\(TranslationLimits.maxSourceCharacters)文字まで）。"
    case .situationTooLong:
      "文脈が長すぎるため、送信しませんでした（\(TranslationLimits.maxSituationCharacters)文字まで）。"
    case .questionTooLong:
      "質問が長すぎるため、送信しませんでした（\(TranslationFollowUpLimits.maxQuestionCharacters)文字まで）。"
    case .tooManyFollowUps: "続けて質問できる回数の上限に達しました。あたらしく翻訳してください。"
    case .alreadyInTarget: "原文はすでに訳す先の言語です。上で別の言語を選ぶと訳せます。"
    case .sensitiveInput: "送信しない入力先と判定したため、送信しませんでした。"
    case .linkAsConversation: "リンクは会話として訳せません。やり取りの本文を貼り付けてください。"
    case .stopped: "中断しました。"
    case .failed: "訳案を取得できませんでした。もう一度押すと送り直します。"
    }
  }
}

/// 送れなかった・訳せなかった理由（TRN-08）。本文は持たない
public enum TranslationScreenProblem: Hashable, Sendable {
  case consentNotGranted
  case apiKeyNotSet
  case apiKeyUnavailable
  case apiKeyRejected
  case budgetExceeded
  case budgetUnavailable
  case configurationUnavailable
  case sourceTooLong
  /// 「@」の文脈が長すぎる（TRN-09）
  case situationTooLong
  case questionTooLong
  case tooManyFollowUps
  case alreadyInTarget
  case sensitiveInput
  /// 会話を翻訳の入力がリンクだけ（iTRN-13。リンクは会話として訳さない）
  case linkAsConversation
  case stopped
  case failed

  init(_ reason: CloudTranslationUnavailable) {
    switch reason {
    case .configurationUnavailable: self = .configurationUnavailable
    case .consentNotGranted: self = .consentNotGranted
    case .apiKeyNotSet: self = .apiKeyNotSet
    case .apiKeyUnavailable: self = .apiKeyUnavailable
    case .budgetUnavailable: self = .budgetUnavailable
    case .cancelled: self = .stopped
    }
  }

  init(_ failure: TranslationFailure) {
    switch failure {
    case .request(.sourceTooLong): self = .sourceTooLong
    case .request(.alreadyInTarget): self = .alreadyInTarget
    case .request(.situationTooLong): self = .situationTooLong
    case .request: self = .failed
    case .stream(let failure): self.init(failure)
    case .validation: self = .failed
    }
  }

  init(_ failure: TranslationFollowUpFailure) {
    switch failure {
    case .request(.questionTooLong): self = .questionTooLong
    case .request(.tooManyTurns), .request(.conversationTooLong): self = .tooManyFollowUps
    case .request: self = .failed
    case .stream(let failure): self.init(failure)
    case .emptyAnswer: self = .failed
    }
  }

  init(_ failure: AIStreamFailure) {
    switch failure {
    case .consentNotGranted: self = .consentNotGranted
    case .sensitiveInputSuppressed: self = .sensitiveInput
    case .provider(.budgetExceeded): self = .budgetExceeded
    case .provider(.budgetUnverifiable): self = .budgetUnavailable
    case .provider(.authenticationExpired): self = .apiKeyRejected
    default: self = .failed
    }
  }
}
