import UtterCore
import UtterPersistence

/// キーボードに表示する文言。判定は UtterCore / UtterPersistence が行い、ここは表示する文字列にするだけ。
///
/// 本文は含めない（プレビューの本文は画面に表示するだけで、ここでは扱わない）。
enum KeyboardMessages {
  static func notice(_ notice: KeyboardNotice) -> String {
    let message: String
    switch notice {
    case .restrictedInputField(let restrictions):
      message = "\(restrictionDescription(restrictions))では、音声入力の結果を挿入しません。"
    case .fullAccessRequired:
      message = "フルアクセスが無効なため、本体アプリの結果とキーボードの設定を読めません（文字入力は既定の設定で、学習しません）。"
    case .sharedContainerUnavailable:
      message = "本体アプリの結果を読めません（App Group の署名・設定の不備）。"
    case .sharingNotConfigured:
      message = "このビルドでは本体アプリでの共有が未設定のため、結果を表示しません。"
    case .permissionDenied(let permission):
      message = "本体アプリで\(permissionName(permission))が許可されていないため、録音・認識できません。"
    case .speechModelNotDownloaded:
      message = "音声認識モデルが未取得のため、認識できません。"
    case .speechModelNotDownloadedOffline:
      message = "音声認識モデルが未取得で、オフラインのため取得もできません。"
    case .cloudRefinementOffline:
      message = "オフラインのため、Claude で整形できません。文体が「そのまま」以外では話しても入力せず、認識した文は本体アプリでコピーできます。"
    }
    let remedies = notice.remedies.map(remedy)
    return ([message] + remedies.map { "→ \($0)" }).joined(separator: "\n")
  }

  static func remedy(_ remedy: KeyboardRemedy) -> String {
    switch remedy {
    case .switchToSystemKeyboard:
      "地球儀キーで標準キーボードに切り替えてください"
    case .enableFullAccess:
      "設定アプリでフルアクセスをオンにしてください（「\(showFullAccessSteps)」で手順を表示します）"
    case .reinstallWithValidSigning:
      "本体アプリとキーボードを、App Group を含む同じ署名で入れ直してください"
    case .rebuildWithAppGroup:
      "Config/Local.xcconfig で App Group を設定してビルドし直してください"
    case .allowPermission(let permission):
      "設定 > utter で\(permissionName(permission))を許可してください"
    case .downloadSpeechModel:
      "本体アプリで音声認識モデルを取得してください"
    case .connectToNetwork:
      "ネットワークに接続してください"
    }
  }

  static func preview(_ preview: SharedResultPreview) -> String {
    switch preview {
    case .notFound:
      "本体アプリの結果はありません。"
    case .insertable:
      "本体アプリの結果です。挿入先を確かめてから「挿入」を押してください。"
    case .needsConfirmation:
      "前回の挿入を確認できませんでした。入力欄に入っていれば「入っていた」、入っていなければ「もう一度入れる」を押してください（自動ではやり直しません）。"
    case .notInsertable(let reason):
      notInsertable(reason)
    }
  }

  /// 表示している間に有効期限を過ぎた
  static let previewExpiredWhileShown = "結果の有効期限が切れたため、挿入しません。本体アプリでもう一度録音してください。"

  /// 有効期限までの残り時間（iOS-IPC-02）
  static func remaining(minutes: Int) -> String {
    "あと \(minutes) 分"
  }

  /// フルアクセスをオンにする手順（iAC-07）。設定アプリは開かず、手順を表示するだけ
  static let fullAccessSteps =
    "1. ホーム画面から「設定」アプリを開く\n"
    + "2. 「一般」→「キーボード」→「キーボード」→「utter」の順にタップする\n"
    + "3. 「フルアクセスを許可」をオンにする\n"
    + "4. このアプリに戻り、utter キーボードを表示し直す"

  static let showFullAccessSteps = "オンにする手順を見る"

  static let hideFullAccessSteps = "手順を閉じる"

  // MARK: 待機セッションの録音（iOS-03〜06）

  /// 待機していないときの、マイクのボタンの下の案内（iOS-03・iOS-04, #267）
  static let standbyStartHint = "開いたら戻ってもう一度タップ"

  /// マイクのボタンの表示。待機していないときは本体アプリを開く
  static func micTitle(_ state: KeyboardStandbyState) -> String {
    switch state {
    case .unavailable: "🎤 本体アプリで録音"
    case .ready, .inserted, .failed, .resultReady, .insertionUnknown: "🎤 録音を始める"
    case .starting: "🎤 開始しています…"
    case .recording: "⏹ 止めて挿入"
    case .processing: "文字にしています…"
    }
  }

