import AppKit
import CoreGraphics
import Testing

/// 翻訳・気軽に聞くのパネルの土台（#438）: 調停・置く位置・Esc
@MainActor
struct PanelFoundationTests {
  /// `SessionCoordinator` と同じ規則（待機中で、ほかに止めていなければ止める）の Stub
  @MainActor
  final class StubGate: EditModeSessionGate {
    var idle = true
    private(set) var suspended = false
    private(set) var resumeCount = 0

    func suspendIfIdle() -> Bool {
      guard idle, !suspended else { return false }
      suspended = true
      return true
    }

    func resume() {
      suspended = false
      resumeCount += 1
    }
  }

  // MARK: 調停

  @Test("TRN-01, ASK-01: 録音・整形・挿入の間は、翻訳・聞くを始めない")
  func doesNotStartDuringSession() {
    let gate = StubGate()
    gate.idle = false
    let arbiter = PanelFeatureArbiter(gate: gate)
    for feature in PanelFeature.allCases {
      #expect(arbiter.begin(feature) == .sessionBusy)
    }
    #expect(arbiter.active == nil)
  }

  @Test("TRN-01, ASK-01: Edit Mode の間（録音の開始を止めている）は始めず、翻訳・聞くの間は Edit Mode も録音も始まらない")
  func excludesEditMode() {
    let gate = StubGate()
    // Edit Mode が先に止めている
    #expect(gate.suspendIfIdle())
    let arbiter = PanelFeatureArbiter(gate: gate)
    #expect(arbiter.begin(.translation) == .sessionBusy)
    gate.resume()

    #expect(arbiter.begin(.translation) == nil)
    // Edit Mode・録音のセッションは同じ一時停止を使うため始められない
    #expect(!gate.suspendIfIdle())
    arbiter.end(.translation)
    #expect(gate.suspendIfIdle())
  }

  @Test("TRN-01, ASK-01: 翻訳と聞くは同時に動かず、終えたら録音の開始を受け付け直す")
  func translationAndAskAreExclusive() {
    let gate = StubGate()
    let arbiter = PanelFeatureArbiter(gate: gate)
    #expect(arbiter.begin(.translation) == nil)
    #expect(arbiter.begin(.ask) == .featureActive(.translation))
    #expect(arbiter.begin(.translation) == .featureActive(.translation))

    // 進行中でない機能を終えても、録音の開始を受け付け直さない
    arbiter.end(.ask)
    #expect(gate.suspended)
    arbiter.end(.translation)
    arbiter.end(.translation)
    #expect(!gate.suspended)
    #expect(gate.resumeCount == 1)
    #expect(arbiter.begin(.ask) == nil)
  }

  // MARK: 置く位置

  private let screen = CGRect(x: 0, y: 0, width: 1440, height: 875)
  private let size = CGSize(width: 400, height: 200)

