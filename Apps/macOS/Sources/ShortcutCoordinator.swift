import AppKit
import Observation
import UtterCore

/// 録音ショートカットをアプリに結線する（REC-01, REC-02）。
///
/// 押下・解放の解釈には `SessionCoordinator` の現在の状態を使い、セッション操作はそのまま `SessionCoordinator` へ渡す。
/// ショートカット以外の要因でセッションの状態が変わったら `sessionPhaseDidChange()` を呼ぶ
/// （Esc の捕捉をセッション中だけ有効にするため）。
///
/// 割当は設定（版2設定）の録音ショートカットと録音の操作方式で、設定画面で変わったら `updateSetting(_:)` で受け取り、
/// 進行中のセッションが終わってから登録し直す。
/// 修飾キー単独（右 Option 等）は使い（#390。割り当てたときだけ入力監視のイベントタップを作る）、
/// Esc 捕捉（#51 の判定待ち）は既定で無効（`ShortcutCapabilities.modifierOnlyKeys`）。
@MainActor
@Observable
final class ShortcutCoordinator {
  private(set) var status: GlobalShortcutStatus = .unassigned
  private(set) var escapeStatus: EscapeCaptureStatus = .off

  @ObservationIgnored private var controller: GlobalShortcutController?
  @ObservationIgnored private var resetObservers: [any NSObjectProtocol] = []
  @ObservationIgnored private var permissionTimer: Timer?
  /// 起動引数の割当（Debug ビルドだけ）を使い、設定の変更に従わないか
  @ObservationIgnored private let usesDebugSetting: Bool
  /// HUD に出す停止・キャンセルのキーが変わりうるとき（状態を読み直すたび）に呼ぶ
  @ObservationIgnored private let onKeyHintsChange: @MainActor (HUDKeyHints) -> Void
  /// 状態を読み直すたびに呼ぶ。セッション中に変わった割当を待機に戻ってから登録したときに、
  /// Edit Mode のショートカットを登録し直すために使う（`ShortcutAssignments.recordingRegistrationDidChange()`）
  @ObservationIgnored var onStatusChange: (@MainActor () -> Void)?

  /// 権限の取り消し・許可を確かめる間隔（仮置き。権限の変化を検出する OS の通知がないため定期的に確かめる。
  /// CGPreflightListenEventAccess・AXIsProcessTrusted は軽い呼び出しで、今の割当でイベントタップを使うときだけ動かす）
  private static let permissionCheckInterval: TimeInterval = 5