  /// 録音の状態の案内。案内が要らない状態は `nil`
  /// - Parameter resumed: キーボードが閉じる前から続いている録音を引き継いだか（#267）
  static func standbyStatus(_ state: KeyboardStandbyState, resumed: Bool = false) -> String? {
    switch state {
    case .unavailable, .ready, .starting: nil
    case .recording where resumed:
      "閉じる前からの録音を続けています。話し終えたら押してください。結果は、確かめてから入れます。"
    case .recording: "録音中です。話し終えたらもう一度押してください。"
    case .processing: "文字にしています。"
    // 結果の確認・挿入後は画面の見出しとボタンで分かるため、文は出さない（スクロールさせない）
    case .resultReady, .inserted: nil
    case .insertionUnknown: "挿入できたか確認できません。下で確かめてください。"
    case .failed(let failure): standbyFailure(failure)
    }
  }

  /// 録音中の注意書き。閉じても録音を続ける設定なら、閉じても捨てないことを伝える（#267）
  static func recordingCaption(keepsRecordingWhenClosed: Bool) -> String {
    keepsRecordingWhenClosed
      ? "閉じても録音は続きます。戻って止めてください"
      : "閉じるとこの録音は捨てます"
  }

  /// 声で直す録音中の案内
  static let revisionRecordingTitle = "直し方を話してください（例: 会議を打ち合わせに変えて）"

  /// 最後に入れた文章を取り消した
  static let insertionUndone = "入れた文章を取り消しました。"

  /// 入れた後に入力欄が変わったため、取り消さなかった
  static let insertionNotUndone = "入れた後に入力欄が変わったため、取り消していません。"

  /// 処理中の注意書き
  static let processingCaption = "閉じても結果は残ります"

  static func standbyFailure(_ failure: KeyboardStandbyFailure) -> String {
    switch failure {
    case .host(let reason):
      switch reason {
      case .keyboardDismissed, .keyboardHeartbeatLost: "録音を捨てました。もう一度押してください。"
      case .captureLimitExceeded: "録音の上限を超えたため、録音を捨てました。"
      case .interrupted: "着信などで途切れたため、録音を捨てました。"
      case .supersededBySession: "別の録音が始まったため、録音を捨てました。"
      case .standbyEnded: "本体アプリの待機が終わったため、録音を捨てました。"
      case .deviceLocked: "画面がロックされたため、録音を捨てました。"
      case .noSpeech: "話した内容を認識できませんでした。"
      case .processingFailed: "文字にできませんでした。本体アプリで確かめてください。"
      case .refinementNotConfigured:
        "Claude の設定（同意・API キー・予算の単価表など）が足りないため、入れていません。utter で確かめてください。"
      case .refinementFailed: "Claude で整形できなかったため、入れていません。utter を開くと理由と話した文を確かめられます。"
      case .revisionFailed: "Claude で直せませんでした。直す前の文章はそのまま残っています。utter を開くと理由を確かめられます。"
      case .revisionTargetMissing: "直す文章が見つかりませんでした（入れた・消されたなど）。"
      case .composeUnavailable:
        "Compose を使えないため、録音しませんでした。utter の設定で、送信の同意と API キーを確かめてください。"
      }
    case .hostLost: "本体アプリの待機が途絶えました。本体アプリで待機を始め直してください。"
    case .startTimedOut: "本体アプリが応えませんでした。本体アプリで待機を始め直してください。"
    case .insertFailed: "挿入できませんでした。結果は挿入候補に残っています。"
    }
  }

  static let previewLoading = "本体アプリの結果を読み込んでいます…"

  static let previewLoadFailed = "本体アプリの結果を読めませんでした。「更新」で読み直してください。"

  static func outcome(_ outcome: SharedResultInsertionOutcome?) -> String {
    switch outcome {
    case .inserted:
      "挿入しました。"
    case .insertionUnknown:
      "挿入を確認できませんでした。入力欄を確かめて「入っていた」か「もう一度入れる」を選んでください（自動ではやり直しません）。"
    case .notInserted(let reason):
      notInsertable(reason)
    case .notFound:
      "本体アプリの結果はありません。"
    case nil:
      "結果を読み書きできなかったため、挿入していません。"
    }
  }

