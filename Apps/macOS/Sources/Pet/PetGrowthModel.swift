import Foundation
import Observation
import UtterCore
import UtterPersistence

/// ペットの育成の記録と、ペット画面に出す育ち具合（PET-05, PET-06, AC-28）。
///
/// 受け取るのは入れた文字数だけ。ペットが有効なときだけ、選んでいるペットに足す。
/// 書き込み・読み込み・削除は頼まれた順に1つずつ、メインスレッドの外で行う（音声入力を待たせず、削除の後に古い記録を書かない）。
/// 記録に失敗しても音声入力には影響させず、ログにも量を出さない
@MainActor
@Observable
final class PetGrowthModel {
  /// 画面に出す値
  struct Snapshot: Equatable, Sendable {
    /// どのペットの記録か
    var petID: String
    var record = PetGrowthRecord()
    /// ポイントと、温めているたまご・出会ったペット（PET-07）
    var eggs = PetEggProgress()
    /// 育成の記録があるすべてのペット（図鑑, PET-07）
    var records: [String: PetGrowthRecord] = [:]
    /// 「今日」と「今週」として読んだ日
    var day: UsageDate?
    /// 今日入れた文字数と回数
    var todayCharacters = 0
    var todayInputs = 0

    var points: Int { eggs.points }
    /// 使えるアイテムと条件の値（PET-08）
    var items = PetItemProgress()
    /// 記録のペットが付けているアイテム（PET-08）
    var outfit: Set<PetItem> = []
    /// ミッションと実績の進み具合（PET-09）
    var goals = PetGoalProgress()
    /// 部屋の家具の置き方（PET-10）
    var room = PetRoom.initial
    /// 部屋に入れたペット（PET-10）
    var roomPetIDs: Set<String> = []
    /// ペットごとの着せ替え。何も付けていないペットは入らない
    var outfits: [String: Set<PetItem>] = [:]
    /// 先月の1日から今日までの日記（PET-11）。新しい順
    var diary: [PetDiaryDay] = []
    /// 今日開いている季節のイベントの進み具合（PET-11）。開いていなければ `nil`
    var season: PetSeasonProgress?
    /// 活動記録（PET-11）。日付を読めないときは `nil`
    var activity: PetActivity?

    var look: PetLook { PetLook(record: record, outfit: outfit) }

    /// 記録の組み込みのペット。自作のペットなら `nil`（絵が1つなので進化しない）
    var kind: PetKind? {
      CustomPetID(rawValue: petID) == nil ? PetKind(id: petID) : nil
    }

    /// 記念カードに描く、記録のペット（PET-11）
    var cardPet: PetMemoryCard.Pet {
      PetMemoryCard.Pet(
        kind: PetKind(id: petID), custom: CustomPetID(rawValue: petID),
        look: kind == nil ? nil : look)
    }
  }

  /// どのペットの、どの姿か
  struct PetAndLook: Equatable {
    let petID: String
    let look: PetLook
  }

  enum State: Equatable {
    case loading
    case loaded(Snapshot)
    /// 記録を読めない
    case unavailable
  }

  private(set) var state: State = .loading {
    didSet {
      if Self.shown(oldValue) != Self.shown(state) { onLookChange?() }
    }
  }
  /// 画面に出すペットの姿が変わったとき（読み込み・選び直し・進化・見た目の変更）に呼ぶ。画面の隅のペットを描き直させる
  @ObservationIgnored var onLookChange: (@MainActor () -> Void)?
  /// 失敗した操作
  enum Failure: Equatable {
    /// 「育成の記録を消す」
    case removal
    /// 進化と、見た目の姿の変更
    case change
    /// たまごを手に入れる・かえす（PET-07）
    case egg
    /// 着せ替え・アイテムの交換・おやつ（PET-08）
    case item
    /// ミッションと実績の報酬の受け取り（PET-09）
    case goal
    /// 部屋（PET-10）
    case room
  }

