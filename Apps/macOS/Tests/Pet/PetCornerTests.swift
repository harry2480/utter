import CoreGraphics
import Testing
import UtterCore
import UtterPersistence

/// 画面の隅のペット（PET-01, PET-03, #321）
struct PetCornerTests {
  @Test("ペットが無効なとき・置く場所が HUD の横のときは出さない")
  func hiddenUnlessCornerPlacement() {
    #expect(PetCornerSettings(settings: AppSettings()) == nil)
    #expect(PetCornerSettings(settings: AppSettings(petPlacement: .screenCorner)) == nil)
    #expect(PetCornerSettings(settings: AppSettings(petEnabled: true)) == nil)
    let corner = PetCornerSettings(
      settings: AppSettings(
        petEnabled: true, petID: "chick", petSize: .small, petPlacement: .screenCorner,
        petOnlyWhileActive: true))
    #expect(corner == PetCornerSettings(kind: .chick, size: .small, onlyWhileActive: true))
  }

  @Test("録音中と処理中だけ出す設定なら、待機中だけ隠す", arguments: PetMood.allCases)
  func onlyWhileActive(mood: PetMood) {
    let settings = PetCornerSettings(kind: .cat, size: .medium, onlyWhileActive: true)
    #expect(settings.isVisible(mood: mood) == (mood != .idle))
  }

  @Test("いつも出す設定（既定）なら、待機中も出す", arguments: PetMood.allCases)
  func alwaysVisible(mood: PetMood) {
    let settings = PetCornerSettings(kind: .cat, size: .medium, onlyWhileActive: false)
    #expect(settings.isVisible(mood: mood))
  }

  @Test("画面の右下に、端から間隔を空けて置く")
  func cornerFrame() {
    let visible = CGRect(x: 0, y: 80, width: 1440, height: 800)
    let size = PetSize.medium.footprint
    let frame = PetCornerPlacement.frame(size: size, in: visible)
    #expect(Double(frame.maxX) == Double(visible.maxX) - PetCornerPlacement.margin)
    #expect(Double(frame.minY) == Double(visible.minY) + PetCornerPlacement.margin)
    #expect(frame.size == size)
    #expect(visible.contains(frame))
  }

  @Test("2台目の画面（原点がずれた画面）でも、その画面の右下に置く")
  func cornerFrameOnOffsetScreen() {
    let visible = CGRect(x: -1920, y: -200, width: 1920, height: 1080)
    let frame = PetCornerPlacement.frame(size: PetSize.large.footprint, in: visible)
    #expect(visible.contains(frame))
    #expect(Double(frame.maxX) == Double(visible.maxX) - PetCornerPlacement.margin)
  }

  @Test("ペットが占める大きさは動きのはみ出しを含み、幅は偶数・高さは整数", arguments: PetSize.allCases)
  func footprint(size: PetSize) {
    let footprint = size.footprint
    let overflow = PetMotion.maximumOverflow
    #expect(Double(footprint.width) >= size.points * (1 + 2 * overflow.horizontal))
    #expect(Double(footprint.height) >= size.points * (1 + overflow.top))
    #expect(Int(footprint.width).isMultiple(of: 2))
    #expect(footprint.width == footprint.width.rounded())
    #expect(footprint.height == footprint.height.rounded())
  }
}
