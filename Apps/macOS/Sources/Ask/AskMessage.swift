import UtterAI

/// 気軽に聞く（2.9節, #446）の画面と通知の文言。質問・回答・添えた文は埋め込まない（ASK-10）
enum AskMessage {
  /// 送れなかった・回答を得られなかった理由
  static func text(for problem: AskProblem) -> String {
    switch problem {
    case .consentNotGranted:
      "質問を Claude へ送る許可がないため、送りませんでした。設定の「AIと料金」の「Claude へ送ってよいもの」で、「質問」をオンにすると送れます。"
    case .apiKeyNotSet:
      "Claude API キーが保存されていないため、送りませんでした。文章を整えるのに ChatGPT を使っているときも、質問には Claude API キーが要ります。"
    case .apiKeyUnavailable:
      "Claude API キーを読み出せないため、送りませんでした。Mac のロックを解除してから、もう一度送ってください。"
    case .apiKeyRejected:
      "Claude API キーが受け付けられませんでした。API キーを確かめてください。"
    case .budgetExceeded:
      "今月の料金（推定）が月の上限に達するため、送りませんでした。"
    case .budgetUnavailable:
      "月の上限に収まるかを確かめられないため、送りませんでした。設定の「AIと料金」で、月の上限・モデルの単価・為替レートを確かめてください。"
    case .cloudUnavailable:
      "送信の設定（モデル名など）を使えないため、送りませんでした。"
    case .limit(let issue):
      text(for: issue)
    case .sensitiveInput:
      "パスワード欄・機密アプリ・「utter を使わないアプリ」が前面にあるため（判定できないときを含む）、送りませんでした。"
    case .failed:
      "回答を得られませんでした。通信を確かめて、もう一度送ってください。"
    }
  }

  /// 文字数・往復数の上限（ASK-07）
  static func text(for issue: AskRequestIssue) -> String {
    switch issue {
    case .emptyQuestion: "質問を入力してください。"
    case .questionTooLong:
      "質問が長すぎるため、送りませんでした（\(AskLimits.maxQuestionCharacters.formatted()) 文字まで）。"
    case .attachmentsTooLong:
      "添えた文が長すぎるため、送りませんでした（合わせて \(AskLimits.maxAttachmentCharacters.formatted()) 文字まで）。"
    case .tooManyTurns:
      "1つの会話で続けて質問できるのは \(AskLimits.maxTurns) 往復までです。パネルを閉じて、新しい会話で質問してください。"
    case .conversationTooLong:
      "会話が長すぎるため、送りませんでした（合わせて \(AskLimits.maxConversationCharacters.formatted()) 文字まで）。パネルを閉じて、新しい会話で質問してください。"
    }
  }

  /// 添えようとして読めなかった・読まなかった理由
  static func text(for problem: AskAttachmentProblem) -> String {
    switch problem {
    case .sensitiveInput:
      "パスワード欄・機密アプリ・「utter を使わないアプリ」が前面にあるため（判定できないときを含む）、読みませんでした。"
    case .accessibilityNotTrusted:
      "選択テキストを読むには、アクセシビリティの許可が要ります。"
    case .noSelection: "選択しているテキストがありません。"
    case .selectionUnreadable: "選択テキストを読めませんでした。"
    case .clipboardEmpty: "クリップボードに文字列がありません。"
    case .tooLong:
      "添える文が長すぎます（合わせて \(AskLimits.maxAttachmentCharacters.formatted()) 文字まで）。"
    }
  }

  /// 翻訳へ渡せない理由（ASK-09, #447）。渡せるときは `nil`
  static func text(for availability: AskTranslationAvailability) -> String? {
    switch availability {
    case .available: nil
    case .disabled: "翻訳がオフのため、翻訳へ渡せません。設定の「翻訳」でオンにすると渡せます。"
    case .consentNotGranted:
      "翻訳する文を Claude へ送る許可がないため、翻訳へ渡せません。設定の「AIと料金」の「Claude へ送ってよいもの」で、「翻訳」をオンにすると渡せます。"
    }
  }

  /// 通知
  static func text(for notice: AskNotice) -> String {
    switch notice {
    case .sensitiveInput:
      "パスワード欄・機密アプリ・「utter を使わないアプリ」が前面にあるため（判定できないときを含む）、聞くパネルを開きませんでした。"
    case .sessionInProgress:
      "音声入力・声で編集の処理中のため、聞くパネルを開きませんでした。終わってからもう一度押してください。"
    case .otherPanelOpen: "翻訳のパネルを開いているため、聞くパネルを開きませんでした。"
    case .inserted(verified: true): "回答を入力欄に入れました。"
    case .inserted(verified: false): "回答を入力欄に入れましたが、反映を確認できませんでした。入力欄を確かめてください。"
    }
  }

  /// 設定を開くボタンの文言
  static func buttonTitle(for destination: PanelSettingsDestination) -> String {
    TranslationMessage.buttonTitle(for: destination)
  }

  /// 添えた文の種類の表示名
  static func name(of kind: AskAttachment.Kind) -> String {
    switch kind {
    case .selection: "選択テキスト"
    case .clipboard: "クリップボード"
    }
  }
}
