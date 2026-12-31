import OSLog
import UtterCore

/// グローバルショートカットのキーの受け取り（イベントタップ・RegisterEventHotKey）の診断ログ。
///
/// 署名し直したあとにショートカットが反応しなくなったときなどに、登録の成否・許可の状態・OS によるタップの停止を
/// 後から追えるようにする（`log show --predicate 'subsystem == "utter.mac" AND category == "shortcut"'`）。
/// 出すのは種類・成否・許可の真偽・ショートカットの種別だけで、割り当てたキー・押したキー・入力中の文字・
/// アプリ名は出さない。文言は `ShortcutLogMessage` が列挙値だけから組み立てるため、公開（`.public`）で記録する。
enum ShortcutLog {
  static let logger = Logger(subsystem: "utter.mac", category: "shortcut")

  /// 成功・状態の記録（永続化される既定の水準）
  static func notice(_ line: ShortcutLogLine) {
    logger.notice("\(line.text, privacy: .public)")
  }

  /// 失敗の記録
  static func error(_ line: ShortcutLogLine) {
    logger.error("\(line.text, privacy: .public)")
  }
}

/// 診断ログの1行。`ShortcutLogMessage`（このファイル）だけが作れ、任意の文字列（キー・本文を含みうる）を
/// 公開で記録できないようにする
struct ShortcutLogLine: Equatable, Sendable {
  let text: String

  fileprivate init(_ text: String) {
    self.text = text
  }
}

/// タップを作れなかったときのログをまとめる。同じ用途・同じ許可の状態の失敗は1回だけ記録し、
/// 作れたら忘れる（Fn＋キーの登録し直しなどで、同じ失敗を繰り返し出さない）
struct TapCreationFailureLogFilter {
  private var last: [KeyEventTapPurpose: EventTapPermissionSnapshot] = [:]

  /// 失敗を記録すべきか。直前に記録した同じ用途の失敗と許可の状態が同じなら `false`
  mutating func shouldLog(
    _ permissions: EventTapPermissionSnapshot, for purpose: KeyEventTapPurpose
  )
    -> Bool
  {
    last.updateValue(permissions, forKey: purpose) != permissions
  }

  /// タップを作れた。次に失敗したら、許可の状態が同じでも記録する
  mutating func succeeded(for purpose: KeyEventTapPurpose) {
    last[purpose] = nil
  }
}

/// イベントタップに関わる許可の状態。読むだけで、許可を求めない。
struct EventTapPermissionSnapshot: Hashable, Sendable {
  /// 入力監視（CGPreflightListenEventAccess）
  let inputMonitoring: Bool
  /// アクセシビリティ（AXIsProcessTrusted）
  let accessibility: Bool
}

/// OS がイベントタップを止めた理由
enum KeyEventTapDisabledCause: Hashable, Sendable {
  /// コールバックの応答が遅かった（tapDisabledByTimeout）
  case timeout
  /// 利用者の入力による（tapDisabledByUserInput。セキュア入力など）
  case userInput
}

/// OS がイベントタップを止めたあと、呼び出し側の処理（`onDisabled`）を終えた時点のタップの状態
enum KeyEventTapDisabledOutcome: Hashable, Sendable {
  /// 再開した
  case reenabled
  /// 止まったまま（Esc の捕捉は待機中なら止めたままにする）
  case stillDisabled
  /// タップごと外した（許可の取り消しなど）
  case removed

  /// `onDisabled` を終えた時点のタップから決める。外したかを先に見る
  init(hasPort: Bool, isEnabled: Bool) {
    self = !hasPort ? .removed : (isEnabled ? .reenabled : .stillDisabled)
  }

  /// 想定どおりの結果か（想定外ならエラーの水準で残す）。
  /// Esc の捕捉は待機中なら止めたままにするため、止まったままも想定どおりとする
  func isExpected(for purpose: KeyEventTapPurpose) -> Bool {
    switch self {
    case .reenabled: true
    case .stillDisabled: purpose == .escapeCapture
    case .removed: false
    }
  }
}

