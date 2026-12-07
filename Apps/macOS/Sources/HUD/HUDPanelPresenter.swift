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
/// HUD の見た目（コンパクト・詳細, #311）・録音中の場所と大きさ（REC-03）と HUD の左のペット（#320）は、隠していた HUD を表示し始めるとき（`HUDDisplayQueue.Step.show` の `startsDisplay`）だけ
/// 設定から読み、表示している間は変えない（録音の途中で設定を変えても形やペットが入れ替わらない。チャンクごとの更新で設定を読み直さない）。
/// 前のセッションの入力完了・通知を残している間に次の録音を始めたときは、HUD を隠さずに続けるため、次に隠すまで前の見た目のまま。
@MainActor
final class HUDPanelPresenter: HUDPresenting {
  private let panel = HUDPanel()
  private var hostingView: NSHostingView<HUDContainerView>?
  private var queue = HUDDisplayQueue()
  private let appearance: @MainActor () -> HUDAppearance
  private let cornerPetFrame: @MainActor () -> CGRect?
  private var currentAppearance = HUDAppearance()

  /// - Parameters:
  ///   - appearance: 設定の HUD の見た目とペット。表示を始めるときに読む
  ///   - cornerPetFrame: 画面の隅に今出ているペットの枠（`PetCornerPresenter.visibleFrame`）。出ていなければ `nil`。
  ///     表示の更新のたびに読み、表示中にペットを動かしても避ける
  init(
    appearance: @escaping @MainActor () -> HUDAppearance = { HUDAppearance() },
    cornerPetFrame: @escaping @MainActor () -> CGRect? = { nil }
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
        panel.orderOut(nil)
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
    let view = HUDContainerView(presentation: presentation, appearance: shown)
    if let hostingView {
      hostingView.rootView = view
    } else {
      // 大きさは HUDPanel が fittingSize で決める（入れ物の設定は `HUDContainerView.makeHostingView`）
      let hostingView = HUDContainerView.makeHostingView(rootView: view)
      panel.contentView = hostingView
      self.hostingView = hostingView
    }
    // 画面の隅のペット（#321）と重ならないよう、右下の隅の HUD はその上へずらす。ペットが出ていればその枠（動かした後の位置）、
    // まだ出ていなければ（録音中だけ出す設定で、HUD より後に出るとき）設定から求めた枠で避ける
    let cornerPet =
      cornerPetFrame()
      ?? currentAppearance.cornerPet.map {
        PetCornerPlacement.frame(
          size: $0.size.footprint, position: $0.position,
          screens: NSScreen.screens.map(\.visibleFrame))
      }
    panel.present(
      placement: shown.placement,
      inset: currentAppearance.pet == nil ? 0 : HUDPet.shadowInset, cornerPet: cornerPet)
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
}