  /// 直前の操作に失敗したか。次の操作か読み直しで消える
  private(set) var failure: Failure?
  /// 直前の進化。読み直し・見た目の変更で消える
  private(set) var evolution: PetAndLook?
  /// たまごの操作の結果（PET-07）
  enum EggNotice: Equatable {
    case obtained(PetEggKind)
    /// 生まれたペットの識別子
    case hatched(String)
  }

  /// アイテムとおやつの操作の結果（PET-08）
  enum ItemNotice: Equatable {
    case purchased(PetItem)
    /// あげたペットと、あげた後の親密度。選び直した後に、別のペットの結果として出さないため
    case fed(PetSnack, petID: String, bond: Int)
  }

  /// 報酬を受け取った結果（PET-09）
  enum GoalNotice: Equatable {
    case achievement(PetAchievement)
    case mission(PetMission)
    /// 季節のイベントで受け取ったもの（PET-11）
    case season(PetSeasonReward)
    /// 画面に出した後に季節のイベントの期間が終わり、受け取れなかった
    case seasonEnded(PetSeason)
    /// 画面に出した後に日か週が変わり、受け取れなかった
    case expired(PetMission)
  }

  /// 直前の報酬の受け取りの結果。次の操作か読み直しで消える
  private(set) var goalNotice: GoalNotice?
  /// 直前のアイテムとおやつの操作の結果。次の操作か読み直しで消える
  private(set) var itemNotice: ItemNotice?
  /// 部屋の模様替えの途中の状態（PET-10）。ほかの画面へ移っても続けられるように、ここに持つ
  var roomEditor: PetRoomEditor?
  /// 直前のたまごの操作の結果。次の操作か読み直しで消える
  private(set) var eggNotice: EggNotice?

  private let settings: @MainActor () -> AppSettings
  private let openStore: @Sendable () async throws -> PetGrowthStore
  private let calendar: Calendar
  private let now: @Sendable () -> Date
  /// 最後に頼んだ仕事。次の仕事はこれが終わってから始める
  private var lastJob: Task<Void, Never>?

  /// - Parameters:
  ///   - settings: 保存済みの最新の設定。頼まれるたびに読む
  ///   - calendar: 日の区切りに使う暦
  init(
    settings: @escaping @MainActor () -> AppSettings,
    openStore: @escaping @Sendable () async throws -> PetGrowthStore,
    calendar: Calendar, now: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.settings = settings
    self.openStore = openStore
    self.calendar = calendar
    self.now = now
  }

  /// 音声入力を入力先へ入れ終えたときに呼ぶ。待たずに戻る。ペットがオフなら何も残さない
  func recordInput(characterCount: Int) {
    let settings = settings()
    guard settings.petEnabled, characterCount > 0, let day = UsageDate(now(), in: calendar) else {
      return
    }
    let petID = Self.recordID(settings.petID)
    enqueue { store in
      try store.recordInput(characterCount: characterCount, petID: petID, on: day)
    }
  }

  /// 選んでいるペットの育ち具合を読み直す。起動時・画面を開いたとき・ペットを選び直したときに呼ぶ
  func reload() async {
    clearNotices()
    enqueue { _ in }
    await lastJob?.value
  }

  /// 選んでいるペット（`petID`）の姿。そのペットの記録をまだ読んでいなければ `nil`。自作のペットも `nil`
  func look(for petID: String) -> PetLook? {
    guard let shown = Self.shown(state), shown.petID == Self.recordID(petID) else { return nil }
    return shown.look
  }

  private static func shown(_ state: State) -> PetAndLook? {
    guard case .loaded(let snapshot) = state, snapshot.kind != nil else { return nil }
    return PetAndLook(petID: snapshot.petID, look: snapshot.look)
  }