/// 診断ログの文言。列挙値と真偽だけから組み立て、キーの中身は受け取らない（テストで確かめる）。
enum ShortcutLogMessage {
  static func tapCreated(
    mode: KeyEventTapMode, purpose: KeyEventTapPurpose, enabled: Bool,
    permissions: EventTapPermissionSnapshot
  ) -> ShortcutLogLine {
    ShortcutLogLine(
      "イベントタップを作成しました: \(tapName(mode, purpose)), 有効=\(enabled), \(permissionText(permissions))")
  }

  static func tapCreationFailed(
    mode: KeyEventTapMode, purpose: KeyEventTapPurpose, permissions: EventTapPermissionSnapshot
  ) -> ShortcutLogLine {
    let required = mode.requiredPermission
    let granted = isGranted(required, in: permissions)
    let hint =
      granted
      ? "許可は付いているが作成できない（署名し直した後の許可の食い違いの可能性）"
      : "\(permissionName(required))の許可がない"
    return ShortcutLogLine(
      "イベントタップを作成できません: \(tapName(mode, purpose)), \(permissionText(permissions)), \(hint)")
  }

  static func tapDisabled(
    mode: KeyEventTapMode, purpose: KeyEventTapPurpose, cause: KeyEventTapDisabledCause,
    outcome: KeyEventTapDisabledOutcome, permissions: EventTapPermissionSnapshot
  ) -> ShortcutLogLine {
    let causeText =
      switch cause {
      case .timeout: "タイムアウト"
      case .userInput: "利用者の入力"
      }
    let outcomeText =
      switch outcome {
      case .reenabled: "再開しました"
      case .stillDisabled:
        purpose == .escapeCapture ? "止まったままです（待機中の Esc の捕捉なら想定どおり）" : "止まったままです"
      case .removed: "タップを外しました"
      }
    return ShortcutLogLine(
      "OS がイベントタップを止めました（\(causeText)）: \(tapName(mode, purpose)), \(outcomeText), \(permissionText(permissions))"
    )
  }

  /// 定期的な確認で、停止の通知を処理しないまま止まっているタップを見つけた
  static func tapFoundStopped(purpose: KeyEventTapPurpose, resumed: Bool) -> ShortcutLogLine {
    ShortcutLogLine(
      "止まったままのイベントタップを見つけました: \(tapName(.filter, purpose)), \(resumed ? "再開しました" : "再開できません")")
  }

  static func firstEventReceived(
    mode: KeyEventTapMode, purpose: KeyEventTapPurpose, kind: KeyTapEventKind
  ) -> ShortcutLogLine {
    let kindText =
      switch kind {
      case .keyDown: "keyDown"
      case .keyUp: "keyUp"
      case .flagsChanged: "flagsChanged"
      case .pointer: "pointer"
      }
    return ShortcutLogLine("イベントタップが最初のイベントを受け取りました: \(tapName(mode, purpose)), 種類=\(kindText)")
  }

  /// 録音ショートカットの登録の状態
  static func recordingShortcut(_ status: GlobalShortcutStatus) -> ShortcutLogLine {
    let text: String =
      switch status {
      case .unassigned:
        "録音ショートカット: 未割り当て"
      case .active(let setting):
        "録音ショートカット: 登録しました（\(kindName(setting))、\(modeName(setting.mode))）"
      case .unavailable(let setting, let reason):
        "録音ショートカット: 登録できません（\(kindName(setting))、\(modeName(setting.mode))）: \(reasonCode(reason))"
      }
    return ShortcutLogLine(text)
  }

  /// 録音中の Esc の捕捉の状態
  static func escapeCapture(_ status: EscapeCaptureStatus) -> ShortcutLogLine {
    let text: String =
      switch status {
      case .off: "Esc の捕捉: 使わない"
      case .ready: "Esc の捕捉: 準備できました"
      case .unavailable(let reason): "Esc の捕捉: 使えません: \(reasonCode(reason))"
      }
    return ShortcutLogLine(text)
  }

  /// 機能（Edit Mode・翻訳・質問）のショートカットの登録の状態。`bindingID` は機能の ID（`FeatureShortcut.translationBindingID` 等）
  static func featureShortcut(bindingID: String, status: FeatureShortcutStatus) -> ShortcutLogLine {
    let text: String =
      switch status {
      case .unassigned:
        "\(bindingID): 未割り当て"
      case .active(let shortcut):
        "\(bindingID): 登録しました（\(kindName(shortcut))）"
      case .unavailable(let shortcut, let reason):
        "\(bindingID): 登録できません（\(kindName(shortcut))）: \(reasonCode(reason))"
      }
    return ShortcutLogLine(text)
  }

