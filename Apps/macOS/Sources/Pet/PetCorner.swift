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

/// 画面の隅に出す内容。種類・大きさ・表情が同じなら描き直さない
struct PetCornerDisplay: Equatable {
  let kind: PetKind
  let size: PetSize
  let mood: PetMood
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
    /// 設定を読み直す（起動時、設定の画面で変えたとき）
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

  /// 画面に出す内容。出さないときは `nil`
  var display: PetCornerDisplay? {
    guard let settings, settings.isVisible(mood: mood) else { return nil }
    return PetCornerDisplay(kind: settings.kind, size: settings.size, mood: mood)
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
