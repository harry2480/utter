/// 季節のイベント（PET-11）。毎年同じ期間に開く。保存した識別子なので、`rawValue` は変えない
public enum PetSeason: String, Codable, Hashable, Sendable, CaseIterable {
  case newYear, valentine, cherryBlossom, rainy, summerFestival, moonViewing, halloween, christmas

  /// 開く日と終わる日（月・日）。終わる日も含む。年はまたがない
  public var period: (start: (month: Int, day: Int), end: (month: Int, day: Int)) {
    switch self {
    case .newYear: ((1, 1), (1, 7))
    case .valentine: ((2, 7), (2, 14))
    case .cherryBlossom: ((3, 25), (4, 10))
    case .rainy: ((6, 10), (6, 30))
    case .summerFestival: ((7, 20), (8, 20))
    case .moonViewing: ((9, 15), (9, 30))
    case .halloween: ((10, 15), (10, 31))
    case .christmas: ((12, 1), (12, 25))
    }
  }

  /// その年の、開く日から終わる日まで
  public func days(in year: Int) -> ClosedRange<UsageDate>? {
    let (start, end) = period
    guard let first = UsageDate(year: year, month: start.month, day: start.day),
      let last = UsageDate(year: year, month: end.month, day: end.day)
    else { return nil }
    return first...last
  }

  /// その日に開いているイベント。期間は重ならない
  public static func current(on day: UsageDate) -> PetSeason? {
    allCases.first { $0.days(in: day.year)?.contains(day) == true }
  }

  /// その日より後に、次に開くイベント
  public static func next(after day: UsageDate) -> PetSeason? {
    allCases.first { season in season.days(in: day.year).map { $0.lowerBound > day } == true }
      ?? allCases.first
  }
}

/// 季節のイベントのミッション（PET-11）。期間中の音声入力だけを数える。保存した識別子なので、`rawValue` は変えない
public enum PetSeasonMission: String, Hashable, Sendable, CaseIterable {
  case inputs5, days3, inputs15

  public var metric: PetMission.Metric {
    switch self {
    case .inputs5, .inputs15: .inputs
    case .days3: .days
    }
  }

  public var goal: Int {
    switch self {
    case .inputs5: 5
    case .days3: 3
    case .inputs15: 15
    }
  }
}

/// 季節のイベントの報酬（PET-11）
public enum PetSeasonReward: Hashable, Sendable {
  case item(PetItem)
  case furniture(PetFurniture)
  case points(Int)

  /// 前の年に受け取ったアイテムと家具の代わりに渡すポイント
  public static let duplicatePoints = 200
}

extension PetSeason {
  /// 初めて受け取るときの報酬
  public func reward(for mission: PetSeasonMission) -> PetSeasonReward {
    switch (self, mission) {
    case (.newYear, .inputs5): .furniture(.kadomatsu)
    case (.newYear, .days3): .item(.kimono)
    case (.valentine, .inputs5): .item(.heartAura)
    case (.cherryBlossom, .inputs5): .item(.petalAura)
    case (.rainy, .inputs5): .item(.umbrella)
    case (.summerFestival, .inputs5): .furniture(.windChime)
    case (.moonViewing, .inputs5): .item(.moonAura)
    case (.halloween, .inputs5): .furniture(.pumpkin)
    case (.halloween, .days3): .item(.batWings)
    case (.christmas, .inputs5): .item(.santaHat)
    case (.christmas, .days3): .furniture(.christmasTree)
    case (.christmas, .inputs15): .item(.snowAura)
    case (_, .days3): .points(300)
    case (_, .inputs15): .points(500)
    }
  }
}

/// 開いているイベントの進み具合（PET-11）
public struct PetSeasonProgress: Hashable, Sendable {
  public var season: PetSeason
  /// 期間中の音声入力の量
  public var amount: PetPeriodAmount
  /// 今年の分の報酬を受け取ったミッション
  public var claimed: Set<PetSeasonMission>
  public var items: PetItemProgress

  public init(
    season: PetSeason, amount: PetPeriodAmount = PetPeriodAmount(),
    claimed: Set<PetSeasonMission> = [], items: PetItemProgress = PetItemProgress()
  ) {
    self.season = season
    self.amount = amount
    self.claimed = claimed
    self.items = items
  }

  /// 条件に使う今の値。`goal` を超えることもある
  public func value(for mission: PetSeasonMission) -> Int {
    switch mission.metric {
    case .inputs: amount.inputCount
    case .characters: amount.characterCount
    case .days: amount.dayCount
    }
  }

  public func canClaim(_ mission: PetSeasonMission) -> Bool {
    value(for: mission) >= mission.goal && !claimed.contains(mission)
  }

  /// 今受け取ると何がもらえるか。もう持っているアイテムと家具は、ポイントに替わる
  public func reward(for mission: PetSeasonMission) -> PetSeasonReward {
    let reward = season.reward(for: mission)
    let isOwned =
      switch reward {
      case .item(let item): items.owns(item)
      case .furniture(let furniture): items.owns(furniture)
      case .points: false
      }
    return isOwned ? .points(PetSeasonReward.duplicatePoints) : reward
  }
}
