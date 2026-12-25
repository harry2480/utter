import AppKit
import SwiftUI
import UtterCore

/// パネルに載せる HUD。ペットを出すときは HUD の左に置く（#320）。
///
/// 上中央・下中央に置くときは、ペットの列（`HUDPet.columnWidth`）と同じ幅の余白を HUD の右にも取り、HUD がパネルの中央に来るようにする。
/// 右下の隅に置くときは右の余白を取らず、HUD の右端をパネルの右端（影の余白の内側）にそろえる（`HUDPet.trailingWidth(placement:)`）。
/// どちらもペットの有無でカプセルの位置（中央、右下の隅なら画面の右端からの間隔）はずれない。ペットの動きは列の中で収まるため、
/// 動いてもパネルの大きさ（`fittingSize`）は変わらない。ペットは装飾で、VoiceOver では読まない（`PetView`）。
/// ペットを出す間はウィンドウの影の代わりに HUD に影を付け、その余白（`HUDPet.shadowInset`）を四辺に取る。
///
/// 隠している間（`isShown` が `false`）は何も置かない。ペットの動き（TimelineView）を止め、次に表示するときに動きを起点から始めるため。
struct HUDContainerView: View {
  let presentation: HUDPresentation
  let appearance: HUDAppearance
  var isShown = true
  /// キャンセルのボタンの枠が決まった・変わったときに呼ぶ
  var onCancelFrameChange: (CGRect) -> Void = { _ in }

  var body: some View {
    if !isShown {
      Color.clear.frame(width: 1, height: 1)
    } else if let pet = appearance.pet {
      // 上に置くときは HUD が下へ伸びるため、ペットは上端にそろえる（伸びてもペットが動かない）
      let alignment: VerticalAlignment = appearance.placement == .top ? .top : .bottom
      HStack(alignment: alignment, spacing: 0) {
        PetView(
          kind: pet.kind, mood: PetMood(presentation), size: pet.side, custom: pet.custom,
          look: pet.look
        )
        .frame(
          width: pet.columnWidth - HUDPet.spacing, height: pet.columnHeight, alignment: .bottom
        )
        .padding(.trailing, HUDPet.spacing)
        HUDView(
          presentation: presentation, size: appearance.size,
          onCancelFrameChange: onCancelFrameChange
        )
        .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
        let trailing = pet.trailingWidth(placement: appearance.placement)
        if trailing > 0 {
          Color.clear
            .frame(width: trailing, height: 1)
            .accessibilityHidden(true)
        }
      }
      .padding(HUDPet.shadowInset)
    } else {
      HUDView(
        presentation: presentation, size: appearance.size,
        onCancelFrameChange: onCancelFrameChange)
    }
  }
}

extension HUDContainerView {
  /// パネルに載せる入れ物を作る。`HUDPanel` はこの `fittingSize` でパネルの大きさと位置を決める。
  ///
  /// `sizingOptions` は中身の大きさ（`intrinsicContentSize`）だけにする。空にすると `fittingSize` が 0×0 になり
  /// （macOS 27.2.1 で確認）、パネルが更新のたびにずれて画面の外へ出る。ウィンドウの最小・最大の大きさは書き換えさせない
  /// （`.minSize` / `.maxSize` を入れない）
  @MainActor
  static func makeHostingView(rootView: HUDContainerView) -> NSHostingView<HUDContainerView> {
    let hostingView = NSHostingView(rootView: rootView)
    hostingView.sizingOptions = [.intrinsicContentSize]
    return hostingView
  }
}
