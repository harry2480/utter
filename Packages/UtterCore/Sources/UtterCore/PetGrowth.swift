/// ペットの成長の段階（PET-06）
public enum PetStage: Int, Codable, Hashable, Sendable, CaseIterable, Comparable {
  /// 幼体
  case baby = 1
  /// 成長期
  case growing
  /// 成熟期
  case mature
  /// 最終進化
  case final

  public static func < (lhs: PetStage, rhs: PetStage) -> Bool {
    lhs.rawValue < rhs.rawValue
  }

  /// 次の段階。最終進化なら `nil`
  public var next: PetStage? {
    PetStage(rawValue: rawValue + 1)
  }
}

/// 最終進化の姿の分かれ方（PET-06）。声の使い方の長短だけで決め、話した内容は見ない
public enum PetFinalForm: String, Codable, Hashable, Sendable, CaseIterable {
  /// 1回に長く話す
  case longTalk
  /// こまめに話す
  case shortTalk

  /// これまでの音声入力の合計から決める。1回あたりの平均が 130 文字以上なら `longTalk`
  public init(totalCharacters: Int, inputCount: Int) {
    self = inputCount > 0 && totalCharacters / inputCount >= 130 ? .longTalk : .shortTalk
  }
}

/// 音声入力1回で得られるもの（PET-05）。入れた文字数だけから決め、話した内容・入力先は使わない
public struct PetInputReward: Hashable, Sendable {
  /// 経験値
  public let experience: Int
  /// 着せ替えなどと交換するポイント
  public let points: Int

  /// - Parameter characterCount: 入れた文字数。0 以下なら何も得られない
  public init(characterCount: Int) {
    guard characterCount > 0 else {
      experience = 0
      points = 0
      return
    }
    experience = max(5, Self.rounded(characterCount, dividedBy: 6))
    points = max(1, Self.rounded(characterCount, dividedBy: 60))
  }

  /// 四捨五入した商
  private static func rounded(_ value: Int, dividedBy divisor: Int) -> Int {
    let (quotient, remainder) = value.quotientAndRemainder(dividingBy: divisor)
    return remainder * 2 >= divisor ? quotient + 1 : quotient
  }
}

/// 1匹のペットの育ち具合（PET-05, PET-06）。数だけを持ち、本文・入力先・時刻は持たない
public struct PetGrowth: Hashable, Sendable {
  /// 親密度の上限
  public static let maximumBond = 100

  /// レベル。1 から
  public private(set) var level: Int
  /// 今のレベルになってからの経験値
  public private(set) var experience: Int
  /// 親密度（0〜100）
  public private(set) var bond: Int
  public private(set) var stage: PetStage
  /// 最終進化の姿。最終進化のときだけ値を持つ
  public private(set) var finalForm: PetFinalForm?

  /// 生まれたばかり
  public init() {
    self.init(level: 1, experience: 0, bond: 5, stage: .baby, finalForm: nil)
  }

  /// 保存した値から作る。範囲を外れた値は収める
  public init(level: Int, experience: Int, bond: Int, stage: PetStage, finalForm: PetFinalForm?) {
    self.level = max(1, level)
    self.experience = 0
    self.bond = min(max(0, bond), Self.maximumBond)
    self.stage = stage
    self.finalForm = stage == .final ? finalForm ?? .shortTalk : nil
    // 正しい保存値は必ず次のレベルに届いていない。壊れた値でレベルを上げない
    self.experience = min(max(0, experience), experienceForNextLevel - 1)
  }

  /// 次のレベルまでに要る経験値
  public var experienceForNextLevel: Int {
    let (scaled, overflow) = level.multipliedReportingOverflow(by: 20)
    return overflow || scaled > .max - 200 ? .max : 200 + scaled
  }

  /// 経験値を足し、届いた分だけレベルを上げる。0 以下は足さない
  /// - Returns: 上がったレベルの数
  @discardableResult
  public mutating func addExperience(_ amount: Int) -> Int {
    guard amount > 0 else { return 0 }
    let (sum, overflow) = experience.addingReportingOverflow(amount)
    experience = overflow ? .max : sum
    let before = level
    while level < .max, experience >= experienceForNextLevel {
      experience -= experienceForNextLevel
      level += 1
    }
    // これ以上レベルが上がらないときも、保存した値から作るときと同じ上限に収める
    experience = min(experience, experienceForNextLevel - 1)
    return level - before
  }

  /// 親密度を足す。0 以下は足さない
  public mutating func addBond(_ amount: Int) {
    guard amount > 0 else { return }
    bond += min(amount, Self.maximumBond - bond)
  }

  /// 次の段階へ進むのに要るレベルと親密度。最終進化なら `nil`
  public var evolutionRequirement: (level: Int, bond: Int)? {
    switch stage {
    case .baby: (5, 10)
    case .growing: (12, 40)
    case .mature: (25, 70)
    case .final: nil
    }
  }

  public var canEvolve: Bool {
    guard let requirement = evolutionRequirement else { return false }
    return level >= requirement.level && bond >= requirement.bond
  }

  /// 次の段階へ進む。条件に届いていなければ何もしない
  /// - Parameter finalForm: 最終進化になるときの姿
  /// - Returns: 進んだか
  @discardableResult
  public mutating func evolve(finalForm: PetFinalForm) -> Bool {
    guard canEvolve, let next = stage.next else { return false }
    stage = next
    self.finalForm = next == .final ? finalForm : nil
    return true
  }
}