  @Test("TRN-14: 翻訳ウィンドウは画面の中央に置き、画面より大きければ画面に収まるまで縮める")
  func centersWindow() {
    let window = CGSize(width: 960, height: 680)
    #expect(
      FloatingPanelPlacement.centered(size: window, in: screen)
        == CGRect(x: 240, y: 97.5, width: 960, height: 680))
    let small = CGRect(x: 100, y: 50, width: 800, height: 600)
    #expect(
      FloatingPanelPlacement.centered(size: window, in: small)
        == CGRect(x: 100, y: 50, width: 800, height: 600))
  }

  @Test("TRN-01, ASK-01: 選択範囲が分かれば、その下に左端をそろえて置く")
  func placesBelowSelection() {
    let anchor = CGRect(x: 300, y: 500, width: 120, height: 18)
    let frame = FloatingPanelPlacement.frame(
      size: size, anchor: anchor, screens: [screen], fallbackScreen: screen)
    #expect(frame == CGRect(x: 300, y: 500 - 8 - 200, width: 400, height: 200))
  }

  @Test("TRN-01, ASK-01: 下に入らなければ選択範囲の上に置き、右端・上端からはみ出さない")
  func placesAboveAndClamps() {
    let nearBottom = CGRect(x: 1300, y: 100, width: 100, height: 18)
    let frame = FloatingPanelPlacement.frame(
      size: size, anchor: nearBottom, screens: [screen], fallbackScreen: screen)
    #expect(abs(frame.minY - nearBottom.maxY - FloatingPanelPlacement.gap) < 0.001)
    #expect(frame.maxX == screen.maxX)
    #expect(screen.contains(frame))
  }

  @Test("TRN-01, ASK-01: 選択範囲を読めないときは、画面の上中央に置く")
  func placesTopCenterWithoutAnchor() {
    let frame = FloatingPanelPlacement.frame(
      size: size, anchor: nil, screens: [screen], fallbackScreen: screen)
    #expect(frame.midX == screen.midX)
    #expect(frame.maxY == screen.maxY - screen.height * FloatingPanelPlacement.topInsetRatio)
  }

  @Test("TRN-01, ASK-01: 複数の画面では選択範囲のある画面に置き、どの画面にもなければ上中央に置く")
  func usesScreenOfSelection() {
    let second = CGRect(x: 1440, y: 0, width: 1920, height: 1055)
    let anchor = CGRect(x: 3300, y: 300, width: 50, height: 18)
    let frame = FloatingPanelPlacement.frame(
      size: size, anchor: anchor, screens: [screen, second], fallbackScreen: screen)
    #expect(second.contains(frame))
    #expect(frame.maxX == second.maxX)

    let outside = CGRect(x: -5000, y: -5000, width: 10, height: 10)
    let fallback = FloatingPanelPlacement.frame(
      size: size, anchor: outside, screens: [screen, second], fallbackScreen: screen)
    #expect(fallback.midX == screen.midX)
  }

  @Test("TRN-01, ASK-01: 幅 0 の挿入位置も、その画面の選択範囲として扱う")
  func caretAnchor() {
    let caret = CGRect(x: 200, y: 600, width: 0, height: 18)
    #expect(FloatingPanelPlacement.screen(containing: caret, in: [screen]) == screen)
  }

  @Test("TRN-01, ASK-01: 画面より大きいパネルは左上をそろえる")
  func clampsLargePanel() {
    let large = CGSize(width: 2000, height: 1000)
    let frame = FloatingPanelPlacement.frame(
      size: large, anchor: nil, screens: [screen], fallbackScreen: screen)
    #expect(frame.minX == screen.minX)
    #expect(frame.maxY == screen.maxY)
  }

  @Test("TRN-01, ASK-01: Accessibility の画面座標（左上が原点）を AppKit の画面座標に直す")
  func convertsAccessibilityRect() {
    let rect = CGRect(x: 100, y: 50, width: 80, height: 20)
    #expect(
      FloatingPanelPlacement.appKitRect(fromAccessibility: rect, primaryScreenHeight: 900)
        == CGRect(x: 100, y: 830, width: 80, height: 20))
  }

  @Test("TRN-01, ASK-01: アプリが位置を返さなかった範囲は使わない")
  func rejectsEmptyBounds() {
    #expect(SelectionBounds.accessibilityRect(.zero) == nil)
    #expect(
      SelectionBounds.accessibilityRect(CGRect(x: CGFloat.nan, y: 0, width: 1, height: 1)) == nil)
    #expect(SelectionBounds.accessibilityRect(CGRect(x: 10, y: 20, width: 0, height: 18)) != nil)
  }

  // MARK: Esc

  @Test("TRN-01, ASK-01: 修飾キーのない Esc で閉じ、日本語入力の変換中の Esc では閉じない")
  func escapeCloses() {
    #expect(InteractivePanel.closesOnKey(keyCode: 53, modifiers: [], hasMarkedText: false))
    #expect(!InteractivePanel.closesOnKey(keyCode: 53, modifiers: [], hasMarkedText: true))
    #expect(!InteractivePanel.closesOnKey(keyCode: 53, modifiers: [.command], hasMarkedText: false))
    #expect(!InteractivePanel.closesOnKey(keyCode: 36, modifiers: [], hasMarkedText: false))
    // Caps Lock・数字キーパッドなどの状態は Esc の判定に影響しない
    #expect(InteractivePanel.closesOnKey(keyCode: 53, modifiers: [.capsLock], hasMarkedText: false))
  }

  @Test("TRN-01, ASK-01: パネルはアプリを前面にせずにキー入力を受け、閉じたら中身を外して1回だけ知らせる")
  func panelBehavior() {
    let panel = InteractivePanel(title: "確認")
    #expect(panel.styleMask.contains(.nonactivatingPanel))
    #expect(panel.canBecomeKey)
    #expect(!panel.canBecomeMain)
    #expect(!panel.hidesOnDeactivate)
    // 窓の閉じる・最小化・最大化のボタンは出さない（Esc で閉じる）
    for kind in NSWindow.standardButtonKinds {
      #expect(panel.standardWindowButton(kind)?.isHidden ?? true)
    }
    // 外を押して後ろへ下がっていなければ、最前面に戻す操作は何もしない
    #expect(!panel.isLowered)
    #expect(!panel.bringToFront())
    var closed = 0
    panel.onClose = { closed += 1 }
    panel.contentView = NSView()
    panel.close()
    panel.close()
    #expect(panel.contentView == nil)
    #expect(closed == 1)
  }

  @Test("TRN-14, ASK-01: ほかのアプリの窓を押したら下げる。自分の窓の中・見えていないときは下げない")
  func lowersForOutsideClick() {
    let panel = InteractivePanel(title: "確認")
    panel.setFrame(CGRect(x: 100, y: 100, width: 300, height: 200), display: false)
    // 見えていなければ何もしない
    panel.lowerForOutsideClick(at: CGPoint(x: 10, y: 10))
    #expect(!panel.isLowered)

    panel.orderFront(nil)
    defer { panel.close() }
    // 自分の窓の中を押しても下げない
    panel.lowerForOutsideClick(at: CGPoint(x: 150, y: 150))
    #expect(!panel.isLowered)
    // 外を押したら下げ、最前面に戻せる
    panel.lowerForOutsideClick(at: CGPoint(x: 10, y: 10))
    #expect(panel.isLowered)
    #expect(panel.bringToFront())
    #expect(!panel.isLowered)
  }
}

