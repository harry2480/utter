import AppKit
import SwiftUI
import UtterCore

/// 画面の隅にペットを載せる非アクティブ化パネル（PET-03, #321）。
///
/// HUD のパネル（`HUDPanel`）と同じく、表示してもアプリをアクティブにせず、キーウィンドウにもならない。
/// HUD と違い、ペットをドラッグで動かせるようマウスを受ける（#331）。受けるのは左ボタンのドラッグだけで、ほかの操作には何もしない。
/// 全 Space とフルスクリーンのアプリの上にも出す。ペットは動くため、ウィンドウの影は付けない（中身の形から作る影が追いつかない）。
final class PetPanel: NSPanel {
  /// ドラッグで動かし終えたとき。動かした後の枠を渡す
  var onDragEnded: (@MainActor (CGRect) -> Void)?
  /// ドラッグ中か。ドラッグ中は表示の更新で置き直さない
  private(set) var isDragging = false
  /// ボタンを押したときのマウスの位置とパネルの原点（画面全体の座標）
  private var dragStart: (mouse: CGPoint, origin: CGPoint)?
  /// これより動いたらドラッグとみなす（クリックの手の揺れで位置を保存しない）
  static let dragThreshold: Double = 3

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
    // ドラッグで動かすためにマウスを受ける（#331）。フォーカスは奪わない（非アクティブ化パネルで、キーにならない）
    ignoresMouseEvents = false
    isOpaque = false
    backgroundColor = .clear
    hasShadow = false
    isReleasedWhenClosed = false
    animationBehavior = .none
  }

  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }

  /// 左ボタンのドラッグでパネルを動かす。マウスの位置は画面全体の座標で測る（パネルが動いても基準がずれない）
  override func sendEvent(_ event: NSEvent) {
    switch event.type {
    case .leftMouseDown:
      dragStart = (NSEvent.mouseLocation, frame.origin)
    case .leftMouseDragged:
      guard let dragStart else { break }
      let mouse = NSEvent.mouseLocation
      if !isDragging {
        guard hypot(mouse.x - dragStart.mouse.x, mouse.y - dragStart.mouse.y) >= Self.dragThreshold
        else { break }
        isDragging = true
      }
      setFrameOrigin(
        CGPoint(
          x: dragStart.origin.x + mouse.x - dragStart.mouse.x,
          y: dragStart.origin.y + mouse.y - dragStart.mouse.y))
    case .leftMouseUp:
      let moved = isDragging
      dragStart = nil
      isDragging = false
      if moved {
        onDragEnded?(frame)
      }
    default:
      break
    }
    super.sendEvent(event)
  }

  /// 隠すときはドラッグの状態を消す（隠れたパネルにはボタンを離したイベントが届かず、ドラッグ中のまま残らないように）
  override func orderOut(_ sender: Any?) {
    dragStart = nil
    isDragging = false
    super.orderOut(sender)
  }

  /// `size` の大きさで出す。動かしていなければ（`position` が `nil`）主画面（メニューバーのある画面）の右下、
  /// 動かしていればその位置を今ある画面の中へ収めて置く（#331）。位置と大きさが同じなら置き直さない。ドラッグ中は置き直さない。
  /// ボタンを押してドラッグとみなす前に置き直したときは、ドラッグの起点の原点も置き直した後に合わせる（動き始めにパネルが跳ばないように）
  func present(size: CGSize, position: PetPosition?) {
    let next = PetCornerPlacement.frame(
      size: size, position: position, screens: NSScreen.screens.map(\.visibleFrame))
    if next != frame, !isDragging {
      setFrame(next, display: true)
      if let start = dragStart {
        dragStart = (start.mouse, next.origin)
      }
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
      PetView(
        kind: display.kind, mood: display.mood, size: display.size.points, custom: display.custom,
        look: display.look
      )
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
  private let onMoved: @MainActor (PetPosition) -> Void
  private var hostingView: NSHostingView<PetCornerView>?
  private var state = PetCornerState()
  /// 画面に反映した内容
  private var applied: PetCornerDisplay?
  /// 画面に反映した位置（#331）
  private var appliedPosition: PetPosition?
  /// この起動の間に利用者が動かした位置（#331）。保存に失敗しても、読み込んだ設定の位置よりこちらを使う
  private var movedPosition: PetPosition?
  /// まだ反映していない依頼（届いた順）
  private var pending: [PetCornerState.Event] = []
  private var needsPlacement = false
  private var isScheduled = false
  private var screenObserver: (any NSObjectProtocol)?

  /// - Parameters:
  ///   - settings: 設定の画面の隅のペット。表示を始めるとき・隠すとき・読み直すときに読む
  ///   - onMoved: 利用者がペットを動かし終えたとき（画面の中へ収めた後の位置）。設定に保存する（#331）
  init(
    settings: @escaping @MainActor () -> PetCornerSettings?,
    onMoved: @escaping @MainActor (PetPosition) -> Void = { _ in }
  ) {
    self.settings = settings
    self.onMoved = onMoved
    screenObserver = NotificationCenter.default.addObserver(
      forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated {
        self?.needsPlacement = true
        self?.scheduleFlush()
      }
    }
    panel.onDragEnded = { [weak self] frame in
      self?.didDrag(to: frame)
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

  /// ペットの枠が変わった（動かし終えた・置き直した・出した・隠した）。表示中の HUD が避け直すのに使う（REC-03）
  var onFrameChanged: (@MainActor () -> Void)?

  /// 右下の隅の HUD が避ける枠（REC-03）。出していればその枠（ドラッグ中は動かしている位置）。
  /// まだ出していなければ（録音中だけ出す設定で、HUD より後に出るとき）、`settings` のペットを次に出す枠。
  /// この起動の間に動かした位置（保存に失敗していても）を、設定の位置より優先する
  func avoidanceFrame(for settings: PetCornerSettings?) -> CGRect? {
    if panel.isVisible { return panel.frame }
    guard let settings else { return nil }
    return PetCornerPlacement.frame(
      size: settings.size.footprint, position: movedPosition ?? settings.position,
      screens: NSScreen.screens.map(\.visibleFrame))
  }

  /// 設定を読み直して反映する（設定の画面で変えたとき, #319・#332。ペットの姿が変わったとき, PET-06）。HUD を出している間は、隠すときに反映する
  func reloadSettings() {
    enqueue(.reload)
  }

  /// 動かし終えた位置を画面の中へ収め、状態と設定に残す。
  /// マウスのイベントの中で呼ばれる（Esc のイベントタップのコールバックではないため、その場で保存してよい）。
  /// 次に設定を読んだときに古い位置へ戻らないよう、保存より先に動かした位置を持っておく
  private func didDrag(to frame: CGRect) {
    let screens = NSScreen.screens.map(\.visibleFrame)
    let requested = PetCornerPlacement.position(of: frame)
    // ドラッグ中に大きさが変わっても（ドラッグ中は置き直さない）、今の表示の大きさで置く
    let size = state.display?.size.footprint ?? frame.size
    let fitted = PetCornerPlacement.frame(size: size, position: requested, screens: screens)
    if fitted != frame {
      panel.setFrame(fitted, display: true)
    }
    let position = PetCornerPlacement.position(of: fitted)
    movedPosition = position
    state.move(to: position)
    appliedPosition = position
    onMoved(position)
    onFrameChanged?()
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
    let read = { [settings, movedPosition] () -> PetCornerSettings? in
      var current = settings()
      if let movedPosition {
        current?.position = movedPosition
      }
      return current
    }
    for event in events {
      state.apply(event, settings: read)
    }
    let next = state.display
    let placementChanged = needsPlacement || state.position != appliedPosition
    needsPlacement = false
    guard next != applied || placementChanged else { return }
    applied = next
    appliedPosition = state.position
    guard let next else {
      panel.orderOut(nil)
      // 隠している間はペットを外し、動きを止める
      hostingView?.rootView = PetCornerView(display: nil)
      onFrameChanged?()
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
    panel.present(size: next.size.footprint, position: state.position)
    onFrameChanged?()
  }
}
