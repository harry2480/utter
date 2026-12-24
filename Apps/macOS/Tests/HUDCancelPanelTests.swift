import AppKit
import Testing

@MainActor
struct HUDCancelPanelTests {
  @Test("REC-03: キャンセルのボタンの枠を、HUD のパネルの左上からの位置で画面の座標に直す")
  func buttonFrameOnScreen() {
    let frame = HUDCancelButtonFrame.onScreen(
      CGRect(x: 200, y: 10, width: 22, height: 22),
      panel: CGRect(x: 500, y: 900, width: 240, height: 44))
    #expect(frame == CGRect(x: 700, y: 912, width: 22, height: 22))
  }

  @Test("REC-03: 中で離したときだけキャンセルし、外で離したら何もしない")
  func pressesOnlyInside() throws {
    var presses = 0
    let view = HUDCancelClickView { presses += 1 }
    view.frame = CGRect(x: 0, y: 0, width: 22, height: 22)
    view.mouseUp(with: try event(at: CGPoint(x: 40, y: 11)))
    #expect(presses == 0)
    view.mouseUp(with: try event(at: CGPoint(x: 11, y: 11)))
    #expect(presses == 1)
  }

  @Test("REC-03: VoiceOver からもボタンとして押せる")
  func accessibilityPress() {
    var presses = 0
    let view = HUDCancelClickView { presses += 1 }
    #expect(view.accessibilityRole() == .button)
    #expect(view.accessibilityLabel() == "キャンセル（入れません）")
    #expect(view.accessibilityPerformPress())
    #expect(presses == 1)
  }

  @Test("REC-03: クリックを受けるパネルは、キーウィンドウにもメインウィンドウにもならない")
  func panelNeverTakesFocus() {
    let panel = HUDCancelPanel {}
    #expect(!panel.canBecomeKey)
    #expect(!panel.canBecomeMain)
    #expect(!panel.ignoresMouseEvents)
  }

  private func event(at location: CGPoint) throws -> NSEvent {
    try #require(
      NSEvent.mouseEvent(
        with: .leftMouseUp, location: location, modifierFlags: [], timestamp: 0, windowNumber: 0,
        context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
  }
}
