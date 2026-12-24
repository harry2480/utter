import Foundation
import UtterCore

/// ペットの種類（PET-02, #318）。設定の `petID` の値を rawValue で持つ。
///
/// 種類を増やすときはここにケースを足し、`PetView` の描画（`PetFigure`）を用意する。
/// rawValue は設定に保存するため、変えない。
enum PetKind: String, CaseIterable, Sendable {
  case cat
  /// #330
  case dog
  /// #330
  case chick
  /// #330
  case slime
  // PET-07
  case rabbit
  case fox
  case penguin
  case dragon
  case owl
  case kotodama
  case jelly
  case ghost
  case robot
  case starRobot
  case monitorRobot
  case pinkRobot

  /// 設定の識別子から決める。知らない識別子（自作のペットや、なくなった種類）は既定のねこ
  init(id: String) {
    self = PetKind(rawValue: id) ?? .cat
  }

  /// 一覧から選べるペット（PET-07）。たまごから生まれるペットは、出会ってから出す。
  /// すでに選んでいるペットは、記録がなくてもそのまま選べる
  static func selectable(metPetIDs: Set<String>, selected: PetKind?) -> [PetKind] {
    allCases.filter {
      $0 == selected || PetEggKind(hatching: $0.rawValue) == nil || metPetIDs.contains($0.rawValue)
    }
  }

  /// 画面に出す名前
  var displayName: String {
    switch self {
    case .cat: "ねこ"
    case .dog: "いぬ"
    case .chick: "ひよこ"
    case .slime: "スライム"
    case .rabbit: "うさぎ"
    case .fox: "きつね"
    case .penguin: "ペンギン"
    case .dragon: "ちびりゅう"
    case .owl: "ふくろう"
    case .kotodama: "ことだま"
    case .jelly: "ぷるスライム"
    case .ghost: "おばけ"
    case .robot: "ロボ"
    case .starRobot: "ほしロボ"
    case .monitorRobot: "モニターロボ"
    case .pinkRobot: "ももいろロボ"
    }
  }
}

/// ペットの顔つき（PET-01, #318）。種類によらず共通の部品で描く
struct PetExpression: Hashable, Sendable {
  enum Eyes: Hashable, Sendable {
    /// ふつうに開いている
    case open
    /// 大きく開いて聞いている
    case wide
    /// 細めて考えている
    case focused
    /// にっこり（^ ^）
    case happy
    /// 目を回している（× ×）
    case dizzy
  }

  enum Mouth: Hashable, Sendable {
    /// 小さく閉じている
    case small
    /// 開いている
    case open
    /// 波打っている（もぐもぐ）
    case wavy
    /// 笑っている
    case smile
    /// への字
    case frown
  }

  let eyes: Eyes
  let mouth: Mouth
  /// 頬を染めるか
  let blush: Bool
}

/// ペットの動き（PET-01, #318）
enum PetMotion: Hashable, Sendable {
  /// 動かない
  case still
  /// 上下に弾む（録音中）
  case bounce
  /// 左右に揺れる（認識中・整形中）
  case sway
  /// 跳ねる（入力完了）
  case hop
  /// 小刻みに震える（失敗）
  case shake

  /// どの動きでも、ペットの枠（一辺 1）からはみ出す量の上限。置く側はこの分の余白を取る（#320・#321）。
  /// 上は跳ねる高さ、横は揺れる傾きとずれ（枠の上の角が動く量）から決める。動きを変えたらテストで確かめる
  static let maximumOverflow = PetOverflow(top: 0.15, horizontal: 0.13)

  /// 1回の動きにかける秒数
  var period: Double {
    switch self {
    case .still: 0
    case .bounce: 0.6
    case .sway: 1.6
    case .hop: 0.8
    // 60fps で1周期あたり12フレーム描ける長さにする
    case .shake: 0.2
    }
  }

