import Foundation
import Testing
import UtterCore
import UtterPersistence

/// ペットの状態ごとの顔つき・動き（PET-01, PET-04, #318）
struct PetAppearanceTests {
  @Test("状態ごとの動き: 録音中は弾む、認識中・整形中は揺れる、入力完了は跳ねる、失敗は震える、待機は動かない")
  func motionPerMood() {
    let expected: [PetMood: PetMotion] = [
      .idle: .still, .recording: .bounce, .recognizing: .sway, .refining: .sway, .done: .hop,
      .failed: .shake,
    ]
    for mood in PetMood.allCases {
      #expect(PetAppearance(mood: mood, reduceMotion: false).motion == expected[mood])
    }
  }

  @Test("状態ごとに顔つきが変わる（認識中と整形中は口で見分ける）")
  func expressionPerMood() {
    let expressions = PetMood.allCases.map {
      PetAppearance(mood: $0, reduceMotion: false).expression
    }
    #expect(Set(expressions).count == PetMood.allCases.count)
    #expect(PetAppearance(mood: .done, reduceMotion: false).expression.blush)
    #expect(PetAppearance(mood: .failed, reduceMotion: false).expression.eyes == .dizzy)
  }

  @Test("PET-04: 視差効果を減らすときは動かさず、顔つきは同じ", arguments: PetMood.allCases)
  func reduceMotion(mood: PetMood) {
    let reduced = PetAppearance(mood: mood, reduceMotion: true)
    #expect(reduced.motion == .still)
    #expect(reduced.expression == PetAppearance(mood: mood, reduceMotion: false).expression)
  }

  @Test("動かないときはいつも元の姿勢")
  func stillPose() {
    for time in [0, 0.3, 12.5, 1e9] {
      #expect(PetMotion.still.pose(at: time) == .rest)
    }
  }

  @Test(
    "動きは周期ごとに繰り返し、起点ではずれも傾きもない",
    arguments: [PetMotion.bounce, .sway, .hop, .shake])
  func periodicPose(motion: PetMotion) {
    // 起点ではずれも傾きもない（弾むときは着地でつぶれるため、伸び縮みは見ない）
    let start = motion.pose(at: 0)
    #expect(start.offsetX == 0)
    #expect(start.offsetY == 0)
    #expect(start.rotationDegrees == 0)
    let time = motion.period * 0.3
    let pose = motion.pose(at: time)
    #expect(pose != .rest)
    let later = motion.pose(at: time + motion.period * 3)
    #expect(abs(later.offsetX - pose.offsetX) < 1e-9)
    #expect(abs(later.offsetY - pose.offsetY) < 1e-9)
    #expect(abs(later.rotationDegrees - pose.rotationDegrees) < 1e-9)
  }

  @Test("動きの向き: 弾む・跳ねるは上へ（枠の外へは一辺の 15% まで）、揺れるは傾く、震えるは横へ")
  func poseDirections() {
    let bounce = PetMotion.bounce.pose(at: PetMotion.bounce.period * 0.5)
    #expect(bounce.offsetY < 0)
    #expect(bounce.offsetX == 0)
    let hop = PetMotion.hop.pose(at: PetMotion.hop.period * 0.25)
    #expect(hop.offsetY < 0)
    #expect(hop.offsetY >= -0.15)
    // 跳ねた後は止まる
    #expect(PetMotion.hop.pose(at: PetMotion.hop.period * 0.75) == .rest)
    #expect(PetMotion.sway.pose(at: PetMotion.sway.period * 0.25).rotationDegrees > 0)
    let shake = PetMotion.shake.pose(at: PetMotion.shake.period * 0.25)
    #expect(shake.offsetX > 0)
    #expect(shake.offsetY == 0)
  }

  @Test(
    "どの時刻でも、枠からはみ出す量は上限以内", arguments: [PetMotion.still, .bounce, .sway, .hop, .shake])
  func overflowWithinLimit(motion: PetMotion) {
    let limit = PetMotion.maximumOverflow
    for step in 0..<400 {
      let pose = motion.pose(at: max(motion.period, 1) * Double(step) / 200)
      // 上へずれる量
      #expect(-pose.offsetY <= limit.top)
      // 下端の中心を軸に傾けたときの、枠の上の角の横の動き（一辺 1 の枠で、軸から角まで横 0.5・縦 1）
      let angle = abs(pose.rotationDegrees) * .pi / 180
      let corner = 0.5 * cos(angle) + sin(angle) - 0.5
      #expect(abs(pose.offsetX) + max(corner, 0) <= limit.horizontal)
    }
  }

  @Test("状態が変わる前の時刻（負の経過時間）では起点の姿勢", arguments: [PetMotion.bounce, .sway, .hop, .shake])
  func negativeTime(motion: PetMotion) {
    #expect(motion.pose(at: -0.05) == motion.pose(at: 0))
  }

  @Test("読めない時刻では元の姿勢")
  func nonFiniteTime() {
    #expect(PetMotion.bounce.pose(at: .nan) == .rest)
    #expect(PetMotion.sway.pose(at: .infinity) == .rest)
  }

  @Test("PET-02: 設定の識別子から種類を決め、知らない識別子はねこ")
  func kindFromID() {
    for kind in PetKind.allCases {
      #expect(PetKind(id: kind.rawValue) == kind)
    }
    // 設定に保存する識別子は変えない
    #expect(
      PetKind.allCases.map(\.rawValue)
        == [
          "cat", "dog", "chick", "slime", "rabbit", "fox", "penguin", "dragon", "owl", "kotodama",
          "jelly", "ghost", "robot", "starRobot", "monitorRobot", "pinkRobot",
        ])
    #expect(
      PetKind.allCases.map(\.displayName)
        == [
          "ねこ", "いぬ", "ひよこ", "スライム", "うさぎ", "きつね", "ペンギン", "ちびりゅう", "ふくろう", "ことだま",
          "ぷるスライム", "おばけ", "ロボ", "ほしロボ", "モニターロボ", "ももいろロボ",
        ])
    #expect(PetKind(id: "cat") == .cat)
    #expect(PetKind(id: "custom-1") == .cat)
    #expect(PetKind(id: AppSettings.defaultPetID) == .cat)
  }

  @Test("PET-03: 大きさは小・中・大の順に大きい")
  func sizePoints() {
    #expect(PetSize.small.points < PetSize.medium.points)
    #expect(PetSize.medium.points < PetSize.large.points)
  }
}
