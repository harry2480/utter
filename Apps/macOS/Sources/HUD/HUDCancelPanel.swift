import AppKit

/// 処理中の HUD の「キャンセル（入れません）」のボタンの上に重ねる、クリックを受けるだけのパネル（REC-03）。
///
/// ボタンの絵は `HUDView` が描く。HUD のパネルは下のウィンドウへクリックを通すままにし、ボタンの大きさだけでクリックを受ける
/// （HUD のパネル全体で受けると、透明な余白の下のメニューやタブを押せなくなるため）。
/// キーウィンドウにもメインウィンドウにもならず、押しても入力先アプリのフォーカスを奪わない。
final class HUDCancelPanel: NSPanel {
  convenience init(onPress: @escaping @MainActor () -> Void) {
    self.init(
      contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
      defer: true)
    isFloatingPanel = true
    level = .statusBar
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    hidesOnDeactivate = false
    // 明示して false にすると、透明なウィンドウでもクリックを受ける
    ignoresMouseEvents = false
    allowsToolTipsWhenApplicationIsInactive = true
    isOpaque = false
    backgroundColor = .clear
    hasShadow = false
    isReleasedWhenClosed = false
    contentView = HUDCancelClickView(onPress: onPress)
  }

  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
}

/// 左ボタンを中で押して中で離したら `onPress` を呼ぶ。VoiceOver ではボタンとして読む。
final class HUDCancelClickView: NSView {
  static let label = "キャンセル（入れません）"

  private let onPress: @MainActor () -> Void

  init(onPress: @escaping @MainActor () -> Void) {
    self.onPress = onPress
    super.init(frame: .zero)
    toolTip = Self.label
    setAccessibilityElement(true)
    setAccessibilityRole(.button)
    setAccessibilityLabel(Self.label)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  /// アプリがアクティブでなくても、最初のクリックで押せるようにする
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  /// `mouseUp` を受けるため、押した時点では何もしない
  override func mouseDown(with event: NSEvent) {}

  override func mouseUp(with event: NSEvent) {
    guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
    onPress()
  }

  override func accessibilityPerformPress() -> Bool {
    onPress()
    return true
  }
}

/// ボタンの枠の座標の変換。
enum HUDCancelButtonFrame {
  /// - Parameters:
  ///   - button: パネルの中身の左上を原点（下向きが正）とするボタンの枠（SwiftUI の `.global`）
  ///   - panel: HUD のパネルの枠（画面の座標。左下が原点）
  static func onScreen(_ button: CGRect, panel: CGRect) -> CGRect {
    CGRect(
      x: panel.minX + button.minX, y: panel.maxY - button.maxY,
      width: button.width, height: button.height)
  }
}
