import Observation
import UtterCore

/// Edit Mode（AC-14）・翻訳（TRN-01）・気軽に聞く（ASK-01）を始めるグローバルショートカットの登録（REC-02, #438）。
///
/// 機能ごとに1つ作り、競合検出の ID（`bindingID`）と表示名（`label`）で区別する。
/// 録音ショートカットとは別のキーにし、既定は未割り当て（何も登録しない）。押下だけを受け取り、`onPress` を呼ぶ
/// （押すたびに始める・止める Toggle。Push-to-talk は扱わない）。
/// 通常のキー組み合わせは RegisterEventHotKey で登録する（権限不要, PERM-01）。修飾キー単独は扱わない
/// （録音ショートカットと違い、入力監視の権限を増やしてまで使う場面がないため, #390）。
/// Fn＋キー（Fn＋J 等）は RegisterEventHotKey で扱えないため、アクセシビリティのイベントタップで受けて止める
/// （`FunctionChordRegistrar`, #469。録音の Fn 単独の Toggle と併用できる）。
/// 録音ショートカットと同じキー・ほかの機能のショートカット・システムのショートカットとの競合・Esc の予約は、
/// 登録の前に確かめて登録しない。押されたキーはログに出さない。
@MainActor
@Observable
final class FeatureShortcut {
  /// 競合検出で使う Edit Mode のショートカットの ID
  nonisolated static let editModeBindingID = "utter.editMode"
  /// 競合検出で使う翻訳のショートカットの ID
  nonisolated static let translationBindingID = "utter.translation"
  /// 競合検出で使う気軽に聞くのショートカットの ID
  nonisolated static let askBindingID = "utter.ask"

  /// 競合検出で使うこのショートカットの ID
  let bindingID: String
  /// メニューに出す機能の名前
  let label: String

  /// 登録の状態。メニューの表示に使う
  private(set) var status: EditModeShortcutStatus = .unassigned
  @ObservationIgnored private let registrar: any HotKeyRegistering
  @ObservationIgnored private let chordRegistrar: (any FunctionChordRegistering)?
  @ObservationIgnored private let systemShortcuts: () -> [ShortcutBinding]
  @ObservationIgnored private let onPress: @MainActor () -> Void
  @ObservationIgnored private var registration: HotKeyRegistrationID?
  @ObservationIgnored private var chordRegistration: HotKeyRegistrationID?
  /// 今の割当（Edit Mode のショートカットと、比べた録音ショートカット）。同じ割当なら登録し直さない
  @ObservationIgnored private var assignment: Assignment?

  private struct Assignment: Equatable {
    let shortcut: KeyCombination?
    let recordingShortcut: KeyCombination?
    let heldByRecording: KeyCombination?
    let recordingMode: ShortcutTriggerMode
    let otherShortcuts: [ShortcutBinding]
  }

  /// - Parameters:
  ///   - registrar: ホットキーの登録。録音ショートカットと同じものを渡す（Carbon のイベントハンドラを1つにするため）
  ///   - systemShortcuts: 競合を検出する相手（有効なシステムのショートカット）。割当のたびに取得する
  ///   - onPress: ショートカットが押されたときに呼ぶ
  ///   - bindingID: 競合検出で使う ID。既定は Edit Mode
  ///   - label: メニューに出す機能の名前。既定は Edit Mode
  ///   - chordRegistrar: Fn＋キーの登録。`nil` なら Fn を含む組み合わせは登録しない
  init(
    registrar: any HotKeyRegistering,
    systemShortcuts: @escaping () -> [ShortcutBinding],
    onPress: @escaping @MainActor () -> Void,
    bindingID: String = FeatureShortcut.editModeBindingID,
    label: String = "声で編集",
    chordRegistrar: (any FunctionChordRegistering)? = nil
  ) {
    self.bindingID = bindingID
    self.label = label
    self.registrar = registrar
    self.chordRegistrar = chordRegistrar
    self.systemShortcuts = systemShortcuts
    self.onPress = onPress
  }

