import Foundation
import Testing
import UtterCore

/// 選択範囲を読み、確かめてから置き換え、元に戻す共通部品（AC-14）。AX は Stub の入力欄に置き換える
@MainActor
struct SelectionReplacerTests {
  private static let target = InsertionTargetID(rawValue: "field")
  private static let app = "com.example.editor"
  /// 「明日は会議です。」の「会議」（UTF-16 で 3〜4）を選択した入力欄
  private static let value = "明日は会議です。"
  private static let selected = FieldSnapshot.Selection(location: 3, length: 2)

  let log = InsertionLog()
  let field = FakeTextField(
    value: SelectionReplacerTests.value, selection: SelectionReplacerTests.selected)
  let inspector = StubInspector(
    targets: [
      FocusedInsertionTarget(
        id: SelectionReplacerTests.target, app: SelectionReplacerTests.app, secureField: .off)
    ],
    recorded: SelectionReplacerTests.target)
  let permissions = StubPermissions()
  let clock: StubClock
  let selectionField: StubEditField

  init() {
    clock = StubClock(log: log)
    selectionField = StubEditField(field: field, target: Self.target, log: log)
  }

  private func replacer(excluded: Set<String> = []) -> SelectionReplacer {
    SelectionReplacer(
      inspector: inspector, field: selectionField, permissions: permissions, clock: clock,
      sensitivePolicy: { SensitiveInputPolicy(excludedApps: excluded) })
  }

  private func captured() throws -> CapturedSelection {
    try replacer().capture().get()
  }

  // MARK: 読む

  @Test("AC-14: 選択範囲・選択テキスト・入力欄・前面アプリを読む")
  func capturesSelection() throws {
    let selection = try captured()

    #expect(selection.target == Self.target)
    #expect(selection.app == Self.app)
    #expect(selection.range == Self.selected)
    #expect(selection.text == "会議")
  }

  @Test("AC-14: 読めない理由を分けて返す")
  func captureFailures() {
    permissions.accessibility = false
    #expect(replacer().capture() == .failure(.accessibilityNotTrusted))
    permissions.accessibility = true

    inspector.recorded = nil
    #expect(replacer().capture() == .failure(.targetMissing))
    inspector.recorded = Self.target

    field.selection = FieldSnapshot.Selection(location: 3, length: 0)
    #expect(replacer().capture() == .failure(.noSelection))
    field.selection = Self.selected

    // kAXSelectedTextAttribute と値・範囲から切り出した文字列が食い違う
    selectionField.selectedTextOverride = "会"
    #expect(replacer().capture() == .failure(.selectionUnreadable))
    selectionField.selectedTextOverride = nil

    field.readable = false
    #expect(replacer().capture() == .failure(.selectionUnreadable))
  }

  @Test("TRN-02, ASK-03: 値と選択範囲を確かめられない入力欄では、選択中の文だけを読み、置き換えには使わない")
  func capturesTextOnlyWhenValueUnreadable() throws {
    let normal = try replacer().captureAllowingTextOnly().get()
    #expect(normal.canReplace)
    #expect(normal.selection.text == "会議")

    field.readable = false
    let textOnly = try replacer().captureAllowingTextOnly().get()
    #expect(!textOnly.canReplace)
    #expect(textOnly.selection.target == Self.target)
    #expect(textOnly.selection.app == Self.app)
    #expect(textOnly.selection.text == "会議")

    selectionField.selectedTextOverride = "  "
    #expect(replacer().captureAllowingTextOnly().failure == .noSelection)
    selectionField.selectedTextOverride = nil
    selectionField.selectedTextReadable = false
    #expect(replacer().captureAllowingTextOnly().failure == .selectionUnreadable)
  }

  @Test("7章: 選択中の文だけを読むときも、入力欄を記録するのは1回で、読み直しでフォーカスが移った入力欄は読まない")
  func textOnlyRecordsFocusOnce() throws {
    field.readable = false
    var records = 0
    inspector.onRecord = { records += 1 }

    _ = try replacer().captureAllowingTextOnly().get()

    #expect(records == 1)
    #expect(inspector.focusQueries == 1)
  }

  @Test("TRN-14: 読めなかった入力欄は記録し直さず、前に記録した入力欄の識別子を手放さない")
  func failedCaptureKeepsRecordedTarget() throws {
    var records = 0
    inspector.onRecord = { records += 1 }

    field.selection = FieldSnapshot.Selection(location: 3, length: 0)
    #expect(replacer().capture() == .failure(.noSelection))
    #expect(replacer().captureAllowingTextOnly().failure == .noSelection)
    inspector.targets = [nil]
    #expect(replacer().captureAllowingTextOnly().failure == .targetMissing)
    #expect(records == 0)

    inspector.targets = [
      FocusedInsertionTarget(id: Self.target, app: Self.app, secureField: .off)
    ]
    field.selection = Self.selected
    _ = try captured()
    #expect(records == 1)
  }

  @Test("7章: 読む間にフォーカスが別の入力欄へ移れば、読めなかったとする")
  func focusMovedWhileReadingIsMissing() {
    inspector.recorded = InsertionTargetID(rawValue: "other")
    #expect(replacer().capture() == .failure(.targetMissing))
    #expect(replacer().captureAllowingTextOnly().failure == .targetMissing)
  }

