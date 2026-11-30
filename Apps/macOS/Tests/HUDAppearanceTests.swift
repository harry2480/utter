import CoreGraphics
import Testing
import UtterCore
import UtterPersistence

/// 表示を始めるときに読む HUD の見た目と、HUD の左のペット（#311, #320）
struct HUDAppearanceTests {
  @Test("ペットが無効なときは今の HUD と同じ（ペットを出さない）")
  func petDisabled() {
    let appearance = HUDAppearance(settings: AppSettings(hudStyle: .detailed))
    #expect(appearance.style == .detailed)
    #expect(appearance.pet == nil)
  }

  @Test("ペットが有効で、置く場所が HUD の横（既定）のときだけ HUD の左に出す")
  func petBesideHUD() {
    let enabled = HUDAppearance(
      settings: AppSettings(petEnabled: true, petID: "dog", petSize: .large))
    #expect(enabled.pet == HUDPet(kind: .dog, size: .large))
    #expect(enabled.style == .compact)

    // 画面の隅に置くときは HUD の横には出さない（#321）
    let corner = HUDAppearance(
      settings: AppSettings(petEnabled: true, petPlacement: .screenCorner))
    #expect(corner.pet == nil)
  }

  @Test("知らないペットの識別子はねこで出す")
  func unknownPetID() {
    let appearance = HUDAppearance(settings: AppSettings(petEnabled: true, petID: "custom-1"))
    #expect(appearance.pet?.kind == .cat)
  }

  @Test(
    "パネルは HUD の左右に同じ幅を足すため、HUD がパネルの中央に来る（カプセルが下中央からずれない）",
    arguments: PetSize.allCases)
  func panelKeepsHUDCentered(size: PetSize) {
    let pet = HUDPet(kind: .cat, size: size)
    let hud = CGSize(width: 300, height: 44)
    let panel = pet.panelSize(hud: hud)
    // HUD の中心（左のペットの列の幅 + HUD の幅の半分）がパネルの中心と一致する
    #expect(abs(pet.columnWidth + hud.width / 2 - panel.width / 2) < 1e-9)
    #expect(abs(panel.width - (hud.width + 2 * pet.columnWidth)) < 1e-9)
  }

  @Test("ペットの列は動きのはみ出しと HUD との間を含み、パネルの高さはペットと HUD の高い方")
  func petColumnIncludesOverflow() {
    let pet = HUDPet(kind: .cat, size: .medium)
    let overflow = PetMotion.maximumOverflow
    #expect(pet.columnWidth == pet.side * (1 + 2 * overflow.horizontal) + HUDPet.spacing)
    #expect(pet.columnHeight == pet.side * (1 + overflow.top))
    // 低いカプセルではペットの列の高さ、高いカードでは HUD の高さ
    #expect(
      abs(pet.panelSize(hud: CGSize(width: 300, height: 40)).height - pet.columnHeight) < 1e-9)
    #expect(pet.panelSize(hud: CGSize(width: 300, height: 200)).height == 200)
  }

  @Test("大きいペットほど列が広い")
  func columnGrowsWithSize() {
    let widths = PetSize.allCases.map { HUDPet(kind: .cat, size: $0).columnWidth }
    #expect(widths == widths.sorted())
    #expect(Set(widths).count == widths.count)
  }
}
