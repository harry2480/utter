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

  // MARK: - 動かした位置（#331）

  private static let primary = CGRect(x: 0, y: 80, width: 1440, height: 800)
  private static let left = CGRect(x: -1920, y: -200, width: 1920, height: 1080)

  @Test("動かしていなければ、主画面（先頭の画面）の右下に置く")
  func unmovedUsesPrimaryCorner() {
    let size = PetSize.medium.footprint
    let frame = PetCornerPlacement.frame(
      size: size, position: nil, screens: [Self.primary, Self.left])
    #expect(frame == PetCornerPlacement.frame(size: size, in: Self.primary))
  }

  @Test("動かした位置に、足元の中央を合わせて置く。枠から求めた位置は元の位置に戻る")
  func movedPositionRoundTrips() {
    let size = PetSize.medium.footprint
    let position = PetPosition(x: 500, y: 400)
    let frame = PetCornerPlacement.frame(size: size, position: position, screens: [Self.primary])
    #expect(Double(frame.midX) == 500)
    #expect(Double(frame.minY) == 400)
    #expect(frame.size == size)
    #expect(PetCornerPlacement.position(of: frame) == position)
  }

  @Test("2台目の画面に動かした位置は、その画面に置く")
  func movedToSecondScreen() {
    let frame = PetCornerPlacement.frame(
      size: PetSize.small.footprint, position: PetPosition(x: -1000, y: 300),
      screens: [Self.primary, Self.left])
    #expect(Self.left.contains(frame))
    #expect(Double(frame.midX) == -1000)
  }

  @Test("画面の端からはみ出す位置は、重なりのいちばん大きい画面の中へ収める")
  func partiallyOffscreenIsClamped() {
    let size = PetSize.large.footprint
    // 主画面の右上の角をまたぐ
    let frame = PetCornerPlacement.frame(
      size: size, position: PetPosition(x: 1440, y: 870), screens: [Self.primary, Self.left])
    #expect(Self.primary.contains(frame))
    #expect(frame.maxX == Self.primary.maxX)
    #expect(frame.maxY == Self.primary.maxY)
  }

  @Test("ディスプレイを外してどの画面とも重ならない位置は、いちばん近い画面の中へ収める")
  func removedDisplayMovesToNearestScreen() {
    let size = PetSize.medium.footprint
    // 外した右側のディスプレイにあった位置
    let frame = PetCornerPlacement.frame(
      size: size, position: PetPosition(x: 2500, y: 100), screens: [Self.left, Self.primary])
    #expect(Self.primary.contains(frame))
    #expect(frame.maxX == Self.primary.maxX)
    #expect(frame.minY == 100)
  }

  @Test("画面より大きいときは、画面の左下に合わせる")
  func largerThanScreen() {
    let tiny = CGRect(x: 0, y: 0, width: 40, height: 40)
    let frame = PetCornerPlacement.frame(
      size: PetSize.large.footprint, position: PetPosition(x: 300, y: 300), screens: [tiny])
    #expect(frame.origin == tiny.origin)
    #expect(frame.size == PetSize.large.footprint)
  }

  @Test("並べた2台の画面の隙間に落ちた位置は、近い方の画面の中へ収める")
  func gapBetweenScreens() {
    let right = CGRect(x: 1600, y: 80, width: 1000, height: 800)
    let frame = PetCornerPlacement.frame(
      size: PetSize.small.footprint, position: PetPosition(x: 1560, y: 300),
      screens: [Self.primary, right])
    #expect(right.contains(frame))
    #expect(frame.minX == right.minX)
  }

  @Test("上下に並べた画面（下の画面は y が負）でも、その画面の中に置く")
  func stackedScreens() {
    let below = CGRect(x: 0, y: -900, width: 1440, height: 900)
    let frame = PetCornerPlacement.frame(
      size: PetSize.medium.footprint, position: PetPosition(x: 700, y: -500),
      screens: [Self.primary, below])
    #expect(below.contains(frame))
    #expect(frame.minY == -500)
  }

  @Test("重なりが同じなら、前の画面（主画面に近い順）に置く")
  func tieKeepsEarlierScreen() {
    let a = CGRect(x: 0, y: 0, width: 100, height: 100)
    let b = CGRect(x: 100, y: 0, width: 100, height: 100)
    let size = CGSize(width: 40, height: 40)
    // 2台の境目をまたぎ、両方と同じだけ重なる
    let frame = PetCornerPlacement.frame(
      size: size, position: PetPosition(x: 100, y: 10), screens: [a, b])
    #expect(a.contains(frame))
  }

  @Test("画面がひとつもないときも、落ちずに枠を返す")
  func noScreens() {
    let size = PetSize.medium.footprint
    #expect(
      PetCornerPlacement.frame(size: size, position: PetPosition(x: 1, y: 1), screens: []).size
        == size)
  }

  @Test("設定の位置を読み、ない値は動かしていないことにする")
  func settingsCarryPosition() {
    var settings = AppSettings(petEnabled: true, petPlacement: .screenCorner)
    #expect(PetCornerSettings(settings: settings)?.position == nil)
    settings.petPosition = PetPosition(x: 10, y: 20)
    #expect(PetCornerSettings(settings: settings)?.position == PetPosition(x: 10, y: 20))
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

  @Test("動かした位置は、HUD を出している間（設定を読み直さない間）も使う。出していないときは何もしない")
  func moveUpdatesPositionWhileHUDShown() {
    var state = PetCornerState()
    state.apply(.show(.recording)) { Self.always }
    #expect(state.position == nil)
    state.move(to: PetPosition(x: 30, y: 40))
    state.apply(.show(.recognizing)) { Self.always }
    #expect(state.position == PetPosition(x: 30, y: 40))

    // 設定を読み直すと、読んだ設定の位置になる（動かした位置を保存し損ねたときは、presenter が読む値に重ねる）
    state.apply(.hide) { PetCornerSettings(kind: .cat, size: .medium, onlyWhileActive: false) }
    #expect(state.position == nil)

    var hidden = PetCornerState()
    hidden.apply(.reload) { nil }
    hidden.move(to: PetPosition(x: 30, y: 40))
    #expect(hidden.position == nil)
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
