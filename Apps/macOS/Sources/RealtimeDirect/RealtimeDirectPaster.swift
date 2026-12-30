import OSLog
import UtterCore
import UtterText

/// 1回の置き換えを貼り付けで行った結果。
enum RealtimeDirectPasteOutcome: Hashable, Sendable {
  /// 期待どおりの値になった
  case landed
  /// 何も送らなかった（範囲を選べない・送る直前に入力欄が変わった・クリップボードを使えないなど）
  case notSent
  /// 送ったが、期待どおりの値になったことを確かめられない。二重に入れないよう再試行しない（INS-03）
  case unconfirmed
}

/// AX の書き込みが反映されないため、始めから貼り付けるアプリ（2.2節, AC-15）。
///
/// 反映されたかは最初の書き込みから 1.5 秒待たないと決められず、短い発話では録音が先に終わるため、分かっているアプリでは待たない。
/// 計測したアプリ（docs/Phase0検証-Accessibility挿入成功率.md）のほかは、使っている間に分かったものを足す。
struct RealtimeDirectPasteApps: Hashable, Sendable {
  /// bundle ID（小文字）
  private var apps: Set<String>

  init(apps: Set<String> = []) {
    self.apps = Set(apps.map { $0.lowercased() })
  }

  static let known = RealtimeDirectPasteApps(apps: ["com.apple.Safari", "com.google.Chrome"])

  func contains(_ app: String?) -> Bool {
    app.map { apps.contains($0.lowercased()) } ?? false
  }

  mutating func insert(_ app: String?) {
    if let app { apps.insert(app.lowercased()) }
  }
}

/// Realtime Direct の置き換えを、範囲の選択と Cmd+V で行う（2.2節, AC-15）。
///
/// AX の書き込みが成功を返しても反映されないアプリ（Safari・Chrome など。docs/挿入互換性表.md）で使う。
/// 値・選択範囲の読み取りと選択は AX で行う。クリップボードは1回の置き換えごとに退避し、一時データの印を付けて書き込み、
/// 他のアプリが書き換えていなければ元に戻す（INS-04, INS-06）。文字の削除は、範囲を選べたことを確かめてから Delete キーで行う。
@MainActor
final class RealtimeDirectPaster {
  private let field: any RealtimeDirectFieldAccess
  private let pasteboard: any InsertionPasteboard
  private let keyEvents: any InsertionKeyEvents
  private let permissions: any InsertionPermissions
  private let clock: any InsertionClock
  private let timing: InsertionTiming

  init(
    field: any RealtimeDirectFieldAccess, pasteboard: any InsertionPasteboard,
    keyEvents: any InsertionKeyEvents, permissions: any InsertionPermissions,
    clock: any InsertionClock, timing: InsertionTiming = InsertionTiming()
  ) {
    self.field = field
    self.pasteboard = pasteboard
    self.keyEvents = keyEvents
    self.permissions = permissions
    self.clock = clock
    self.timing = timing
  }

  /// イベントの送信が許可済みか（PERM-01）
  var isAvailable: Bool { permissions.canPostEvents() }