  /// 状態が変わってから `time` 秒の姿勢。起点（0 秒）ではずれも傾きもない。大きさはペットの一辺を 1 とした割合で返す
  func pose(at time: Double) -> PetPose {
    guard period > 0, time.isFinite else { return .rest }
    // 状態が変わった直後の描画で起点より前の時刻が来ても、起点の姿勢にする
    let phase = (max(time, 0) / period).truncatingRemainder(dividingBy: 1)
    let wave = sin(2 * .pi * phase)
    switch self {
    case .still:
      return .rest
    case .bounce:
      // 下に着くたびに少しつぶれる
      let height = abs(sin(.pi * phase))
      return PetPose(
        offsetX: 0, offsetY: -0.06 * height, rotationDegrees: 0, squash: 1 - 0.04 * (1 - height))
    case .sway:
      return PetPose(offsetX: 0.02 * wave, offsetY: 0, rotationDegrees: 6 * wave, squash: 1)
    case .hop:
      // 前半で跳ね、後半は止まる
      let height = phase < 0.5 ? sin(2 * .pi * phase) : 0
      return PetPose(offsetX: 0, offsetY: -0.14 * height, rotationDegrees: 0, squash: 1)
    case .shake:
      return PetPose(offsetX: 0.025 * wave, offsetY: 0, rotationDegrees: 0, squash: 1)
    }
  }
}

/// ペットの枠からはみ出す量。ペットの一辺を 1 とした割合
struct PetOverflow: Hashable, Sendable {
  /// 上へ
  let top: Double
  /// 左右それぞれへ
  let horizontal: Double
}

/// ある時刻のペットの姿勢。ずらす量はペットの一辺を 1 とした割合
struct PetPose: Hashable, Sendable {
  let offsetX: Double
  let offsetY: Double
  let rotationDegrees: Double
  /// 縦の伸び縮み（1 で元の大きさ）
  let squash: Double

  /// 動かないときの姿勢
  static let rest = PetPose(offsetX: 0, offsetY: 0, rotationDegrees: 0, squash: 1)
}

/// 状態ごとの顔つきと動き（PET-01, PET-04, #318）
struct PetAppearance: Hashable, Sendable {
  let expression: PetExpression
  let motion: PetMotion

  /// - Parameter reduceMotion: 「視差効果を減らす」の設定。オンなら動かさず、顔つきだけを変える（PET-04）
  init(mood: PetMood, reduceMotion: Bool) {
    let motion: PetMotion
    switch mood {
    case .idle:
      expression = PetExpression(eyes: .open, mouth: .small, blush: false)
      // 待機中も出し続けることがあるため、動かさない
      motion = .still
    case .recording:
      expression = PetExpression(eyes: .wide, mouth: .open, blush: false)
      motion = .bounce
    case .recognizing:
      expression = PetExpression(eyes: .focused, mouth: .small, blush: false)
      motion = .sway
    case .refining:
      expression = PetExpression(eyes: .focused, mouth: .wavy, blush: false)
      motion = .sway
    case .done:
      expression = PetExpression(eyes: .happy, mouth: .smile, blush: true)
      motion = .hop
    case .failed:
      expression = PetExpression(eyes: .dizzy, mouth: .frown, blush: false)
      motion = .shake
    }
    self.motion = reduceMotion ? .still : motion
  }
}

extension PetSize {
  /// ペットの一辺（pt）
  var points: Double {
    switch self {
    case .small: 32
    case .medium: 48
    case .large: 64
    }
  }

  /// 動きではみ出す分（`PetMotion.maximumOverflow`）を含めて、ペットが占める大きさ（pt）。
  /// ウィンドウの位置と大きさに端数が出ないよう、幅は偶数・高さは整数にそろえる（端数があると、表示中の更新のたびに
  /// 丸められた枠と計算した枠が食い違い、`setFrame` を呼び続けるおそれがある, #320, #321）
  var footprint: CGSize {
    let overflow = PetMotion.maximumOverflow
    return CGSize(
      width: (points * (1 + 2 * overflow.horizontal) / 2).rounded(.up) * 2,
      height: (points * (1 + overflow.top)).rounded(.up))
  }
}
