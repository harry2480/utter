import UtterAI
import UtterCore
import UtterPersistence

/// 録音を自動で止めた理由（REC-05, iOS-PERF-03）。止めた後の音声は通常どおり処理する。
public enum RecordingStopNotice: Hashable, Sendable {
  /// 最大録音時間に達した
  case maxDurationReached
  /// 音声バッファの上限に達した
  case bufferLimitReached
  /// 割り込みで止めた
  case interrupted(RecordingInterruptionCause)

  public var message: String {
    switch self {
    case .maxDurationReached: "最大録音時間に達したため、録音を止めました。"
    case .bufferLimitReached: "録音できる量の上限に達したため、録音を止めました。"
    case .interrupted(let cause): "\(cause.message)ため、録音を止めました。"
    }
  }
}

/// セッションを完了できなかった理由。無言で終わらせないために表示する（REC-05, iOS-07）。
///
/// 本文・音声・エラーの詳細は持たない。
public enum RecordingFailure: Hashable, Sendable {
  /// マイクの利用を許可されていない
  case microphoneDenied
  /// 録音を開始できなかった
  case recordingUnavailable
  /// 割り込みで止めたが、処理できる音声がなかった
  case interruptedWithoutAudio(RecordingInterruptionCause)
  /// 音声認識が未設定（STT エンジンの判定待ち）、またはモデルを取得していない・使えない
  case recognizerUnavailable
  /// 音声認識に失敗した
  case recognitionFailed
  /// 認識結果が空だった
  case noSpeech
  /// 結果を保存できなかった。本文はこの画面でだけコピーできる
  case saveFailed
  /// Claude で整形できなかった（整形を Claude に限る設定のとき, iOS-10）。認識した文はこの画面でだけコピーできる
  case refinementFailed(RefinementNotice)
  /// 挿入前の結果を声で直そうとしたが、Claude で書き換えられなかった。直す前の結果はそのまま残す（iOS-04）
  case revisionFailed(RefinementNotice)
  /// 声で直そうとした結果が見つからない（挿入済み・消された）
  case revisionTargetMissing

  public var message: String {
    switch self {
    case .microphoneDenied:
      "マイクの利用が許可されていません。設定アプリで utter のマイクを許可してください。"
    case .recordingUnavailable: "録音を開始できませんでした。"
    case .interruptedWithoutAudio(let cause): "\(cause.message)ため、録音を中止しました。音声はありません。"
    case .recognizerUnavailable:
      "音声認識が設定されていないか、モデルを取得していないため、文字にしていません。音声は保存していません。"
    case .recognitionFailed: "音声認識に失敗しました。"
    case .noSpeech: "音声を文字にできませんでした。"
    case .saveFailed: "結果を保存できませんでした。下の本文をコピーできます。"
    case .refinementFailed(let notice):
      "\(notice.detail)ため、Claude で整えられず、入力していません。認識した文は下からコピーできます。"
    case .revisionFailed(let notice):
      "\(notice.detail)ため、Claude で直せませんでした。直す前の文章はそのまま残っています。"
    case .revisionTargetMissing: "直す文章が見つかりませんでした（入れた・消されたなど）。"
    }
  }
}

/// クラウド整形を使えず、ローカル整形の結果を保存したことの通知（4.1節, AI-06）。
///
/// Local Basic を選んでいる・結線していない・Raw モードのときは送信しないのが正しい動作のため通知しない。
/// 処理系にクラウド AI を選んでいるのに同意していないときは、理由が分からないまま端末内で整形しないよう知らせる。
/// 通知は表示するだけで、送信の経路は変えない（AC-06）。
/// 本文・API キー・エラーの詳細は持たない。
public enum RefinementNotice: Hashable, Sendable {
  /// 処理系にクラウド AI を選んでいるが、Claude への整形の送信に同意していない
  case consentNotGranted
  /// Claude で整える設定（モデル名など）を使えない
  case configurationUnavailable
  /// 同意しているが API キーが保存されていない
  case apiKeyNotSet
  /// API キーを読み出せない
  case apiKeyUnavailable
  /// 予算上限を確かめられない
  case budgetUnavailable(CloudBudgetUnavailableReason)
  /// 機密入力と判定した（判定できない場合を含む）ため送信しなかった（7章, AC-12）
  case sensitiveInput
  /// 予算の上限に達する
  case budgetExceeded
  /// 認証に失敗した（API キーの誤り・失効）
  case authenticationFailed
  /// 利用枠が不足している
  case quotaExceeded
  /// 応答が上限時間内に返らなかった
  case timeout
  /// ネットワークにつながらない・サービスの一時的な障害
  case networkUnavailable
  /// 応答を整形結果として使えなかった（検証失敗・解釈できない応答）
  case unusableResponse

