import AppKit
import Carbon.HIToolbox
import Testing
import UtterCore

struct ShortcutRecorderTests {
  private func key(_ name: String) throws -> ShortcutKey {
    try #require(ShortcutKey(rawValue: name))
  }

  private func down(_ code: Int, _ modifiers: ShortcutModifiers = []) -> ShortcutRecorder.Event {
    .keyDown(keyCode: UInt16(code), modifiers: modifiers)
  }

  /// 修飾キーの押下・解放（変化したキーと、変化した後に押されている修飾キー）
  private func flags(_ code: Int, _ modifiers: ShortcutModifiers) -> ShortcutRecorder.Event {
    .flagsChanged(keyCode: UInt16(code), modifiers: modifiers)
  }

  // MARK: - キー入力の解釈

  @Test("REC-01: 修飾キーを押しながらのキーの押下を組み合わせにして記録を終える")
  func recordsKeyCombination() throws {
    var recorder = ShortcutRecorder(systemShortcuts: [])
    let expected = KeyCombination(key: try key("r"), modifiers: [.option, .command])

    #expect(recorder.handle(flags(kVK_Option, .option)) == nil)
    #expect(recorder.handle(flags(kVK_Command, [.option, .command])) == nil)
    #expect(recorder.handle(down(kVK_ANSI_R, [.option, .command])) == .recorded(expected))
  }

  @Test("REC-01: 修飾キーなしの Esc は記録の取り消しにする")
  func escapeCancels() {
    var recorder = ShortcutRecorder(systemShortcuts: [])

    #expect(recorder.handle(down(kVK_Escape)) == .cancelled)
  }

  @Test("REC-01: 修飾キー付きの Esc は取り消しにせず、組み合わせとして記録する")
  func modifiedEscapeIsRecorded() {
    var recorder = ShortcutRecorder(systemShortcuts: [])
    let expected = KeyCombination(key: .escape, modifiers: .control)

    #expect(recorder.handle(down(kVK_Escape, .control)) == .recorded(expected))
  }

  @Test("AC-14: 修飾キー単独を扱わない割当（Edit Mode）では、修飾キーだけを押して離しても受け付けない")
  func modifierOnlyIsRejected() {
    var recorder = ShortcutRecorder(systemShortcuts: [])

    #expect(recorder.handle(flags(kVK_Command, .command)) == nil)
    #expect(recorder.handle(flags(kVK_Shift, [.command, .shift])) == nil)
    #expect(recorder.handle(flags(kVK_Command, .shift)) == nil)
    #expect(recorder.handle(flags(kVK_Shift, [])) == .rejected(.modifierOnly))
  }