  @Test("TRN-02, ASK-03: 本文で選んだ文は、求めたとき（翻訳）だけ読む。気軽に聞くの既定では読まない")
  func documentSelectionOnlyWhenRequested() throws {
    field.selection = FieldSnapshot.Selection(location: 3, length: 0)
    selectionField.document = .text("Selected in the page.")

    #expect(replacer().captureAllowingTextOnly().failure == .noSelection)
    let reading = try replacer().captureAllowingTextOnly(includingDocument: true).get()
    #expect(reading.selection.text == "Selected in the page.")
    #expect(!reading.canReplace)
  }

  @Test("7章: パスワード欄・除外アプリでは、選択中の文だけの読み取りも読まない")
  func textOnlyIsNotReadFromSensitiveInput() {
    field.readable = false
    inspector.targets = [FocusedInsertionTarget(id: Self.target, app: Self.app, secureField: .on)]
    guard case .failure(.sensitiveInput) = replacer().captureAllowingTextOnly() else {
      Issue.record("パスワード欄で読んだ")
      return
    }
    #expect(selectionField.selectedTextReads == 0)

    inspector.targets = [FocusedInsertionTarget(id: Self.target, app: Self.app, secureField: .off)]
    guard case .failure(.sensitiveInput) = replacer(excluded: [Self.app]).captureAllowingTextOnly()
    else {
      Issue.record("除外アプリで読んだ")
      return
    }
    #expect(selectionField.selectedTextReads == 0)
  }

  @Test("7章: パスワード欄・除外アプリでは読まない")
  func sensitiveInputIsNotRead() {
    inspector.targets = [FocusedInsertionTarget(id: Self.target, app: Self.app, secureField: .on)]
    guard case .failure(.sensitiveInput(let reasons)) = replacer().capture() else {
      Issue.record("パスワード欄で読んだ")
      return
    }
    #expect(!reasons.isEmpty)

    inspector.targets = [FocusedInsertionTarget(id: Self.target, app: Self.app, secureField: .off)]
    guard case .failure(.sensitiveInput) = replacer(excluded: [Self.app]).capture() else {
      Issue.record("除外アプリで読んだ")
      return
    }
  }

  @Test("7章, AC-12: 送る直前の判定は、読んだ入力欄と読んだときの前面アプリで行う")
  func sensitivityAtSendTime() throws {
    let selection = try captured()
    #expect(
      replacer().sensitivity(of: selection.target, app: selection.app).allowsCloudTransmission)