  isolated deinit {
    if let registration {
      registrar.unregister(registration)
    }
    if let chordRegistration {
      chordRegistrar?.unregister(chordRegistration)
    }
  }

  /// 割当を置き換える。`shortcut` が `nil` なら何も登録しない（未割り当て）。
  ///
  /// 前の割当は先に解除する。同じ割当なら登録し直さない（登録失敗の表示をそのまま残す）。
  /// 録音ショートカットと同じ組み合わせを utter の中で二重に登録しないよう、録音の割当と、録音がいま登録している
  /// 組み合わせの両方を避ける（録音と Edit Mode の登録の順序は `ShortcutAssignments` が決める）。
  /// - Parameters:
  ///   - recordingShortcut: 保存された録音ショートカット。同じキーなら登録しない
  ///   - heldByRecording: 録音がいま登録している組み合わせ。セッション中に録音の割当が変わると、待機に戻るまで
  ///     前の組み合わせを登録したままにする（`GlobalShortcutController.update(_:)`）ため、それとも同じキーなら
  ///     録音が手放すまで登録しない（`.waitingForRecordingRelease`）
  ///   - recordingMode: 録音の操作方式。録音ショートカットが修飾キー単独（#390）のときの重なりの判定に使う
  ///   - otherShortcuts: 先に割り当てたほかの機能のショートカット（Edit Mode → 翻訳 → 聞くの順）。同じ組み合わせは登録しない
  @discardableResult
  func apply(
    _ shortcut: KeyCombination?, recordingShortcut: KeyCombination?,
    heldByRecording: KeyCombination?, recordingMode: ShortcutTriggerMode = .toggle,
    otherShortcuts: [ShortcutBinding] = []
  ) -> FeatureShortcutStatus {
    let next = Assignment(
      shortcut: shortcut, recordingShortcut: recordingShortcut, heldByRecording: heldByRecording,
      recordingMode: recordingMode, otherShortcuts: otherShortcuts)
    guard next != assignment else { return status }
    assignment = next
    unregister()
    setStatus(register(next))
    return status
  }

  /// `apply` と同じ引数で割当が変わるなら、先に登録を解除する（状態はそのまま。続く `apply` で登録し直す）。
  ///
  /// 機能どうしで割当を入れ替えたとき（Edit Mode A・翻訳 B → Edit Mode B・翻訳 A）に、まだ相手が登録している組み合わせを
  /// 二重に登録して失敗しないよう、`ShortcutAssignments` がすべての機能の `apply` の前に呼ぶ
  func releaseIfChanging(
    to shortcut: KeyCombination?, recordingShortcut: KeyCombination?,
    heldByRecording: KeyCombination?, recordingMode: ShortcutTriggerMode = .toggle,
    otherShortcuts: [ShortcutBinding] = []
  ) {
    let next = Assignment(
      shortcut: shortcut, recordingShortcut: recordingShortcut, heldByRecording: heldByRecording,
      recordingMode: recordingMode, otherShortcuts: otherShortcuts)
    guard next != assignment else { return }
    unregister()
  }

  /// Fn＋キーの許可の変化を反映する（PERM-02, #469）。
  ///
  /// - 許可を待っている（または許可の直後でタップを作れなかった）なら登録し直す
  /// - 登録中に許可が取り消されたら、登録を外して理由を出す（反応しないのに有効と見せない）
  /// - 許可はあるのにタップが止まっていたら、再開する
  ///
  /// 許可の変化を知らせる OS の通知はないため、Fn＋キーを割り当てている間は定期的に、またアプリが前面に来たときに呼ぶ
  /// （`ShortcutAssignments.refreshChordPermissions`）。Fn＋キーでなければ何もしない
  func refreshChordPermission() {
    guard let assignment, let chordRegistrar else { return }
    switch status {
    case .unavailable(_, .chordUnavailable(.permissionMissing)),
      .unavailable(_, .chordUnavailable(.tapCreationFailed)):
      unregister()
      setStatus(register(assignment))
    case .active(let shortcut) where chordRegistration != nil:
      guard !chordRegistrar.isPermissionGranted else {
        chordRegistrar.resumeTapIfStopped()
        return
      }
      unregister()
      setStatus(.unavailable(shortcut, .chordUnavailable(.permissionMissing)))
    default:
      return
    }
  }