  /// 次の段階へ進める（PET-06）。条件に届いていなければ何も変わらない
  /// - Parameters:
  ///   - petID: 画面に出している記録のペット（`Snapshot.petID`）。選び直した直後に、別のペットを進めないため
  ///   - stage: 画面に出している今の段階
  func evolve(petID: String, from stage: PetStage) async {
    clearNotices()
    let day = UsageDate(now(), in: calendar)
    enqueue(
      { store in
        guard let record = try store.evolve(petID: petID, from: stage) else { return }
        Self.addEvent(.evolved(petID: petID, stage: record.growth.stage), on: day, to: store)
      }, onFailure: { $0.failure = .change })
    await lastJob?.value
    if case .loaded(let snapshot) = state, snapshot.petID == petID,
      snapshot.record.growth.stage > stage
    {
      evolution = PetAndLook(petID: petID, look: snapshot.look)
    }
  }

  /// 見た目を `stage` の段階の姿にする（PET-06）。レベル・親密度・段階は変わらない
  /// - Parameter petID: 画面に出している記録のペット
  func show(_ stage: PetStage, petID: String) async {
    clearNotices()
    enqueue({ try $0.show(stage, petID: petID) }, onFailure: { $0.failure = .change })
    await lastJob?.value
  }

  private func clearNotices() {
    failure = nil
    evolution = nil
    eggNotice = nil
    itemNotice = nil
    goalNotice = nil
  }

  /// できごとを日記に残す（PET-11）。残せなくても、済んだ操作は失敗にしない
  private nonisolated static func addEvent(
    _ event: PetEvent, on day: UsageDate?, to store: PetGrowthStore
  ) {
    guard let day else { return }
    try? store.addEvent(event, on: day)
  }

  /// 実績の報酬を受け取る（PET-09）。届いていない・もう受け取ったときは何も変わらない
  func claim(_ achievement: PetAchievement) async {
    guard let today = UsageDate(now(), in: calendar) else { return }
    clearNotices()
    enqueue(
      { try $0.claim(achievement, today: today) },
      onSuccess: { $0.finishClaim(as: $1 ? .achievement(achievement) : nil) },
      onFailure: { $0.failure = .goal })
    await lastJob?.value
  }

  /// ミッションの報酬を受け取る（PET-09）。届いていない・もう受け取ったときは何も変わらない
  /// - Parameter petID: 経験値を足す、画面に出している記録のペット
  func claim(_ mission: PetMission, petID: String) async {
    guard let today = UsageDate(now(), in: calendar) else { return }
    var isExpired = false
    if case .loaded(let snapshot) = state, let day = snapshot.day {
      isExpired = mission.isWeekly ? day.monday != today.monday : day != today
    }
    clearNotices()
    enqueue(
      { try $0.claim(mission, petID: petID, today: today) },
      onSuccess: { [isExpired] in
        $0.finishClaim(as: $1 ? .mission(mission) : isExpired ? .expired(mission) : nil)
      },
      onFailure: { $0.failure = .goal })
    await lastJob?.value
  }

  /// 続けて押した2回目が断られても（`nil`）、1回目の結果は残す
  private func finishClaim(as notice: GoalNotice?) {
    guard let notice else { return }
    failure = nil
    goalNotice = notice
  }

  /// 季節のイベントの報酬を受け取る（PET-11）。届いていない・もう受け取った・期間が終わったときは何も変わらない
  func claim(_ mission: PetSeasonMission, in season: PetSeason) async {
    guard let today = UsageDate(now(), in: calendar) else { return }
    let hasEnded = PetSeason.current(on: today) != season
    clearNotices()
    enqueue(
      { try $0.claim(mission, in: season, today: today) },
      onSuccess: {
        $0.finishClaim(as: $1.map(GoalNotice.season) ?? (hasEnded ? .seasonEnded(season) : nil))
      },
      onFailure: { $0.failure = .goal })
    await lastJob?.value
  }

  /// 次に開く季節のイベント（PET-11）
  var nextSeason: PetSeason? {
    UsageDate(now(), in: calendar).flatMap(PetSeason.next(after:))
  }