  // MARK: - 部品

  static func permissionText(_ permissions: EventTapPermissionSnapshot) -> String {
    "入力監視=\(permissions.inputMonitoring), アクセシビリティ=\(permissions.accessibility)"
  }

  private static func isGranted(
    _ permission: EventTapPermission, in permissions: EventTapPermissionSnapshot
  ) -> Bool {
    switch permission {
    case .inputMonitoring: permissions.inputMonitoring
    case .accessibility: permissions.accessibility
    }
  }

  /// タップの用途と種類（例: `Esc の捕捉/defaultTap`）
  private static func tapName(_ mode: KeyEventTapMode, _ purpose: KeyEventTapPurpose) -> String {
    let purposeText =
      switch purpose {
      case .modifierOnly: "修飾キー単独"
      case .escapeCapture: "Esc の捕捉"
      case .functionChord: "Fn＋キー"
      }
    return "\(purposeText)/\(modeName(mode))"
  }

  private static func modeName(_ mode: KeyEventTapMode) -> String {
    switch mode {
    case .listen: "listenOnly"
    case .filter: "defaultTap"
    }
  }

  private static func modeName(_ mode: ShortcutTriggerMode) -> String {
    switch mode {
    case .toggle: "Toggle"
    case .pushToTalk: "Push-to-talk"
    }
  }

  private static func permissionName(_ permission: EventTapPermission) -> String {
    switch permission {
    case .inputMonitoring: "入力監視"
    case .accessibility: "アクセシビリティ"
    }
  }

  /// ショートカットの種別。どのキーかは出さない
  private static func kindName(_ setting: GlobalShortcutSetting) -> String {
    setting.modifierKey == nil ? kindName(setting.combination) : "修飾キー単独"
  }

  /// 通常のキーがない割当（登録を断られた修飾キー単独・Fn 単独など）は、修飾キーの種類によらず「修飾キー単独」にする
  private static func kindName(_ combination: KeyCombination) -> String {
    if combination.isModifierOnly { return "修飾キー単独" }
    return combination.modifiers.contains(.function) ? "Fn＋キー" : "キー組み合わせ"
  }

  private static func reasonCode(_ reason: GlobalShortcutUnavailableReason) -> String {
    switch reason {
    case .invalid(let issues): "割当の検証で問題あり（\(issues.count)件）"
    case .unsupported: "RegisterEventHotKey で扱えない組み合わせ"
    case .registrationFailed(let failure): reasonCode(failure)
    case .eventTapUnavailable(let reason): reasonCode(reason)
    // どのキーかが分からないよう、キーの名前を出さない
    case .functionPushToTalk: "この割当は Push-to-talk で使えない"
    }
  }

  private static func reasonCode(_ reason: FeatureShortcutUnavailableReason) -> String {
    switch reason {
    case .sameAsRecording: "録音と同じキー"
    case .waitingForRecordingRelease: "録音が前の割当を手放すのを待っている"
    case .invalid(let issues): "割当の検証で問題あり（\(issues.count)件）"
    case .unsupported: "RegisterEventHotKey で扱えない組み合わせ"
    case .registrationFailed(let failure): reasonCode(failure)
    case .chordUnavailable(.permissionMissing): "アクセシビリティの許可がない"
    case .chordUnavailable(.tapCreationFailed): "イベントタップを作成できない"
    case .chordUnavailable(.alreadyRegistered): "同じ Fn＋キーを登録済み"
    }
  }

  private static func reasonCode(_ failure: HotKeyRegistrationFailure) -> String {
    switch failure {
    case .alreadyRegistered: "RegisterEventHotKey が登録済みとして失敗"
    case .handlerUnavailable(let status): "イベントハンドラを登録できない（OSStatus \(status)）"
    case .rejected(let status): "RegisterEventHotKey が失敗（OSStatus \(status)）"
    }
  }

  private static func reasonCode(_ reason: EventTapUnavailableReason) -> String {
    switch reason {
    case .permissionMissing(let permission): "\(permissionName(permission))の許可がない"
    case .tapCreationFailed: "イベントタップを作成できない"
    }
  }
}