  @Test("REC-01: Fn だけを押して離すと、修飾キー単独を Toggle で受け付けるときだけ Fn として記録する")
  func functionOnlyIsRecordedWhenModifierOnlyIsAccepted() {
    var keyCombinations = ShortcutRecorder(systemShortcuts: [])
    var modifierOnly = ShortcutRecorder(systemShortcuts: [], modifierOnlyMode: .toggle)
    var pushToTalk = ShortcutRecorder(systemShortcuts: [], modifierOnlyMode: .pushToTalk)

    #expect(pushToTalk.handle(flags(kVK_Function, .function)) == nil)
    #expect(pushToTalk.handle(flags(kVK_Function, [])) == .rejected(.functionPushToTalk))

    #expect(keyCombinations.handle(flags(kVK_Function, .function)) == nil)
    #expect(keyCombinations.handle(flags(kVK_Function, [])) == .rejected(.functionModifier))
    #expect(modifierOnly.handle(flags(kVK_Function, .function)) == nil)
    #expect(
      modifierOnly.handle(flags(kVK_Function, []))
        == .recorded(ModifierOnlyKey.function.combination))
  }

  @Test("REC-01: Fn とほかの修飾キーを一緒に押して離しても、修飾キー単独として受け付けない")
  func functionWithOtherModifierIsRejected() {
    var recorder = ShortcutRecorder(systemShortcuts: [], modifierOnlyMode: .toggle)

    #expect(recorder.handle(flags(kVK_Function, .function)) == nil)
    #expect(recorder.handle(flags(kVK_RightOption, [.function, .option])) == nil)
    #expect(recorder.handle(flags(kVK_Function, .option)) == nil)
    #expect(recorder.handle(flags(kVK_RightOption, [])) == .rejected(.functionModifier))
  }

  @Test("REC-01: キーを押した後に修飾キーを離しても、修飾キー単独として扱わない")
  func releaseAfterKeyIsIgnored() {
    var recorder = ShortcutRecorder(systemShortcuts: [], modifierOnlyMode: .toggle)

    #expect(recorder.handle(flags(kVK_Shift, .shift)) == nil)
    #expect(recorder.handle(down(kVK_ANSI_A, .shift)) == .rejected(.missingModifier))
    #expect(recorder.handle(flags(kVK_Shift, [])) == nil)
  }

  // MARK: - 修飾キー単独（#390）

  @Test(
    "REC-02, #390: 修飾キー1つを押して離すと、どちらの操作方式でも左右を区別して記録する",
    arguments: ModifierOnlyKey.allCases.filter { $0 != .function }, ShortcutTriggerMode.allCases)
  func recordsSingleModifier(key: ModifierOnlyKey, mode: ShortcutTriggerMode) {
    var recorder = ShortcutRecorder(systemShortcuts: [], modifierOnlyMode: mode)

    #expect(recorder.handle(flags(key.keyCode, key.modifier)) == nil)
    #expect(recorder.handle(flags(key.keyCode, [])) == .recorded(key.combination))
  }

  @Test("REC-02, #390: 別の修飾キーを2つ押して離すと、1つだけにするよう示す")
  func differentModifiersAreRejected() {
    var recorder = ShortcutRecorder(systemShortcuts: [], modifierOnlyMode: .toggle)

    #expect(recorder.handle(flags(kVK_RightOption, .option)) == nil)
    #expect(recorder.handle(flags(kVK_RightCommand, [.option, .command])) == nil)
    #expect(recorder.handle(flags(kVK_RightOption, .command)) == nil)
    #expect(recorder.handle(flags(kVK_RightCommand, [])) == .rejected(.multipleModifiers))
  }

  @Test("REC-02, #390: 同じ修飾キーの左右を両方押して離すと、1つだけにするよう示す")
  func bothSidesAreRejected() {
    var recorder = ShortcutRecorder(systemShortcuts: [], modifierOnlyMode: .toggle)

    #expect(recorder.handle(flags(kVK_Option, .option)) == nil)
    #expect(recorder.handle(flags(kVK_RightOption, .option)) == nil)
    #expect(recorder.handle(flags(kVK_Option, .option)) == nil)
    #expect(recorder.handle(flags(kVK_RightOption, [])) == .rejected(.multipleModifiers))
  }

  @Test("REC-02, #390: 修飾キーを押したまま通常のキーを押した後は、すべて離すまで修飾キー単独として記録しない")
  func modifiersHeldThroughKeyDownAreNotRecorded() {
    var recorder = ShortcutRecorder(systemShortcuts: [], modifierOnlyMode: .toggle)

    #expect(recorder.handle(flags(kVK_Shift, .shift)) == nil)
    #expect(recorder.handle(flags(kVK_RightShift, .shift)) == nil)
    // 割り当てられない組み合わせ（拒否しても記録は続く）
    #expect(recorder.handle(down(kVK_ANSI_A, .shift)) == .rejected(.missingModifier))
    // 左 Shift を離しても右 Shift が残る。残りを離したことを、右 Shift の単独とは取らない
    #expect(recorder.handle(flags(kVK_Shift, .shift)) == nil)
    #expect(recorder.handle(flags(kVK_RightShift, [])) == nil)

    // すべて離れた後の新しい押下と解放は受け付ける
    let rightShift = ModifierOnlyKey.rightShift
    #expect(recorder.handle(flags(rightShift.keyCode, .shift)) == nil)
    #expect(recorder.handle(flags(rightShift.keyCode, [])) == .recorded(rightShift.combination))
  }

  @Test("REC-02, #390: 記録を始める前から押していた修飾キーは、すべて離すまで修飾キー単独として記録しない")
  func modifiersHeldBeforeRecordingAreNotRecorded() {
    var recorder = ShortcutRecorder(
      systemShortcuts: [], modifierOnlyMode: .toggle, heldModifiers: .shift)

    // 左右の Shift を押したまま記録を始め、左・右の順に離す
    #expect(recorder.handle(flags(kVK_Shift, .shift)) == nil)
    #expect(recorder.handle(flags(kVK_RightShift, [])) == nil)

    // すべて離れた後の新しい押下と解放は受け付ける
    let leftShift = ModifierOnlyKey.leftShift
    #expect(recorder.handle(flags(leftShift.keyCode, .shift)) == nil)
    #expect(recorder.handle(flags(leftShift.keyCode, [])) == .recorded(leftShift.combination))
  }

  @Test("REC-02, #390: 対応表にないキー（Caps Lock）の flagsChanged は、修飾キー単独の記録を妨げない")
  func capsLockDoesNotInterfere() {
    var recorder = ShortcutRecorder(systemShortcuts: [], modifierOnlyMode: .toggle)
    let rightOption = ModifierOnlyKey.rightOption

    #expect(recorder.handle(flags(kVK_CapsLock, [])) == nil)
    #expect(recorder.handle(flags(rightOption.keyCode, .option)) == nil)
    #expect(recorder.handle(flags(kVK_CapsLock, .option)) == nil)
    #expect(recorder.handle(flags(rightOption.keyCode, [])) == .recorded(rightOption.combination))
  }

  @Test("REC-02, #390: Toggle は、その修飾キーを含むシステムのショートカットがあっても記録する")
  func toggleIgnoresModifierOverlap() {
    let optionSpace = KeyCombination(key: .space, modifiers: .option)
    let system = [ShortcutBinding(id: "system.index.0", combination: optionSpace)]
    var recorder = ShortcutRecorder(systemShortcuts: system, modifierOnlyMode: .toggle)
    let rightOption = ModifierOnlyKey.rightOption.combination

    #expect(recorder.handle(flags(kVK_RightOption, .option)) == nil)
    #expect(recorder.handle(flags(kVK_RightOption, [])) == .recorded(rightOption))
  }

  @Test("REC-02, #390: Push-to-talk は、その修飾キーを含むシステムのショートカットと重なれば記録しない")
  func pushToTalkRejectsModifierOverlap() {
    let optionSpace = KeyCombination(key: .space, modifiers: .option)
    let system = [ShortcutBinding(id: "system.index.0", combination: optionSpace)]
    var recorder = ShortcutRecorder(systemShortcuts: system, modifierOnlyMode: .pushToTalk)
    let overlap = ShortcutRecorder.Outcome.rejected(.modifierOverlapsSystemShortcut)

    #expect(recorder.handle(flags(kVK_RightOption, .option)) == nil)
    #expect(recorder.handle(flags(kVK_RightOption, [])) == overlap)
  }

  @Test("REC-01: 受け付けない入力の後も記録を続け、次の入力で記録できる")
  func continuesAfterRejection() throws {
    var recorder = ShortcutRecorder(systemShortcuts: [])
    let expected = KeyCombination(key: try key("k"), modifiers: .control)

    #expect(recorder.handle(down(kVK_ANSI_K)) == .rejected(.missingModifier))
    #expect(recorder.handle(down(kVK_ANSI_K, .control)) == .recorded(expected))
  }

  @Test("REC-01: 修飾キーなし・Shift だけの文字キー・Space・Return は受け付けない")
  func typingKeysNeedModifier() {
    var recorder = ShortcutRecorder(systemShortcuts: [])

    #expect(recorder.handle(down(kVK_ANSI_A)) == .rejected(.missingModifier))
    #expect(recorder.handle(down(kVK_Space, .shift)) == .rejected(.missingModifier))
    #expect(recorder.handle(down(kVK_Return)) == .rejected(.missingModifier))
  }

  @Test("REC-01: Fn を含む文字キーの組み合わせは受け付けない")
  func functionWithKeyIsRejected() {
    var recorder = ShortcutRecorder(systemShortcuts: [])
    let event = down(kVK_ANSI_A, [.function, .command])

    #expect(recorder.handle(event) == .rejected(.functionModifier))
  }

  @Test("REC-01: F キー・矢印キーに付く Fn のビットは外し、F キーは修飾キーなしでも記録する")
  func functionBitOnFunctionAndArrowKeysIsIgnored() throws {
    var recorder = ShortcutRecorder(systemShortcuts: [])
    let f5 = KeyCombination(key: try key("f5"))
    let left = KeyCombination(key: try key("left"), modifiers: .option)

    #expect(recorder.handle(down(kVK_F5, .function)) == .recorded(f5))
    #expect(recorder.handle(down(kVK_LeftArrow, [.function, .option])) == .recorded(left))
  }

  @Test("REC-01: 対応表にないキーは受け付けない")
  func unsupportedKeyIsRejected() {
    var recorder = ShortcutRecorder(systemShortcuts: [])

    #expect(recorder.handle(down(kVK_Home, .command)) == .rejected(.unsupportedKey))
    #expect(recorder.handle(down(kVK_ANSI_Minus, .command)) == .rejected(.unsupportedKey))
  }

  @Test("REC-02: 有効なシステムのショートカットと同じ組み合わせは受け付けない")
  func systemShortcutConflictIsRejected() {
    let spotlight = KeyCombination(key: .space, modifiers: .command)
    let system = [ShortcutBinding(id: "system.index.0", combination: spotlight)]
    var recorder = ShortcutRecorder(systemShortcuts: system)
    let other = KeyCombination(key: .space, modifiers: [.command, .option])

    #expect(recorder.handle(down(kVK_Space, .command)) == .rejected(.conflictsWithSystemShortcut))
    #expect(recorder.handle(down(kVK_Space, [.command, .option])) == .recorded(other))
  }

  // MARK: - 判定

  @Test("REC-01: 登録できない組み合わせの理由を返し、登録できる組み合わせには返さない")
  func issueForCombination() throws {
    let valid = KeyCombination(key: try key("r"), modifiers: [.option, .command])
    let optionOnly = try #require(KeyCombination(modifierOnly: .option))

    #expect(ShortcutRecorder.issue(for: valid, systemShortcuts: []) == nil)
    #expect(ShortcutRecorder.issue(for: optionOnly, systemShortcuts: []) == .modifierOnly)
    #expect(ShortcutRecorder.issue(for: .escape, systemShortcuts: []) == .missingModifier)
  }

  /// 修飾キー単独の割当と、操作方式（なければ修飾キー単独を受け付けない）と、期待する問題
  private static let modifierOnlyIssueCases:
    [(KeyCombination?, ShortcutTriggerMode?, ShortcutRecordingIssue?)] = [
      (ModifierOnlyKey.rightOption.combination, nil, .modifierOnly),
      (ModifierOnlyKey.rightOption.combination, .toggle, nil),
      (KeyCombination(modifierOnly: .option), .toggle, .multipleModifiers),
      (ModifierOnlyKey.function.combination, .toggle, nil),
      (ModifierOnlyKey.function.combination, .pushToTalk, .functionPushToTalk),
      (ModifierOnlyKey.function.combination, nil, .functionModifier),
    ]

  @Test(
    "REC-02, #390: 修飾キー単独は、操作方式を渡したときだけ、左右を決めた1つだけを割り当てられる",
    arguments: modifierOnlyIssueCases)
  func issueForModifierOnly(
    combination: KeyCombination?, mode: ShortcutTriggerMode?, expected: ShortcutRecordingIssue?
  ) throws {
    let combination = try #require(combination)

    let issue = ShortcutRecorder.issue(
      for: combination, systemShortcuts: [], modifierOnlyMode: mode)

    #expect(issue == expected)
  }

  // MARK: - 修飾キーの変換

  @Test("REC-01: NSEvent の修飾キーを変換し、Caps Lock・テンキーのビットは使わない")
  func convertsModifierFlags() {
    let flags: NSEvent.ModifierFlags = [.command, .option, .control, .shift, .function]
    let all: ShortcutModifiers = [.command, .option, .control, .shift, .function]

    #expect(ShortcutRecorder.modifiers(from: flags) == all)
    #expect(ShortcutRecorder.modifiers(from: [.capsLock, .numericPad, .command]) == .command)
    #expect(ShortcutRecorder.modifiers(from: []) == [])
  }

  // MARK: - 表示

  @Test("REC-01: 現在の割当を macOS のメニューと同じ表記で出し、未設定なら「未設定」と出す")
  func displayText() throws {
    let optionCommandR = KeyCombination(key: try key("r"), modifiers: [.command, .option])
    let controlShiftSpace = KeyCombination(key: .space, modifiers: [.shift, .control])

    #expect(ShortcutRecorder.displayText(for: optionCommandR) == "⌥⌘R")
    #expect(ShortcutRecorder.displayText(for: controlShiftSpace) == "⌃⇧Space")
    #expect(ShortcutRecorder.displayText(for: KeyCombination(key: try key("f13"))) == "F13")
    #expect(ShortcutRecorder.displayText(for: nil) == "未設定")
  }

  @Test("REC-01: 受け付けない理由の文言はすべて空でなく、互いに異なる")
  func issueMessages() {
    let issues: [ShortcutRecordingIssue] = [
      .modifierOnly, .multipleModifiers, .functionModifier, .unsupportedKey, .missingModifier,
      .reservedForCancel, .conflictsWithSystemShortcut, .modifierOverlapsSystemShortcut,
    ]
    let messages = issues.map(\.message)

    #expect(messages.allSatisfy { !$0.isEmpty })
    #expect(Set(messages).count == issues.count)
  }

  @Test("REC-01: 別の行で記録を始めると、前の行の記録をやめる")
  @MainActor
  func onlyOneRowRecords() {
    var stopped: [String] = []
    ShortcutRecordingActivity.begin {
      stopped.append("前の行")
      ShortcutRecordingActivity.end()
    }
    ShortcutRecordingActivity.begin { stopped.append("後の行") }
    #expect(stopped == ["前の行"])
    // 数は後の行の1つだけ
    ShortcutRecordingActivity.end()
    #expect(!ShortcutRecordingActivity.isActive)
  }
}
