import Testing
import UtterCore

/// HUD の表示を複数の表示先へ伝える（#321）
@MainActor
struct HUDPresenterGroupTests {
  private final class RecordingPresenter: HUDPresenting {
    var events: [String] = []
    func show(_ presentation: HUDPresentation) { events.append("show:\(presentation.title)") }
    func hide() { events.append("hide") }
  }

  @Test("表示・非表示を、すべての表示先へ同じ順で伝える")
  func forwardsToAll() throws {
    let first = RecordingPresenter()
    let second = RecordingPresenter()
    let group = HUDPresenterGroup([first, second])
    let presentation = try #require(HUDPresentation(HUDContent(status: .recording, notices: [])))

    group.show(presentation)
    group.hide()

    let expected = ["show:\(presentation.title)", "hide"]
    #expect(first.events == expected)
    #expect(second.events == expected)
  }
}