/// 入力欄の Enter の扱い（TRN-13・TRN-16）。⌘Enter・⌃Enter は設定によらず送る
@MainActor
struct AskQuestionReturnActionTests {
  @Test("Enter で送る設定: Enter・⌘Enter・⌃Enter で送り、Shift+Enter で改行する")
  func sendsOnEnter() {
    let extra: [NSEvent.ModifierFlags] = [.command, .control]
    func action(_ modifiers: NSEvent.ModifierFlags) -> AskReturnKey {
      AskReturnKey.action(
        modifiers: modifiers, newline: .shift, submit: [], extraSubmit: extra)
    }
    #expect(action([]) == .submit)
    #expect(action(.command) == .submit)
    #expect(action(.control) == .submit)
    #expect(action(.shift) == .newline)
    #expect(action([.command, .shift]) == .passThrough)
    #expect(action(.capsLock) == .submit)
  }

  @Test("Enter で改行する設定: Enter・Shift+Enter で改行し、⌘Enter・⌃Enter で送る")
  func newlineOnEnter() {
    let keys = TranslationComposeKeys(sendsOnEnter: false)
    func action(_ modifiers: NSEvent.ModifierFlags) -> AskReturnKey {
      AskReturnKey.action(
        modifiers: modifiers, newline: keys.newline, submit: keys.submit,
        extraSubmit: keys.extraSubmit, extraNewline: keys.extraNewline)
    }
    #expect(action([]) == .newline)
    #expect(action(.shift) == .newline)
    #expect(action(.command) == .submit)
    #expect(action(.control) == .submit)
  }

  @Test("聞くパネルは ⌘Enter で改行のまま、⌃Enter で送る")
  func askPanel() {
    #expect(
      AskReturnKey.action(
        modifiers: .command, newline: .command, submit: [], extraSubmit: [.control]) == .newline)
    #expect(
      AskReturnKey.action(
        modifiers: .control, newline: .command, submit: [], extraSubmit: [.control]) == .submit)
  }

  @Test("改行を入れない入力欄（「@」の状況・独自の指示）は、改行の修飾キーと同じ ⌘Enter でも送る")
  func singleLineFieldSubmitsWithCommand() {
    func action(_ modifiers: NSEvent.ModifierFlags) -> AskReturnKey {
      AskReturnKey.action(
        modifiers: modifiers, newline: .command, submit: [], extraSubmit: [.command, .control],
        allowsNewline: false)
    }
    #expect(action([]) == .submit)
    #expect(action(.command) == .submit)
    #expect(action(.control) == .submit)
    #expect(action(.shift) == .passThrough)
  }
}
