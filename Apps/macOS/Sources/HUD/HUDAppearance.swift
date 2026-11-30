import CoreGraphics
import UtterCore
import UtterPersistence

/// 表示を始めるときに設定から読む HUD の見た目（#311, #320）。表示している間は変えない
struct HUDAppearance: Equatable {
  /// コンパクト・詳細
  var style: HUDStyle = .compact
  /// HUD の左に出すペット。出さないときは `nil`
  var pet: HUDPet?

  init(style: HUDStyle = .compact, pet: HUDPet? = nil) {
    self.style = style
    self.pet = pet
  }

  /// 設定から決める。ペットは有効で、置く場所が「HUD の横」のときだけ出す（画面の隅は #321）
  init(settings: AppSettings) {
    style = settings.hudStyle
    if settings.petEnabled, settings.petPlacement == .besideHUD {
      pet = HUDPet(kind: PetKind(id: settings.petID), size: settings.petSize)
    }
  }
}

/// HUD の左に出すペット（PET-01, PET-03, #320）
struct HUDPet: Equatable {
  let kind: PetKind
  let size: PetSize

  /// HUD とペットの間（ペットの動きの余白とは別）
  static let spacing: Double = 8

  /// ペットの一辺（pt）
  var side: Double { size.points }

  /// HUD の左に取るペットの列の幅。動きではみ出す分（`PetMotion.maximumOverflow`）と HUD との間を含む。
  /// カプセルを画面の下中央からずらさないよう、HUD の右にも同じ幅の余白を取る
  var columnWidth: Double {
    side * (1 + 2 * PetMotion.maximumOverflow.horizontal) + Self.spacing
  }

  /// ペットの列の高さ。跳ねて上へはみ出す分を含む
  var columnHeight: Double {
    side * (1 + PetMotion.maximumOverflow.top)
  }

  /// HUD の大きさ `hud` に、ペットの列と反対側の余白を足したパネルの大きさ。HUD とペットは下端をそろえる
  func panelSize(hud: CGSize) -> CGSize {
    CGSize(width: hud.width + 2 * columnWidth, height: max(hud.height, columnHeight))
  }
}
