import Testing
import UtterCore

@testable import UtterText

struct RealtimeDirectSessionTests {
  private static let target = InsertionTargetID(rawValue: "field-1")
  private static let supported = RealtimeDirectRequirements(
    isEnabled: true, isExcludedApp: false,
    isTerminal: false)

  /// 入力欄を模した値。テストの中でアプリ側の読み書きを再現する。
  private struct Field {
    var units: [UInt16]
    var caret: Int
    var target: InsertionTargetID? = RealtimeDirectSessionTests.target

    init(_ text: String, caret: Int? = nil) {
      units = Array(text.utf16)
      self.caret = caret ?? units.count
    }

    var text: String {
      String(decoding: units, as: UTF16.self)
    }

    var observation: RealtimeDirectFieldObservation {
      RealtimeDirectFieldObservation(
        target: target, value: text, selectedRange: UTF16TextRange(location: caret, length: 0))
    }

    /// アプリ側の置き換え。照合済みの範囲だけを置き換え、カーソルを指定の位置に置く。
    mutating func apply(_ edit: RealtimeDirectEdit) {
      let current = String(
        decoding: units[edit.range.location..<edit.range.upperBound], as: UTF16.self)
      #expect(current.utf16.elementsEqual(edit.expectedText.utf16))
      units.replaceSubrange(
        edit.range.location..<edit.range.upperBound, with: Array(edit.replacement.utf16))
      caret = edit.caretLocation
    }
  }

  private static func start(_ field: Field) throws -> RealtimeDirectSession {
    try RealtimeDirectSession(
      requirements: supported,
      observation: field.observation)
  }

  /// 受け取ったテキストを順に書き込み、最後の結果を返す。
  @discardableResult
  private static func write(
    _ texts: [String], session: inout RealtimeDirectSession, field: inout Field
  ) throws -> RealtimeDirectStep {
    var step = RealtimeDirectStep.unchanged
    for text in texts {
      step = try session.update(to: text, observation: field.observation)
      if case .write(let edit) = step {
        field.apply(edit)
      }
    }
    return step
  }

  // MARK: - 使える条件