  /// メニューに出す文言。未割り当てなら `nil`
  var statusText: String? {
    status.text(label: label)
  }

  /// 状態を置き換え、変わったときだけ診断ログに残す（登録の成否・使えない理由。キーは出さない, `ShortcutLog`）
  private func setStatus(_ next: FeatureShortcutStatus) {
    guard next != status else { return }
    status = next
    let message = ShortcutLogMessage.featureShortcut(bindingID: bindingID, status: next)
    if case .unavailable = next {
      ShortcutLog.error(message)
    } else {
      ShortcutLog.notice(message)
    }
  }

  private func register(_ assignment: Assignment) -> FeatureShortcutStatus {
    guard let shortcut = assignment.shortcut else { return .unassigned }
    guard shortcut != assignment.recordingShortcut else {
      return .unavailable(shortcut, .sameAsRecording)
    }
    // 保存された録音の割当とは違うが、録音がまだ前の組み合わせとして登録している（セッション中に割当を変えた）
    guard shortcut != assignment.heldByRecording else {
      return .unavailable(shortcut, .waitingForRecordingRelease)
    }
    var recordingShortcuts = [assignment.recordingShortcut].compactMap { $0 }
    if let held = assignment.heldByRecording, !recordingShortcuts.contains(held) {
      recordingShortcuts.append(held)
    }
    var registered = systemShortcuts() + assignment.otherShortcuts
    for recordingShortcut in recordingShortcuts {
      registered.append(
        ShortcutBinding(
          id: GlobalShortcutController.recordBindingID, combination: recordingShortcut))
    }
    let allIssues = ShortcutValidator(capabilities: .keyCombinationsOnly).issues(
      for: shortcut, bindingID: bindingID, registered: registered)
    let issues = allIssues.filter {
      !Self.isHarmlessOverlap($0, recordingMode: assignment.recordingMode)
    }
    guard issues.isEmpty else { return .unavailable(shortcut, .invalid(issues)) }
    if shortcut.modifiers.contains(.function) {
      return registerChord(shortcut)
    }
    let spec: CarbonHotKeySpec
    switch CarbonHotKeySpec.make(for: shortcut) {
    case .success(let made): spec = made
    case .failure(let issue): return .unavailable(shortcut, .unsupported(issue))
    }
    let result = registrar.register(spec) { [weak self] phase in
      guard phase == .pressed else { return }
      self?.onPress()
    }
    switch result {
    case .success(let id):
      registration = id
      return .active(shortcut)
    case .failure(let failure):
      return .unavailable(shortcut, .registrationFailed(failure))
    }
  }

  /// Fn＋キーをイベントタップで登録する（#469）
  private func registerChord(_ shortcut: KeyCombination) -> FeatureShortcutStatus {
    guard let chordRegistrar else {
      return .unavailable(shortcut, .unsupported(.functionModifier))
    }
    let spec: FunctionChordSpec
    switch FunctionChordSpec.make(for: shortcut) {
    case .success(let made): spec = made
    case .failure(let issue): return .unavailable(shortcut, .unsupported(issue))
    }
    switch chordRegistrar.register(spec, onPress: { [weak self] in self?.onPress() }) {
    case .success(let id):
      chordRegistration = id
      return .active(shortcut)
    case .failure(let failure):
      return .unavailable(shortcut, .chordUnavailable(failure))
    }
  }

