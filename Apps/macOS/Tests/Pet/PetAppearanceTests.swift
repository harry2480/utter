import Foundation
import Testing
import UtterCore
import UtterPersistence

/// ペットの状態ごとの顔つき・動き（PET-01, PET-04, #318）
struct PetAppearanceTests {
  @Test("PET-04: 視差効果を減らすときは動かさず、顔つきは同じ", arguments: PetMood.allCases)
  func reduceMotion(mood: PetMood) {
    let reduced = PetAppearance(mood: mood, reduceMotion: true)
    #expect(reduced.motion == .still)
    #expect(reduced.expression == PetAppearance(mood: mood, reduceMotion: false).expression)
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
}
