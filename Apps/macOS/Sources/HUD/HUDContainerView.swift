import SwiftUI
import UtterCore

/// パネルに載せる HUD。ペットを出すときは HUD の左に置く（#320）。
///
/// ペットの列（`HUDPet.columnWidth`）と同じ幅の余白を HUD の右にも取り、HUD がパネルの中央に来るようにする。
/// パネルは画面の下部中央に置くため、ペットの有無でカプセルの位置はずれない。ペットの動きは列の中で収まるため、
/// 動いてもパネルの大きさ（`fittingSize`）は変わらない。ペットは装飾で、VoiceOver では読まない（`PetView`）。
struct HUDContainerView: View {
  let presentation: HUDPresentation
  let appearance: HUDAppearance

  var body: some View {
    if let pet = appearance.pet {
      HStack(alignment: .bottom, spacing: 0) {
        PetView(kind: pet.kind, mood: PetMood(presentation), size: pet.side)
          .frame(width: pet.columnWidth, height: pet.columnHeight, alignment: .bottom)
        HUDView(presentation: presentation, style: appearance.style)
        Color.clear
          .frame(width: pet.columnWidth, height: 1)
          .accessibilityHidden(true)
      }
    } else {
      HUDView(presentation: presentation, style: appearance.style)
    }
  }
}
