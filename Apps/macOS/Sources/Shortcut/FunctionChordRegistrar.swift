import UtterCore

/// Fn＋キーの機能のショートカットの登録（REC-02, #469）。本番は `FunctionChordRegistrar`、テストは Stub を使う。
@MainActor
protocol FunctionChordRegistering: AnyObject {
  /// 登録する。押されたら `onPress` を呼ぶ。登録中は `unregister` するまで `onPress` を保持する
  func register(_ spec: FunctionChordSpec, onPress: @escaping @MainActor () -> Void)
    -> Result<HotKeyRegistrationID, FunctionChordFailure>
  /// 登録を解除する。解除後は `onPress` を呼ばない
  func unregister(_ id: HotKeyRegistrationID)
  /// タップに要る許可（アクセシビリティ）があるか。後から取り消されたことの検出に使う
  var isPermissionGranted: Bool { get }
  /// タップが止まったままなら再開する。OS の停止の通知を受け取れなかったときに備えて、定期的に呼ぶ
  func resumeTapIfStopped()
}

/// Fn＋キーを登録できない理由
enum FunctionChordFailure: Error, Hashable, Sendable {
  /// アクセシビリティの許可がない（キーを止めるタップに要る）
  case permissionMissing
  /// イベントタップを作れない
  case tapCreationFailed
  /// 同じ組み合わせを utter の中で登録済み
  case alreadyRegistered
}

/// Fn＋キーの押下を、アクセシビリティのイベントタップ（defaultTap）で受けて止める（REC-02, #469）。
///
/// 登録が1つ以上ある間だけタップを1つ作り、すべて解除したら外す。キーの判定は `FunctionChordFilter` が行う。
/// defaultTap は打鍵ごとに応答を待つため、コールバックは判定だけにして、機能は抜けてから呼ぶ（`schedule`）。
/// 止めたキーは前面のアプリに渡らないため、録音の修飾キー単独の判定（`ModifierOnlyDetector`）にも届かないことがある
/// （タップの順序による）。Fn 単独の録音が Fn＋キーで始まらないよう、止めたキーを `onConsumedKey` で知らせる。
/// キーコードは判定にだけ使い、記録・ログには出さない。
@MainActor
final class FunctionChordRegistrar: FunctionChordRegistering {
  private let tapFactory: any KeyEventTapFactory
  private let permissions: any EventTapPermissionChecking
  private let onConsumedKey: @MainActor (KeyTapEvent) -> Void
  private let schedule: @MainActor (@escaping @MainActor () -> Void) -> Void
  private let isRecordingShortcut: @MainActor () -> Bool
  private var chords: [HotKeyRegistrationID: Chord] = [:] {
    // 打鍵ごとに作り直さないよう、判定に渡す登録内容を持っておく
    didSet { specs = chords.mapValues(\.spec) }
  }
  private var specs: [HotKeyRegistrationID: FunctionChordSpec] = [:]
  private var nextID: UInt32 = 1
  private var tap: (any KeyEventTap)?
  private var filter = FunctionChordFilter()
  /// 再開できなかったことを記録したか（約5秒ごとに確かめるため、同じ失敗を繰り返し残さない）
  private var hasLoggedResumeFailure = false

  private struct Chord {
    let spec: FunctionChordSpec
    let onPress: @MainActor () -> Void
  }

  /// - Parameters:
  ///   - onConsumedKey: 止めたキーの押下・解放を知らせる（録音の修飾キー単独の判定に渡す）
  ///   - schedule: `onPress` を呼ぶ時機。タップのコールバックの中で重い処理をして OS にタップを止められないよう、
  ///     既定ではコールバックを抜けてから呼ぶ。テストはその場で呼ぶ
  ///   - isRecordingShortcut: 設定画面・初回セットアップでショートカットを記録している最中か。記録中は押下を止めず、
  ///     機能も始めない（同じ Fn＋キーを記録し直せるように）
  init(
    tapFactory: any KeyEventTapFactory,
    permissions: any EventTapPermissionChecking,
    onConsumedKey: @escaping @MainActor (KeyTapEvent) -> Void = { _ in },
    schedule: @escaping @MainActor (@escaping @MainActor () -> Void) -> Void = { work in
      Task { @MainActor in work() }
    },
    isRecordingShortcut: @escaping @MainActor () -> Bool = { ShortcutRecordingActivity.isActive }
  ) {
    self.tapFactory = tapFactory
    self.permissions = permissions
    self.onConsumedKey = onConsumedKey
    self.schedule = schedule
    self.isRecordingShortcut = isRecordingShortcut
  }

  isolated deinit {
    tap?.invalidate()
  }

