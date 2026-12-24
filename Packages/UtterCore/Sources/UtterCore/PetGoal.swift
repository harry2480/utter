import Foundation

/// 実績（PET-09）。保存した識別子なので、`rawValue` は変えない。
/// 条件にする値はどれも減らないため、一度届いた実績は届いたままになる
public enum PetAchievement: String, Hashable, Sendable, CaseIterable {
  case firstInput, characters10K, characters100K, characters500K, characters1M
  case inputs100, inputs500, inputs1000
  case days7, days30, days100, days365
  case streak3, streak14, streak30
  case firstEvolution, finalEvolution, level20, eggPets3
  case bond50, bond90
  case items20, items30
  case raisedPets5, raisedPets16

  /// 条件に使う値。使ったアプリと、話した言葉は使わない
  public enum Metric: Hashable, Sendable {
    case characters
    case inputs
    /// 音声入力をした日数
    case days
    /// いちばん長く続いた日数
    case streak
    /// いちばん進んだペットの段階（`PetStage.rawValue`）
    case stage
    /// いちばん高いレベル
    case level
    /// たまごから生まれる種類のうち、出会った数
    case eggPets
    /// いちばん高い親密度
    case bond
    /// 使えるアイテムの数
    case items
    /// 音声入力で育てたペットの数
    case raisedPets
  }

  /// 条件に使う値・届く値・もらえるポイント
  private var definition: (metric: Metric, goal: Int, points: Int) {
    switch self {
    case .firstInput: (.inputs, 1, 50)
    case .characters10K: (.characters, 10_000, 100)
    case .characters100K: (.characters, 100_000, 200)
    case .characters500K: (.characters, 500_000, 500)
    case .characters1M: (.characters, 1_000_000, 1_000)
    case .inputs100: (.inputs, 100, 100)
    case .inputs500: (.inputs, 500, 200)
    case .inputs1000: (.inputs, 1_000, 500)
    case .days7: (.days, 7, 100)
    case .days30: (.days, 30, 200)
    case .days100: (.days, 100, 500)
    case .days365: (.days, 365, 1_000)
    case .streak3: (.streak, 3, 50)
    case .streak14: (.streak, 14, 200)
    case .streak30: (.streak, 30, 500)
    case .firstEvolution: (.stage, PetStage.growing.rawValue, 100)
    case .finalEvolution: (.stage, PetStage.final.rawValue, 800)
    case .level20: (.level, 20, 300)
    case .eggPets3: (.eggPets, 3, 200)
    case .bond50: (.bond, 50, 150)
    case .bond90: (.bond, 90, 500)
    case .items20: (.items, 20, 100)
    case .items30: (.items, 30, 500)
    case .raisedPets5: (.raisedPets, 5, 200)
    case .raisedPets16: (.raisedPets, 16, 1_000)
    }
  }

  public var metric: Metric { definition.metric }
  public var goal: Int { definition.goal }
  public var points: Int { definition.points }
}

/// 日ごと・週ごとのミッション（PET-09）。保存した識別子なので、`rawValue` は変えない
public enum PetMission: String, Hashable, Sendable, CaseIterable {
  case dailyInputs5, dailyInputs15, dailyCharacters
  case weeklyDays, weeklyCharacters, weeklyInputs

  /// 条件に使う値
  public enum Metric: Hashable, Sendable {
    case inputs
    case characters
    case days
  }

  /// 月曜から日曜までの週ごとか。そうでなければ日ごと
  public var isWeekly: Bool {
    switch self {
    case .dailyInputs5, .dailyInputs15, .dailyCharacters: false
    case .weeklyDays, .weeklyCharacters, .weeklyInputs: true
    }
  }

  /// 条件に使う値・届く値・もらえるポイントと経験値
  private var definition: (metric: Metric, goal: Int, points: Int, experience: Int) {
    switch self {
    case .dailyInputs5: (.inputs, 5, 40, 60)
    case .dailyInputs15: (.inputs, 15, 80, 120)
    case .dailyCharacters: (.characters, 1_000, 50, 80)
    case .weeklyDays: (.days, 5, 200, 300)
    case .weeklyCharacters: (.characters, 20_000, 300, 300)
    case .weeklyInputs: (.inputs, 100, 250, 300)
    }
  }