  /// 「消す」「入っていた」の結果
  static func dismissal(
    _ outcome: SharedResultDismissalOutcome?, action: SharedResultKeyboardAction
  ) -> String {
    switch outcome {
    case .dismissed:
      action == .confirmInserted ? "挿入済みにしました。" : "消しました。本体アプリでも使えません。"
    case .notDismissed(.inProgress):
      "挿入中のため、変更していません。"
    case .notDismissed(.insertable):
      "挿入を確認できない結果ではないため、変更していません。"
    case .notDismissed(let reason):
      notInsertable(reason)
    case .conflicted:
      "別の操作と重なったため、変更していません。「更新」で読み直してください。"
    case .notFound:
      "本体アプリの結果はありません。"
    case nil:
      "結果を読み書きできなかったため、変更していません。"
    }
  }

  static let restrictedAtInsertion = "この入力欄では挿入しません。地球儀キーで標準キーボードに切り替えてください。"

  /// 本体アプリへの移動と、元のアプリへの手動復帰の案内（iOS-03, iAC-05）
  static let hostAppGuide =
    "音声入力は本体アプリ「utter」で録音します。画面下端を左右にスワイプするか App スイッチャーで utter に切り替え、"
    + "録音が終わったらこのアプリに戻って utter キーボードから挿入してください。"

  /// 共有結果を表示できない状態での案内。キーボードから挿入できるとは書かない
  static let hostAppGuideWithoutSharing =
    "音声入力は本体アプリ「utter」で録音します。画面下端を左右にスワイプするか App スイッチャーで utter に切り替えてください。"

  static let hostAppOpenFailed = "本体アプリを開けませんでした。上の手順で手動で切り替えてください。"

  private static func notInsertable(_ reason: SharedResultInsertability) -> String {
    switch reason {
    case .insertable, .needsConfirmation:
      "挿入できます。"
    case .expired:
      "結果の有効期限が切れたため、挿入しません。本体アプリでもう一度録音してください。"
    case .consumed:
      "この結果は挿入済みです。"
    case .sessionMismatch:
      "待っている録音の結果ではないため、挿入しません。"
    case .inProgress:
      "挿入中です。"
    case .invalidTimestamp:
      "端末の時刻が結果の作成時より前のため、挿入しません。"
    }
  }

  private static func restrictionDescription(_ restrictions: Set<KeyboardFieldRestriction>)
    -> String
  {
    if restrictions.contains(.secureTextEntry) {
      return "パスワードなどの入力欄"
    }
    if restrictions.contains(.phoneNumber) {
      return "電話番号の入力欄"
    }
    return "種類を確認できない入力欄"
  }

  private static func permissionName(_ permission: HostAppPermission) -> String {
    switch permission {
    case .microphone: "マイク"
    case .speechRecognition: "音声認識"
    }
  }

  // MARK: Compose（iOS-11）

  /// Compose の録音中の案内
  static let composeRecordingTitle = "何を書くか話してください"
  /// Compose の処理中
  static let composeProcessingTitle = "書いています…"
  /// 下書きのプレビューの案内
  static let composeDraftPreview = "作った文章です。確かめてから入れてください。"
  /// 文章を作れなかったときの案内（指示だけを残した）
  static let composeInstructionOnly =
    "Claude で文章を作れませんでした。話した指示をそのまま入れることもできます。utter を開くと理由を確かめられます。"
  /// Compose を使えないときの理由と案内
  static func composeUnavailable(_ availability: ComposeAvailability) -> String? {
    switch availability {
    case .available: nil
    case .consentNotGranted:
      "Compose の送信に同意していないため、使えません。utter の設定の「クラウド送信の同意」で変えられます。"
    case .apiKeyNotSet: "Claude API キーを設定していないため、Compose を使えません。utter の設定で設定できます。"
    }
  }

  // MARK: 最近の履歴（iOS-HIST-04）

  /// 履歴の一覧の見出し
  static let recentHistoryTitle = "最近の履歴（選ぶと入れます）"
  /// 選んだ履歴を入れた結果
  static func recentHistoryOutcome(_ outcome: KeyboardRecentHistoryPicker.Outcome) -> String? {
    switch outcome {
    case .inserted: "履歴を入れました。"
    case .unconfirmed: "入ったか確かめられませんでした。入力欄を確かめてください。"
    case .expired: "保存期間を過ぎたため、入れませんでした。"
    case .busy: nil
    }
  }

  /// 入力方式の名前（上の行の切り替えのボタンに出す）
  static func inputStyleName(_ style: KeyboardInputStyle) -> String {
    switch style {
    case .flick: "フリック"
    case .roman: "ローマ字"
    }
  }

  /// 入力方式の切り替えの読み上げ
  static func switchInputStyle(to style: KeyboardInputStyle) -> String {
    "入力方式を\(inputStyleName(style))に切り替える"
  }
}
