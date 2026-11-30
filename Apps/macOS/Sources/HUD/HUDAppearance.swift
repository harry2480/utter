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
  /// ペットを出す間は、動くペットにウィンドウの影が追いつかないため（影は中身の形から作り、大きさが変わるときだけ作り直す）、
  /// ウィンドウの影をやめて HUD に SwiftUI の影を付ける。その影を描く余白を、パネルの四辺に取る。
  /// 下の余白の分だけパネルを下げ、カプセルの位置はペットがないときと同じにする（`HUDPanel.present(bottomInset:)`）
  static let shadowInset: Double = 12

  /// ペットの一辺（pt）
  var side: Double { size.points }

  /// HUD の左に取るペットの列の幅。動きではみ出す分（`PetMotion.maximumOverflow`）と HUD との間を含む。
  /// カプセルを画面の下中央からずらさないよう、HUD の右にも同じ幅の余白を取る。
  /// ウィンドウの位置と大きさに端数が出ないよう、偶数の整数にそろえる（端数があると、表示中の更新のたびに
  /// 丸められた枠と計算した枠が食い違い、`setFrame` を呼び続けるおそれがある）
  var columnWidth: Double {
    Self.evenCeiling(side * (1 + 2 * PetMotion.maximumOverflow.horizontal)) + Self.spacing
  }

  /// ペットの列の高さ。跳ねて上へはみ出す分を含む
  var columnHeight: Double {
    (side * (1 + PetMotion.maximumOverflow.top)).rounded(.up)
  }

  /// HUD の大きさ `hud` に、ペットの列・反対側の余白・影の余白を足したパネルの大きさ。HUD とペットは下端をそろえる
  func panelSize(hud: CGSize) -> CGSize {
    CGSize(
      width: hud.width + 2 * columnWidth + 2 * Self.shadowInset,
      height: max(hud.height, columnHeight) + 2 * Self.shadowInset)
  }

  private static func evenCeiling(_ value: Double) -> Double {
    (value / 2).rounded(.up) * 2
  }
}
