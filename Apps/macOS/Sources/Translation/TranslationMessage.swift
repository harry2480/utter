import UtterAI
import UtterPersistence
import UtterText

/// 翻訳（2.8節, #441）の画面と通知の文言。原文・訳案は埋め込まない（TRN-11）
enum TranslationMessage {
  /// パネル・設定で選べる訳す先の言語（表示する順）
  static let languageChoices: [TextLanguage] = [
    .japanese, .english, .simplifiedChinese, .traditionalChinese, .korean, .spanish,
    TextLanguage(rawValue: "fr"), TextLanguage(rawValue: "de"),
  ]

  /// 言語の表示名。一覧にない言語は言語タグのまま出す
  static func name(of language: TextLanguage) -> String {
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

  /// 判定した原文の言語の表示。判定できなければ「言語を判定できません」
  static func sourceLanguageName(_ language: TextLanguage?) -> String {
    language.map(name(of:)) ?? "言語を判定できません"
  }

  /// トーンの表示名
  static func name(of tone: TranslationTone) -> String {
    switch tone {
    case .natural: "自然"
    case .polite: "ていねい"
    case .casual: "カジュアル"
    case .literal: "直訳寄り"
    }
  }

  /// キーフレーズの品詞のタグ（TRN-15）
  static func name(of partOfSpeech: TranslationPartOfSpeech) -> String {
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

  /// チップの表示名（TRN-06）
  /// AI モデルの選択の表示名（TRN-16）
  static func name(of tier: TranslationModelTier) -> String {
    switch tier {
    case .fast: "高速"
    case .accurate: "高精度"
    }
  }

  /// 訳し方の表示名（TRN-16）
  static func name(of style: TranslationStyleChoice) -> String {
    switch style {
    case .literal: "直訳"
    case .natural: "自然"
    }
  }

  /// ヨミガナの表示名（TRN-16）
  static func name(of reading: TranslationReadingChoice) -> String {
    switch reading {
    case .hidden: "表示しない"
    case .hiragana: "ひらがな"
    case .katakana: "カタカナ"
    }
  }

  static func name(of adjustment: TranslationAdjustment) -> String {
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

  /// 言い直しのチップの記号（SF Symbols）
  static func symbol(of adjustment: TranslationAdjustment) -> String {
    switch adjustment {
    case .moreCasual: "face.smiling"
    case .morePolite: "hands.clap"
    case .matterOfFact: "text.alignleft"
    case .catchy: "sparkles"
    case .shorter: "arrow.down.right.and.arrow.up.left"
    case .moreDetailed: "text.badge.plus"
    case .moreNative: "globe"
    case .lessMachineLike: "person"
    case .alternative: "bubble.left.and.bubble.right"
    }
  }

  /// わかりやすくできなかった理由。訳案はそのまま使える
  static func plainFailure(_ problem: TranslationProblem) -> String {
    problem == .failed ? "わかりやすくした文を取得できませんでした。「わかりやすく」を押し直すと、もう一度作ります。" : text(for: problem)
  }

  /// 言い直せなかった理由。前の訳案は残っている
  static func adjustmentFailure(_ problem: TranslationProblem) -> String {
    problem == .failed ? "言い直した訳案を取得できませんでした。前の訳案はそのまま使えます。" : text(for: problem)
  }

  /// 戻し訳できなかった理由
  static func backTranslationFailure(_ problem: TranslationProblem) -> String {
    problem == .failed ? "戻し訳を取得できませんでした。" : text(for: problem)
  }

  /// 続きの質問（TRN-17）の回答を得られなかった理由。届いた分は残っている
  static func followUpFailure(_ problem: TranslationProblem) -> String {
    problem == .failed ? "回答を取得できませんでした。もう一度質問すると送り直します。" : text(for: problem)
  }

  /// 続きの質問の候補の見出しの説明。訳案のトーンの名前を並べる（「別のトーンで訳す」, TRN-17）
  static func otherTonesNote(_ tones: [TranslationTone]) -> String {
    tones.map { name(of: $0) }.joined(separator: "・") + "の訳案に切り替えます（Tab）"
  }

  /// 「@」の状況の決まった候補（TRN-06）。直近に使った状況と並べて出す
  static let situationPresets = ["上司あて", "同僚あて（チャット）", "取引先へのメール", "友人あて", "SNS への投稿"]

  /// 状況が上限を超えているときの案内（TRN-09）
  static func situationTooLong(characters: Int) -> String {
    "状況は\(TranslationLimits.maxSituationCharacters)文字までです（いま\(characters)文字）。短くすると訳し直せます。"
  }

  /// 送れない・訳せなかった理由（例外8・10）
  static func text(for problem: TranslationProblem) -> String {
    switch problem {
    case .consentNotGranted:
      "翻訳する文を Claude へ送る許可がないため、送信しませんでした。設定の「AIと料金」の「Claude へ送ってよいもの」で、「翻訳」をオンにすると使えます。"
    case .apiKeyNotSet:
      "Claude API キーが保存されていないため、送信しませんでした。翻訳には Claude API キーが要ります。"
    case .apiKeyUnavailable: "Claude API キーを読み出せないため、送信しませんでした。"
    case .apiKeyRejected: "Claude API キーが受け付けられませんでした。保存したキーを確かめてください。"
    case .budgetExceeded: "今月の料金（推定）が月の上限に達するため、送信しませんでした。"
    case .budgetUnavailable:
      "月の上限に収まるかを確かめられないため、送信しませんでした。設定の「AIと料金」で、月の上限・モデルの単価・為替レートを確かめてください。"
    case .cloudUnavailable: "送信の設定（モデル名）を使えないため、送信しませんでした。"
    case .sourceTooLong:
      "選択したテキストが長すぎるため、送信しませんでした（\(TranslationLimits.maxSourceCharacters)文字まで）。"
    case .situationTooLong:
      "状況が長すぎるため、送信しませんでした（\(TranslationLimits.maxSituationCharacters)文字まで）。"
    case .sensitiveInput: "パスワード欄など、送信しない入力先になったため、送信しませんでした。"
    case .undeterminedFocus:
      "いまの入力先を確かめられないため、送信しませんでした。ほかのアプリの入力欄を押してから、「もう一度」を押してください。"
    case .questionTooLong:
      "質問が長すぎるため、送信しませんでした（\(TranslationFollowUpLimits.maxQuestionCharacters)文字まで）。"
    case .followUpLimitReached:
      "この翻訳で聞ける質問の上限（\(TranslationFollowUpLimits.maxTurns)往復・合わせて\(TranslationFollowUpLimits.maxConversationCharacters)文字）に達したため、送信しませんでした。"
    case .pageUnavailable:
      "リンクのページを読めませんでした。公開されていないページ・ログインが要るページ・中身を JavaScript で表示するページなどは読めません。"
    case .failed: "訳案を取得できませんでした。"
    case .cancelled: "翻訳を中断しました。届いた分は捨て、履歴にも残していません。"
    }
  }

  /// URL 翻訳（TRN-19）を初めて使うときの確認
  static let pageReadingConfirmation =
    "リンクを渡すと、Claude がそのページを読みに行き、本文を訳す先の言語に全文訳します。送るのはリンクだけで、ページの中身は Claude の側で読みます。共有リンクなど、リンクを知っていれば見られるページも読むため、人に見せたくないページのリンクは渡さないでください。読みに行くと、ページの長さに応じた費用がかかります（長いページは途中までの訳になります）。"

  /// 入力欄にリンクだけを打ったときの案内（TRN-19）
  static let pageLinkHint = "リンクを渡すと、Claude がそのページを読みに行きます"

  /// 設定を開くボタンの名前
  static func buttonTitle(for destination: PanelSettingsDestination) -> String {
    switch destination {
    case .consent: "送信の許可を開く…"
    case .apiKey: "API キーの設定を開く…"
    case .cloudCost: "料金の設定を開く…"
    case .translation: "翻訳の設定を開く…"
    }
  }

  /// パネルの外に出す通知
  static func text(for notice: TranslationNotice) -> String {
    switch notice {
    case .couldNotStart(let failure): text(for: failure)
    case .sessionInProgress:
      "音声入力・声で編集の処理中のため、翻訳を始めませんでした。終わってからもう一度押してください。"
    case .otherPanelOpen: "気軽に聞くのパネルを開いているため、翻訳を始めませんでした。"
    case .replaced(verified: true): "訳案で置き換えました。"
    case .replaced(verified: false): "訳案で置き換えましたが、反映を確認できませんでした。入力欄を確かめてください。"
    case .restored(verified: true): "原文に戻しました。"
    case .restored(verified: false): "原文に戻しましたが、反映を確認できませんでした。入力欄を確かめてください。"
    case .alreadyRestored: "すでに原文に戻っていたため、何もしませんでした。"
    case .selectionChangedSinceAsk:
      "聞くパネルで添えたときと選択が変わっているため（読めないときを含む）、翻訳を始めませんでした。訳すテキストを選び直してから始めてください。"
    case .openedWithoutSelection:
      "選択を確かめられなかったため、空の翻訳画面を開きました。訳したい文は、コピーして貼り付けると訳せます。"
    }
  }

  /// 始められなかった理由（例外9 を含む）
  static func text(for failure: SelectionCaptureFailure) -> String {
    switch failure {
    case .accessibilityNotTrusted:
      "アクセシビリティが許可されていないため、選択範囲を読めません。システム設定で utter を許可してください。"
    case .targetMissing: "入力欄が見つからないため、翻訳を始められません。"
    case .sensitiveInput: "パスワード欄など、読み取らない入力先のため翻訳を始めません。"
    case .noSelection: "訳すテキストを選択してから始めてください。"
    case .selectionUnreadable:
      "この入力欄では選択範囲を確かめられないため、翻訳を始められません。テキストをコピーしてから別の入力欄で試してください。"
    }
  }

  /// 置き換え・元に戻すをせずに退避した理由（例外5・6）
  static func text(for cause: SelectionReplacementFailure) -> String {
    switch cause {
    case .accessibilityNotTrusted: "アクセシビリティが許可されていないため、置き換えませんでした。"
    case .targetMissing: "入力欄が見つからないため、置き換えませんでした。"
    case .sensitiveInput: "パスワード欄など、書き込まない入力先のため置き換えませんでした。"
    case .selectionChanged: "選択していたテキストが変わっていたため、置き換えませんでした。"
    case .cannotReselect: "選択範囲を選び直せなかったため、置き換えませんでした。"
    case .replacementFailed: "入力欄に反映できなかったため、置き換えませんでした。"
    case .changedSinceCommit: "置き換えた後にテキストが書き換えられていたため、元に戻しませんでした。"
    }
  }
}
