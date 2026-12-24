import AppKit
import SwiftUI
import UtterCore

/// `HUDPanel` に `HUDView` を載せて表示する（REC-03）。
///
/// パネルはキーウィンドウにならず VoiceOver のフォーカスも移らないため、失敗と通知は読み上げで知らせる。
/// 読み上げる文言は `HUDPresentation.announcement(after:)` だけで、本文（Realtime Preview の認識テキスト）を含まない。
/// 段階が変わるだけ・認識テキストが変わるだけでは同じ通知を読み直さない。
///
/// 表示・非表示の依頼はその場では画面に反映せず、`HUDDisplayQueue` に溜めてメインスレッドの次の処理でまとめて反映する。
/// Esc のイベントタップのコールバック（キャンセル）の中で、ウィンドウの操作をしないため（REC-01）。
/// Realtime Preview の認識テキストが短い間隔で届いても、最後の内容だけを描画する（AC-03）。
///
/// HUD の録音中の場所と大きさ（REC-03）と HUD の左のペット（#320）は、隠していた HUD を表示し始めるとき（`HUDDisplayQueue.Step.show` の `startsDisplay`）だけ
/// 設定から読み、表示している間は変えない（録音の途中で設定を変えても形やペットが入れ替わらない。チャンクごとの更新で設定を読み直さない）。
/// 前のセッションの入力完了・通知を残している間に次の録音を始めたときは、HUD を隠さずに続けるため、次に隠すまで前の見た目のまま。
@MainActor
final class HUDPanelPresenter: HUDPresenting {
  private let panel = HUDPanel()
  private var hostingView: NSHostingView<HUDContainerView>?
  private var queue = HUDDisplayQueue()
  private let appearance: @MainActor () -> HUDAppearance
  private let cornerPetFrame: @MainActor (PetCornerSettings?) -> CGRect?
  private var currentAppearance = HUDAppearance()
  /// 処理中の「キャンセル（入れません）」を押したときに呼ぶ
  var onCancel: @MainActor () -> Void = {}
  private lazy var cancelPanel = HUDCancelPanel { [weak self] in self?.onCancel() }
  /// 表示中のキャンセルのボタンの枠（パネルの中身の座標）。ボタンを出していなければ `nil`
  private var cancelButtonFrame: CGRect?
  /// 今置いている場所。隠している間は `nil`
  private var shownPlacement: HUDPlacement?

  /// - Parameters:
  ///   - appearance: 設定の HUD の見た目とペット。表示を始めるときに読む
  ///   - cornerPetFrame: 右下の隅の HUD が避けるペットの枠（`PetCornerPresenter.avoidanceFrame(for:)`）。引数は表示を始めるときに
  ///     読んだ画面の隅のペットの設定。表示の更新のたびに読み、表示中にペットを動かしても避ける
  init(
    appearance: @escaping @MainActor () -> HUDAppearance = { HUDAppearance() },
    cornerPetFrame: @escaping @MainActor (PetCornerSettings?) -> CGRect? = { settings in
      settings.map {
        PetCornerPlacement.frame(
          size: $0.size.footprint, position: $0.position,
          screens: NSScreen.screens.map(\.visibleFrame))
      }
    }
  ) {
    self.appearance = appearance
    self.cornerPetFrame = cornerPetFrame
  }

  func show(_ presentation: HUDPresentation) {
    schedule { $0.requestShow(presentation) }
  }

  func hide() {
    schedule { $0.requestHide() }
  }

  private func schedule(_ request: (inout HUDDisplayQueue) -> Void) {
    let isScheduled = queue.hasPending
    request(&queue)
    guard !isScheduled else { return }
    Task { @MainActor [weak self] in
      self?.flush()
    }
  }

  private func flush() {
    for step in queue.flush() {
      switch step {
      case .hide:
        cancelButtonFrame = nil
        placeCancelPanel()
        panel.orderOut(nil)
        shownPlacement = nil
        // 隠している間はペットを置かない（動きを止め、次の表示で起点から始める, #320）
        if let hostingView {
          let current = hostingView.rootView
          hostingView.rootView = HUDContainerView(
            presentation: current.presentation, appearance: current.appearance, isShown: false)
        }
      case .show(let presentation, let announcement, let startsDisplay):
        if startsDisplay {
          currentAppearance = appearance()
          // 動くペットにはウィンドウの影が追いつかないため、ペットを出す間は HUD 側の影にする（HUDContainerView）
          panel.hasShadow = currentAppearance.pet == nil
        }
        present(presentation, announcement: announcement)
      }
    }
  }

  private func present(_ presentation: HUDPresentation, announcement: String?) {
    // 挿入中・入力完了・失敗・通知は設定によらず上に出す（入れる文字と重ねない）。ペットのそろえ方も置く場所に合わせる
    var shown = currentAppearance
    shown.placement = currentAppearance.placement.placement(for: presentation)
    let view = HUDContainerView(
      presentation: presentation, appearance: shown,
      onCancelFrameChange: { [weak self] in self?.cancelButtonFrameDidChange($0) })
    if !presentation.canCancel { cancelButtonFrame = nil }
    if let hostingView {
      hostingView.rootView = view
    } else {
      // 大きさは HUDPanel が fittingSize で決める（入れ物の設定は `HUDContainerView.makeHostingView`）
      let hostingView = HUDContainerView.makeHostingView(rootView: view)
      panel.contentView = hostingView
      self.hostingView = hostingView
    }
    shownPlacement = shown.placement
    place(shown.placement)
    if let announcement {
      NSAccessibility.post(
        element: NSApplication.shared,
        notification: .announcementRequested,
        userInfo: [
          .announcement: announcement,
          .priority: NSAccessibilityPriorityLevel.medium.rawValue,
        ])
    }
  }

  /// 画面の隅のペットの枠が変わった（`PetCornerPresenter.onFrameChanged`）。表示中なら、内容を変えずに置き直す。
  /// 認識中・整形中は表示の更新が来ないため、ペットを動かしたその場で避ける。設定は読み直さず、読み上げもしない。隠している HUD は出さない
  func cornerPetFrameDidChange() {
    guard panel.isVisible, let shownPlacement else { return }
    place(shownPlacement)
  }

  /// 画面の隅のペット（#321）と重ならないよう、右下の隅の HUD はその上へずらす
  private func place(_ placement: HUDPlacement) {
    panel.present(
      placement: placement,
      inset: currentAppearance.pet == nil ? 0 : HUDPet.shadowInset,
      cornerPet: cornerPetFrame(currentAppearance.cornerPet))
    placeCancelPanel()
  }

  /// ボタンの枠はレイアウトの中で届くため、ウィンドウの操作は次の処理に回す。その間にボタンを消していたら使わない
  private func cancelButtonFrameDidChange(_ frame: CGRect) {
    Task { @MainActor [weak self] in
      guard let self, panel.isVisible, hostingView?.rootView.presentation.canCancel == true else {
        return
      }
      cancelButtonFrame = frame
      placeCancelPanel()
    }
  }

  /// クリックを受けるパネルを、HUD のキャンセルのボタンに重ねる。ボタンを出していなければ隠す
  private func placeCancelPanel() {
    guard let cancelButtonFrame else {
      guard cancelPanel.parent != nil else { return }
      panel.removeChildWindow(cancelPanel)
      cancelPanel.orderOut(nil)
      return
    }
    cancelPanel.setFrame(
      HUDCancelButtonFrame.onScreen(cancelButtonFrame, panel: panel.frame), display: true)
    if cancelPanel.parent == nil {
      panel.addChildWindow(cancelPanel, ordered: .above)
    }
  }
}