  /// `edit` の範囲を置き換え、反映されるまで待つ。
  ///
  /// - Parameters:
  ///   - isStillTargeting: 送る直前に確かめる。入力対象が同じで機密入力でなければ `true`
  ///   - isWritten: 読み取った値が、置き換えた後の期待どおりの値か
  func apply(
    _ edit: RealtimeDirectEdit, in target: InsertionTargetID,
    isStillTargeting: () -> Bool, isWritten: (String) -> Bool
  ) async -> RealtimeDirectPasteOutcome {
    let before = field.visibleSnapshot(of: target).value
    let range = FieldSnapshot.Selection(location: edit.range.location, length: edit.range.length)
    let startedAt = clock.elapsed()
    // 選択の反映に時間がかかるアプリがあるため、選べたことを読み戻して確かめる
    guard await select(range, in: target) else { return notSent("範囲を選べない") }
    let selectedAt = clock.elapsed()
    // 選ぶ間に利用者が入力した・別の入力欄へ移った場合は送らない
    func isReady() -> Bool {
      isStillTargeting()
        && field.visibleSnapshot(of: target) == FieldSnapshot(value: before, selection: range)
    }
    let outcome =
      edit.replacement.isEmpty
      ? await delete(in: target, isReady: isReady, isWritten: isWritten)
      : await paste(edit.replacement, in: target, isReady: isReady, isWritten: isWritten)
    guard outcome == .landed else { return outcome }
    let landedAt = clock.elapsed()
    // 送った後に利用者がカーソルを動かした・入力した・別の入力欄へ移った場合は、選び直さない。次の照合で止まる
    let sentEnd = FieldSnapshot.Selection(
      location: edit.range.location + edit.replacement.utf16.count, length: 0)
    let isUntouched = await poll {
      let current = field.visibleSnapshot(of: target)
      return current.selection == sentEnd && current.value.map(isWritten) == true
    }
    guard isUntouched, isStillTargeting() else { return .landed }
    // 途中だけを直したときは、カーソルを書き込んだ範囲の末尾に戻す。戻らなければ次の照合で止まる
    _ = await select(
      FieldSnapshot.Selection(location: edit.caretLocation, length: 0), in: target)
    // 途切れの調査用に、手順ごとの所要時間を残す（本文は出さない）
    AppLog.session.notice(
      """
      Realtime Direct: 貼り付けの内訳ms: \
      範囲の選択=\(RealtimeDirectWriter.milliseconds(selectedAt - startedAt), privacy: .public) \
      貼り付けと復元=\(RealtimeDirectWriter.milliseconds(landedAt - selectedAt), privacy: .public) \
      カーソル=\(RealtimeDirectWriter.milliseconds(self.clock.elapsed() - landedAt), privacy: .public)
      """)
    return .landed
  }

  private func delete(
    in target: InsertionTargetID, isReady: () -> Bool, isWritten: (String) -> Bool
  ) async -> RealtimeDirectPasteOutcome {
    guard isReady() else { return notSent("選んだ後に入力欄が変わった") }
    guard keyEvents.sendDelete() else { return notSent("Delete を送れない") }
    return await waitUntilWritten(in: target, isWritten) ? .landed : .unconfirmed
  }

  private func paste(
    _ text: String, in target: InsertionTargetID, isReady: () -> Bool,
    isWritten: (String) -> Bool
  ) async -> RealtimeDirectPasteOutcome {
    let changeCount = pasteboard.changeCount
    let snapshot = pasteboard.capture()
    // 退避の途中で書き換えられていたら、退避した内容は最新ではないため上書きしない
    guard pasteboard.changeCount == changeCount else {
      return notSent("退避の途中でクリップボードが変わった")
    }
    let wrote = pasteboard.write(text, markers: ClipboardMarker.all)
    let pending = PendingClipboardRestore(
      snapshot: snapshot,
      policy: ClipboardRestorePolicy(changeCountAfterWrite: pasteboard.changeCount))
    let ready = wrote && isReady()
    guard ready, keyEvents.sendPaste() else {
      _ = pending.restore(on: pasteboard)
      return notSent(
        !wrote ? "クリップボードに書けない" : ready ? "貼り付けを送れない" : "選んだ後に入力欄が変わった")
    }
    let landed = await waitUntilWritten(in: target, isWritten)
    await clock.sleep(for: timing.clipboardRestoreDelay)
    _ = pending.restore(on: pasteboard)
    return landed ? .landed : .unconfirmed
  }

  /// 送らなかった理由を残す（原因の調査用。本文は出さない）
  private func notSent(_ reason: StaticString) -> RealtimeDirectPasteOutcome {
    AppLog.session.notice("Realtime Direct: 貼り付けを送りませんでした: \(reason.description, privacy: .public)")
    return .notSent
  }

  /// `selection` を選び、選べたことを確かめる。すでに選んでいれば何もしない
  func select(_ selection: FieldSnapshot.Selection, in target: InsertionTargetID) async -> Bool {
    if field.visibleSnapshot(of: target).selection == selection { return true }
    guard field.selectVisible(selection, in: target) else { return false }
    return await poll { field.visibleSnapshot(of: target).selection == selection }
  }

  private func waitUntilWritten(in target: InsertionTargetID, _ isWritten: (String) -> Bool) async
    -> Bool
  {
    await poll { field.visibleSnapshot(of: target).value.map(isWritten) ?? false }
  }

  private func poll(_ condition: () -> Bool) async -> Bool {
    let deadline = clock.elapsed() + timing.readBackTimeout
    while !condition() {
      guard clock.elapsed() < deadline else { return false }
      await clock.sleep(for: timing.readBackInterval)
    }
    return true
  }
}
