import CoreGraphics
import Testing
import UtterCore
import UtterPersistence

/// 表示を始めるときに読む HUD の場所・大きさと、HUD の左のペット（#320）
struct HUDAppearanceTests {
  @Test("REC-03: 場所と大きさを設定から読む。既定は上・小さめ")
  func placementAndSize() {
    let defaults = HUDAppearance(settings: AppSettings())
    #expect(defaults.placement == .top)
    #expect(defaults.size == .small)
    let chosen = HUDAppearance(settings: AppSettings(hudPlacement: .bottom, hudSize: .standard))
    #expect(chosen.placement == .bottom)
    #expect(chosen.size == .standard)
  }

  @Test("ペットが無効なときは今の HUD と同じ（ペットを出さない）")
  func petDisabled() {
    let appearance = HUDAppearance(settings: AppSettings())
    #expect(appearance.pet == nil)
  }

  @Test("ペットが有効で、置く場所が HUD の横（既定）のときだけ HUD の左に出す")
  func petBesideHUD() {
    let enabled = HUDAppearance(
      settings: AppSettings(petEnabled: true, petID: "dog", petSize: .large))
    #expect(enabled.pet == HUDPet(kind: .dog, size: .large))

    // 画面の隅に置くときは HUD の横には出さない（#321）
    let corner = HUDAppearance(
      settings: AppSettings(petEnabled: true, petPlacement: .screenCorner))
    #expect(corner.pet == nil)
  }

  @Test("画面の隅のペットは、右下の隅の HUD が避けるために読む。HUD の横・無効のときは持たない")
  func cornerPet() {
    let corner = HUDAppearance(
      settings: AppSettings(petEnabled: true, petSize: .large, petPlacement: .screenCorner))
    #expect(corner.cornerPet?.size == .large)
    #expect(HUDAppearance(settings: AppSettings(petEnabled: true)).cornerPet == nil)
    #expect(
      HUDAppearance(settings: AppSettings(petEnabled: false, petPlacement: .screenCorner))
        .cornerPet == nil)
  }

  @Test("PET-06: 選んでいるペットの姿を、HUD の横と画面の隅のどちらにも渡す")
  func petLook() {
    let look = PetLook(stage: .mature)
    let beside = HUDAppearance(settings: AppSettings(petEnabled: true), look: look)
    #expect(beside.pet?.look == look)
    let settings = AppSettings(petEnabled: true, petPlacement: .screenCorner)
    #expect(HUDAppearance(settings: settings, look: look).cornerPet?.look == look)

    var corner = PetCornerState()
    corner.apply(.reload) { PetCornerSettings(settings: settings, look: look) }
    #expect(corner.display?.look == look)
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
    // HUD の中心（影の余白 + 左のペットの列の幅 + HUD の幅の半分）がパネルの中心と一致する
    #expect(HUDPet.shadowInset + pet.columnWidth + Double(hud.width) / 2 == Double(panel.width) / 2)
    #expect(pet.panelSize(hud: hud, placement: .top) == panel)
  }

  @Test("右下の隅では HUD の右に余白を取らず、HUD の右端がパネルの右端（影の余白の内側）に来る", arguments: PetSize.allCases)
  func panelAlignsHUDTrailing(size: PetSize) {
    let pet = HUDPet(kind: .cat, size: size)
    let hud = CGSize(width: 300, height: 44)
    let panel = pet.panelSize(hud: hud, placement: .bottomTrailing)
    #expect(pet.trailingWidth(placement: .bottomTrailing) == 0)
    #expect(
      HUDPet.shadowInset + pet.columnWidth + Double(hud.width) + HUDPet.shadowInset
        == Double(panel.width))
  }

  @Test("ペットの列は動きのはみ出しと HUD との間を含み、端数のない幅・高さにそろえる", arguments: PetSize.allCases)
  func petColumnIncludesOverflow(size: PetSize) {
    let pet = HUDPet(kind: .cat, size: size)
    let overflow = PetMotion.maximumOverflow
    #expect(pet.columnWidth >= pet.side * (1 + 2 * overflow.horizontal) + HUDPet.spacing)
    #expect(pet.columnHeight >= pet.side * (1 + overflow.top))
    // 整数で、ペットの列の幅（間を除く）は偶数
    #expect(pet.columnWidth == pet.columnWidth.rounded())
    #expect(pet.columnHeight == pet.columnHeight.rounded())
    #expect(Int(pet.columnWidth - HUDPet.spacing).isMultiple(of: 2))
  }

  @Test("パネルの高さはペットと HUD の高い方に影の余白を足したもの")
  func panelHeight() {
    let pet = HUDPet(kind: .cat, size: .medium)
    let inset = 2 * HUDPet.shadowInset
    #expect(
      Double(pet.panelSize(hud: CGSize(width: 300, height: 40)).height) == pet.columnHeight + inset)
    #expect(Double(pet.panelSize(hud: CGSize(width: 300, height: 200)).height) == 200 + inset)
  }

  @Test("大きいペットほど列が広い")
  func columnGrowsWithSize() {
    let widths = PetSize.allCases.map { HUDPet(kind: .cat, size: $0).columnWidth }
    #expect(widths == widths.sorted())
    #expect(Set(widths).count == widths.count)
  }
}