  /// 通知しない経路なら `nil`
  init?(route: SessionRefinementRoute) {
    switch route {
    case .cloud, .localOnly(.cloudNotConfigured), .localOnly(.rawMode),
      .localOnly(.localEngineSelected):
      return nil
    // 同意がないのは処理系にクラウド AI を選んでいるときだけ（Local Basic を選んでいれば同意を確かめない）
    case .localOnly(.consentNotGranted), .cloudFallback(.consentNotGranted):
      self = .consentNotGranted
    case .localOnly(.cloudUnavailable): self = .configurationUnavailable
    case .localOnly(.apiKeyNotSet): self = .apiKeyNotSet
    case .localOnly(.apiKeyUnavailable): self = .apiKeyUnavailable
    case .localOnly(.budgetUnavailable(let reason)): self = .budgetUnavailable(reason)
    case .cloudFallback(.sensitiveInputSuppressed): self = .sensitiveInput
    case .cloudFallback(.validationFailed): self = .unusableResponse
    case .cloudFallback(.providerFailed(let error)):
      self.init(providerError: error)
    }
  }

  /// プロバイダーの失敗の理由
  init(providerError error: AIProviderError) {
    switch error {
    case .budgetExceeded: self = .budgetExceeded
    // iOS は送る前（`UsageStoreBudgetSource.begin`）に単価表・通貨・累計を確かめるため、予約で起きるのは想定外。
    // 設定の不足と誤って案内しないよう、実行時の失敗として扱う
    case .budgetUnverifiable: self = .budgetUnavailable(.usageUnavailable)
    case .authenticationExpired: self = .authenticationFailed
    case .quotaExceeded: self = .quotaExceeded
    case .timeout: self = .timeout
    case .networkUnavailable: self = .networkUnavailable
    case .invalidResponse, .cancelled: self = .unusableResponse
    }
  }

  /// Compose で文章を作れなかった理由（`ComposeRouter` の結果, iOS-11）
  init(composeFailure reason: ComposeFailureReason) {
    switch reason {
    case .consentNotGranted: self = .consentNotGranted
    case .destinationMismatch: self = .configurationUnavailable
    case .sensitiveInputSuppressed: self = .sensitiveInput
    case .providerFailed(let error): self.init(providerError: error)
    case .emptyInstruction, .validationFailed: self = .unusableResponse
    }
  }

  /// 声で直せなかった理由（`EditRouter` の結果）
  init(editFailure reason: EditFailureReason) {
    switch reason {
    case .consentNotGranted: self = .consentNotGranted
    case .destinationMismatch: self = .configurationUnavailable
    case .sensitiveInputSuppressed: self = .sensitiveInput
    case .providerFailed(let error): self.init(providerError: error)
    case .emptyInstruction, .validationFailed: self = .unusableResponse
    }
  }

  public var message: String {
    // 同意していないのは失敗ではないため、変える場所を案内する
    if self == .consentNotGranted {
      return "Claude への送信に同意していないため、端末内で整えました。設定の「クラウド送信の同意」で変えられます。"
    }
    return "\(detail)ため、Claude では整えず、端末内（Local Basic）で整えた結果を保存しました。"
  }

  /// Claude で整形しなかった理由（「〜ため」の前に置く形）
  public var detail: String {
    switch self {
    case .consentNotGranted: "Claude への送信に同意していない"
    case .configurationUnavailable: "Claude で整える設定（モデル名など）を使えなかった"
    case .apiKeyNotSet: "Claude API キーが設定されていない"
    case .apiKeyUnavailable: "Claude API キーを読み出せなかった（端末のロック中など）"
    case .budgetUnavailable(.notConfigured): "単価表（通貨・更新日）が設定されていない"
    case .budgetUnavailable(.currencyMismatch): "月次予算と単価表の通貨が一致しない"
    case .budgetUnavailable(.modelNotPriced): "文章を整えるモデルの単価が単価表にない"
    case .budgetUnavailable(.usageUnavailable): "推定費用の累計を読み書きできなかった"
    case .budgetUnavailable(.previousRefinementInProgress): "前に整えた分の推定費用をまだ記録している"
    case .budgetUnavailable(.settingsChangedWhileChecking): "予算の確認中に月次予算か単価表が変わった"
    case .sensitiveInput: "機密入力と判定した（判定できない場合を含む）"
    case .budgetExceeded: "今月の予算の上限に達する"
    case .authenticationFailed: "Claude API キーが正しくないか、使えなくなっている"
    case .quotaExceeded: "Claude API の利用枠が不足している"
    case .timeout: "Claude の応答が時間内に返らなかった"
    case .networkUnavailable: "Claude に接続できなかった"
    case .unusableResponse: "Claude の応答を、整えた文として使えなかった"
    }
  }

