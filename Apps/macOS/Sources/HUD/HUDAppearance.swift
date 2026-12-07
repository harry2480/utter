import CoreGraphics
import UtterCore
import UtterPersistence

/// 表示を始めるときに設定から読む HUD の見た目・場所・大きさ（REC-03, #311, #320）。表示している間は変えない
struct HUDAppearance: Equatable {
  /// コンパクト・詳細
  var style: HUDStyle = .compact
  /// 録音中・処理中に画面のどこに出すか（セッションを終えた後の表示は `HUDPlacement.placement(for:)` で上）
  var placement: HUDPlacement = .bottom
  /// コンパクトの幅
  var size: HUDSize = .small
  /// HUD の左に出すペット。出さないときは `nil`
  var pet: HUDPet?

  init(
    style: HUDStyle = .compact, placement: HUDPlacement = .bottom, size: HUDSize = .small,
    pet: HUDPet? = nil
  ) {
    self.style = style
    self.placement = placement
    self.size = size
    self.pet = pet
  }

  /// 設定から決める。ペットは有効で、置く場所が「HUD の横」のときだけ出す（画面の隅は #321）
  init(settings: AppSettings) {
    style = settings.hudStyle
    placement = settings.hudPlacement
    size = settings.hudSize
    if settings.petEnabled, settings.petPlacement == .besideHUD {
      pet = HUDPet(
        kind: PetKind(id: settings.petID), size: settings.petSize,
        custom: CustomPetID(rawValue: settings.petID))
    }
  }
}

/// HUD の左に出すペット（PET-01, PET-03, #320）
struct HUDPet: Equatable {
  /// 組み込みのペット。自作のペットの画像が読めないときもこれで描く
  let kind: PetKind
  let size: PetSize
  /// 自作のペット（#333）。組み込みのペットなら nil
  let custom: CustomPetID?

  init(kind: PetKind, size: PetSize, custom: CustomPetID? = nil) {
    self.kind = kind
    self.size = size
    self.custom = custom
  }

  /// HUD とペットの間（ペットの動きの余白とは別）
  static let spacing: Double = 8
  /// ペットを出す間は、動くペットにウィンドウの影が追いつかないため（影は中身の形から作り、大きさが変わるときだけ作り直す）、
  /// ウィンドウの影をやめて HUD に SwiftUI の影を付ける。その影を描く余白を、パネルの四辺に取る。
  /// 余白の分だけパネルを外へずらし、カプセルの位置はペットがないときと同じにする（`HUDPanel.present(placement:inset:)`）
  static let shadowInset: Double = 12

  /// ペットの一辺（pt）
  var side: Double { size.points }

  /// HUD の左に取るペットの列の幅。動きではみ出す分を含むペットの大きさ（`PetSize.footprint`）と HUD との間。
  /// カプセルを画面の下中央からずらさないよう、HUD の右にも同じ幅の余白を取る
  var columnWidth: Double {
    size.footprint.width + Self.spacing
  }

  /// ペットの列の高さ。跳ねて上へはみ出す分を含む
  var columnHeight: Double {
    size.footprint.height
  }

  /// HUD の大きさ `hud` に、ペットの列・反対側の余白・影の余白を足したパネルの大きさ。
  /// HUD とペットは、HUD が伸びる側の反対の端をそろえる（下に置くときは下端、上に置くときは上端）
  func panelSize(hud: CGSize) -> CGSize {
    CGSize(
      width: hud.width + 2 * columnWidth + 2 * Self.shadowInset,
      height: max(hud.height, columnHeight) + 2 * Self.shadowInset)
  }
}
