import Foundation
import Testing
import UtterCore
import UtterSpeech
import UtterText

extension StubFieldAccess: RealtimeDirectFieldAccess {
  func replace(
    _ range: UTF16TextRange, with replacement: String, caretLocation: Int,
    in target: InsertionTargetID
  ) -> InsertionResponse {
    guard target == self.target, field.axSettable else { return .rejectedBeforeSend }
    log.events.append(
      .axReplace(
        location: range.location, length: range.length, replacement, caret: caretLocation))
    var units = Array(field.value.utf16)
    guard range.upperBound <= units.count else { return .failedAfterSend }
    if field.axBehavior == .ignored { return .succeeded }
    units.replaceSubrange(range.location..<range.upperBound, with: Array(replacement.utf16))
    field.value = String(decoding: units, as: UTF16.self)
    field.selection = FieldSnapshot.Selection(location: caretLocation, length: 0)
    return .succeeded
  }

  func select(_ range: FieldSnapshot.Selection, in target: InsertionTargetID) -> Bool {
    guard target == self.target else { return false }
    if !field.ignoresSelection {
      field.selection = FieldSnapshot.Selection(
        location: range.location + field.selectionOffset, length: range.length)
    }
    return true
  }
}

/// 認識イベントの列 → AX の書き込みの列（2.2節 Realtime Direct, AC-15, AC-09）。OS の機能は Stub に置き換える。
@MainActor
final class RealtimeDirectWriterTests {
  private static let recorded = InsertionTargetID(rawValue: "recorded")
  private static let other = InsertionTargetID(rawValue: "other")
  private static let app = "com.example.Editor"

  let log = InsertionLog()
  /// 開始時の入力欄。「メモ: 」の後ろ（UTF-16 で 4）にカーソルがある
  let field = FakeTextField(value: "メモ: ")
  let inspector: StubInspector
  let fieldAccess: StubFieldAccess
  let clock: StubClock
  let pasteboard: StubPasteboard
  let permissions = StubPermissions()
  let session = SessionID()
  private var sequence: UInt64 = 0
  /// 前面のブラウザで表示中のサイト。途中で別のサイトへ移る場合に使う
  private var currentSite: SiteHost?

  init() {
    clock = StubClock(log: log)
    pasteboard = StubPasteboard(
      contents: PasteboardSnapshot(items: [], unreadableTypeCount: 0), log: log)
    inspector = StubInspector(targets: [Self.target(Self.recorded)], recorded: Self.recorded)
    fieldAccess = StubFieldAccess(field: field, target: Self.recorded, log: log)
  }

  private static func target(
    _ id: InsertionTargetID, app: String? = app, secureField: SensitiveSignal = .off
  ) -> FocusedInsertionTarget {
    FocusedInsertionTarget(id: id, app: app, secureField: secureField)
  }

  private func makeWriter(exclusions: RealtimeDirectExclusions = .known)
    -> RealtimeDirectWriter
  {
    RealtimeDirectWriter(
      inspector: inspector, field: fieldAccess, preview: StubPreview(log: log),
      exclusions: exclusions, policy: InsertionPolicy(profiles: KnownTerminalApps.profiles),
      clock: clock)
  }

  /// 始めて、使えることを確かめる
  private func started() throws -> RealtimeDirectWriter {
    let writer = makeWriter()
    let failure = writer.begin(sessionID: session, recordedTarget: Self.recorded, isEnabled: true)
    try #require(failure == nil)
    return writer
  }

