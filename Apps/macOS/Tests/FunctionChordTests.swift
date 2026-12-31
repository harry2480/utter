import Carbon.HIToolbox
import CoreGraphics
import Testing
import UtterCore
import UtterPersistence

private let fnFlag = CGEventFlags.maskSecondaryFn.rawValue
private let commandFlag = CGEventFlags.maskCommand.rawValue

private func combination(_ text: String) throws -> KeyCombination {
  try #require(ShortcutNotation.parse(text))
}

private func spec(_ text: String) throws -> FunctionChordSpec {
  try FunctionChordSpec.make(for: combination(text)).get()
}

private func keyDown(_ code: Int, flags: UInt64 = fnFlag, isRepeat: Bool = false) -> KeyTapEvent {
  KeyTapEvent(kind: .keyDown, keyCode: code, flags: flags, isRepeat: isRepeat)
}

private func keyUp(_ code: Int, flags: UInt64 = fnFlag) -> KeyTapEvent {
  KeyTapEvent(kind: .keyUp, keyCode: code, flags: flags)
}

/// 機能を呼ぶのを保留し、後でまとめて呼ぶ
@MainActor
private final class HeldWork {
  var items: [@MainActor () -> Void] = []

  func runAll() {
    let work = items
    items = []
    for item in work { item() }
  }
}

/// 記録中かどうかを、テストの途中で切り替える
@MainActor
private final class RecordingFlag {
  var isOn = true
}

/// Fn＋キーの機能のショートカット（REC-02, TRN-01, ASK-01, #469）
@MainActor
struct FunctionChordTests {
  let taps = StubKeyEventTapFactory()
  let permissions = StubEventTapPermissions()

  private func makeRegistrar(onConsumedKey: @escaping @MainActor (KeyTapEvent) -> Void = { _ in })
    -> FunctionChordRegistrar
  {
    FunctionChordRegistrar(
      tapFactory: taps, permissions: permissions, onConsumedKey: onConsumedKey,
      schedule: { $0() }, isRecordingShortcut: { false })
  }

  // MARK: - 登録内容

  @Test("REC-02: Fn＋英字・数字は登録できる（ほかの修飾キーとの組み合わせを含む）")
  func chordSpecAcceptsLettersAndDigits() throws {
    #expect(try spec("fn+j") == FunctionChordSpec(keyCode: kVK_ANSI_J, modifiers: .function))
    #expect(try spec("fn+l").keyCode == kVK_ANSI_L)
    #expect(try spec("fn+1").keyCode == kVK_ANSI_1)
    #expect(try spec("cmd+fn+j").modifiers == [.command, .function])
  }

