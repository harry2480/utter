import CoreGraphics
import UtterCore
import UtterPersistence

/// 画面の隅に出すペットの設定（PET-01, PET-03, #321）
struct PetCornerSettings: Equatable {
  /// 組み込みのペット。自作のペットの画像が読めないときもこれで描く
  let kind: PetKind
  let size: PetSize
  /// 自作のペット（#333）。組み込みのペットなら nil
  let custom: CustomPetID?
  /// 録音から入力完了・失敗の表示までの間だけ出すか
  let onlyWhileActive: Bool
  /// 利用者が動かした位置（#331）。`nil` なら主画面の右下
  var position: PetPosition?
  /// 段階ごとの見た目（PET-06）。まだ読んでいない・自作のペットなら `nil`
  let look: PetLook?

  /// 設定から決める。ペットが有効で、置く場所が「画面の隅」のときだけ値を持つ（HUD の横は #320）
  init?(settings: AppSettings, look: PetLook? = nil) {
    guard settings.petEnabled, settings.petPlacement == .screenCorner else { return nil }
    self.init(
      kind: PetKind(id: settings.petID), size: settings.petSize,
      onlyWhileActive: settings.petOnlyWhileActive, position: settings.petPosition,
      custom: CustomPetID(rawValue: settings.petID), look: look)
  }

  init(
    kind: PetKind, size: PetSize, onlyWhileActive: Bool, position: PetPosition? = nil,
    custom: CustomPetID? = nil, look: PetLook? = nil
  ) {
    self.kind = kind
    self.size = size
    self.custom = custom
    self.onlyWhileActive = onlyWhileActive
    self.position = position
    self.look = look
  }

  /// `mood` のときに出すか。録音中と処理中だけ出す設定なら、待機中は出さない
  func isVisible(mood: PetMood) -> Bool {
    !onlyWhileActive || mood.isActive
  }
}

/// 画面の隅に出す内容。種類・大きさ・表情・姿が同じなら描き直さない
struct PetCornerDisplay: Equatable {
  let kind: PetKind
  let size: PetSize
  let mood: PetMood
  /// 自作のペット（#333）
  let custom: CustomPetID?
  /// 段階ごとの見た目（PET-06）
  let look: PetLook?

  init(
    kind: PetKind, size: PetSize, mood: PetMood, custom: CustomPetID? = nil, look: PetLook? = nil
  ) {
    self.kind = kind
    self.size = size
    self.mood = mood
    self.custom = custom
    self.look = look
  }
}

/// 画面の隅のペットを出すか・どう出すかの移り変わり（#321）。
///
/// HUD の表示先として受け取った依頼（`Event`）を順に反映し、画面に出す内容（`display`）を決める。
/// 設定は HUD を表示し始めるとき・隠すとき・読み直しの依頼で読む（チャンクごとの表示の更新では読まない）。
/// HUD を出している間の読み直しは隠すまで待つ（HUD の横のペットは表示している間の見た目を保つため、同時に2匹出さない）。
struct PetCornerState {
  enum Event: Equatable {
    /// HUD を表示する（表示中なら内容を差し替える）。表情は HUD の表示内容から決める
    case show(PetMood)
    /// HUD を隠す。表情は待機に戻す
    case hide
    /// 設定を読み直す（起動時、設定の画面で変えたとき、ペットの姿が変わったとき）
    case reload
  }

  private(set) var settings: PetCornerSettings?
  private(set) var mood: PetMood = .idle
  private(set) var isHUDShown = false

  /// 依頼を反映する。`settings` は設定を読む必要があるときだけ呼ぶ
  mutating func apply(_ event: Event, settings read: () -> PetCornerSettings?) {
    switch event {
    case .show(let next):
      if !isHUDShown {
        isHUDShown = true
        settings = read()
      }
      mood = next
    case .hide:
      isHUDShown = false
      settings = read()
      mood = .idle
    case .reload:
      guard !isHUDShown else { return }
      settings = read()
    }
  }

  /// 利用者がペットを動かした（#331）。読み込んだ設定の位置を差し替え、HUD を出している間も動かした位置に置く
  mutating func move(to position: PetPosition) {
    settings?.position = position
  }

  /// 置く位置。動かしていなければ `nil`（主画面の右下）
  var position: PetPosition? {
    settings?.position
  }

  /// 画面に出す内容。出さないときは `nil`
  var display: PetCornerDisplay? {
    guard let settings, settings.isVisible(mood: mood) else { return nil }
    return PetCornerDisplay(
      kind: settings.kind, size: settings.size, mood: mood, custom: settings.custom,
      look: settings.look)
  }
}

/// 画面の隅のどこに置くか（#321, #331）。動かしていなければ主画面の右下、動かしていればその位置を今ある画面の中へ収めて置く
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

  /// `size` のパネルを置く枠。`screens` は画面ごとの使える範囲（`visibleFrame`）で、先頭が主画面。
  ///
  /// 動かしていなければ（`position` が `nil`）主画面の右下。動かしていれば、足元の中央を `position` に合わせ、
  /// 重なりがいちばん大きい画面（どの画面とも重ならなければいちばん近い画面）の中へ収める。
  /// ディスプレイを外した・解像度を変えたなどで画面の外に出る位置でも、ペットが見えなくならない
  static func frame(size: CGSize, position: PetPosition?, screens: [CGRect]) -> CGRect {
    guard let primary = screens.first else { return frame(size: size, in: .zero) }
    guard let position else { return frame(size: size, in: primary) }
    let proposed = CGRect(
      x: position.x - size.width / 2, y: position.y, width: size.width, height: size.height)
    return clamped(proposed, into: screen(for: proposed, among: screens))
  }

  /// パネルの枠から、保存する位置（足元の中央）を求める
  static func position(of frame: CGRect) -> PetPosition {
    PetPosition(x: frame.midX, y: frame.minY)
  }

  /// `frame` を置く画面。重なりがいちばん大きい画面、どれとも重ならなければ足元の中央にいちばん近い画面。同じなら前の画面
  private static func screen(for frame: CGRect, among screens: [CGRect]) -> CGRect {
    var best = screens[0]
    var bestArea = 0.0
    for screen in screens {
      let overlap = frame.intersection(screen)
      let area = overlap.isNull ? 0 : Double(overlap.width * overlap.height)
      if area > bestArea {
        best = screen
        bestArea = area
      }
    }
    guard bestArea == 0 else { return best }
    let foot = CGPoint(x: frame.midX, y: frame.minY)
    return screens.min { distance(from: foot, to: $0) < distance(from: foot, to: $1) } ?? best
  }

  private static func distance(from point: CGPoint, to rect: CGRect) -> Double {
    let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
    let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
    return Double(dx * dx + dy * dy)
  }

  /// `frame` を `screen` の中へ動かす。画面より大きければ左下に合わせる
  private static func clamped(_ frame: CGRect, into screen: CGRect) -> CGRect {
    var result = frame
    result.origin.x = max(screen.minX, min(frame.minX, screen.maxX - frame.width))
    result.origin.y = max(screen.minY, min(frame.minY, screen.maxY - frame.height))
    return result
  }
}