  /// 利用者が設定を直せば解ける理由か（同意・API キー・モデル名・予算の設定）。
  /// 予算は、単価表の未設定・通貨の不一致・単価表にないモデルだけを設定の不足とし、累計の読み書きの失敗・
  /// 前の整形の記録中・確認中の変更は、設定では直せない実行時の失敗とする
  public var isConfigurationIssue: Bool {
    switch self {
    case .consentNotGranted, .configurationUnavailable, .apiKeyNotSet, .authenticationFailed,
      .budgetUnavailable(.notConfigured), .budgetUnavailable(.currencyMismatch),
      .budgetUnavailable(.modelNotPriced):
      true
    case .budgetUnavailable(.usageUnavailable), .budgetUnavailable(.previousRefinementInProgress),
      .budgetUnavailable(.settingsChangedWhileChecking), .apiKeyUnavailable, .sensitiveInput,
      .budgetExceeded, .quotaExceeded, .timeout, .networkUnavailable, .unusableResponse:
      false
    }
  }
}

/// 結果をコピーした操作の結果（iOS-07）。
public enum ResultCopyNotice: Hashable, Sendable {
  case copied
  /// 期限切れ・挿入済み・キーボードが挿入中などでコピーしなかった
  case notCopied
  /// 保存先を読み書きできず、コピーしなかった（端末のロック中・保存先の不具合など。種類は区別しない）
  case failed

  public var message: String {
    switch self {
    case .copied: "コピーしました。"
    case .notCopied: "この結果はコピーできません。"
    case .failed: "結果を読み書きできず、コピーしませんでした。端末のロック中なら、解除してからもう一度試してください。"
    }
  }
}

/// 「この文章を消す」「録音し直す」で結果を消した操作の結果（iOS-IPC-01〜03, #201）。
public enum ResultDiscardNotice: Hashable, Sendable {
  case discarded
  /// キーボードが挿入中（猶予時間内）のため消さなかった
  case inserting
  /// キーボードの操作などと重なり続け、消さなかった
  case conflicted
  /// 保存先を読み書きできず、消さなかった（端末のロック中・保存先の不具合など。種類は区別しない）
  case failed

  public var message: String {
    switch self {
    case .discarded: "この文章を消しました。キーボードからも入れられません。"
    case .inserting: "キーボードが入れている途中のため、消しませんでした。少し待ってからもう一度試してください。"
    case .conflicted: "ほかの操作と重なったため、消しませんでした。もう一度試してください。"
    case .failed: "結果を読み書きできず、消しませんでした。端末のロック中なら、解除してからもう一度試してください。"
    }
  }
}

extension RecordingInterruptionCause {
  var message: String {
    switch self {
    case .audioInterruption: "電話の着信などでマイクが使えなくなった"
    case .inputDeviceLost: "マイクの接続が切れた"
    case .inputDeviceChanged: "マイクが別の機器に切り替わった"
    case .mediaServicesReset: "録音機能がリセットされた"
    case .movedToBackground: "画面のロックやアプリの切り替えがあった"
    case .thermalState: "端末の温度が高くなった"
    case .lowPowerMode: "低電力モードになった"
    case .systemSleep: "端末がスリープした"
    case .microphoneAccessRevoked: "マイクの利用の許可が取り消された"
    }
  }
}

extension SharedResultSharing {
  /// 救済画面に出す、キーボードと共有しているかの説明
  public var message: String {
    switch self {
    case .appGroup:
      "結果はキーボードと共有しています。"
    case .appLocalOnly(.appGroupNotConfigured):
      "App Group が未設定のため、結果はこのアプリの中にだけ保存し、キーボードとは共有しません。"
    case .appLocalOnly(.appGroupUnavailable):
      "App Group を開けなかったため、結果はこのアプリの中にだけ保存し、キーボードとは共有しません。"
    }
  }
}