  var isPermissionGranted: Bool {
    permissions.isGranted(KeyEventTapMode.filter.requiredPermission)
  }

  /// タップを作っているか（登録が1つ以上あるか）
  var isActive: Bool {
    tap != nil
  }

  func register(_ spec: FunctionChordSpec, onPress: @escaping @MainActor () -> Void)
    -> Result<HotKeyRegistrationID, FunctionChordFailure>
  {
    guard !chords.values.contains(where: { $0.spec == spec }) else {
      return .failure(.alreadyRegistered)
    }
    guard isPermissionGranted else {
      return .failure(.permissionMissing)
    }
    if tap == nil {
      guard
        let made = tapFactory.makeTap(
          mode: .filter, purpose: .functionChord, events: [.keyDown, .keyUp], enabled: true,
          handler: { [weak self] event in self?.receive(event) ?? true },
          onDisabled: { [weak self] in self?.tapDisabled() })
      else { return .failure(.tapCreationFailed) }
      tap = made
    }
    let id = HotKeyRegistrationID(rawValue: nextID)
    nextID += 1
    chords[id] = Chord(spec: spec, onPress: onPress)
    return .success(id)
  }

  func unregister(_ id: HotKeyRegistrationID) {
    chords[id] = nil
    guard chords.isEmpty else { return }
    tap?.invalidate()
    tap = nil
    filter.reset()
  }

  /// タップのイベントを判定する。`true` で前面のアプリへ渡し、`false` で止める
  private func receive(_ event: KeyTapEvent) -> Bool {
    // 記録中の押下は記録の画面へ渡す。記録の前に止めた押下の解放は、続けて止める
    if event.kind == .keyDown, isRecordingShortcut() { return true }
    let verdict = filter.handle(event, chords: specs)
    switch verdict {
    case .pass:
      return true
    case .swallow:
      onConsumedKey(event)
      return false
    case .fire(let id):
      onConsumedKey(event)
      // 呼ぶまでの間に解除されたら呼ばない
      schedule { [weak self] in self?.chords[id]?.onPress() }
      return false
    }
  }

  func resumeTapIfStopped() {
    guard let tap else { return }
    guard !tap.isEnabled else {
      hasLoggedResumeFailure = false
      return
    }
    tapDisabled()
    if tap.isEnabled {
      hasLoggedResumeFailure = false
      ShortcutLog.notice(ShortcutLogMessage.tapFoundStopped(purpose: .functionChord, resumed: true))
    } else if !hasLoggedResumeFailure {
      hasLoggedResumeFailure = true
      ShortcutLog.error(ShortcutLogMessage.tapFoundStopped(purpose: .functionChord, resumed: false))
    }
  }

  private func tapDisabled() {
    // 無効化中に解放を取りこぼした可能性があるため、止めているキーを忘れてから再有効化する
    filter.reset()
    tap?.setEnabled(true)
  }
}

/// Fn＋キーの押下を止めるかの判定（REC-02, #469）。
///
/// - 登録した組み合わせのキーが、修飾キーが過不足なく一致して押されたら、止めて機能を始める（リピートは止めるだけ）
/// - 止めたキーのリピートと解放も止める（Fn を先に離しても、そのキーの解放までは止める）。
///   リピートでない押下が来たら、前回の解放を取りこぼしたとみなす
/// - それ以外は通す
struct FunctionChordFilter: Hashable, Sendable {
  enum Verdict: Hashable, Sendable {
    case pass
    case swallow
    /// 止めて、この登録の機能を始める
    case fire(HotKeyRegistrationID)
  }

  /// 止めた押下の解放を待っているキー
  private(set) var swallowing: Set<Int> = []

  mutating func handle(_ event: KeyTapEvent, chords: [HotKeyRegistrationID: FunctionChordSpec])
    -> Verdict
  {
    switch event.kind {
    case .keyUp:
      return swallowing.remove(event.keyCode) == nil ? .pass : .swallow
    case .keyDown:
      if swallowing.contains(event.keyCode) {
        if event.isRepeat { return .swallow }
        // リピートでない押下が来たら、前回の解放を取りこぼしたとみなす
        swallowing.remove(event.keyCode)
      }
      guard
        let id = chords.first(where: {
          $0.value.keyCode == event.keyCode && $0.value.modifiers == event.modifiers
        })?.key
      else { return .pass }
      swallowing.insert(event.keyCode)
      // 押し始めを見ていないリピート（タップを作る前から押していた）は止めるだけにする
      return event.isRepeat ? .swallow : .fire(id)
    case .flagsChanged, .pointer:
      return .pass
    }
  }

  /// タップの無効化などで解放を取りこぼしうるときに呼ぶ
  mutating func reset() {
    swallowing.removeAll()
  }
}