  @Test("AC-15: 除外したアプリでは自動的に無効になり、それ以外のアプリでは使える")
  func excludedAppIsUnavailable() throws {
    #expect(Self.supported.unavailableReasons.isEmpty)
    let requirements = RealtimeDirectRequirements(
      isEnabled: true, isExcludedApp: true, isTerminal: false)

    #expect(requirements.unavailableReasons == [.excludedApp])
    #expect(throws: RealtimeDirectSessionError.unavailable([.excludedApp])) {
      try RealtimeDirectSession(
        requirements: requirements,
        observation: Field("").observation)
    }
  }

  @Test("AC-15: 選んでいない、またはターミナル系のアプリでは使えない")
  func disabledOrTerminalIsUnavailable() {
    var requirements = Self.supported
    requirements.isEnabled = false
    #expect(requirements.unavailableReasons == [.disabledByUser])

    requirements = Self.supported
    requirements.isTerminal = true
    #expect(requirements.unavailableReasons == [.terminal])

    // 挿入の設定・計画からターミナル系かどうかを受け取り、挿入の判定とそろえる
    let terminalProfile = AppInsertionProfile(isTerminal: true)
    #expect(
      RealtimeDirectRequirements(isEnabled: true, isExcludedApp: false, profile: terminalProfile)
        .unavailableReasons == [.terminal])
    let plan = InsertionPolicy(profiles: ["com.apple.terminal": terminalProfile]).plan(
      app: "com.apple.Terminal", verification: .compare(recorded: Self.target),
      permittedRoutes: [.accessibility])
    #expect(
      RealtimeDirectRequirements(isEnabled: true, isExcludedApp: false, plan: plan)
        .unavailableReasons == [.terminal])
  }

  @Test("AC-15: 開始時に入力対象・値・カーソル位置を確かめられなければ使えない")
  func startRequiresReadableField() {
    let cases: [(RealtimeDirectFieldObservation, Set<RealtimeDirectUnavailableReason>)] = [
      (
        RealtimeDirectFieldObservation(
          target: nil, value: "", selectedRange: UTF16TextRange(location: 0, length: 0)),
        [.targetUnknown]
      ),
      (
        RealtimeDirectFieldObservation(
          target: Self.target, value: nil,
          selectedRange: UTF16TextRange(location: 0, length: 0)),
        [.fieldUnreadable]
      ),
      (
        RealtimeDirectFieldObservation(target: Self.target, value: "abc", selectedRange: nil),
        [.fieldUnreadable]
      ),
      (
        RealtimeDirectFieldObservation(
          target: Self.target, value: "abc", selectedRange: UTF16TextRange(location: 4, length: 0)
        ),
        [.fieldUnreadable]
      ),
      (
        // サロゲートペア（𠮷）の途中
        RealtimeDirectFieldObservation(
          target: Self.target, value: "𠮷", selectedRange: UTF16TextRange(location: 1, length: 0)),
        [.fieldUnreadable]
      ),
      (
        // 結合文字（e + U+0301）の途中
        RealtimeDirectFieldObservation(
          target: Self.target, value: "e\u{301}",
          selectedRange: UTF16TextRange(location: 1, length: 0)),
        [.fieldUnreadable]
      ),
      (
        // ZWJ で連結した絵文字（👨‍👩‍👧）の途中
        RealtimeDirectFieldObservation(
          target: Self.target, value: "👨‍👩‍👧",
          selectedRange: UTF16TextRange(location: 3, length: 0)),
        [.fieldUnreadable]
      ),
      (
        RealtimeDirectFieldObservation(
          target: Self.target, value: "abc", selectedRange: UTF16TextRange(location: 1, length: 2)
        ),
        [.selectionNotEmpty]
      ),
    ]

    for (observation, reasons) in cases {
      #expect(throws: RealtimeDirectSessionError.unavailable(reasons)) {
        try RealtimeDirectSession(requirements: Self.supported, observation: observation)
      }
    }
  }

  @Test(
    "AC-15: 負の値やあふれる範囲は不正として扱い、開始時なら使えない",
    arguments: [(-1, 0), (0, -1), (Int.max, 1)])
  func rejectsInvalidRanges(_ location: Int, _ length: Int) {
    let range = UTF16TextRange(location: location, length: length)

    #expect(range == nil)
    #expect(throws: RealtimeDirectSessionError.unavailable([.fieldUnreadable])) {
      try RealtimeDirectSession(
        requirements: Self.supported,
        observation: RealtimeDirectFieldObservation(
          target: Self.target, value: "abc", selectedRange: range))
    }
  }

  // MARK: - 書き込み

  /// 値では末尾（4）にあるカーソルを、選択範囲では 2 と答える入力欄に「はい」を書き込んだ記録
  private static func writingWithShiftedSelection() throws -> RealtimeDirectSession {
    var session = try RealtimeDirectSession(
      requirements: supported, observation: shifted("前\n\n後", caret: 2))
    _ = try session.update(to: "はい", observation: shifted("前\n\n後", caret: 2))
    return session
  }

  private static func shifted(_ value: String, caret: Int) -> RealtimeDirectFieldObservation {
    RealtimeDirectFieldObservation(
      target: target, value: value, selectedRange: UTF16TextRange(location: caret, length: 0))
  }

  /// 書き込みの直後の読み戻し。呼び出し側は反映を待って読み直すため、同じ値を2回渡す
  private static func readBack(_ value: String, into session: inout RealtimeDirectSession) -> Bool {
    _ = session.confirmWritten(value)
    return session.confirmWritten(value)
  }

  @Test("AC-15: 最初の書き込みが記録と違う位置に1回だけ入っていたら、その位置に合わせて続きを書き込める")
  func realignsToWhereFirstWriteLanded() throws {
    var session = try Self.writingWithShiftedSelection()

    #expect(Self.readBack("前\n\n後はい", into: &session))
    #expect(session.anchor == 2 && session.valueAnchor == 4)
    #expect(session.rebase == RealtimeDirectRebase(shift: 2, lengthChange: 0))
    let step = try session.update(
      to: "はいはい", observation: Self.shifted("前\n\n後はい", caret: 4))
    #expect(
      step
        == .write(
          RealtimeDirectEdit(
            range: UTF16TextRange(validLocation: 4, length: 0), expectedText: "",
            replacement: "はい", caretLocation: 6)))
  }

  @Test(
    "AC-15, INS-03: 二重に入った・別の文字が混ざった・反映されていない値は、基準に取り直さない",
    arguments: ["前\n\n後はいはい", "前\n\nは後はい", "前\n\n後いは", "前\n\n後", "前\n\nは後い", "はいはい"])
  func doesNotRebaseOntoUnexpectedValue(value: String) throws {
    var session = try Self.writingWithShiftedSelection()

    #expect(!Self.readBack(value, into: &session))
    #expect(session.valueAnchor == 2 && session.rebase == nil)
  }

  @Test("AC-15, INS-03: 書き込む文字がもとから入力欄にあっても、増えていなければ反映されたとみなさない")
  func doesNotRebaseWhenTextWasAlreadyThere() throws {
    var session = try RealtimeDirectSession(
      requirements: Self.supported, observation: Self.shifted("はい\n\n後", caret: 2))
    _ = try session.update(to: "はい", observation: Self.shifted("はい\n\n後", caret: 2))

    #expect(!Self.readBack("はい\n後", into: &session))
    #expect(session.rebase == nil)
  }

  @Test("AC-15: 書き込む文字がもとから入力欄にあっても、開始時の文字が残って1回だけ増えていれば基準に取り直す")
  func rebasesWhenExistingTextIsKept() throws {
    var session = try RealtimeDirectSession(
      requirements: Self.supported, observation: Self.shifted("はい\n\n後", caret: 3))
    _ = try session.update(to: "はい", observation: Self.shifted("はい\n\n後", caret: 3))

    #expect(Self.readBack("はい\n\n後はい", into: &session))
    #expect(session.valueAnchor == 5)
  }

  @Test("AC-15: 改行が消えた所と入った位置の間に同じ文字がいくつあっても、入った位置を見つけて基準に取り直す")
  func rebasesPastManyExistingOccurrences() throws {
    let body = String(repeating: "ab", count: 20)
    var session = try RealtimeDirectSession(
      requirements: Self.supported, observation: Self.shifted("\n" + body, caret: 41))
    _ = try session.update(to: "a", observation: Self.shifted("\n" + body, caret: 41))

    #expect(Self.readBack(body + "a", into: &session))
    #expect(session.valueAnchor == 40)
    #expect(session.rebase == RealtimeDirectRebase(shift: -1, lengthChange: -1))
  }

  @Test("AC-15, INS-03: 書き込む文字を含む案内文が消えて二重に入った値は、基準に取り直さない")
  func doesNotRebaseOntoDoubledTextAfterPlaceholder() throws {
    var session = try RealtimeDirectSession(
      requirements: Self.supported, observation: Self.shifted("ここに入力", caret: 0))
    _ = try session.update(to: "入力", observation: Self.shifted("ここに入力", caret: 0))

    #expect(!Self.readBack("入力入力", into: &session))
    #expect(session.rebase == nil)
  }

  @Test("AC-15: 見た目が同じでも UTF-16 の並びが違う値は、続けて読み取った同じ値とみなさない")
  func comparesSettledValueByCodeUnits() throws {
    var session = try RealtimeDirectSession(
      requirements: Self.supported, observation: Self.shifted("abc", caret: 0))
    _ = try session.update(to: "X", observation: Self.shifted("abc", caret: 0))

    let decomposed = session.confirmWritten("e\u{301}X?")
    let composed = session.confirmWritten("\u{E9}X?")
    #expect(!decomposed && !composed)
    #expect(session.rebase == nil)
  }

  @Test("AC-15: 反映の途中の値を基準にしないよう、同じ値を続けて読み取るまで取り直さない")
  func rebasesOnlyOntoSettledValue() throws {
    var session = try Self.writingWithShiftedSelection()

    let first = session.confirmWritten("前\n\n後はい")
    let changed = session.confirmWritten("前\n後はい")
    let settled = session.confirmWritten("前\n後はい")
    #expect(!first && !changed && settled)
    #expect(session.rebase == RealtimeDirectRebase(shift: 1, lengthChange: -1))
  }

  @Test("AC-15: 基準を取り直すのは最初の書き込みだけで、2回目以降の書き込みが別の位置に入っていたら認めない")
  func rebasesOnlyFirstWrite() throws {
    var session = try Self.writingWithShiftedSelection()
    #expect(Self.readBack("前\n\n後はい", into: &session))
    _ = try session.update(to: "はいはい", observation: Self.shifted("前\n\n後はい", caret: 4))

    #expect(!Self.readBack("前はいはい\n\n後", into: &session))
    #expect(session.valueAnchor == 4)
  }

  @Test("AC-15: 最初の書き込みで空の行の改行が消える入力欄でも、読み取った値を基準に取り直して続きを書き込める")
  func rebasesWhenEmptyLineBreakDisappears() throws {
    var session = try RealtimeDirectSession(
      requirements: Self.supported, observation: Self.shifted("一行目\n\n", caret: 5))
    _ = try session.update(to: "はい", observation: Self.shifted("一行目\n\n", caret: 5))

    #expect(Self.readBack("一行目\nはい", into: &session))
    #expect(session.valueAnchor == 4)
    #expect(session.rebase == RealtimeDirectRebase(shift: -1, lengthChange: -1))
    let step = try session.update(to: "はいはい", observation: Self.shifted("一行目\nはい", caret: 7))
    #expect(
      step
        == .write(
          RealtimeDirectEdit(
            range: UTF16TextRange(validLocation: 7, length: 0), expectedText: "",
            replacement: "はい", caretLocation: 9)))
  }

  @Test("AC-15: 空欄の案内文を値として答える入力欄でも、文字が入って案内文が消えた値を基準に取り直して続きを書き込める")
  func rebasesWhenPlaceholderDisappears() throws {
    var session = try RealtimeDirectSession(
      requirements: Self.supported, observation: Self.shifted("Ask anything", caret: 0))
    _ = try session.update(to: "はい", observation: Self.shifted("Ask anything", caret: 0))

    #expect(Self.readBack("はい\n", into: &session))
    #expect(session.rebase == RealtimeDirectRebase(shift: 0, lengthChange: -11))
    let step = try session.update(to: "はいはい", observation: Self.shifted("はい", caret: 2))
    #expect(
      step
        == .write(
          RealtimeDirectEdit(
            range: UTF16TextRange(validLocation: 2, length: 0), expectedText: "",
            replacement: "はい", caretLocation: 4)))
  }

  /// 「前|後」のカーソル位置に「はい」を書き込んだ記録
  private static func writingBetween() throws -> RealtimeDirectSession {
    let field = Field("前後", caret: 1)
    var session = try start(field)
    _ = try session.update(to: "はい", observation: field.observation)
    return session
  }

  @Test("AC-15: 反映されていない入力欄は、開始時のままと分かり、長さと位置を調べられる")
  func diagnosesUntouchedField() throws {
    let found = try Self.writingBetween().diagnose(Field("前後", caret: 1).observation)

    #expect(found.isUntouched && !found.isWritten && found.isSameTarget)
    #expect(found.anchor == 1 && found.initialLength == 2)
    #expect(found.expectedLength == 4 && found.actualLength == 2)
    #expect(found.matchingPrefixLength == 1 && found.matchingSuffixLength == 1)
    #expect(found.expectedCaretLocation == 3)
    #expect(found.selection == UTF16TextRange(location: 1, length: 0))
  }

  @Test("AC-15: 別の位置に入った値は、長さが同じでも、一致が途中で切れる位置で見分けられる")
  func diagnosesMisplacedText() throws {
    let found = try Self.writingBetween().diagnose(Field("前後はい").observation)

    #expect(!found.isUntouched && !found.isWritten)
    #expect(found.actualLength == found.expectedLength)
    #expect(found.matchingPrefixLength == 1 && found.matchingSuffixLength == 0)
  }

  @Test("AC-15: 遅れて記録どおりに入った値は、記録どおりと分かる")
  func diagnosesWrittenText() throws {
    let found = try Self.writingBetween().diagnose(Field("前はい後", caret: 3).observation)

    #expect(found.isWritten && !found.isUntouched)
    #expect(found.matchingPrefixLength == 4 && found.matchingSuffixLength == 0)
  }

  @Test("AC-15: 読み取れない入力欄・別の入力対象は、長さと位置を持たない")
  func diagnosesUnreadableField() throws {
    let found = try Self.writingBetween().diagnose(
      RealtimeDirectFieldObservation(target: nil, value: nil, selectedRange: nil))

    #expect(!found.isSameTarget && !found.isWritten && !found.isUntouched)
    #expect(found.actualLength == nil && found.matchingPrefixLength == nil)
    #expect(found.matchingSuffixLength == nil && found.selection == nil)
  }

  @Test("AC-15: 末尾の改行が付いた・消えただけの値は記録と同じとみなし、反映されなかった書き込みは記録から消せる")
  func ignoresTrailingNewline() throws {
    // 空の書式付きの入力欄は「改行だけ」に見え、入力すると改行が消えることがある
    var session = try RealtimeDirectSession(
      requirements: Self.supported,
      observation: RealtimeDirectFieldObservation(
        target: Self.target, value: "\n", selectedRange: UTF16TextRange(location: 0, length: 0)))
    func observation(_ value: String, caret: Int) -> RealtimeDirectFieldObservation {
      RealtimeDirectFieldObservation(
        target: Self.target, value: value,
        selectedRange: UTF16TextRange(location: caret, length: 0))
    }
    _ = try session.update(to: "はい", observation: observation("\n", caret: 0))
    #expect(session.isWritten("はい"))
    #expect(!session.isWritten("はいはい"))
    session.discardWrites()
    #expect(session.writtenText.isEmpty)
    _ = try session.update(to: "はい", observation: observation("", caret: 0))
    // 利用者が末尾で改行したら、カーソルの位置で見分ける
    #expect(
      try session.update(to: "はい。", observation: observation("はい\n", caret: 3))
        == .showPreview(.selectionMoved))
  }

  @Test("2.2節: 確定済みチャンクの連結を受け取るたびに、増えた部分だけをカーソル位置へ書き込む")
  func appendsConfirmedChunks() throws {
    var field = Field("宛先: ", caret: 4)
    var session = try Self.start(field)

    let first = try session.update(to: "明日の", observation: field.observation)
    #expect(
      first
        == .write(
          RealtimeDirectEdit(
            range: UTF16TextRange(validLocation: 4, length: 0), expectedText: "",
            replacement: "明日の", caretLocation: 7)))
    guard case .write(let edit) = first else { return }
    field.apply(edit)

    try Self.write(["明日の会議は", "明日の会議は10時から"], session: &session, field: &field)

    #expect(field.text == "宛先: 明日の会議は10時から")
    #expect(session.writtenText == "明日の会議は10時から")
    #expect(session.trackedRange == UTF16TextRange(location: 4, length: 11))
    #expect(field.caret == 15)
  }

  @Test("2.2節: 書き込み済みの部分が変わったテキストは、変わった部分だけを置き換える")
  func replacesChangedMiddle() throws {
    var field = Field("")
    var session = try Self.start(field)
    try Self.write(["会議は3時からです"], session: &session, field: &field)

    let step = try session.update(to: "会議は4時からです", observation: field.observation)

    #expect(
      step
        == .write(
          RealtimeDirectEdit(
            range: UTF16TextRange(validLocation: 3, length: 1), expectedText: "3", replacement: "4",
            caretLocation: 9)))
    guard case .write(let edit) = step else { return }
    field.apply(edit)
    #expect(field.text == "会議は4時からです")
    // 途中だけを直してもカーソルは書き込んだ範囲の末尾に置く
    #expect(field.caret == 9)
  }

  @Test("2.2節: 同じテキストなら何もせず、空のテキストなら書き込んだ部分を消す")
  func unchangedAndEmpty() throws {
    var field = Field("前")
    var session = try Self.start(field)
    try Self.write(["本文"], session: &session, field: &field)

    #expect(
      try session.update(to: "本文", observation: field.observation) == .unchanged)

    try Self.write([""], session: &session, field: &field)
    #expect(field.text == "前")
    #expect(session.trackedRange == UTF16TextRange(location: 1, length: 0))
  }

  @Test(
    "AC-15: 位置は UTF-16 で数え、絵文字や結合文字の途中で区切らない",
    arguments: [
      // 肌の色の修飾子が後から付く: 👍 を丸ごと置き換える
      ("A👍", "A👍🏽", 1, 2, "👍🏽"),
      // 家族の ZWJ 連結: 👨 を丸ごと置き換える
      ("👨", "👨‍👩‍👧", 0, 2, "👨‍👩‍👧"),
      // 結合文字が後から付く: e を丸ごと置き換える
      ("cafe", "cafe\u{301}", 3, 1, "e\u{301}"),
      // 濁点の結合文字: か を丸ごと置き換える
      ("か", "か\u{3099}", 0, 1, "か\u{3099}"),
      // サロゲートペアの漢字の後ろに追加する
      ("𠮷野", "𠮷野家", 3, 0, "家"),
      // 国旗（2つの地域指示記号）を別の国旗に置き換える。先頭の 🇯 は共通でも区切らない
      ("🇯🇵", "🇯🇲", 0, 4, "🇯🇲"),
    ])
  func usesUTF16OffsetsOnGraphemeBoundaries(
    _ old: String, _ new: String, _ location: Int, _ length: Int, _ replacement: String
  ) throws {
    var field = Field("")
    var session = try Self.start(field)
    try Self.write([old], session: &session, field: &field)

    let step = try session.update(to: new, observation: field.observation)

    guard case .write(let edit) = step else {
      Issue.record("書き込みにならない")
      return
    }
    #expect(edit.range == UTF16TextRange(location: location, length: length))
    #expect(edit.replacement == replacement)
    field.apply(edit)
    #expect(field.units == Array(new.utf16))
    #expect(field.caret == new.utf16.count)
  }

  @Test("AC-15: 正準等価でもコード単位が違えば置き換え、入力欄をコード単位まで一致させる")
  func distinguishesCanonicallyEquivalentText() throws {
    var field = Field("")
    var session = try Self.start(field)
    try Self.write(["caf\u{E9}"], session: &session, field: &field)

    try Self.write(["cafe\u{301}"], session: &session, field: &field)

    #expect(field.units == Array("cafe\u{301}".utf16))
    #expect(session.trackedRange == UTF16TextRange(location: 0, length: 5))
  }

  // MARK: - 退避

  @Test(
    "AC-09: 入力欄の変更・フォーカスの移動・読み取りの失敗を検出したら、書き込まずにプレビューへ退避する",
    arguments: [
      RealtimeDirectStopReason.targetMissing, .targetChanged, .fieldChanged, .selectionMoved,
      .rangeUnverifiable,
    ])
  func stopsOnMismatch(_ reason: RealtimeDirectStopReason) throws {
    var field = Field("宛先 ", caret: 3)
    var session = try Self.start(field)
    try Self.write(["明日の"], session: &session, field: &field)

    var observation = field.observation
    switch reason {
    case .targetMissing: observation.target = nil
    case .targetChanged: observation.target = InsertionTargetID(rawValue: "field-2")
    case .fieldChanged: observation.value = "宛先 明後日"
    case .selectionMoved: observation.selectedRange = UTF16TextRange(location: 0, length: 0)
    case .rangeUnverifiable: observation.value = nil
    case .writeFailed, .interrupted, .rangeSplitsCharacter: break
    }

    #expect(try session.update(to: "明日の会議", observation: observation) == .showPreview(reason))
    #expect(session.state == .stopped(reason))
    // 書き込み済みの記録は残し、以降は正しい状態でも書き込まない
    #expect(session.writtenText == "明日の")
    #expect(
      try session.update(to: "明日の会議は", observation: field.observation)
        == .showPreview(reason))
  }

  @Test("AC-09: アプリが書き込んだテキストを正規化したら、正準等価でも外部の変更として退避する")
  func stopsWhenAppNormalizesText() throws {
    var field = Field("")
    var session = try Self.start(field)
    try Self.write(["1\u{212B}"], session: &session, field: &field)

    // アプリがオングストローム記号を NFC の Å（同じ長さ）に正規化した
    field.units = Array("1\u{C5}".utf16)
    let observation = field.observation
    #expect(observation.value == "1\u{212B}")

    #expect(
      try session.update(to: "1\u{212B}m", observation: observation) == .showPreview(.fieldChanged))
  }

  @Test("AC-09: 呼び出し側が書き込みの失敗やフォーカスの変化を検出したら止める")
  func stopsOnCallerReport() throws {
    var field = Field("")
    var session = try Self.start(field)
    try Self.write(["明日の"], session: &session, field: &field)

    session.stop(.writeFailed)
    session.stop(.interrupted)

    // 最初の理由を残す
    #expect(session.state == .stopped(.writeFailed))
    #expect(
      try session.update(to: "明日の会議", observation: field.observation)
        == .showPreview(.writeFailed))
  }

  @Test("AC-09: 終了後に止めても何もせず、取り消しはできる")
  func stopAfterFinishDoesNothing() throws {
    var field = Field("")
    var session = try Self.start(field)
    try Self.write(["明日の"], session: &session, field: &field)
    try session.finish()

    session.stop(.interrupted)

    #expect(session.state == .finished)
    guard case .revert = try session.undo(observation: field.observation) else {
      Issue.record("取り消しにならない")
      return
    }
  }

  @Test(
    "AC-15: 書き込むテキストの端が入力欄の前後の文字とつながる場合は、文字の途中を指さないよう書き込まずに退避する",
    arguments: [
      // 国旗の前半（🇯）の直後に後半（🇵）を書き込むと 🇯🇵 になる
      ("🇯x", 2, ["🇵"]),
      // 入力欄の e の直後に結合文字だけを書き込む
      ("e", 1, ["\u{301}"]),
      // 書き込んだ末尾と入力欄の後ろの結合文字がつながる
      ("\u{301}", 0, ["e"]),
      // 書き込み済みのテキストの後ろを、入力欄の後ろの地域指示記号（🇵）とつながる文字に書き換える
      ("x🇵", 1, ["a", "🇯"]),
    ])
  func stopsWhenWriteMergesWithFieldCharacters(
    _ initial: String, _ caret: Int, _ texts: [String]
  ) throws {
    var field = Field(initial, caret: caret)
    var session = try Self.start(field)
    let before = texts.dropLast()
    try Self.write(Array(before), session: &session, field: &field)
    let unitsBefore = field.units

    let step = try session.update(to: texts.last!, observation: field.observation)

    #expect(step == .showPreview(.rangeSplitsCharacter))
    #expect(session.state == .stopped(.rangeSplitsCharacter))
    #expect(field.units == unitsBefore)
  }

  // MARK: - 取り消し

  @Test("AC-15: 何も書き込んでいなければ、入力欄が変わっていても照合せずに取り消しを終える")
  func undoWithoutWritesSkipsVerification() throws {
    var field = Field("")
    let session = try Self.start(field)
    field.units = Array("別の入力".utf16)

    var copy = session
    #expect(try copy.undo(observation: field.observation) == .nothingToRevert)
    #expect(copy.state == .undone)
  }

  @Test("AC-15: 取り消すと書き込んだ範囲を消して開始前の入力欄に戻す")
  func undoRemovesWrittenText() throws {
    var field = Field("宛先: 。", caret: 4)
    var session = try Self.start(field)
    try Self.write(["明日の", "明日の会議👍🏽"], session: &session, field: &field)
    try session.finish()

    let undo = try session.undo(observation: field.observation)

    guard case .revert(let edit) = undo else {
      Issue.record("取り消しにならない")
      return
    }
    #expect(edit.range == UTF16TextRange(location: 4, length: 9))
    #expect(edit.replacement.isEmpty)
    field.apply(edit)
    #expect(field.text == "宛先: 。")
    #expect(field.caret == 4)
    #expect(session.state == .undone)
  }

  @Test("REC-04: 書き込み中のキャンセルでも取り消せ、何も書いていなければ戻すものはない")
  func undoWhileWriting() throws {
    var field = Field("")
    var session = try Self.start(field)

    #expect(try session.undo(observation: field.observation) == .nothingToRevert)
    #expect(session.state == .undone)

    session = try Self.start(field)
    try Self.write(["明日の"], session: &session, field: &field)
    guard case .revert(let edit) = try session.undo(observation: field.observation)
    else {
      Issue.record("取り消しにならない")
      return
    }
    field.apply(edit)
    #expect(field.text.isEmpty)
  }

  @Test("AC-15: 書き込み後に入力欄が変わっていたら取り消さず、入力欄に触れない")
  func undoRefusesWhenFieldChanged() throws {
    var field = Field("")
    var session = try Self.start(field)
    try Self.write(["明日の会議"], session: &session, field: &field)
    try session.finish()

    // 利用者が書き込んだ範囲を編集した
    field.units = Array("明日の打合せ".utf16)
    field.caret = field.units.count

    #expect(
      try session.undo(observation: field.observation) == .unavailable(.fieldChanged))
    #expect(session.state == .stopped(.fieldChanged))
    #expect(
      try session.undo(observation: field.observation) == .unavailable(.fieldChanged))
  }

  // MARK: - 状態遷移

  @Test("AC-15: 終了後・取り消し後の書き込み、二重の取り消しは段階と操作を示すエラーにする")
  func rejectsInvalidTransitions() throws {
    var field = Field("")
    var session = try Self.start(field)
    try Self.write(["明日の"], session: &session, field: &field)
    try session.finish()

    #expect(throws: RealtimeDirectSessionError.invalidTransition(from: .finished, action: .update))
    {
      _ = try session.update(to: "明日の会議", observation: field.observation)
    }
    #expect(throws: RealtimeDirectSessionError.invalidTransition(from: .finished, action: .finish))
    {
      try session.finish()
    }

    guard case .revert(let edit) = try session.undo(observation: field.observation)
    else {
      Issue.record("取り消しにならない")
      return
    }
    field.apply(edit)
    let undone = session
    #expect(throws: RealtimeDirectSessionError.invalidTransition(from: .undone, action: .undo)) {
      _ = try session.undo(observation: field.observation)
    }
    #expect(throws: RealtimeDirectSessionError.invalidTransition(from: .undone, action: .update)) {
      _ = try session.update(to: "", observation: field.observation)
    }
    // 失敗した操作は状態を変えない
    #expect(session == undone)
  }

  @Test("AC-09: 書き込みをやめた後の終了は何もせず、止めた理由を保つ")
  func finishAfterStopKeepsReason() throws {
    var session = try Self.start(Field(""))
    session.stop(.interrupted)

    try session.finish()

    #expect(session.state == .stopped(.interrupted))
  }

  @Test("AC-09: 書き込んだ範囲の外が同じ長さのまま書き換えられても退避する")
  func stopsOnSameLengthChangeOutsideRange() throws {
    var field = Field("ab")
    var session = try Self.start(field)
    try Self.write(["xy"], session: &session, field: &field)

    // 自動修正などで、カーソルを動かさずに範囲の前の1文字が置き換わった
    field.units[0] = UInt16(UInt8(ascii: "c"))

    #expect(
      try session.update(to: "xyz", observation: field.observation) == .showPreview(.fieldChanged))
    #expect(session.writtenText == "xy")
  }

  // MARK: - プライバシー

  @Test("AC-15: 文字列表現とリフレクションに入力欄のテキストを含めない")
  func redactsText() throws {
    var field = Field("秘密の宛先")
    var session = try Self.start(field)
    let step = try session.update(to: "秘密の発話", observation: field.observation)
    if case .write(let edit) = step {
      field.apply(edit)
    }
    let observation = field.observation
    let undo = try session.undo(observation: observation)

    let values: [Any] = [session, step, observation, undo]
    for value in values {
      let outputs = [
        String(describing: value),
        String(reflecting: value),
        String(describing: Mirror(reflecting: value).children.map(\.value)),
      ]
      for output in outputs {
        #expect(!output.contains("秘密"))
        #expect(!output.contains("発話"))
      }
    }
  }
}
