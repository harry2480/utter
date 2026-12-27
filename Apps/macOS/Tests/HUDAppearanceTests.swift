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
}
