import UtterCore

/// ミッションと実績の、画面に出す名前と並べ方（PET-09）
extension PetMission {
  var displayName: String {
    switch self {
    case .dailyInputs5, .dailyInputs15, .weeklyInputs: "音声入力を \(goal) 回する"
    case .dailyCharacters, .weeklyCharacters: "\(goal.formatted()) 文字を入れる"
    case .weeklyDays: "\(goal) 日、音声入力をする"
    }
  }
}

extension PetAchievement {
  /// 一覧に出す実績。同じ値を条件にするものは、まだ受け取っていない最初の1つ（全部受け取ったら最後の1つ）だけを出す
  static func series(_ progress: PetGoalProgress) -> [PetAchievement] {
    var metrics: [Metric] = []
    for achievement in allCases where !metrics.contains(achievement.metric) {
      metrics.append(achievement.metric)
    }
    return metrics.compactMap { metric in
      let steps = allCases.filter { $0.metric == metric }
      return steps.first { !progress.claimedAchievements.contains($0) } ?? steps.last
    }
  }

  var displayName: String {
    switch self {
    case .firstInput: "はじめの一言"
    case .characters10K: "おしゃべり"
    case .characters100K: "話し上手"
    case .characters500K: "語り部"
    case .characters1M: "言葉の魔術師"
    case .inputs100: "ならし運転"
    case .inputs500: "声の習慣"
    case .inputs1000: "千の声"
    case .days7: "一週間のなかま"
    case .days30: "ひと月のなかま"
    case .days100: "百日のなかま"
    case .days365: "一年の相棒"
    case .streak3: "三日坊主じゃない"
    case .streak14: "二週間の歩み"
    case .streak30: "継続は力なり"
    case .firstEvolution: "はじめての進化"
    case .finalEvolution: "最後の姿"
    case .level20: "育て上手"
    case .eggPets3: "たまごのお世話"
    case .bond50: "なかよし"
    case .bond90: "大のなかよし"
    case .items20: "おしゃれ入門"
    case .items30: "ファッションリーダー"
    case .raisedPets5: "にぎやかな仲間"
    case .raisedPets16: "ペット博士"
    }
  }

  /// 届くための条件
  var condition: String {
    let count = goal.formatted()
    return switch metric {
    case .characters: "合計 \(count) 文字を入れる"
    case .inputs: "音声入力を合計 \(count) 回する"
    case .days: "音声入力をした日が \(count) 日になる"
    case .streak: "\(count) 日続けて音声入力をする"
    case .stage: self == .finalEvolution ? "最終進化まで育てる" : "ペットを進化させる"
    case .level: "どれかのペットをレベル \(count) にする"
    case .eggPets: "たまごから生まれるペット \(count) 種類と出会う"
    case .bond: "どれかのペットの親密度を \(count) にする"
    case .items: "使えるアイテムを \(count) 個にする"
    case .raisedPets: "\(count) 匹のペットと音声入力をする"
    }
  }
}