  /// - Parameters:
  ///   - setting: 起動時の割当（保存された設定から作る）。`nil` なら何も登録しない
  ///   - registrar: ホットキーの登録。Edit Mode のショートカット（`EditModeShortcut`）と同じものを渡す
  ///   - currentPhase: セッションの現在の状態
  ///   - perform: 実行するセッション操作
  ///   - onKeyHintsChange: HUD に出す停止・キャンセルのキー（REC-03）。状態を読み直すたびに呼ぶ
  ///   - tapFactory: イベントタップの作成。テストは Stub を渡す
  ///   - permissions: イベントタップの権限の確認。テストは Stub を渡す
  ///   - systemShortcuts: 競合を検出する相手（有効なシステムのショートカット）。テストは固定の一覧を渡す
  ///   - isRecordingShortcut: 設定画面・初回セットアップでショートカットを記録している最中か。記録中は録音を始めない
  init(
    setting: GlobalShortcutSetting?,
    registrar: any HotKeyRegistering,
    currentPhase: @escaping @MainActor () -> SessionPhase,
    perform: @escaping @MainActor (ShortcutCommand) -> Void,
    onKeyHintsChange: @escaping @MainActor (HUDKeyHints) -> Void = { _ in },
    tapFactory: any KeyEventTapFactory = CGKeyEventTapFactory(),
    permissions: any EventTapPermissionChecking = SystemEventTapPermissions(),
    systemShortcuts: @escaping () -> [ShortcutBinding] = SystemShortcuts.loadEnabledBindings,
    isRecordingShortcut: @escaping @MainActor () -> Bool = { ShortcutRecordingActivity.isActive }
  ) {
    self.onKeyHintsChange = onKeyHintsChange
    let debugSetting = Self.debugSetting()
    usesDebugSetting = debugSetting != nil
    let controller = GlobalShortcutController(
      registrar: registrar,
      tapFactory: tapFactory,
      permissions: permissions,
      capabilities: Self.capabilities(),
      systemShortcuts: systemShortcuts,
      currentPhase: currentPhase,
      perform: { command in
        // 記録中に同じキーを押しても録音を始めない（記録と録音が同時に起きないように, #390）。
        // 止める・キャンセルする操作は通す
        if command == .startRecording, isRecordingShortcut() { return }
        perform(command)
      }
    )
    self.controller = controller
    controller.onStatusChange = { [weak self] in self?.syncStatus() }
    // スリープ中・ユーザー切替中に解放を取りこぼすと、Push-to-talk の押下中の状態が残るため破棄する
    let center = NSWorkspace.shared.notificationCenter
    resetObservers = [
      NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification,
    ].map { name in
      center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
        MainActor.assumeIsolated { self?.controller?.reset() }
      }
    }
    controller.apply(debugSetting ?? setting)
    syncStatus()
  }

  isolated deinit {
    for observer in resetObservers {
      NSWorkspace.shared.notificationCenter.removeObserver(observer)
    }
    permissionTimer?.invalidate()
  }

  /// Fn＋キーのタップが止めたキーを、録音の修飾キー単独の判定に渡す（`GlobalShortcutController.noteKeyConsumedByChord`, #469）
  func noteKeyConsumedByChord(_ event: KeyTapEvent) {
    controller?.noteKeyConsumedByChord(event)
  }

  /// RegisterEventHotKey でいま登録している組み合わせ（`GlobalShortcutController.registeredCombination`）
  var registeredCombination: KeyCombination? {
    controller?.registeredCombination
  }

  var statusText: String {
    GlobalShortcutStatusText.text(for: status)
  }

  var escapeStatusText: String? {
    GlobalShortcutStatusText.text(for: escapeStatus)
  }

  /// 不足していて、メニューから求められる権限
  var missingPermissions: [EventTapPermission] {
    var result: [EventTapPermission] = []
    if case .unavailable(_, .eventTapUnavailable(.permissionMissing(let permission))) = status {
      result.append(permission)
    }
    if case .unavailable(.permissionMissing(let permission)) = escapeStatus,
      !result.contains(permission)
    {
      result.append(permission)
    }
    return result
  }

  /// 利用者がメニューで選んだときだけ権限を求める（PERM-01）。許可は定期的な確認で反映する
  func requestPermission(_ permission: EventTapPermission) {
    controller?.requestPermission(permission)
  }

  /// 設定画面で割当（録音ショートカット・録音の操作方式）が変わったときに呼ぶ。
  ///
  /// 待機中ならすぐに、セッション中なら待機に戻ってから登録し直す。同じ割当なら何もしない。
  /// 起動引数で割り当てたとき（Debug ビルドだけ）は、その割当のまま変えない
  func updateSetting(_ setting: GlobalShortcutSetting?) {
    guard !usesDebugSetting else { return }
    controller?.update(setting)
  }

  /// セッションの状態が、ショートカット以外の要因（認識の完了・自動停止・メニューの操作など）で変わったときに呼ぶ
  func sessionPhaseDidChange() {
    controller?.sessionPhaseDidChange()
  }

  private func syncStatus() {
    guard let controller else { return }
    status = controller.status
    escapeStatus = controller.escapeStatus
    updatePermissionTimer(usesEventTaps: controller.usesEventTaps)
    onKeyHintsChange(HUDKeyHints(status: status, escapeStatus: escapeStatus))
    onStatusChange?()
  }

  /// 今の割当でイベントタップを使うときだけ、権限を定期的に確かめる。通常の組み合わせだけ・未割り当てなら止める
  /// （待機中に起き続けない, PERM-01）
  private func updatePermissionTimer(usesEventTaps: Bool) {
    guard usesEventTaps else {
      permissionTimer?.invalidate()
      permissionTimer = nil
      return
    }
    guard permissionTimer == nil else { return }
    let timer = Timer.scheduledTimer(
      withTimeInterval: Self.permissionCheckInterval, repeats: true
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.controller?.refreshPermissions() }
    }
    timer.tolerance = Self.permissionCheckInterval / 5
    permissionTimer = timer
  }

  /// 修飾キー単独・Esc 捕捉を使うか。修飾キー単独は使い（#390）、Esc 捕捉は #51 の判定までは使わない。
  /// 設定画面の Esc の説明にも使う。
  ///
  /// Debug ビルドに限り、実機確認のため起動引数で Esc 捕捉を有効にできる: `-UtterDebugEscapeCapture YES`
  static func capabilities() -> ShortcutCapabilities {
    #if DEBUG
      let arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
      let value = (arguments["UtterDebugEscapeCapture"] as? String)?.lowercased() ?? ""
      let escapeCapture = ["yes", "true", "1"].contains(value)
      return ShortcutCapabilities(supportsModifierOnly: true, supportsEscapeCapture: escapeCapture)
    #else
      return .modifierOnlyKeys
    #endif
  }

  /// 起動引数の割当。保存された設定より優先する。Release ビルドと、起動引数がないときは `nil`。
  ///
  /// Debug ビルドに限り、実機確認のため起動引数で割り当てられる:
  /// `open utter.app --args -UtterDebugRecordShortcut ctrl+option+k -UtterDebugRecordShortcutMode ptt`
  /// 修飾キー単独は `fn`・`right-option` 等
  private static func debugSetting() -> GlobalShortcutSetting? {
    #if DEBUG
      // 保存済みの設定（defaults write）は読まず、起動引数だけを見る
      let arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
      guard let text = arguments["UtterDebugRecordShortcut"] as? String else { return nil }
      let mode: ShortcutTriggerMode =
        arguments["UtterDebugRecordShortcutMode"] as? String == "ptt" ? .pushToTalk : .toggle
      if let key = ShortcutNotation.parseModifierKey(text) {
        return GlobalShortcutSetting(modifierKey: key, mode: mode)
      }
      guard let combination = ShortcutNotation.parse(text) else { return nil }
      return GlobalShortcutSetting(combination: combination, mode: mode)
    #else
      return nil
    #endif
  }
}