  /// アイテムをポイントと交換する（PET-08）。足りなければ何も変わらない
  func purchase(_ item: PetItem) async {
    clearNotices()
    let day = UsageDate(now(), in: calendar)
    enqueue(
      { store in
        let done = try store.purchase(item)
        if done { Self.addEvent(.item(item), on: day, to: store) }
        return done
      },
      onSuccess: { model, done in if done { model.itemNotice = .purchased(item) } },
      onFailure: { $0.failure = .item })
    await lastJob?.value
  }

  /// アイテムを付け外しする（PET-08）
  /// - Parameter petID: 画面に出している記録のペット
  func setItem(_ item: PetItem, isEquipped: Bool, petID: String) async {
    clearNotices()
    enqueue(
      { store in
        if isEquipped {
          try store.equip(item, petID: petID)
        } else {
          try store.unequip(item.slot, petID: petID)
        }
      }, onFailure: { $0.failure = .item })
    await lastJob?.value
  }

  /// おやつをあげる（PET-08）。足りない・親密度が上限なら何も変わらない
  /// - Parameter petID: 画面に出している記録のペット
  func feed(_ snack: PetSnack, petID: String) async {
    clearNotices()
    enqueue(
      { store in
        try store.feed(snack, petID: petID) ? store.record(for: petID).growth.bond : nil
      },
      // 続けて押した2回目が足りずに断られても、1回目の結果は残す
      onSuccess: { model, bond in
        if let bond { model.itemNotice = .fed(snack, petID: petID, bond: bond) }
      },
      onFailure: { $0.failure = .item })
    await lastJob?.value
  }

  /// 模様替えの途中で、家具をポイントと交換する（PET-10）。足りなければ何も変わらない
  func purchase(_ furniture: PetFurniture) async {
    clearNotices()
    let day = UsageDate(now(), in: calendar)
    enqueue(
      { store in
        let done = try store.purchase(furniture)
        if done { Self.addEvent(.furniture(furniture), on: day, to: store) }
        return done
      },
      onSuccess: { model, done in
        let name = furniture.displayName
        model.roomEditor?.notify(
          done ? "\(name)と交換しました。押すと置けます" : "\(name)と交換できませんでした。ポイントを確かめてください",
          isFailure: !done)
      },
      onFailure: {
        $0.roomEditor?.notify("交換できませんでした。もう一度試してください", isFailure: true)
      })
    await lastJob?.value
  }

  /// 模様替えした部屋を残して終える（PET-10）。残せなければ、途中の状態のまま知らせる
  /// - Returns: 残して終えたか
  func saveRoom() async -> Bool {
    guard let room = roomEditor?.startSaving() else { return false }
    clearNotices()
    enqueue(
      { try $0.save(room) },
      onSuccess: { model, done in
        if done { model.roomEditor = nil } else { model.roomEditor?.failSaving() }
      },
      onFailure: { $0.roomEditor?.failSaving() })
    await lastJob?.value
    return roomEditor == nil
  }

  /// ペットを部屋に入れるか、部屋から出す（PET-10）
  func setInRoom(_ isInRoom: Bool, petID: String) async {
    clearNotices()
    enqueue(
      { try $0.setInRoom(isInRoom, petID: petID) },
      // 続けて押した1回目だけが失敗したときは、2回目が済んだら知らせを消す
      onSuccess: { model, _ in if model.failure == .room { model.failure = nil } },
      onFailure: { $0.failure = .room })
    await lastJob?.value
  }

  /// 出会ったペット（PET-07）。まだ読んでいなければ空
  var metPetIDs: Set<String> {
    if case .loaded(let snapshot) = state { snapshot.eggs.metPetIDs } else { [] }
  }

  /// たまごを手に入れる（PET-07）。条件に届いていなければ何も変わらない
  func obtainEgg(_ kind: PetEggKind) async {
    clearNotices()
    enqueue(
      { try $0.obtainEgg(kind) },
      onSuccess: { model, obtained in model.eggNotice = obtained ? .obtained(kind) : nil },
      onFailure: { $0.failure = .egg })
    await lastJob?.value
  }

