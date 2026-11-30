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

  // MARK: - 表示の移り変わり（PetCornerState）

  private static let always = PetCornerSettings(kind: .cat, size: .medium, onlyWhileActive: false)
  private static let activeOnly = PetCornerSettings(kind: .dog, size: .small, onlyWhileActive: true)

  @Test("起動時に読み直すと、いつも出す設定なら待機の表情で出し、録音中と処理中だけなら出さない")
  func reloadAtLaunch() {
    var state = PetCornerState()
    state.apply(.reload) { Self.always }
    #expect(state.display == PetCornerDisplay(kind: .cat, size: .medium, mood: .idle))

    var activeOnly = PetCornerState()
    activeOnly.apply(.reload) { Self.activeOnly }
    #expect(activeOnly.display == nil)

    var disabled = PetCornerState()
    disabled.apply(.reload) { nil }
    #expect(disabled.display == nil)
  }

  @Test("設定は HUD を表示し始めるときだけ読み、表示中の更新では読まない")
  func readsSettingsOnlyAtDisplayStart() {
    var state = PetCornerState()
    var reads = 0
    let read: () -> PetCornerSettings? = {
      reads += 1
      return Self.activeOnly
    }
    state.apply(.show(.recording), settings: read)
    state.apply(.show(.recording), settings: read)
    state.apply(.show(.recognizing), settings: read)
    #expect(reads == 1)
    #expect(state.display == PetCornerDisplay(kind: .dog, size: .small, mood: .recognizing))
  }

  @Test("HUD を隠したら設定を読み直して待機にし、録音中と処理中だけの設定なら隠す")
  func hideReturnsToIdle() {
    var state = PetCornerState()
    state.apply(.show(.done)) { Self.activeOnly }
    #expect(state.display?.mood == .done)
    state.apply(.hide) { Self.activeOnly }
    #expect(state.mood == .idle)
    #expect(state.display == nil)

    // 隠すときに読んだ設定（いつも出す）を反映する
    state.apply(.hide) { Self.always }
    #expect(state.display == PetCornerDisplay(kind: .cat, size: .medium, mood: .idle))
  }

  @Test("HUD を出している間の読み直しは隠すまで待つ（HUD の横のペットと同時に出さない）")
  func reloadDeferredWhileHUDShown() {
    var state = PetCornerState()
    state.apply(.show(.recording)) { nil }
    // 表示中に「画面の隅」へ変えても、まだ出さない
    state.apply(.reload) { Self.always }
    #expect(state.display == nil)
    // 隠すときに読んで反映する
    state.apply(.hide) { Self.always }
    #expect(state.display?.mood == .idle)
  }

  @Test("通知だけの表示（待機の表情）で始まっても、表示を始めるときに読んだ設定を反映する")
  func noticeOnlyStartReadsSettings() {
    var state = PetCornerState()
    state.apply(.reload) { nil }
    #expect(state.display == nil)
    state.apply(.show(.idle)) { Self.always }
    #expect(state.display == PetCornerDisplay(kind: .cat, size: .medium, mood: .idle))
  }
}