  /// AX の書き込みが反映されず、貼り付けに切り替わる入力欄（Safari・Chrome）で始める
  private func startedPasting(
    reliability: RealtimeDirectReliabilityStore? = nil, site: SiteHost? = nil
  ) throws -> RealtimeDirectWriter {
    field.axBehavior = .ignored
    let writer = RealtimeDirectWriter(
      inspector: inspector, field: fieldAccess, preview: StubPreview(log: log),
      paster: RealtimeDirectPaster(
        field: fieldAccess, pasteboard: pasteboard,
        keyEvents: StubKeyEvents(field: field, pasteboard: pasteboard, log: log),
        permissions: permissions, clock: clock),
      exclusions: .known, reliability: reliability, site: { _ in site }, clock: clock)
    try #require(
      writer.begin(sessionID: session, recordedTarget: Self.recorded, isEnabled: true) == nil)
    return writer
  }

  /// 待つたびに `condition`（経過した時間を渡す）を確かめ、初めて満たしたときに `action` を行う
  private func runOnSleep(
    when condition: @escaping (Duration) -> Bool, perform action: @escaping () -> Void
  ) {
    clock.onSleep = { [self] in
      if condition(clock.now) {
        action()
      } else {
        runOnSleep(when: condition, perform: action)
      }
    }
  }

  /// 順序番号を振ってイベントを渡す
  private func send(
    _ kinds: [RecognitionEvent.Kind], to writer: RealtimeDirectWriter, session: SessionID? = nil
  ) {
    for kind in kinds {
      writer.handle(
        RecognitionEvent(sessionID: session ?? self.session, sequence: sequence, kind: kind))
      sequence += 1
    }
  }

  // MARK: - 書き込み

  @Test("AC-15: 途中経過と確定済みチャンクを差分で逐次書き込む")
  func writesConfirmedChunks() throws {
    let writer = try started()

    send(
      [
        .partial("こんに"), .confirmed("こんにちは。"), .partial("今日"), .confirmed("今日はいい"),
        .confirmed("天気です。"),
      ], to: writer)
    // 完了時の全体の確定テキストが書き込み済みと違えば、違う部分だけを置き換える
    send([.completed("こんにちは。今日は良い天気です。")], to: writer)

    #expect(
      log.events == [
        .axReplace(location: 4, length: 0, "こんに", caret: 7),
        .axReplace(location: 7, length: 0, "ちは。", caret: 10),
        .axReplace(location: 10, length: 0, "今日", caret: 12),
        .axReplace(location: 12, length: 0, "はいい", caret: 15),
        .axReplace(location: 15, length: 0, "天気です。", caret: 20),
        .axReplace(location: 13, length: 1, "良", caret: 20),
      ])
    #expect(field.value == "メモ: こんにちは。今日は良い天気です。")
    #expect(field.selection == FieldSnapshot.Selection(location: 20, length: 0))
    #expect(writer.session?.state == .finished)
    #expect(log.previews.isEmpty)
  }

  @Test("AC-15: 確定を待たずに途中経過を書き込み、変わった部分は直し、後ろが欠けただけなら消さない")
  func writesPartialResults() throws {
    let writer = try started()

    send([.partial("今日")], to: writer)
    #expect(field.value == "メモ: 今日")
    send([.partial("今日は言い天気")], to: writer)
    #expect(field.value == "メモ: 今日は言い天気")
    send([.partial("今日は良い天気")], to: writer)
    #expect(field.value == "メモ: 今日は良い天気")
    send([.confirmed("今日は")], to: writer)
    #expect(field.value == "メモ: 今日は良い天気")
    send([.partial("良い天気です"), .completed("今日は良い天気です。")], to: writer)

    #expect(field.value == "メモ: 今日は良い天気です。")
    #expect(writer.session?.state == .finished)
    #expect(log.previews.isEmpty)
  }

  @Test("AC-15: 何も確定しないまま完了の確定テキストが空なら、書き込んだ途中経過を取り除く")
  func removesRetractedPartial() throws {
    let writer = try started()
    send([.partial("えっ"), .completed("")], to: writer)

    #expect(field.value == "メモ: ")
    #expect(writer.session?.state == .finished)
  }

  @Test("AC-15, TXT-06: 書き込む前に全文を変換し、暫定の末尾のカタカナは続きが出るまで変えない")
  func convertsBeforeWriting() async throws {
    let writer = RealtimeDirectWriter(
      inspector: inspector, field: fieldAccess, preview: StubPreview(log: log),
      exclusions: .known, clock: clock,
      conversion: { { $0.replacingOccurrences(of: "スラック", with: "Slack") } })
    try #require(
      writer.begin(sessionID: session, recordedTarget: Self.recorded, isEnabled: true) == nil)
    // 変換の用意（設定と辞書の読み込み）が終わるのを待つ
    for _ in 0..<10 { await Task.yield() }

    send([.partial("今日スラック")], to: writer)
    #expect(field.value == "メモ: 今日スラック")
    send([.confirmed("今日スラック")], to: writer)
    #expect(field.value == "メモ: 今日Slack")
    send([.partial("で")], to: writer)
    #expect(field.value == "メモ: 今日Slackで")
    send([.completed("今日スラックで送る。")], to: writer)

    #expect(field.value == "メモ: 今日Slackで送る。")
    #expect(writer.finishedText == "今日Slackで送る。")
    #expect(writer.undo() == .reverted)
    #expect(field.value == "メモ: ")
  }

  @Test("AC-15: 反映されないと分かっているアプリでは待たずに貼り付け、続けて届く途中経過は1回にまとめる")
  func pastesImmediatelyInKnownApps() async throws {
    inspector.targets = [Self.target(Self.recorded, app: "com.google.Chrome")]
    let writer = try startedPasting()
    send([.partial("今"), .partial("今日"), .partial("今日は")], to: writer)
    await writer.settle()

    #expect(log.sentInsertions == [.commandV])
    #expect(clock.now < InsertionTiming().readBackTimeout)
    #expect(field.value == "メモ: 今日は")
    send([.completed("今日は晴れ。")], to: writer)
    await writer.settle()
    #expect(field.value == "メモ: 今日は晴れ。")
    #expect(writer.completion == .finished)
  }

  @Test("AC-15: 空の行に見えない文字を置く入力欄（Discord）でも、最後まで書き込み、訂正も取り消しもできる", arguments: ["", "一行目\n"])
  func writesIntoFieldsMarkingEmptyLines(before: String) async throws {
    field.value = before + "\u{FEFF}\n"
    field.selection = FieldSnapshot.Selection(location: before.utf16.count + 1, length: 0)
    field.marksEmptyLines = true
    let writer = try startedPasting()

    send([.partial("今日は言い")], to: writer)
    await writer.settle()
    #expect(field.value == before + "今日は言い")
    send([.partial("今日は良い天気"), .completed("今日は良い天気です。")], to: writer)
    await writer.settle()

    #expect(field.value == before + "今日は良い天気です。")
    #expect(writer.completion == .finished)
    #expect(log.previews.isEmpty)
    #expect(writer.undo() == .reverting)
    await writer.settle()
    #expect(!field.value.contains("今日"))
  }

  @Test("AC-15, INS-03: 照合した後に入力欄が短くなり、範囲が文字の外に出たら、別の文字を選ばず置き換えない")
  func rejectsRangeOutsideShortenedField() throws {
    field.value = "私\n\u{FEFF}\n"
    field.selection = FieldSnapshot.Selection(location: 0, length: 0)
    let range = try #require(UTF16TextRange(location: 0, length: 5))

    #expect(
      !fieldAccess.selectVisible(
        FieldSnapshot.Selection(location: 0, length: 5), in: Self.recorded))
    #expect(
      fieldAccess.replaceVisible(range, with: "新", caretLocation: 1, in: Self.recorded)
        == .rejectedBeforeSend)
    #expect(field.value == "私\n\u{FEFF}\n")
    #expect(field.selection == FieldSnapshot.Selection(location: 0, length: 0))
  }

  @Test("AC-15: 一度反映されないと分かったアプリでは、次のセッションから待たずに貼り付ける")
  func remembersAppsThatNeedPaste() async throws {
    let writer = try startedPasting()
    send([.completed("こんにちは。")], to: writer)
    await writer.settle()
    let elapsed = clock.now

    let next = SessionID()
    try #require(
      writer.begin(sessionID: next, recordedTarget: Self.recorded, isEnabled: true) == nil)
    send([.partial("今日は")], to: writer, session: next)
    await writer.settle()

    #expect(field.value == "メモ: こんにちは。今日は")
    #expect(clock.now - elapsed < InsertionTiming().readBackTimeout)
    #expect(log.events.count { if case .axReplace = $0 { true } else { false } } == 1)
  }

  @Test("AC-15: 書き込んだ範囲の外を利用者が編集したら入力欄に触れずにやめ、完了時に全体をプレビューに出す")
  func stopsWhenEditedOutsideRange() throws {
    let writer = try started()
    send([.confirmed("こんにちは。")], to: writer)

    // 利用者が先頭に書き足した（カーソルも同じだけずれる）
    field.value = "追記" + field.value
    field.selection = FieldSnapshot.Selection(location: 12, length: 0)
    send([.confirmed("今日は"), .completed("こんにちは。今日は")], to: writer)

    #expect(log.sentInsertions.count == 1)
    #expect(field.value == "追記メモ: こんにちは。")
    #expect(writer.session?.state == .stopped(.fieldChanged))
    #expect(
      log.previews == [
        .preview("こんにちは。今日は", .realtimeDirectStopped(.fieldChanged, wroteText: true))
      ])
  }

  @Test("AC-15, AC-09: 完了時の書き込みが成功を返して反映されなければ、全体をプレビューに出す")
  func verifiesFinalWrite() throws {
    let writer = try started()
    send([.confirmed("こんにちは。")], to: writer)

    field.axBehavior = .ignored
    send([.completed("こんにちは。今日は")], to: writer)

    #expect(writer.session?.state == .stopped(.fieldChanged))
    #expect(
      log.previews == [
        .preview("こんにちは。今日は", .realtimeDirectStopped(.fieldChanged, wroteText: true))
      ])
  }

  // MARK: - 反映されない書き込み（INS-05）

  @Test("AC-15, INS-05: 書き込みが一度も反映されなければ、待って確かめてから一括の挿入を呼び出し側に任せる")
  func leavesUnlandedWritesToCaller() async throws {
    let writer = try started()
    field.axBehavior = .ignored
    send([.confirmed("こんにちは。"), .completed("こんにちは。今日は")], to: writer)

    await writer.settle()

    #expect(clock.now == InsertionTiming().readBackTimeout)
    #expect(writer.completion == .stoppedBeforeWriting(.fieldChanged))
    #expect(field.value == "メモ: ")
    #expect(log.previews.isEmpty)
  }

  @Test("AC-15, INS-05: 送ってから十分な時間が過ぎていれば、待たずに決める")
  func settlesWithoutWaitingAfterTimeout() async throws {
    let writer = try started()
    field.axBehavior = .ignored
    send([.confirmed("こんにちは。")], to: writer)
    clock.advance(by: .seconds(5))
    send([.completed("こんにちは。")], to: writer)

    await writer.settle()

    #expect(clock.now == .seconds(5))
    #expect(writer.completion == .stoppedBeforeWriting(.fieldChanged))
  }

  @Test("AC-15, INS-03: 待つ間に遅れて反映されたら、二重に入れないよう全体をプレビューに出す")
  func previewsWhenWriteLandsLate() async throws {
    let writer = try started()
    field.axBehavior = .ignored
    send([.completed("こんにちは。")], to: writer)
    clock.onSleep = { [field] in field.value = "メモ: こんにちは。" }

    await writer.settle()

    #expect(writer.completion == .stoppedAfterWriting(.fieldChanged))
    #expect(
      log.previews == [
        .preview("こんにちは。", .realtimeDirectStopped(.fieldChanged, wroteText: true))
      ])
  }

  @Test("AC-15, INS-03: 反映された後に利用者が消して元の値に戻っても、反映されなかったとは扱わない")
  func keepsLandedWritesEvenIfReverted() async throws {
    let writer = try started()
    send([.confirmed("こんにちは。")], to: writer)
    field.value = "メモ: "
    field.selection = FieldSnapshot.Selection(location: 4, length: 0)
    send([.completed("こんにちは。")], to: writer)

    await writer.settle()

    #expect(writer.completion == .stoppedAfterWriting(.fieldChanged))
    #expect(log.previews.count == 1)
  }

  // MARK: - 貼り付け（反映されないアプリ）

  @Test("AC-15, INS-04: AX の書き込みが反映されなければ貼り付けに切り替え、途中の訂正・削除も行い、クリップボードを戻す")
  func pastesWhenWritesDoNotLand() async throws {
    let writer = try startedPasting()
    pasteboard.simulateOtherAppCopy("元の内容")
    send([.confirmed("こんにちは。")], to: writer)
    await writer.settle()
    #expect(field.value == "メモ: こんにちは。")
    #expect(clock.now >= InsertionTiming().readBackTimeout)

    // 切り替えた後は AX で書き込まない。待つ間に届いた分はまとめて貼り付ける
    let axWrites = log.sentInsertions.count { if case .axReplace = $0 { true } else { false } }
    send([.confirmed("今日はいい"), .confirmed("天気ですね。")], to: writer)
    await writer.settle()
    #expect(field.value == "メモ: こんにちは。今日はいい天気ですね。")
    send([.completed("こんにちは。今日は良い天気です。")], to: writer)
    await writer.settle()

    #expect(field.value == "メモ: こんにちは。今日は良い天気です。")
    #expect(field.selection == FieldSnapshot.Selection(location: 20, length: 0))
    #expect(axWrites == 1)
    #expect(log.sentInsertions.count == 4)
    #expect(writer.completion == .finished)
    #expect(pasteboard.plainText == "元の内容")
    #expect(log.previews.isEmpty)

    // 元に戻すは、選択して Delete で取り除く
    #expect(writer.undo() == .reverting)
    await writer.settle()
    #expect(field.value == "メモ: ")
    #expect(log.events.contains(.deleteKey))
    #expect(writer.undo() == .noSession)
  }

  @Test("AC-15: AX で書き込めない入力欄では、待たずに貼り付けに切り替える")
  func pastesWithoutWaitingWhenRejected() async throws {
    let writer = try startedPasting()
    field.axSettable = false
    send([.completed("こんにちは。")], to: writer)
    #expect(writer.completion == nil)

    await writer.settle()

    #expect(field.value == "メモ: こんにちは。")
    #expect(writer.completion == .finished)
    #expect(clock.now < InsertionTiming().readBackTimeout)
  }

  @Test("AC-15: AX の書き込みが遅れて反映されたら、貼り付けずに AX のまま続ける")
  func keepsAccessibilityWhenLandingLate() async throws {
    let writer = try startedPasting()
    send([.confirmed("こんにちは。")], to: writer)
    clock.onSleep = { [field] in
      field.value = "メモ: こんにちは。"
      field.selection = FieldSnapshot.Selection(location: 10, length: 0)
      field.axBehavior = .applies
    }
    send([.completed("こんにちは。今日は")], to: writer)
    await writer.settle()

    #expect(field.value == "メモ: こんにちは。今日は")
    #expect(writer.completion == .finished)
    #expect(!log.events.contains(.commandV))
  }

  @Test("AC-15, INS-03: 貼り付けても値が変わらなければ、二重に入れないようやめて全体をプレビューに出す")
  func stopsWhenPasteIsUnconfirmed() async throws {
    let writer = try startedPasting()
    field.pasteBehavior = .ignored
    send([.confirmed("こんにちは。"), .confirmed("今日は"), .completed("こんにちは。今日は")], to: writer)
    await writer.settle()

    #expect(log.sentInsertions.filter { $0 == .commandV }.count == 1)
    #expect(writer.completion == .stoppedAfterWriting(.writeFailed))
    #expect(
      log.previews == [
        .preview("こんにちは。今日は", .realtimeDirectStopped(.writeFailed, wroteText: true))
      ])
  }

  @Test("AC-15: 値と選択範囲で数え方が違う入力欄でも、最初の貼り付けが入った位置に合わせて、訂正も取り消しもできる")
  func pastesIntoFieldCountingLinesDifferently() async throws {
    // 行の区切り2つを値にだけ数える入力欄。カーソルは末尾（値では 7、選択範囲では 5）
    field.value = "一行目\n\n二行"
    field.selection = FieldSnapshot.Selection(location: 7, length: 0)
    field.selectionOffset = 2
    let writer = try startedPasting()
    field.axSettable = false
    send([.confirmed("今日は")], to: writer)
    await writer.settle()
    send([.completed("今日も晴れ")], to: writer)
    await writer.settle()

    #expect(field.value == "一行目\n\n二行今日も晴れ")
    #expect(writer.completion == .finished)
    #expect(log.previews.isEmpty)
    #expect(writer.undo() == .reverting)
    await writer.settle()
    #expect(field.value == "一行目\n\n二行")
  }

  @Test("AC-15: 書き込みを確かめられずにやめた回が続いたアプリでは、次から使わずにまとめて入力へ回す")
  func stopsUsingAppAfterRepeatedFailures() async throws {
    let name = "RealtimeDirectWriterTests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let reliability = RealtimeDirectReliabilityStore(defaults: defaults)
    field.pasteBehavior = .ignored
    var writer = try startedPasting(reliability: reliability)
    for _ in 0..<RealtimeDirectReliabilityStore.threshold {
      writer = try startedPasting(reliability: reliability)
      send([.confirmed("こんにちは。"), .completed("こんにちは。")], to: writer)
      await writer.settle()
      #expect(writer.completion == .stoppedAfterWriting(.writeFailed))
    }

    let failure = writer.begin(sessionID: session, recordedTarget: Self.recorded, isEnabled: true)
    #expect(failure == .unavailable([.excludedApp]))
  }

  @Test("AC-15: サイトを読めるブラウザでは、やめた回が続いたサイトだけで使わず、ほかのサイトでは使える")
  func stopsUsingOnlyTheSiteThatFailed() async throws {
    let name = "RealtimeDirectWriterTests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let reliability = RealtimeDirectReliabilityStore(defaults: defaults)
    let failing = try #require(SiteHost(host: "editor.example.com"))
    field.pasteBehavior = .ignored
    var writer = try startedPasting(reliability: reliability, site: failing)
    for _ in 0..<RealtimeDirectReliabilityStore.threshold {
      writer = try startedPasting(reliability: reliability, site: failing)
      send([.confirmed("こんにちは。"), .completed("こんにちは。")], to: writer)
      await writer.settle()
    }

    let failure = writer.begin(sessionID: session, recordedTarget: Self.recorded, isEnabled: true)
    #expect(failure == .unavailable([.excludedApp]))
    _ = try startedPasting(reliability: reliability, site: SiteHost(host: "chat.example.com"))
  }

  @Test("AC-15: やめた後、認識が終わる前に別のサイトへ移っても、やめたサイトの失敗として覚える")
  func recordsFailureForSiteWhereItStopped() async throws {
    let name = "RealtimeDirectWriterTests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let reliability = RealtimeDirectReliabilityStore(defaults: defaults)
    let failing = try #require(SiteHost(host: "editor.example.com"))
    let other = try #require(SiteHost(host: "chat.example.com"))
    let writer = RealtimeDirectWriter(
      inspector: inspector, field: fieldAccess, preview: StubPreview(log: log),
      exclusions: .known, reliability: reliability, site: { [self] _ in currentSite }, clock: clock)
    for _ in 0..<RealtimeDirectReliabilityStore.threshold {
      currentSite = failing
      field.value = "メモ: "
      field.selection = FieldSnapshot.Selection(location: 4, length: 0)
      try #require(
        writer.begin(sessionID: session, recordedTarget: Self.recorded, isEnabled: true) == nil)
      send([.confirmed("こんにちは。")], to: writer)
      // 入力欄の値が記録と食い違ってやめる
      field.value = "メモ: こんばんは。"
      send([.confirmed("お元気ですか。")], to: writer)
      #expect(writer.completion == .stoppedAfterWriting(.fieldChanged))
      currentSite = other
      send([.completed("こんにちは。お元気ですか。")], to: writer)
      await writer.settle()
    }

    #expect(reliability.isUnreliable(Self.app, site: failing))
    #expect(!reliability.isUnreliable(Self.app, site: other))
  }

  @Test("AC-15: 貼り付けの準備の間に別の入力欄へ移ってやめた回は、書き込みの失敗に数えない")
  func ignoresStopsCausedByFocusChange() async throws {
    let name = "RealtimeDirectWriterTests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let reliability = RealtimeDirectReliabilityStore(defaults: defaults)
    let writer = try startedPasting(reliability: reliability)
    send([.confirmed("こんにちは。")], to: writer)
    await writer.settle()
    // 2回目の貼り付けの、クリップボードの退避中にフォーカスが移る
    pasteboard.onCapture = { [self] in inspector.targets = [Self.target(Self.other)] }
    send([.confirmed("お元気ですか。"), .completed("こんにちは。お元気ですか。")], to: writer)
    await writer.settle()

    #expect(writer.completion == .stoppedAfterWriting(.writeFailed))
    #expect(!reliability.hasRecords(for: Self.app))
  }

  @Test("AC-15, AC-09: 途中の訂正で範囲を選べなければ、貼り付けを送らずにやめて全体をプレビューに出す")
  func stopsWhenCorrectionCannotSelect() async throws {
    let writer = try startedPasting()
    field.axSettable = false
    send([.confirmed("今日は")], to: writer)
    await writer.settle()
    field.ignoresSelection = true
    send([.completed("今日も")], to: writer)
    await writer.settle()

    #expect(log.sentInsertions.filter { $0 == .commandV }.count == 1)
    #expect(field.value == "メモ: 今日は")
    #expect(writer.completion == .stoppedAfterWriting(.writeFailed))
    #expect(
      log.previews == [.preview("今日も", .realtimeDirectStopped(.writeFailed, wroteText: true))])
  }

  @Test("AC-15: 貼り付ける前に利用者が書き足したら、送らずに一括の挿入を呼び出し側に任せる")
  func doesNotPasteIntoChangedField() async throws {
    let writer = try startedPasting()
    field.axSettable = false
    pasteboard.onCapture = { [field] in field.value += "追記" }
    send([.completed("こんにちは。")], to: writer)
    await writer.settle()

    #expect(!log.events.contains(.commandV))
    #expect(field.value == "メモ: 追記")
    #expect(writer.completion == .stoppedBeforeWriting(.writeFailed))
    #expect(log.previews.isEmpty)
  }

  @Test("AC-15, REC-04: 貼り付けの途中でキャンセルしたら、終えてから取り除く。その間は次のセッションを始めない")
  func cancelDuringPasteReverts() async throws {
    let writer = try startedPasting()
    field.axSettable = false
    send([.confirmed("こんにちは。")], to: writer)
    var outcome: RealtimeDirectUndoOutcome?
    var restart: RealtimeDirectStartFailure?
    clock.onSleep = { [session] in
      outcome = writer.cancel(session)
      restart = writer.begin(
        sessionID: SessionID(), recordedTarget: Self.recorded, isEnabled: true)
    }
    await writer.settle()
    await writer.settle()

    #expect(outcome == .reverting)
    #expect(restart == .unavailable([.fieldUnreadable]))
    #expect(field.value == "メモ: ")
    #expect(log.previews.isEmpty)
  }

  @Test("AC-15, REC-01: 認識が終わった後、貼り付ける前にキャンセルしたら貼り付けない")
  func cancelAfterCompletionStopsPendingPaste() async throws {
    let writer = try startedPasting()
    send([.completed("こんにちは。")], to: writer)
    runOnSleep(when: { $0 > .zero }, perform: { [session] in writer.cancel(session) })
    await writer.settle()
    await writer.settle()

    #expect(!log.events.contains(.commandV))
    #expect(field.value == "メモ: ")
    #expect(log.previews.isEmpty)
  }

  @Test("AC-15, REC-01: 認識が終わった後、貼り付けを送ってからキャンセルしたら、終えてから取り除く")
  func cancelAfterCompletionRevertsSentPaste() async throws {
    let writer = try startedPasting()
    send([.completed("こんにちは。")], to: writer)
    runOnSleep(
      when: { [log] _ in log.events.contains(.commandV) },
      perform: { [session] in writer.cancel(session) })
    await writer.settle()
    await writer.settle()

    #expect(log.events.contains(.deleteKey))
    #expect(field.value == "メモ: ")
    #expect(log.previews.isEmpty)
  }

  @Test("AC-15: 取り消しを始める前に利用者が書き込んだ範囲を編集したら、入力欄に触れない")
  func undoDoesNotDeleteEditedText() async throws {
    let writer = try startedPasting()
    send([.completed("こんにちは。")], to: writer)
    await writer.settle()

    #expect(writer.undo() == .reverting)
    field.value = "メモ: こXんにちは。"
    await writer.settle()

    #expect(field.value == "メモ: こXんにちは。")
    #expect(!log.events.contains(.deleteKey))
  }

  @Test("AC-15, INS-03: 貼り付けに切り替えた後で AX の書き込みが遅れて反映されたら、一括の挿入をせず全体をプレビューに出す")
  func previewsWhenWriteLandsAfterSwitching() async throws {
    let writer = try startedPasting()
    send([.confirmed("こんにちは。")], to: writer)
    runOnSleep(
      when: { $0 > InsertionTiming().readBackTimeout },
      perform: { [field] in field.value = "メモ: こんにちは。" })
    await writer.settle()
    send([.completed("こんにちは。今日は")], to: writer)
    await writer.settle()

    #expect(!log.events.contains(.commandV))
    #expect(writer.completion == .stoppedAfterWriting(.fieldChanged))
    #expect(log.previews.count == 1)
  }

  @Test("INS-03: Electron 製のアプリへは、改行を含む文を貼り付けない")
  func doesNotPasteNewlineIntoElectron() async throws {
    inspector.targets = [
      FocusedInsertionTarget(
        id: Self.recorded, app: Self.app, secureField: .off, isElectronApp: true)
    ]
    let writer = try startedPasting()
    send([.completed("ls\nrm")], to: writer)
    await writer.settle()

    #expect(!log.events.contains(.commandV))
    #expect(writer.completion == .stoppedBeforeWriting(.interrupted))
  }

  @Test("AC-15, PERM-01: イベントの送信が未許可なら貼り付けず、一括の挿入を呼び出し側に任せる")
  func doesNotPasteWithoutPermission() async throws {
    permissions.postEvents = false
    let writer = try startedPasting()
    send([.completed("こんにちは。")], to: writer)
    await writer.settle()

    #expect(writer.completion == .stoppedBeforeWriting(.fieldChanged))
    #expect(!log.events.contains(.commandV))
  }

  @Test("AC-15, INS-03: 書き込みをやめた後に遅れて反映され、利用者が送信して空に戻っても、反映されなかったとは扱わない")
  func keepsWritesLandedAfterStop() async throws {
    let writer = try started()
    field.axBehavior = .ignored
    send([.partial("こん"), .partial("こんにちは")], to: writer)
    field.value = "メモ: こん"
    send([.partial("こんにちは。今日")], to: writer)
    field.value = "メモ: "
    send([.completed("こんにちは。今日は")], to: writer)

    await writer.settle()

    #expect(writer.completion == .stoppedAfterWriting(.fieldChanged))
    #expect(log.previews.count == 1)
  }

  @Test("AC-15, INS-05: 書き込みをやめた後にフォーカスが一時的に外れただけなら、反映されたとは扱わない")
  func ignoresFocusLossAfterStop() async throws {
    let writer = try started()
    field.axBehavior = .ignored
    send([.partial("こん"), .partial("こんにちは")], to: writer)
    let targets = inspector.targets
    inspector.targets = [nil]
    send([.partial("こんにちは。今日")], to: writer)
    inspector.targets = targets
    send([.completed("こんにちは。今日は")], to: writer)

    await writer.settle()

    #expect(writer.completion == .stoppedBeforeWriting(.fieldChanged))
    #expect(log.previews.isEmpty)
  }

  @Test("AC-15: 完了の確定テキストが空なら、書き込んだ確定済みチャンクを消さない")
  func keepsWrittenTextOnEmptyCompletion() throws {
    let writer = try started()

    send([.confirmed("こんにちは。"), .completed("")], to: writer)

    #expect(field.value == "メモ: こんにちは。")
    #expect(log.sentInsertions.count == 1)
    #expect(writer.session?.state == .finished)
  }

  @Test("AC-09: やめた後に認識が失敗しても、確定済みテキストをプレビューに出す")
  func previewsOnFailureAfterStop() throws {
    let writer = try started()
    send([.confirmed("こんにちは。")], to: writer)

    inspector.targets = [Self.target(Self.other)]
    send([.confirmed("今日は"), .failed(.engineFailed)], to: writer)

    #expect(
      log.previews == [
        .preview("こんにちは。今日は", .realtimeDirectStopped(.targetChanged, wroteText: true))
      ])
  }

  @Test(
    "AC-15, INS-01: フォーカスが別の入力欄に移った・消えたら書き込みをやめる",
    arguments: [
      (Optional(InsertionTargetID(rawValue: "other")), RealtimeDirectStopReason.targetChanged),
      (nil, .targetMissing),
    ])
  func stopsWhenFocusMoves(_ focused: InsertionTargetID?, _ reason: RealtimeDirectStopReason)
    throws
  {
    let writer = try started()
    send([.confirmed("こんにちは。")], to: writer)

    inspector.targets = [focused.map { Self.target($0) }]
    send([.confirmed("今日は"), .completed("こんにちは。今日は")], to: writer)

    #expect(log.sentInsertions.count == 1)
    #expect(writer.session?.state == .stopped(reason))
    #expect(
      log.previews == [.preview("こんにちは。今日は", .realtimeDirectStopped(reason, wroteText: true))])
    // 書き込んだ後にやめたら、結果は書き込み後の停止になる
    #expect(writer.completion == .stoppedAfterWriting(reason))
  }

  @Test("7章: 書き込みの途中でセキュア入力が有効になったら書き込みをやめる")
  func stopsWhenSecureInputTurnsOn() throws {
    let writer = try started()
    send([.confirmed("こんにちは。")], to: writer)

    inspector.secure = .on
    send([.confirmed("今日は")], to: writer)

    #expect(log.sentInsertions.count == 1)
    #expect(writer.session?.state == .stopped(.interrupted))
  }

  @Test("AC-15: 何も送らないうちに書き込みに失敗したらやめ、プレビューに出さずに一括の挿入を呼び出し側に任せる")
  func stopsWhenWriteFails() throws {
    let writer = try started()
    field.axSettable = false

    send([.confirmed("こんにちは。"), .confirmed("今日は")], to: writer)
    #expect(writer.completion == .stoppedBeforeWriting(.writeFailed))
    send([.completed("こんにちは。今日は")], to: writer)

    #expect(field.value == "メモ: ")
    #expect(writer.session?.state == .stopped(.writeFailed))
    #expect(writer.completion == .stoppedBeforeWriting(.writeFailed))
    #expect(log.previews.isEmpty)
  }

  @Test("7章, AC-12: 除外アプリはセッションの開始ごとに読み直し、除外したアプリでは始めない")
  func readsExcludedAppsAtBegin() {
    let excluded = ExcludedAppsBox()
    let writer = RealtimeDirectWriter(
      inspector: inspector, field: fieldAccess, preview: StubPreview(log: log),
      exclusions: .known,
      sensitivePolicy: { SensitiveInputPolicy(excludedApps: excluded.apps) })
    #expect(writer.begin(sessionID: session, recordedTarget: Self.recorded, isEnabled: true) == nil)

    excluded.apps = [Self.app]
    #expect(
      writer.begin(sessionID: SessionID(), recordedTarget: Self.recorded, isEnabled: true)
        == .sensitiveInput([.excludedApp]))
  }

  @Test("AC-15: 認識に失敗したら、それまでに書き込んだ途中経過を残す")
  func keepsWrittenTextOnFailure() throws {
    let writer = try started()

    send([.confirmed("こんにちは。"), .partial("今日"), .failed(.engineFailed)], to: writer)

    #expect(field.value == "メモ: こんにちは。今日")
    #expect(writer.session?.state == .finished)
    #expect(log.previews.isEmpty)
  }

  @Test("AC-15, AC-09: 書き込みが成功を返して反映されないまま認識に失敗したら、確定済みテキストをプレビューに出す")
  func previewsUnreflectedWriteOnFailure() throws {
    let writer = try started()
    field.axBehavior = .ignored

    send([.confirmed("こんにちは。"), .failed(.engineFailed)], to: writer)

    #expect(field.value == "メモ: ")
    #expect(log.sentInsertions.count == 1)
    #expect(
      log.previews == [
        .preview("こんにちは。", .realtimeDirectStopped(.fieldChanged, wroteText: true))
      ])
  }

  @Test("AC-15: 別のセッション・順序の古いイベントは書き込まない")
  func ignoresStaleEvents() throws {
    let writer = try started()

    send([.confirmed("別の発話")], to: writer, session: SessionID())
    send([.confirmed("こんにちは。")], to: writer)
    writer.handle(RecognitionEvent(sessionID: session, sequence: 0, kind: .confirmed("古い")))

    #expect(field.value == "メモ: こんにちは。")
    #expect(log.sentInsertions.count == 1)
  }

  // MARK: - 取り消し

  @Test("AC-15: 全体を書き込んで終えたら結果は完了になり、完了後の取り消しで書き込んだテキストだけを取り除く（一度だけ）。取り消した後は結果を持たない")
  func undoAfterFinish() throws {
    let writer = try started()
    send([.confirmed("こんにちは。"), .completed("こんにちは。今日は")], to: writer)
    #expect(writer.completion == .finished)

    #expect(writer.undo() == .reverted)
    #expect(writer.completion == nil)
    #expect(log.events.last == .axReplace(location: 4, length: 9, "", caret: 4))
    #expect(field.value == "メモ: ")
    #expect(writer.undo() == .noSession)
  }

  @Test("7章: 取り消しの時点でセキュア入力が有効なら入力欄に触れない")
  func undoRefusesDuringSecureInput() throws {
    let writer = try started()
    send([.confirmed("こんにちは。"), .completed("こんにちは。")], to: writer)

    inspector.secure = .on
    #expect(writer.undo() == .unavailable(.interrupted))
    #expect(log.sentInsertions.count == 1)
  }

  @Test("AC-15, REC-04: セッションのキャンセルで書き込みを取り除き、以後のイベントを書き込まない")
  func cancelRevertsWrites() throws {
    let writer = try started()
    send([.confirmed("こんにちは。")], to: writer)

    #expect(writer.cancel(SessionID()) == nil)
    #expect(writer.cancel(session) == .reverted)
    send([.confirmed("今日は")], to: writer)

    #expect(field.value == "メモ: ")
    #expect(log.sentInsertions.count == 2)
    #expect(log.previews.isEmpty)
  }

  @Test("AC-15, REC-04: キャンセル時に入力欄が変わっていたら、書き込みを取り除かない")
  func cancelRefusesWhenFieldChanged() throws {
    let writer = try started()
    send([.confirmed("こんにちは。")], to: writer)
    field.value += "続き"
    field.selection = FieldSnapshot.Selection(location: 12, length: 0)

    #expect(writer.cancel(session) == .unavailable(.fieldChanged))
    #expect(field.value == "メモ: こんにちは。続き")
    #expect(log.sentInsertions.count == 1)
  }

  // MARK: - 使える条件

  @Test("AC-15: 除外したアプリでは始めず、入力欄に触れない")
  func unavailableInExcludedApp() {
    let writer = makeWriter(exclusions: RealtimeDirectExclusions(apps: [Self.app]))

    let failure = writer.begin(sessionID: session, recordedTarget: Self.recorded, isEnabled: true)
    send([.confirmed("こんにちは。"), .completed("こんにちは。")], to: writer)

    #expect(failure == .unavailable([.excludedApp]))
    #expect(writer.session == nil)
    #expect(log.events.isEmpty)
  }

  @Test("AC-15: 選んでいない、またはターミナル系のアプリでは始めない")
  func unavailableWhenDisabledOrTerminal() {
    var writer = makeWriter()
    #expect(
      writer.begin(sessionID: session, recordedTarget: Self.recorded, isEnabled: false)
        == .unavailable([.disabledByUser]))

    inspector.targets = [Self.target(Self.recorded, app: "com.apple.Terminal")]
    writer = makeWriter()
    #expect(
      writer.begin(sessionID: session, recordedTarget: Self.recorded, isEnabled: true)
        == .unavailable([.terminal]))
  }

  @Test("AC-15, INS-01: 録音開始時と違う入力欄・入力欄を特定できないときは始めない")
  func unavailableWhenTargetDiffers() {
    let writer = makeWriter()
    #expect(
      writer.begin(sessionID: session, recordedTarget: Self.other, isEnabled: true)
        == .unavailable([.targetUnknown, .fieldUnreadable]))
    #expect(
      writer.begin(sessionID: session, recordedTarget: nil, isEnabled: true)
        == .unavailable([.targetUnknown, .fieldUnreadable]))
  }

  @Test("7章: パスワード欄では始めない")
  func unavailableInSecureField() {
    inspector.targets = [Self.target(Self.recorded, secureField: .on)]
    let writer = makeWriter()

    #expect(
      writer.begin(sessionID: session, recordedTarget: Self.recorded, isEnabled: true)
        == .sensitiveInput([.secureField]))
    #expect(writer.session == nil)
  }
}
