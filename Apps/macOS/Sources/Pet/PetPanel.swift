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
  let display: PetCornerDisplay?

  var body: some View {
    if let display {
      PetView(kind: display.kind, mood: display.mood, size: display.size.points)
        .frame(
          width: display.size.footprint.width, height: display.size.footprint.height,
          alignment: .bottom)
    } else {
      Color.clear.frame(width: 1, height: 1)
    }
  }
}

/// HUD の表示に合わせて、画面の隅のペットを出す（PET-01, PET-03, #321）。
///
/// `HUDController` の表示先の1つとして、HUD と同じ表示内容を受け取り、表情（`PetMood`）を決める。HUD を隠したら待機にする。
/// 出すか・どう出すかは `PetCornerState` が決める。依頼はその場では画面に反映せず、溜めてメインスレッドの次の処理でまとめて反映する
/// （`HUDPanelPresenter` と同じく、Esc のイベントタップのコールバックの中でウィンドウの操作や設定の読み込みをしないため, REC-01）。
/// 起動時の読み込みも次の処理へ回し、アプリの起動を終えてから出す。画面の構成が変わったら（ディスプレイの抜き差し・Dock の変更など）置き直す。
@MainActor
final class PetCornerPresenter: HUDPresenting {
  private let panel = PetPanel()
  private let settings: @MainActor () -> PetCornerSettings?
  private var hostingView: NSHostingView<PetCornerView>?
  private var state = PetCornerState()
  /// 画面に反映した内容
  private var applied: PetCornerDisplay?
  /// まだ反映していない依頼（届いた順）
  private var pending: [PetCornerState.Event] = []
  private var needsPlacement = false
  private var isScheduled = false
  private var screenObserver: (any NSObjectProtocol)?

  /// - Parameter settings: 設定の画面の隅のペット。表示を始めるとき・隠すとき・読み直すときに読む
  init(settings: @escaping @MainActor () -> PetCornerSettings?) {
    self.settings = settings
    screenObserver = NotificationCenter.default.addObserver(
      forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated {
        self?.needsPlacement = true
        self?.scheduleFlush()
      }
    }
    reloadSettings()
  }

  isolated deinit {
    if let screenObserver {
      NotificationCenter.default.removeObserver(screenObserver)
    }
  }

  func show(_ presentation: HUDPresentation) {
    enqueue(.show(PetMood(presentation)))
  }

  func hide() {
    enqueue(.hide)
  }

  /// 設定を読み直して反映する（設定の画面で変えたとき, #319・#332）。HUD を出している間は、隠すときに反映する
  func reloadSettings() {
    enqueue(.reload)
  }

  private func enqueue(_ event: PetCornerState.Event) {
    // 録音中の表示の更新（チャンクごと）で溜まり続けないよう、続く表情の更新は最後の1件だけを残す
    if case .show = event, case .show = pending.last {
      pending[pending.count - 1] = event
    } else {
      pending.append(event)
    }
    scheduleFlush()
  }

  private func scheduleFlush() {
    guard !isScheduled else { return }
    isScheduled = true
    Task { @MainActor [weak self] in
      self?.flush()
    }
  }

  private func flush() {
    isScheduled = false
    let events = pending
    pending = []
    for event in events {
      state.apply(event, settings: settings)
    }
    let next = state.display
    let placementChanged = needsPlacement
    needsPlacement = false
    guard next != applied || placementChanged else { return }
    applied = next
    guard let next else {
      panel.orderOut(nil)
      // 隠している間はペットを外し、動きを止める
      hostingView?.rootView = PetCornerView(display: nil)
      return
    }
    let view = PetCornerView(display: next)
    if let hostingView {
      hostingView.rootView = view
    } else {
      let hostingView = NSHostingView(rootView: view)
      // 大きさはペットの大きさから決めるため、ウィンドウの大きさの制約を書き換えさせない
      hostingView.sizingOptions = []
      panel.contentView = hostingView
      self.hostingView = hostingView
    }
    panel.present(size: next.size.footprint)
  }
}
