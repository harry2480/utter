import CoreGraphics
import UtterCore
import UtterPersistence

/// 表示を始めるときに設定から読む HUD の見た目・場所・大きさ（REC-03, #320）。表示している間は変えない
struct HUDAppearance: Equatable {
  /// 録音中・認識中・整形中に画面のどこに出すか（挿入中から後の表示は `HUDPlacement.placement(for:)` で上）
  var placement: HUDPlacement = .top
  /// カプセル・カードの幅
  var size: HUDSize = .small
  /// HUD の左に出すペット。出さないときは `nil`
  var pet: HUDPet?
  /// 画面の隅に出すペット（#321）。右下の隅の HUD を、このペットと重ならないよう上へずらすために読む。出さないときは `nil`
  var cornerPet: PetCornerSettings?

  init(
    placement: HUDPlacement = .top, size: HUDSize = .small,
    pet: HUDPet? = nil, cornerPet: PetCornerSettings? = nil
  ) {
    self.placement = placement
    self.size = size
    self.pet = pet
    self.cornerPet = cornerPet
  }

  /// 設定から決める。ペットは有効で、置く場所が「HUD の横」のときだけ出す（画面の隅は #321）
  /// - Parameter look: 選んでいるペットの、段階ごとの見た目（PET-06）
  init(settings: AppSettings, look: PetLook? = nil) {
    placement = settings.hudPlacement
    size = settings.hudSize
    if settings.petEnabled, settings.petPlacement == .besideHUD {
      pet = HUDPet(
        kind: PetKind(id: settings.petID), size: settings.petSize,
        custom: CustomPetID(rawValue: settings.petID), look: look)
    }
    cornerPet = PetCornerSettings(settings: settings, look: look)
  }
}

/// HUD の左に出すペット（PET-01, PET-03, #320）
struct HUDPet: Equatable {
  /// 組み込みのペット。自作のペットの画像が読めないときもこれで描く
  let kind: PetKind
  let size: PetSize
  /// 自作のペット（#333）。組み込みのペットなら nil
  let custom: CustomPetID?
  /// 段階ごとの見た目（PET-06）
  let look: PetLook?

  init(kind: PetKind, size: PetSize, custom: CustomPetID? = nil, look: PetLook? = nil) {
    self.kind = kind
    self.size = size
    self.custom = custom
    self.look = look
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
  /// カプセルを画面の中央からずらさないよう、中央に置くときは HUD の右にも同じ幅の余白を取る（`trailingWidth(placement:)`）
  var columnWidth: Double {
    size.footprint.width + Self.spacing
  }

  /// HUD の右に取る余白の幅。上中央・下中央は左の列と同じ幅を取って HUD をパネルの中央に置き、
  /// 右下の隅は取らない（取るとカプセルの右端が画面の右端からその幅だけ離れる）
  func trailingWidth(placement: HUDPlacement) -> Double {
    placement == .bottomTrailing ? 0 : columnWidth
  }

  /// ペットの列の高さ。跳ねて上へはみ出す分を含む
  var columnHeight: Double {
    size.footprint.height
  }

  /// HUD の大きさ `hud` に、ペットの列・反対側の余白（`trailingWidth(placement:)`）・影の余白を足したパネルの大きさ。
  /// HUD とペットは、HUD が伸びる側の反対の端をそろえる（下に置くときは下端、上に置くときは上端）
  func panelSize(hud: CGSize, placement: HUDPlacement = .bottom) -> CGSize {
    CGSize(
      width: hud.width + columnWidth + trailingWidth(placement: placement) + 2 * Self.shadowInset,
      height: max(hud.height, columnHeight) + 2 * Self.shadowInset)
  }
}
