import CoreGraphics
import UtterCore
import UtterPersistence

/// 画面の隅に出すペットの設定（PET-01, PET-03, #321）
struct PetCornerSettings: Equatable {
  let kind: PetKind
  let size: PetSize
  /// 録音から入力完了・失敗の表示までの間だけ出すか
  let onlyWhileActive: Bool

  /// 設定から決める。ペットが有効で、置く場所が「画面の隅」のときだけ値を持つ（HUD の横は #320）
  init?(settings: AppSettings) {
    guard settings.petEnabled, settings.petPlacement == .screenCorner else { return nil }
    self.init(
      kind: PetKind(id: settings.petID), size: settings.petSize,
      onlyWhileActive: settings.petOnlyWhileActive)
  }

  init(kind: PetKind, size: PetSize, onlyWhileActive: Bool) {
    self.kind = kind
    self.size = size
    self.onlyWhileActive = onlyWhileActive
  }

  /// `mood` のときに出すか。録音中と処理中だけ出す設定なら、待機中は出さない
  func isVisible(mood: PetMood) -> Bool {
    !onlyWhileActive || mood.isActive
  }
}

/// 画面の隅のどこに置くか（#321）。位置は右下に固定する（動かせるようにするのは #331）
enum PetCornerPlacement {
  /// 画面の端（Dock とメニューバーを除いた範囲）からの間隔
  static let margin: Double = 20

  /// `visibleFrame` の右下に、`size` のパネルを置く枠
  static func frame(size: CGSize, in visibleFrame: CGRect) -> CGRect {
    CGRect(
      x: visibleFrame.maxX - margin - size.width,
      y: visibleFrame.minY + margin,
      width: size.width,
      height: size.height)
  }
}