  /// たまごをかえす（PET-07）。まだかえらなければ何も変わらない
  func hatch(_ egg: PetEgg) async {
    clearNotices()
    let day = UsageDate(now(), in: calendar)
    enqueue(
      { store in
        let petID = try store.hatchEgg(id: egg.id)
        if let petID { Self.addEvent(.hatched(petID: petID), on: day, to: store) }
        return petID
      },
      onSuccess: { model, petID in model.eggNotice = petID.map(EggNotice.hatched) },
      onFailure: { $0.failure = .egg })
    await lastJob?.value
  }

  /// 育成の記録をすべて消す（「育成の記録を消す」）。使用量の統計・ペットの設定・自作の画像は消さない
  func removeAll() async {
    clearNotices()
    // 先に頼んだ操作の結果も、消し終えたら残さない。交換した家具も消えるので、模様替えの途中なら終える
    enqueue(
      { try $0.removeAll() },
      onSuccess: { model, _ in
        model.clearNotices()
        model.roomEditor = nil
      },
      onFailure: { $0.failure = .removal })
    await lastJob?.value
  }

  /// 記録する先のペット。自作のペットの形でも組み込みの種類でもない識別子は、既定のねこにする
  private static func recordID(_ petID: String) -> String {
    CustomPetID(rawValue: petID)?.rawValue ?? PetKind(id: petID).rawValue
  }

  /// 前の仕事の後に `job` を行い、終わったら画面の値を読み直す
  private func enqueue<Value: Sendable>(
    _ job: @escaping @Sendable (PetGrowthStore) throws -> Value,
    onSuccess: @escaping @MainActor (PetGrowthModel, Value) -> Void = { _, _ in },
    onFailure: @escaping @MainActor (PetGrowthModel) -> Void = { _ in }
  ) {
    let previous = lastJob
    let openStore = openStore
    lastJob = Task {
      await previous?.value
      // 読み直すのは、仕事を始める時点で選んでいるペットと今日
      let petID = Self.recordID(settings().petID)
      let today = UsageDate(now(), in: calendar)
      let result = await Task.detached(priority: .utility) {
        () -> (value: Value?, snapshot: Snapshot?) in
        guard let store = try? await openStore() else { return (nil, nil) }
        let value = try? job(store)
        return (value, try? Self.snapshot(store, petID: petID, today: today))
      }.value
      if let value = result.value { onSuccess(self, value) } else { onFailure(self) }
      state = result.snapshot.map(State.loaded) ?? .unavailable
    }
  }

  private nonisolated static func snapshot(
    _ store: PetGrowthStore, petID: String, today: UsageDate?
  ) throws -> Snapshot {
    let day = try today.flatMap { try store.days(from: $0, through: $0).first }
    let outfits = try store.outfits()
    return Snapshot(
      petID: petID, record: try store.record(for: petID), eggs: try store.eggProgress(),
      records: try store.records(), day: today,
      todayCharacters: day?.characterCount ?? 0, todayInputs: day?.inputCount ?? 0,
      items: try store.itemProgress(), outfit: outfits[petID] ?? [],
      goals: try today.map(store.goalProgress) ?? PetGoalProgress(),
      room: try store.room(), roomPetIDs: try store.roomPetIDs(),
      outfits: outfits,
      diary: try today.flatMap { today in
        try today.startOfPreviousMonth.map { try store.diary(from: $0, through: today) }
      } ?? [],
      season: try today.flatMap(store.seasonProgress),
      activity: try today.map { today in
        let empty = PetActivity(records: [], today: today)
        let records = try empty.days.first.map { try store.days(from: $0.day, through: today) }
        return PetActivity(records: records ?? [], today: today)
      })
  }
}

extension PetStage {
  /// 画面に出す名前
  var displayName: String {
    switch self {
    case .baby: "幼体"
    case .growing: "成長期"
    case .mature: "成熟期"
    case .final: "最終進化"
    }
  }
}
