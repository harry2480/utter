import Testing
import UtterCore

@Suite("ペットの季節のイベント")
struct PetSeasonTests {
  @Test("PET-11: 期間は重ならず、始めの日と終わりの日も含む")
  func periods() throws {
    let ranges = try PetSeason.allCases.map { try #require($0.days(in: 2027)) }
    for (previous, next) in zip(ranges, ranges.dropFirst()) {
      #expect(previous.upperBound < next.lowerBound)
    }
    for (season, range) in zip(PetSeason.allCases, ranges) {
      #expect(PetSeason.current(on: range.lowerBound) == season)
      #expect(PetSeason.current(on: range.upperBound) == season)
    }
    let after = try #require(UsageDate(year: 2026, month: 12, day: 26))
    #expect(PetSeason.current(on: after) == nil)
    #expect(PetSeason.next(after: after) == .newYear)
    let november = try #require(UsageDate(year: 2026, month: 11, day: 1))
    #expect(PetSeason.next(after: november) == .christmas)
  }

  @Test("PET-11: 季節のものは、どれもその季節のイベントの報酬になっている")
  func everySeasonalItemIsReward() {
    for season in PetSeason.allCases {
      let rewards = Set(PetSeasonMission.allCases.map(season.reward)).filter {
        if case .points = $0 { false } else { true }
      }
      let items = PetItem.allCases.filter { $0.source == .season(season) }
      let furniture = PetFurniture.allCases.filter { $0.source == .season(season) }
      #expect(
        rewards
          == Set(items.map(PetSeasonReward.item) + furniture.map(PetSeasonReward.furniture)))
    }
  }

  @Test("PET-11: 季節のアイテムと家具は、受け取るまで使えず、ポイントでは交換できない")
  func rewards() {
    var progress = PetItemProgress(points: 1_000_000)
    #expect(!progress.owns(PetItem.santaHat))
    #expect(!progress.canPurchase(PetItem.santaHat))
    #expect(!progress.owns(PetFurniture.christmasTree))
    #expect(!progress.canPurchase(PetFurniture.christmasTree))
    progress.purchased = [.santaHat]
    progress.purchasedFurniture = [.christmasTree]
    #expect(progress.owns(PetItem.santaHat))
    #expect(progress.owns(PetFurniture.christmasTree))
  }
}