  @Test("REC-02: macOS が地球儀キーで使う組み合わせ（Fn＋E の絵文字など）は登録しない")
  func chordSpecRejectsSystemGlobeChords() throws {
    for text in ["fn+a", "fn+c", "fn+d", "fn+e", "fn+f", "fn+h", "fn+n", "fn+q", "shift+fn+a"] {
      #expect(
        FunctionChordSpec.make(for: try combination(text)) == .failure(.systemGlobeChord),
        "\(text)")
    }
    // Shift を足した Fn＋E は一覧にないため登録できる
    #expect(try spec("shift+fn+e").modifiers == [.shift, .function])
  }

  @Test("REC-02: Fn と組み合わせられるのは英字・数字だけ（F キー・矢印・Space などは断る）")
  func chordSpecRejectsOtherKeys() throws {
    for text in ["fn+space", "fn+return", "fn+tab", "fn+delete", "fn+left", "fn+f5", "fn+eisu"] {
      #expect(
        FunctionChordSpec.make(for: try combination(text))
          == .failure(.unsupportedFunctionChordKey),
        "\(text)")
    }
    #expect(FunctionChordSpec.make(for: try combination("cmd+j")) == .failure(.unsupportedKey))
  }

  // MARK: - タップ

  @Test("REC-02: Fn＋J はアクセシビリティのタップで受け、押下・リピート・解放を止めて機能を1回だけ始める")
  func chordFiresOnceAndSwallowsKey() throws {
    permissions.granted = [.accessibility]
    var pressed = 0
    var consumed: [KeyTapEvent] = []
    let registrar = makeRegistrar { consumed.append($0) }
    _ = try registrar.register(spec("fn+j"), onPress: { pressed += 1 }).get()
    let tap = try #require(taps.live(.filter))
    #expect(tap.events == [.keyDown, .keyUp])

    #expect(tap.send(keyDown(kVK_ANSI_J)) == false)
    #expect(tap.send(keyDown(kVK_ANSI_J, isRepeat: true)) == false)
    // Fn を先に離しても、そのキーの解放までは止める
    #expect(tap.send(keyUp(kVK_ANSI_J, flags: 0)) == false)
    #expect(pressed == 1)
    #expect(consumed.count == 3)
    // 解放の後の同じキーは止めない
    #expect(tap.send(keyUp(kVK_ANSI_J, flags: 0)) == true)
  }

  @Test("REC-02: 修飾キーが過不足なく一致しない押下は通す（Fn なしの J・⌘Fn＋J）")
  func chordPassesOtherModifiers() throws {
    permissions.granted = [.accessibility]
    var pressed = 0
    let registrar = makeRegistrar()
    _ = try registrar.register(spec("fn+j"), onPress: { pressed += 1 }).get()
    let tap = try #require(taps.live(.filter))

    #expect(tap.send(keyDown(kVK_ANSI_J, flags: 0)) == true)
    #expect(tap.send(keyUp(kVK_ANSI_J, flags: 0)) == true)
    #expect(tap.send(keyDown(kVK_ANSI_J, flags: fnFlag | commandFlag)) == true)
    #expect(tap.send(keyDown(kVK_ANSI_K)) == true)
    #expect(pressed == 0)
  }

  @Test("REC-02: ショートカットを記録している間は押下を止めず、機能も始めない（同じ Fn＋キーを記録し直せる）")
  func recordingShortcutPassesChord() throws {
    permissions.granted = [.accessibility]
    var pressed = 0
    let recording = RecordingFlag()
    let registrar = FunctionChordRegistrar(
      tapFactory: taps, permissions: permissions, schedule: { $0() },
      isRecordingShortcut: { recording.isOn })
    _ = try registrar.register(spec("fn+j"), onPress: { pressed += 1 }).get()
    let tap = try #require(taps.live(.filter))
    #expect(taps.requestedPurposes == [.functionChord])
    #expect(tap.send(keyDown(kVK_ANSI_J)) == true)
    #expect(tap.send(keyUp(kVK_ANSI_J)) == true)
    #expect(pressed == 0)

    recording.isOn = false
    #expect(tap.send(keyDown(kVK_ANSI_J)) == false)
    #expect(pressed == 1)
  }

  @Test("REC-02: 押下の後、機能を呼ぶ前に解除されたら呼ばない")
  func unregisteredBeforeScheduledPressDoesNotFire() throws {
    permissions.granted = [.accessibility]
    var pressed = 0
    let held = HeldWork()
    let registrar = FunctionChordRegistrar(
      tapFactory: taps, permissions: permissions, schedule: { held.items.append($0) },
      isRecordingShortcut: { false })
    let id = try registrar.register(spec("fn+j"), onPress: { pressed += 1 }).get()
    let tap = try #require(taps.live(.filter))
    tap.send(keyDown(kVK_ANSI_J))
    registrar.unregister(id)
    held.runAll()
    #expect(pressed == 0)

    // 登録したままなら、後から呼んでも呼ぶ
    let again = try registrar.register(spec("fn+j"), onPress: { pressed += 1 }).get()
    let next = try #require(taps.live(.filter))
    next.send(keyDown(kVK_ANSI_J))
    held.runAll()
    #expect(pressed == 1)
    registrar.unregister(again)
  }

  @Test("REC-02: 押し始めを見ていないリピートは止めるだけで、機能を始めない")
  func unseenRepeatDoesNotFire() throws {
    permissions.granted = [.accessibility]
    var pressed = 0
    let registrar = makeRegistrar()
    _ = try registrar.register(spec("fn+j"), onPress: { pressed += 1 }).get()
    let tap = try #require(taps.live(.filter))
    #expect(tap.send(keyDown(kVK_ANSI_J, isRepeat: true)) == false)
    #expect(pressed == 0)
  }

  @Test("REC-02: 解放を取りこぼしても、次のリピートでない押下で機能を始める")
  func lostKeyUpDoesNotBlockNextPress() throws {
    permissions.granted = [.accessibility]
    var pressed = 0
    let registrar = makeRegistrar()
    _ = try registrar.register(spec("fn+j"), onPress: { pressed += 1 }).get()
    let tap = try #require(taps.live(.filter))
    tap.send(keyDown(kVK_ANSI_J))
    tap.send(keyDown(kVK_ANSI_J))
    #expect(pressed == 2)
  }

  @Test("REC-02: 2つの Fn＋キーは1つのタップで受け、それぞれの機能を始める。すべて解除したらタップを外す")
  func multipleChordsShareOneTap() throws {
    permissions.granted = [.accessibility]
    var fired: [String] = []
    let registrar = makeRegistrar()
    let j = try registrar.register(spec("fn+j"), onPress: { fired.append("j") }).get()
    let l = try registrar.register(spec("fn+l"), onPress: { fired.append("l") }).get()
    #expect(taps.created.count == 1)
    let tap = try #require(taps.live(.filter))
    tap.send(keyDown(kVK_ANSI_L))
    tap.send(keyUp(kVK_ANSI_L))
    tap.send(keyDown(kVK_ANSI_J))
    tap.send(keyUp(kVK_ANSI_J))
    #expect(fired == ["l", "j"])

    registrar.unregister(j)
    #expect(registrar.isActive)
    // 解除した組み合わせは通す
    #expect(tap.send(keyDown(kVK_ANSI_J)) == true)
    registrar.unregister(l)
    #expect(!registrar.isActive)
    #expect(tap.isInvalidated)
  }

  @Test("REC-02: アクセシビリティの許可がなければ登録せず、タップも作らない。同じ組み合わせの二重登録は断る")
  func registrationFailures() throws {
    let registrar = makeRegistrar()
    #expect(throws: FunctionChordFailure.permissionMissing) {
      try registrar.register(spec("fn+j"), onPress: {}).get()
    }
    #expect(taps.created.isEmpty)

    permissions.granted = [.accessibility]
    _ = try registrar.register(spec("fn+j"), onPress: {}).get()
    #expect(throws: FunctionChordFailure.alreadyRegistered) {
      try registrar.register(spec("fn+j"), onPress: {}).get()
    }

    taps.succeeds = false
    let other = makeRegistrar()
    #expect(throws: FunctionChordFailure.tapCreationFailed) {
      try other.register(spec("fn+l"), onPress: {}).get()
    }
  }

  @Test("REC-02: OS がタップを止めたら、止めていたキーを忘れて再び有効にする")
  func tapDisabledByOS() throws {
    permissions.granted = [.accessibility]
    let registrar = makeRegistrar()
    _ = try registrar.register(spec("fn+j"), onPress: {}).get()
    let tap = try #require(taps.live(.filter))
    tap.send(keyDown(kVK_ANSI_J))
    tap.disableByOS()
    #expect(tap.isEnabled)
    // 取りこぼした解放の後の、同じキーの解放は止めない
    #expect(tap.send(keyUp(kVK_ANSI_J, flags: 0)) == true)
  }

  @Test("REC-02: 停止の通知を受け取れずにタップが止まっていたら、定期的な確認で再開し、Fn＋J がまた使える")
  func resumesTapStoppedWithoutNotice() throws {
    permissions.granted = [.accessibility]
    var pressed = 0
    let registrar = makeRegistrar()
    let translation = FeatureShortcut(
      registrar: StubHotKeyRegistrar(), systemShortcuts: { [] }, onPress: { pressed += 1 },
      bindingID: FeatureShortcut.translationBindingID, label: "翻訳", chordRegistrar: registrar)
    let fnJ = try combination("fn+j")
    #expect(
      translation.apply(fnJ, recordingShortcut: nil, heldByRecording: nil) == .active(fnJ))
    let tap = try #require(taps.live(.filter))
    tap.stopWithoutNotice()
    tap.send(keyDown(kVK_ANSI_J))
    #expect(pressed == 0)

    // 再開できなければ、次の確認でもう一度試す
    tap.canEnable = false
    translation.refreshChordPermission()
    #expect(!tap.isEnabled)
    tap.canEnable = true
    translation.refreshChordPermission()
    #expect(tap.isEnabled)
    tap.send(keyDown(kVK_ANSI_J))
    #expect(pressed == 1)
    #expect(translation.status == .active(fnJ))
    #expect(taps.created.count == 1)
  }

  @Test("REC-02: utter が送ったキーは判定から外すが、タップの停止の通知は送信元によらず処理する")
  func ownKeyExcludesDisabledNotice() {
    func isOwnKey(_ type: CGEventType, from source: Int64) -> Bool {
      CGKeyEventTap.isOwnKey(type: type, sourceProcessID: source, ownProcessID: 100)
    }
    for type in [CGEventType.keyDown, .keyUp, .flagsChanged] {
      #expect(isOwnKey(type, from: 100))
      #expect(!isOwnKey(type, from: 200))
    }
    for type in [CGEventType.tapDisabledByTimeout, .tapDisabledByUserInput] {
      #expect(!isOwnKey(type, from: 100))
      #expect(!isOwnKey(type, from: 200))
    }
  }

  // MARK: - 録音の Fn 単独との併用

  /// Fn 単独の録音（Toggle）と Fn＋J を併用する組み立て。Fn＋J のタップが止めたキーは、録音の監視のタップには届かない想定
  private func recordingWithChord(notifiesRecording: Bool) throws -> (
    harness: Harness, listen: StubKeyEventTap, filter: StubKeyEventTap, pressed: () -> Int
  ) {
    let harness = Harness(
      capabilities: ShortcutCapabilities(supportsModifierOnly: true, supportsEscapeCapture: false))
    harness.permissions.granted = [.inputMonitoring, .accessibility]
    let fnOnly = GlobalShortcutSetting(modifierKey: .function, mode: .toggle)
    #expect(harness.controller.apply(fnOnly) == .active(fnOnly))
    var pressed = 0
    let registrar = FunctionChordRegistrar(
      tapFactory: harness.taps, permissions: harness.permissions,
      onConsumedKey: { [unowned harness] event in
        if notifiesRecording { harness.controller.noteKeyConsumedByChord(event) }
      },
      schedule: { $0() }, isRecordingShortcut: { false })
    _ = try registrar.register(spec("fn+j"), onPress: { pressed += 1 }).get()
    let listen = try #require(harness.taps.live(.listen))
    let filter = try #require(harness.taps.live(.filter))
    // 登録を保持するため、押下の数を返すクロージャで registrar を捕まえる
    return (
      harness, listen, filter,
      {
        _ = registrar
        return pressed
      }
    )
  }

  private func pressFnJ(listen: StubKeyEventTap, filter: StubKeyEventTap) {
    listen.send(KeyTapEvent(kind: .flagsChanged, keyCode: kVK_Function, flags: fnFlag))
    // J はタップで止めるため、監視のタップには届かない
    #expect(filter.send(keyDown(kVK_ANSI_J)) == false)
    #expect(filter.send(keyUp(kVK_ANSI_J)) == false)
    listen.send(KeyTapEvent(kind: .flagsChanged, keyCode: kVK_Function, flags: 0))
  }

  @Test("REC-02, TRN-01: Fn 単独の録音（Toggle）と併用でき、Fn＋J を押しても録音は始まらない")
  func chordDoesNotStartFnRecording() throws {
    let setup = try recordingWithChord(notifiesRecording: true)
    pressFnJ(listen: setup.listen, filter: setup.filter)
    #expect(setup.pressed() == 1)
    #expect(setup.harness.commands.isEmpty)

    // Fn だけを押して離せば、これまでどおり録音を始める
    setup.listen.send(KeyTapEvent(kind: .flagsChanged, keyCode: kVK_Function, flags: fnFlag))
    setup.listen.send(KeyTapEvent(kind: .flagsChanged, keyCode: kVK_Function, flags: 0))
    #expect(setup.harness.commands == [.startRecording])
  }

  // MARK: - 機能のショートカット

  @Test("TRN-01, ASK-01: 翻訳の Fn＋J・聞くの Fn＋L は、録音の Fn 単独（Toggle）と重ねて登録する")
  func featureShortcutsRegisterChords() throws {
    permissions.granted = [.accessibility]
    let registrar = makeRegistrar()
    let hotKeys = StubHotKeyRegistrar()
    let translation = FeatureShortcut(
      registrar: hotKeys, systemShortcuts: { [] }, onPress: {},
      bindingID: FeatureShortcut.translationBindingID, label: "翻訳", chordRegistrar: registrar)
    let ask = FeatureShortcut(
      registrar: hotKeys, systemShortcuts: { [] }, onPress: {},
      bindingID: FeatureShortcut.askBindingID, label: "気軽に聞く", chordRegistrar: registrar)
    let editMode = FeatureShortcut(registrar: hotKeys, systemShortcuts: { [] }, onPress: {})
    let assignments = ShortcutAssignments(
      editMode: editMode, translation: translation, ask: ask, updateRecording: { _ in },
      heldByRecording: { nil })
    var chordStates: [Bool] = []
    assignments.onFunctionChordsChange = { chordStates.append($0) }
    let fnJ = try combination("fn+j")
    let fnL = try combination("fn+l")
    assignments.update(
      from: AppSettings(
        recordingTrigger: .toggle, recordingShortcut: ModifierOnlyKey.function.combination,
        translationEnabled: true, translationShortcut: fnJ, askEnabled: true, askShortcut: fnL))
    #expect(translation.status == .active(fnJ))
    #expect(ask.status == .active(fnL))
    // Fn＋キーは RegisterEventHotKey には登録しない
    #expect(hotKeys.registered.isEmpty)
    #expect(registrar.isActive)

    // 機能をオフにしたら外す
    assignments.update(
      from: AppSettings(
        recordingTrigger: .toggle, recordingShortcut: ModifierOnlyKey.function.combination,
        translationEnabled: false, translationShortcut: fnJ, askEnabled: false, askShortcut: fnL))
    #expect(!registrar.isActive)
    // 許可の定期的な確認は、Fn＋キーを割り当てている間だけ動かす
    #expect(chordStates == [true, false])
  }

  @Test("REC-02: 許可がないときは理由を出し、許可した後に前面に来たら登録し直す")
  func retriesAfterPermissionGranted() throws {
    let registrar = makeRegistrar()
    let translation = FeatureShortcut(
      registrar: StubHotKeyRegistrar(), systemShortcuts: { [] }, onPress: {},
      bindingID: FeatureShortcut.translationBindingID, label: "翻訳", chordRegistrar: registrar)
    let fnJ = try combination("fn+j")
    #expect(
      translation.apply(fnJ, recordingShortcut: nil, heldByRecording: nil)
        == .unavailable(fnJ, .chordUnavailable(.permissionMissing)))
    #expect(translation.statusText == "翻訳: FnJ を使うには、アクセシビリティの許可が要ります")

    // 許可の直後でタップを作れなかったときも、次の確認で登録し直す
    permissions.granted = [.accessibility]
    taps.succeeds = false
    translation.refreshChordPermission()
    #expect(translation.status == .unavailable(fnJ, .chordUnavailable(.tapCreationFailed)))
    taps.succeeds = true
    translation.refreshChordPermission()
    #expect(translation.status == .active(fnJ))
    #expect(registrar.isActive)

    // 登録中に許可を取り消されたら、登録を外して理由を出す（PERM-02）
    permissions.granted = []
    translation.refreshChordPermission()
    #expect(translation.status == .unavailable(fnJ, .chordUnavailable(.permissionMissing)))
    #expect(!registrar.isActive)
  }

  // MARK: - 記録と保存

  @Test("REC-02: 機能のショートカットの記録では Fn＋J を受け付け、録音ショートカットでは受け付けない")
  func recorderAcceptsChordsOnlyForFeatures() throws {
    var feature = ShortcutRecorder(systemShortcuts: [], acceptsFunctionChord: true)
    #expect(
      feature.handle(.keyDown(keyCode: UInt16(kVK_ANSI_J), modifiers: .function))
        == .recorded(try combination("fn+j")))
    #expect(
      feature.handle(.keyDown(keyCode: UInt16(kVK_ANSI_E), modifiers: .function))
        == .rejected(.systemGlobeChord))

    var recording = ShortcutRecorder(systemShortcuts: [], modifierOnlyMode: .toggle)
    #expect(
      recording.handle(.keyDown(keyCode: UInt16(kVK_ANSI_J), modifiers: .function))
        == .rejected(.functionModifier))
  }

  @Test("TRN-01, ASK-01: 設定画面で翻訳に Fn＋J、聞くに Fn＋L を保存できる")
  func settingsSaveChords() throws {
    var form = SettingsForm(settings: AppSettings())
    form.recordingShortcut = ModifierOnlyKey.function.combination
    form.recordingTrigger = .toggle
    form.translationEnabled = true
    form.translationShortcut = try combination("fn+j")
    form.askEnabled = true
    form.askShortcut = try combination("fn+l")
    let saved = try form.applied(to: AppSettings())
    #expect(saved.translationShortcut == (try combination("fn+j")))
    #expect(saved.askShortcut == (try combination("fn+l")))

    form.translationShortcut = try combination("fn+e")
    #expect(throws: SettingsValidationError.self) { try form.applied(to: AppSettings()) }
  }
}
