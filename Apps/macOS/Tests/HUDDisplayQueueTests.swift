import Testing
import UtterCore

/// HUD の表示・非表示の依頼のまとめ（REC-03, AC-03）。
struct HUDDisplayQueueTests {
  private func presentation(
    _ status: HUDStatus, _ notice: HUDNotice? = nil, transcript: String? = nil
  ) throws -> HUDPresentation {
    try #require(
      HUDPresentation(
        HUDContent(status: status, notice: notice),
        transcript: transcript.map { HUDTranscript(confirmedText: $0, provisionalText: "") }))
  }

  @Test("REC-03: 溜めている間の表示は最後の1件だけを反映する")
  func keepsLastShow() throws {
    var queue = HUDDisplayQueue()
    queue.requestShow(try presentation(.recording, transcript: "一"))
    queue.requestShow(try presentation(.recording, transcript: "一二"))
    #expect(queue.hasPending)

    #expect(
      queue.flush() == [
        .show(
          try presentation(.recording, transcript: "一二"), announcement: nil, startsDisplay: true)
      ])
    #expect(!queue.hasPending)
    #expect(queue.flush().isEmpty)
  }

  @Test("#309: 音量の履歴の更新が続いても、溜めている間は最後の1件だけを反映し、読み上げ直さない")
  func coalescesLevelHistoryUpdates() throws {
    var queue = HUDDisplayQueue()
    let content = HUDContent(status: .recording, notice: nil)
    queue.requestShow(try #require(HUDPresentation(content)))
    _ = queue.flush()

    var history = AudioLevelHistory()
    var last: HUDPresentation?
    for step in 0..<20 {
      history.append(Float(step) / 20)
      let next = try #require(
        HUDPresentation(content, info: HUDSessionInfo(levelHistory: history)))
      queue.requestShow(next)
      last = next
    }

    #expect(queue.flush() == [.show(try #require(last), announcement: nil, startsDisplay: false)])
    #expect(queue.displayed?.levels?.count == 20)
  }

  @Test("REC-03: 表示の後の非表示は、隠すだけにする")
  func showThenHide() throws {
    var queue = HUDDisplayQueue()
    queue.requestShow(try presentation(.recording))
    queue.requestHide()
    #expect(queue.flush() == [.hide])
    #expect(queue.displayed == nil)
  }

  @Test("REC-03: 非表示の後に表示が来たら、隠してから出し直し、同じ通知も読み上げ直す")
  func hideThenShowReannounces() throws {
    var queue = HUDDisplayQueue()
    let failed = try presentation(.failed(.recognition))
    queue.requestShow(failed)
    #expect(queue.flush() == [.show(failed, announcement: "文字にできませんでした", startsDisplay: true)])

    queue.requestHide()
    queue.requestShow(failed)
    // 同じ flush で隠してから出すときも、表示し始めとして見た目を読み直す（#311）
    #expect(
      queue.flush() == [.hide, .show(failed, announcement: "文字にできませんでした", startsDisplay: true)])
  }

  @Test("AC-03, REC-03: 認識テキストだけが変わったときは通知を読み上げ直さない")
  func transcriptOnlyChangeIsSilent() throws {
    var queue = HUDDisplayQueue()
    let limited = try presentation(.recognizing, .audioBufferLimitReached)
    queue.requestShow(limited)
    #expect(
      queue.flush().first.map { if case .show(_, let a, _) = $0 { a != nil } else { false } }
        == true)

    let updated = try presentation(.recognizing, .audioBufferLimitReached, transcript: "今日は")
    queue.requestShow(updated)
    #expect(queue.flush() == [.show(updated, announcement: nil, startsDisplay: false)])
  }
}
