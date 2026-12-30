import Foundation
import Testing
import UtterCore
import UtterText

/// 範囲の選択と貼り付けでの置き換え（2.2節 Realtime Direct, AC-15, INS-03, INS-04）
@MainActor
struct RealtimeDirectPasterTests {
  private static let target = InsertionTargetID(rawValue: "recorded")
  private static let original = PasteboardSnapshot(
    items: [[PasteboardSnapshot.Entry(type: "public.utf8-plain-text", data: Data("元".utf8))]],
    unreadableTypeCount: 0)

  let log = InsertionLog()
  /// 「メモ: 」の後ろに「三時に」を書き込んだ入力欄
  let field = FakeTextField(value: "メモ: 三時に")
  let fieldAccess: StubFieldAccess
  let pasteboard: StubPasteboard
  let keyEvents: StubKeyEvents
  let clock: StubClock

  init() {
    fieldAccess = StubFieldAccess(field: field, target: Self.target, log: log)
    pasteboard = StubPasteboard(contents: Self.original, log: log)
    keyEvents = StubKeyEvents(field: field, pasteboard: pasteboard, log: log)
    clock = StubClock(log: log)
  }

  /// 書き込み済みの「三時に」を `text` に変える
  private func rewrite(
    to text: String, isStillTargeting: () -> Bool = { true }
  ) async throws -> RealtimeDirectPasteOutcome {
    func observation(_ value: String) -> RealtimeDirectFieldObservation {
      RealtimeDirectFieldObservation(
        target: Self.target, value: value,
        selectedRange: UTF16TextRange(location: value.utf16.count, length: 0))
    }
    var session = try RealtimeDirectSession(
      requirements: RealtimeDirectRequirements(
        isEnabled: true, isExcludedApp: false, isTerminal: false),
      observation: observation("メモ: "))
    _ = try session.update(to: "三時に", observation: observation("メモ: "))
    let written = try #require(fieldAccess.visibleSnapshot(of: Self.target).value)
    guard case .write(let edit) = try session.update(to: text, observation: observation(written))
    else {
      Issue.record("書き込む差分がない")
      return .notSent
    }
    let paster = RealtimeDirectPaster(
      field: fieldAccess, pasteboard: pasteboard, keyEvents: keyEvents,
      permissions: StubPermissions(), clock: clock)
    return await paster.apply(
      edit, in: Self.target, isStillTargeting: isStillTargeting,
      isWritten: { $0 == "メモ: " + text })
  }

  @Test("AC-15, INS-04: 範囲を選んで貼り付け、カーソルを末尾に置き、クリップボードを戻す")
  func pastesOverRange() async throws {
    #expect(try await rewrite(to: "四時に") == .landed)
    #expect(field.value == "メモ: 四時に")
    #expect(field.selection == FieldSnapshot.Selection(location: 7, length: 0))
    #expect(log.sentInsertions == [.commandV])
    #expect(log.events.contains(.pasteboardWrite("四", markers: ClipboardMarker.all)))
    #expect(pasteboard.contents == Self.original)
  }

  @Test("AC-15: クリップボードを戻すまでの間に利用者がカーソルを動かしたら、その位置のままにする")
  func keepsCaretMovedByUser() async throws {
    let moved = FieldSnapshot.Selection(location: 0, length: 0)
    clock.onSleep = { [field] in field.selection = moved }
    #expect(try await rewrite(to: "四時に") == .landed)
    #expect(field.value == "メモ: 四時に")
    #expect(field.selection == moved)
    #expect(pasteboard.contents == Self.original)
  }

  @Test("AC-15: 見えない文字が残る入力欄でも、途中だけを直した後にカーソルを末尾へ戻す")
  func restoresCaretPastInvisibleCharacter() async throws {
    field.value = "\u{FEFF}メモ: 三時に"
    field.selection = FieldSnapshot.Selection(location: 8, length: 0)
    #expect(try await rewrite(to: "四時に") == .landed)
    #expect(field.value == "\u{FEFF}メモ: 四時に")
    #expect(field.selection == FieldSnapshot.Selection(location: 8, length: 0))
  }

  @Test("AC-15: 消すだけなら、クリップボードに触れずに Delete を送る")
  func deletesRange() async throws {
    #expect(try await rewrite(to: "に") == .landed)
    #expect(field.value == "メモ: に")
    #expect(log.sentInsertions == [.deleteKey])
    #expect(pasteboard.changeCount == 0)
  }

  @Test("INS-03: 貼り付けた後に値が変わらなければ、再試行せずに成功不明とし、クリップボードを戻す")
  func unreflectedPasteIsUnconfirmed() async throws {
    field.pasteBehavior = .ignored
    #expect(try await rewrite(to: "四時に") == .unconfirmed)
    #expect(log.sentInsertions == [.commandV])
    #expect(pasteboard.contents == Self.original)
  }

  @Test("INS-01: 送る直前に入力対象が変わっていたら何も送らず、クリップボードを戻す")
  func doesNotPasteIntoOtherTarget() async throws {
    #expect(try await rewrite(to: "四時に", isStillTargeting: { false }) == .notSent)
    #expect(field.value == "メモ: 三時に")
    #expect(log.sentInsertions.isEmpty)
    #expect(pasteboard.contents == Self.original)
  }

  @Test("AC-15: 退避の間に利用者が入力したら、選んだ範囲が違うため送らない")
  func doesNotPasteAfterUserEdit() async throws {
    pasteboard.onCapture = { [field] in field.receive("五", behavior: .applies) }
    #expect(try await rewrite(to: "四時に") == .notSent)
    #expect(field.value == "メモ: 五時に")
    #expect(log.sentInsertions.isEmpty)
  }

  @Test("INS-04: 退避の途中で他のアプリがコピーしたら、上書きせずにやめる")
  func keepsOtherAppCopy() async throws {
    pasteboard.changesDuringCapture = true
    #expect(try await rewrite(to: "四時に") == .notSent)
    #expect(log.sentInsertions.isEmpty)
    #expect(pasteboard.plainText == "other")
  }
}
