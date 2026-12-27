import Foundation
import Testing
import UtterCore
import UtterPersistence

@Suite("ペットの季節のイベントの画面")
@MainActor
struct PetSeasonModelTests {
  private func model(month: Int, day: Int) throws -> PetGrowthModel {
    let calendar = Calendar(identifier: .gregorian)
    let now = try #require(
      calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: 12)))
    let store = PetGrowthStore(database: try UtterDatabase.inMemory())
    return PetGrowthModel(
      settings: { AppSettings(petEnabled: true) }, openStore: { store }, calendar: calendar,
      now: { now })
  }

  @Test("PET-11: 開いているイベントの報酬を1回だけ受け取り、もらったものを知らせる")
  func claims() async throws {
    let model = try model(month: 12, day: 25)
    await model.claim(.inputs5, in: .christmas)
    #expect(model.goalNotice == nil)
    for _ in 0..<5 { model.recordInput(characterCount: 60) }
    await model.claim(.inputs5, in: .christmas)
    #expect(model.goalNotice == .season(.item(.santaHat)))
    guard case .loaded(let snapshot) = model.state else {
      Issue.record("記録を読めない")
      return
    }
    #expect(snapshot.season?.claimed == [.inputs5])
    #expect(snapshot.items.owns(PetItem.santaHat))
    await model.claim(.inputs5, in: .christmas)
    #expect(model.goalNotice == nil)
  }

  @Test("PET-11: 開いていない日は、次のイベントを出す")
  func showsNext() async throws {
    let model = try model(month: 12, day: 26)
    await model.reload()
    guard case .loaded(let snapshot) = model.state else {
      Issue.record("記録を読めない")
      return
    }
    #expect(snapshot.season == nil)
    #expect(model.nextSeason == .newYear)
  }

  @Test("PET-11: 画面に出した後に期間が終わっていたら、受け取れなかったことを知らせる")
  func notifiesEnded() async throws {
    let model = try model(month: 12, day: 26)
    for _ in 0..<5 { model.recordInput(characterCount: 60) }
    await model.claim(.inputs5, in: .christmas)
    #expect(model.goalNotice == .seasonEnded(.christmas))
  }

  @Test("PET-11: 持っているものはポイントに替わる理由を添え、自作のペットには着せ替えの付け方を変えて知らせる")
  func rewardTexts() {
    let first = PetSeasonProgress(season: .christmas)
    let second = PetSeasonProgress(
      season: .christmas, items: PetItemProgress(purchased: [.santaHat]))
    #expect(first.rewardText(for: .inputs5) { _ in "サンタ帽" } == "サンタ帽")
    #expect(second.rewardText(for: .inputs5) { _ in "サンタ帽" } == "200 ポイント（サンタ帽はもう持っています）")
    let reward = PetSeasonReward.item(.santaHat)
    #expect(
      reward.notice(canDress: true) { _ in "サンタ帽" } == "「サンタ帽」を受け取りました。「着せ替え」で付けられます")
    #expect(reward.notice(canDress: false) { _ in "サンタ帽" }.contains("組み込みのペットを選ぶと"))
  }

  @Test("PET-11: ミッションと報酬の名前を出す")
  func labels() {
    #expect(PetSeasonMission.days3.displayName == "期間中に 3 日、音声入力をする")
    #expect(PetSeasonReward.points(1_000).displayName { _ in "" } == "\(1_000.formatted()) ポイント")
    #expect(PetSeasonReward.item(.santaHat).displayName { _ in "サンタ帽" } == "サンタ帽")
    #expect(PetSeason.christmas.periodText == "12月1日〜12月25日")
  }
}
