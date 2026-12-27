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
}