    selectionField.secure = .on
    #expect(
      !replacer().sensitivity(of: selection.target, app: selection.app).allowsCloudTransmission)
    #expect(!SelectionReplacer.undeterminedDecision.allowsCloudTransmission)
  }

  // MARK: 置き換え

  @Test("AC-14: 元の文字列が残っていれば置き換えて読み戻す")
  func replacesAndReadsBack() async throws {
    let selection = try captured()

    let result = await replacer().replace(
      in: selection.target, app: selection.app, range: selection.range, expected: selection.text,
      with: "打ち合わせ")

    #expect(
      result
        == .success(SelectionReplacement(result: .verified(.accessibility), valueLengthBefore: 8)))
    #expect(field.value == "明日は打ち合わせです。")
  }

  @Test("AC-14: 選択範囲が動いていれば元の範囲を選び直してから置き換える")
  func reselectsMovedSelection() async throws {
    let selection = try captured()
    field.selection = FieldSnapshot.Selection(location: 0, length: 0)

    let result = await replacer().replace(
      in: selection.target, app: selection.app, range: selection.range, expected: selection.text,
      with: "打ち合わせ")

    #expect(selectionField.selections == [Self.selected])
    #expect(field.value == "明日は打ち合わせです。")
    #expect((try? result.get())?.result == .verified(.accessibility))
  }

  @Test("AC-14: 置き換えられないときは書き込まずに理由を返す")
  func replacementFailures() async throws {
    let selection = try captured()
    func replace() async -> Result<SelectionReplacement, SelectionReplacementFailure> {
      await replacer().replace(
        in: selection.target, app: selection.app, range: selection.range,
        expected: selection.text, with: "打ち合わせ")
    }

    field.value = "明日は会合です。"
    #expect(await replace() == .failure(.selectionChanged))
    field.value = Self.value

    field.selection = FieldSnapshot.Selection(location: 0, length: 0)
    selectionField.selectable = false
    #expect(await replace() == .failure(.cannotReselect))
    selectionField.selectable = true
    field.selection = Self.selected

    selectionField.secure = .on
    guard case .failure(.sensitiveInput) = await replace() else {
      Issue.record("パスワード欄に書き込んだ")
      return
    }
    selectionField.secure = .off

    permissions.accessibility = false
    #expect(await replace() == .failure(.accessibilityNotTrusted))
    permissions.accessibility = true

    field.axSettable = false
    #expect(await replace() == .failure(.replacementFailed))
    field.axSettable = true

    field.readable = false
    #expect(await replace() == .failure(.targetMissing))

    #expect(log.sentInsertions.isEmpty)
    #expect(field.value == Self.value)
  }

  @Test("INS-05: 読み戻しで確かめられなくても書き込み直さない")
  func doesNotRetryUnconfirmedReplacement() async throws {
    let selection = try captured()
    field.axBehavior = .ignored

    let result = await replacer().replace(
      in: selection.target, app: selection.app, range: selection.range, expected: selection.text,
      with: "打ち合わせ")

    #expect(result == .failure(.replacementFailed))
    #expect(log.sentInsertions.count == 1)
  }

  // MARK: 元に戻す

  private func replaced(with text: String) async throws -> ReplacedSelection {
    let selection = try captured()
    let replacement = try await replacer().replace(
      in: selection.target, app: selection.app, range: selection.range, expected: selection.text,
      with: text
    ).get()
    return ReplacedSelection(
      selection, replacedWith: text, valueLengthBefore: replacement.valueLengthBefore)
  }

  @Test("AC-14: 置き換えた範囲と値の長さを覚える")
  func remembersReplacedRange() async throws {
    let replaced = try await replaced(with: "打ち合わせ")

    #expect(replaced.range == FieldSnapshot.Selection(location: 3, length: 5))
    #expect(replaced.originalLength == 2)
    #expect(replaced.originalText == "会議")
    #expect(replaced.replacementText == "打ち合わせ")
    #expect(replaced.valueLengthBefore == 8)
    #expect(replaced.valueLengthAfter == 11)
  }

  @Test("AC-14: 置き換えたままなら元のテキストへ書き戻す")
  func restores() async throws {
    let replaced = try await replaced(with: "打ち合わせ")

    #expect(replacer().restorationCheck(of: replaced) == .stillReplaced)
    let result = await replacer().restore(replaced, expected: "打ち合わせ", with: "会議")

    #expect((try? result.get())?.result == .verified(.accessibility))
    #expect(field.value == Self.value)
  }

  @Test("AC-14: ⌘Z などで元に戻っていれば、そうと分かる（置き換えたテキストが元を含む場合も取り違えない）")
  func detectsAlreadyRestored() async throws {
    let replaced = try await replaced(with: "会議室")
    field.value = Self.value

    #expect(replacer().restorationCheck(of: replaced) == .alreadyRestored)
  }

  @Test("AC-14: 置き換えた後に書き換えられていれば上書きしない")
  func detectsChangedAfterReplacement() async throws {
    let replaced = try await replaced(with: "打ち合わせ")
    field.value = "明日は打ち合わせでした。"
    #expect(replacer().restorationCheck(of: replaced) == .stillReplaced)

    field.value = "明日は相談です。"
    #expect(replacer().restorationCheck(of: replaced) == .changed)
    let result = await replacer().restore(replaced, expected: "打ち合わせ", with: "会議")
    #expect(result == .failure(.changedSinceCommit))
    #expect(field.value == "明日は相談です。")
  }

  @Test("AC-14: 値を読めないときは、書き戻しの前の確認に任せる")
  func unreadableValueDefersToRestore() async throws {
    let replaced = try await replaced(with: "打ち合わせ")
    field.readable = false

    #expect(replacer().restorationCheck(of: replaced) == .stillReplaced)
    #expect(
      await replacer().restore(replaced, expected: "打ち合わせ", with: "会議")
        == .failure(.targetMissing))
  }

  @Test("AC-14: 文字の境界でない範囲は切り出さない")
  func textAtCharacterBoundaries() {
    #expect(SelectionReplacer.text(in: "a👍b", at: .init(location: 1, length: 2)) == "👍")
    #expect(SelectionReplacer.text(in: "a👍b", at: .init(location: 1, length: 1)) == nil)
    #expect(SelectionReplacer.text(in: "abc", at: .init(location: 2, length: 2)) == nil)
  }

  // MARK: 伏せ方

  @Test("7章: 読んだ選択・置き換えた選択の本文を、文字列表現・リフレクションに出さない")
  func descriptionsHideText() throws {
    let selection = CapturedSelection(
      target: Self.target, app: Self.app, range: Self.selected, text: "秘密の選択")
    let replaced = ReplacedSelection(selection, replacedWith: "内緒の訳", valueLengthBefore: 10)
    for value in [selection as Any, replaced as Any] {
      var dumped = ""
      // check-logging: allow テスト内の文字列へ書き出し、伏せ方を確かめるだけ（標準出力には出さない）
      dump(value, to: &dumped)
      let mirrored = Mirror(reflecting: value).children.map { "\($0.label ?? ""): \($0.value)" }
      for output in [
        String(describing: value), String(reflecting: value), dumped,
        mirrored.joined(separator: ","),
      ] {
        #expect(!output.contains("秘密"))
        #expect(!output.contains("内緒"))
      }
    }
    #expect(String(describing: selection).contains("characters: 5"))
  }
}

extension Result {
  /// 失敗したときの値（成功なら `nil`）
  fileprivate var failure: Failure? {
    if case .failure(let failure) = self { failure } else { nil }
  }
}