  public var metric: Metric { definition.metric }
  public var goal: Int { definition.goal }
  public var points: Int { definition.points }
  /// 選んでいるペットに足す経験値
  public var experience: Int { definition.experience }
}

/// ある期間の音声入力の量（PET-09）
public struct PetPeriodAmount: Hashable, Sendable {
  public var characterCount: Int
  public var inputCount: Int
  public var dayCount: Int

  public init(characterCount: Int = 0, inputCount: Int = 0, dayCount: Int = 0) {
    self.characterCount = characterCount
    self.inputCount = inputCount
    self.dayCount = dayCount
  }
}

/// ミッションと実績に届いているか・報酬を受け取ったかを決める値（PET-09）
public struct PetGoalProgress: Hashable, Sendable {
  public var items: PetItemProgress
  public var maximumLevel: Int
  public var maximumStage: PetStage
  public var eggPetCount: Int
  public var today: PetPeriodAmount
  public var week: PetPeriodAmount
  /// 報酬を受け取った実績
  public var claimedAchievements: Set<PetAchievement>
  /// 今日と今週の分の報酬を受け取ったミッション
  public var claimedMissions: Set<PetMission>

  public init(
    items: PetItemProgress = PetItemProgress(), maximumLevel: Int = 1,
    maximumStage: PetStage = .baby, eggPetCount: Int = 0,
    today: PetPeriodAmount = PetPeriodAmount(), week: PetPeriodAmount = PetPeriodAmount(),
    claimedAchievements: Set<PetAchievement> = [], claimedMissions: Set<PetMission> = []
  ) {
    self.items = items
    self.maximumLevel = maximumLevel
    self.maximumStage = maximumStage
    self.eggPetCount = eggPetCount
    self.today = today
    self.week = week
    self.claimedAchievements = claimedAchievements
    self.claimedMissions = claimedMissions
  }

  /// 条件に使う今の値。`goal` を超えることもある
  public func value(for achievement: PetAchievement) -> Int {
    switch achievement.metric {
    case .characters: items.characterCount
    case .inputs: items.inputCount
    case .days: items.dayCount
    case .streak: items.longestStreak
    case .stage: maximumStage.rawValue
    case .level: maximumLevel
    case .eggPets: eggPetCount
    case .bond: items.maximumBond
    case .items: PetItem.allCases.filter(items.owns).count
    case .raisedPets: items.raisedPetCount
    }
  }

  public func value(for mission: PetMission) -> Int {
    let amount = mission.isWeekly ? week : today
    return switch mission.metric {
    case .inputs: amount.inputCount
    case .characters: amount.characterCount
    case .days: amount.dayCount
    }
  }

  /// 条件に届いているか
  public func isAchieved(_ achievement: PetAchievement) -> Bool {
    value(for: achievement) >= achievement.goal
  }

  public func isAchieved(_ mission: PetMission) -> Bool {
    value(for: mission) >= mission.goal
  }

  /// 今、報酬を受け取れるか
  public func canClaim(_ achievement: PetAchievement) -> Bool {
    isAchieved(achievement) && !claimedAchievements.contains(achievement)
  }

  public func canClaim(_ mission: PetMission) -> Bool {
    isAchieved(mission) && !claimedMissions.contains(mission)
  }
}

extension UsageDate {
  /// この日を含む週の月曜（PET-09）。暦の日付だけで決め、端末のタイムゾーンや週の始まりの設定によらない
  public var monday: UsageDate? {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day)) else {
      return nil
    }
    // 日曜が 1、月曜が 2
    let offset = (calendar.component(.weekday, from: date) + 5) % 7
    return calendar.date(byAdding: .day, value: -offset, to: date).flatMap {
      UsageDate($0, in: calendar)
    }
  }
}