  /// 録音ショートカットとの修飾キーの重なりのうち、実際には起きないもの（#390）。
  ///
  /// 修飾キー単独の録音ショートカットの Toggle は、他のキーを挟まずに離したときだけ反応する（`ModifierOnlyDetector`）ため、
  /// その修飾キーを含む Edit Mode のショートカット（右 Option に対する ⌥⌘E、Fn に対する Fn＋J 等）を押しても録音は始まらない
  /// （Fn＋キーはタップで止めるため、止めたキーを録音の判定にも知らせる。`FunctionChordRegistrar`）。
  /// Push-to-talk は押下で始めるため、重なりは競合として残す（`GlobalShortcutController.applicableIssues` と同じ扱い）
  private static func isHarmlessOverlap(
    _ issue: ShortcutValidationIssue, recordingMode: ShortcutTriggerMode
  ) -> Bool {
    guard ModifierOnlyDetector.Firing(mode: recordingMode) == .onCleanRelease,
      case .conflict(let bindingID, .modifierOverlap) = issue
    else { return false }
    return bindingID == GlobalShortcutController.recordBindingID
  }

  private func unregister() {
    if let registration {
      registrar.unregister(registration)
    }
    registration = nil
    if let chordRegistration {
      chordRegistrar?.unregister(chordRegistration)
    }
    chordRegistration = nil
  }
}

/// Edit Mode（従来の名前）
typealias EditModeShortcut = FeatureShortcut
typealias EditModeShortcutStatus = FeatureShortcutStatus
typealias EditModeShortcutUnavailableReason = FeatureShortcutUnavailableReason

/// 機能のショートカットの状態。割り当てたときだけメニューに表示する（未割り当てのときはメニューに出さない）。
enum FeatureShortcutStatus: Hashable, Sendable {
  /// 割当なし（既定）。その機能をショートカットで始めない
  case unassigned
  /// 登録済み
  case active(KeyCombination)
  /// 割当はあるが使えない
  case unavailable(KeyCombination, FeatureShortcutUnavailableReason)
}

enum FeatureShortcutUnavailableReason: Hashable, Sendable {
  /// 保存された録音ショートカットと同じキー
  case sameAsRecording
  /// 録音がまだ登録している前の組み合わせと同じキー（セッション中に録音の割当を変えた）。
  /// 録音が待機に戻って新しい割当を登録したら、登録し直す（`ShortcutAssignments`）
  case waitingForRecordingRelease
  /// 割当の検証で問題がある（Esc の予約、システムのショートカット・録音ショートカット・ほかの機能との競合、修飾キー単独）
  case invalid([ShortcutValidationIssue])
  /// RegisterEventHotKey で扱えない組み合わせ
  case unsupported(HotKeySpecIssue)
  /// 登録に失敗した（他アプリとの競合など）
  case registrationFailed(HotKeyRegistrationFailure)
  /// Fn＋キーのイベントタップを使えない（アクセシビリティの許可がないなど, #469）
  case chordUnavailable(FunctionChordFailure)
}

extension FeatureShortcutStatus {
  /// Edit Mode のメニューに出す文言（`text(label:)`）
  var text: String? {
    text(label: "声で編集")
  }

  /// メニューに出す文言。キーの組み合わせは割当の表示（`ShortcutNotation`）だけを使う。
  /// 未割り当て（既定）はその機能をショートカットで始めないため、メニューに出さない（`nil`。割り当て方は設定画面で案内する）
  func text(label: String) -> String? {
    switch self {
    case .unassigned:
      nil
    case .active(let shortcut):
      "\(label): \(ShortcutNotation.display(shortcut))"
    case .unavailable(let shortcut, .sameAsRecording):
      "\(label): \(ShortcutNotation.display(shortcut)) は録音と同じキーのため使えません"
    case .unavailable(let shortcut, .waitingForRecordingRelease):
      "\(label): \(ShortcutNotation.display(shortcut)) は録音の終了後に使えます"
    case .unavailable(let shortcut, .chordUnavailable(.permissionMissing)):
      "\(label): \(ShortcutNotation.display(shortcut)) を使うには、アクセシビリティの許可が要ります"
    case .unavailable(let shortcut, .unsupported(.systemGlobeChord)):
      "\(label): \(ShortcutNotation.display(shortcut)) は macOS が地球儀キーで使うため登録できません"
    case .unavailable(let shortcut, _):
      "\(label): \(ShortcutNotation.display(shortcut)) を登録できません（ほかの割当と重なっている可能性があります）"
    }
  }
}
