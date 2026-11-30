import AppKit
import SwiftUI
import UtterCore

/// 画面の隅にペットを載せる非アクティブ化パネル（PET-03, #321）。
///
/// HUD のパネル（`HUDPanel`）と同じく、表示してもアプリをアクティブにせず、キーウィンドウにもならず、クリックも受けない。
/// 全 Space とフルスクリーンのアプリの上にも出す。ペットは動くため、ウィンドウの影は付けない（中身の形から作る影が追いつかない）。
final class PetPanel: NSPanel {
  convenience init() {
    self.init(
      contentRect: .zero,
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: true
    )
    isFloatingPanel = true
    level = .statusBar
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    hidesOnDeactivate = false
    becomesKeyOnlyIfNeeded = true
    ignoresMouseEvents = true
    isOpaque = false
    backgroundColor = .clear
    hasShadow = false
    isReleasedWhenClosed = false
    animationBehavior = .none
  }

  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }

  /// `size` の大きさで、主画面（メニューバーのある画面）の右下に出す。位置と大きさが同じなら置き直さない
  func present(size: CGSize) {
    let visibleFrame = NSScreen.screens.first?.visibleFrame ?? .zero
    let next = PetCornerPlacement.frame(size: size, in: visibleFrame)
    if next != frame {
      setFrame(next, display: true)
    }
    if !isVisible {
      // アプリをアクティブにせずに前面へ出す
      orderFrontRegardless()
    }
  }
}

/// 画面の隅のペットの中身。隠している間は何も置かない（動きを止め、次に出すときに起点から始める）
struct PetCornerView: View {
  let settings: PetCornerSettings?
  let mood: PetMood

  var body: some View {
    if let settings, settings.isVisible(mood: mood) {
      PetView(kind: settings.kind, mood: mood, size: settings.size.points)
        .frame(
          width: settings.size.footprint.width, height: settings.size.footprint.height,
          alignment: .bottom)
    } else {
      Color.clear.frame(width: 1, height: 1)
    }
  }
}

/// HUD の表示に合わせて、画面の隅のペットを出す（PET-01, PET-03, #321）。
///
/// `HUDController` の表示先の1つとして、HUD と同じ表示内容を受け取り、表情（`PetMood`）を決める。HUD を隠したら待機にする。
/// 設定は起動時と、HUD を表示し始めるとき・隠すときに読む（チャンクごとの更新では読み直さない）。
/// 録音中と処理中だけ出す設定（`petOnlyWhileActive`）なら、待機中は隠す。ペットが無効なとき・置く場所が HUD の横のときは出さない。
@MainActor
final class PetCornerPresenter: HUDPresenting {
  private let panel = PetPanel()
  private let settings: @MainActor () -> PetCornerSettings?
  private var hostingView: NSHostingView<PetCornerView>?
  private var current: PetCornerSettings?
  private var mood: PetMood = .idle
  private var isHUDShown = false

  /// - Parameter settings: 設定の画面の隅のペット。表示を始めるとき・隠すときに読む
  init(settings: @escaping @MainActor () -> PetCornerSettings?) {
    self.settings = settings
    reloadSettings()
  }

  func show(_ presentation: HUDPresentation) {
    if !isHUDShown {
      isHUDShown = true
      current = settings()
    }
    update(mood: PetMood(presentation))
  }

  func hide() {
    isHUDShown = false
    current = settings()
    update(mood: .idle, force: true)
  }

  /// 設定を読み直して反映する（設定の画面で変えたとき, #319・#332）
  func reloadSettings() {
    current = settings()
    update(mood: mood, force: true)
  }

  private func update(mood next: PetMood, force: Bool = false) {
    guard force || next != mood else { return }
    mood = next
    let view = PetCornerView(settings: current, mood: mood)
    if let hostingView {
      hostingView.rootView = view
    } else {
      let hostingView = NSHostingView(rootView: view)
      // 大きさはペットの大きさから決めるため、ウィンドウの大きさの制約を書き換えさせない
      hostingView.sizingOptions = []
      panel.contentView = hostingView
      self.hostingView = hostingView
    }
    guard let current, current.isVisible(mood: mood) else {
      panel.orderOut(nil)
      return
    }
    panel.present(size: current.size.footprint)
  }
}
