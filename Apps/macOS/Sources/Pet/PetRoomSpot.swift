import UtterCore
import UtterPersistence

/// 部屋でのペットの過ごし方（PET-10）。見た目だけで、育成には関係しない
enum PetRoomActivity: Hashable {
  case stroll, sleep, sofa, work, read, rug

  /// 過ごすのに使う家具。なければ部屋のどこででもできる
  var furniture: PetFurniture? {
    switch self {
    case .stroll: nil
    case .sleep: .bed
    case .sofa: .sofa
    case .work: .desk
    case .read: .bookshelf
    case .rug: .rug
    }
  }

  /// 画面に出す文
  var displayName: String {
    switch self {
    case .stroll: "散歩しています"
    case .sleep: "ベッドで眠っています"
    case .sofa: "ソファに座っています"
    case .work: "デスクで作業しています"
    case .read: "本を読んでいます"
    case .rug: "ラグでくつろいでいます"
    }
  }

  /// 眠っているときと作業しているときは、目を細めた顔にする
  var mood: PetMood { self == .sleep || self == .work ? .recognizing : .idle }
}

/// 部屋のどこで何をしているか。`x`・`y` は `PetRoom` と同じ座標で、ペットの絵の中心
struct PetRoomSpot: Equatable {
  /// 部屋に描くペットの一辺
  static let petSize = 76

  let activity: PetRoomActivity
  let x: Int
  let y: Int

  /// `count` 匹の居場所を決める。1つの家具は1匹だけが使い、あふれた分は散歩する
  /// - Parameter turn: 「過ごし方を変える」を押した回数。同じ値なら同じ居場所になる
  static func spots(count: Int, in room: PetRoom, time: PetRoomTime, turn: Int) -> [PetRoomSpot] {
    let places = room.items.reduce(into: [PetFurniture: PetRoom.Item]()) { $0[$1.furniture] = $1 }
    let choices = [PetRoomActivity.sleep, .stroll, .sofa, .rug, .work, .read].filter {
      $0.furniture.map { places[$0] != nil } ?? true
    }
    var activities = (0..<count).map { index in
      index < choices.count ? choices[(index + turn) % choices.count] : .stroll
    }
    // 夜は、だれかが必ずベッドで眠る。1匹だけのときは、過ごし方を変えられるようそのままにする
    if time == .night, places[.bed] != nil, count > 1, !activities.contains(.sleep) {
      activities[0] = .sleep
    }
    var strollers = 0
    return activities.map { activity in
      guard let item = activity.furniture.flatMap({ places[$0] }) else {
        defer { strollers += 1 }
        // 左右と奥行きをずらして並べる
        return PetRoomSpot(
          activity: activity, x: 60 + (strollers * 230 + turn * 170) % 620,
          y: 292 - strollers % 3 * 14)
      }
      let (dx, dy) =
        switch activity {
        case .sleep: (0, -12)
        case .sofa: (0, -8)
        case .work: (0, 30)
        // 本棚の前に立つ。右の端に寄せてあっても隠れないよう、左にずらす
        case .read: (-60, 24)
        case .rug, .stroll: (0, 4)
        }
      let half = petSize / 2
      return PetRoomSpot(
        activity: activity, x: min(max(item.x + dx, half), PetRoom.width - half),
        y: min(item.y + dy, PetRoom.height - half - 4))
    }
  }
}

extension PetRoomTime {
  /// 今の時刻（0〜23時）に合う時間帯
  init(hour: Int) {
    self =
      switch hour {
      case 5..<16: .day
      case 16..<19: .evening
      default: .night
      }
  }

  var displayName: String {
    switch self {
    case .day: "昼"
    case .evening: "夕方"
    case .night: "夜"
    }
  }
}

/// 部屋に出すペット
struct PetRoomResident: Identifiable, Equatable {
  let id: String
  let name: String
  /// 組み込みのペットの姿。自作のペットは画像で描くので `nil`
  let look: PetLook?

  var kind: PetKind { PetKind(id: id) }
  var custom: CustomPetID? { CustomPetID(rawValue: id) }
}

extension PetGrowthModel.Snapshot {
  /// 部屋に入れられるペット。育成の記録があるペットと、今選んでいるペットと、もう部屋にいるペット
  /// - Parameter customPets: 今ある自作のペット。消したものは記録が残っていても出さない
  func roomCandidates(
    customPets: [CustomPetID], customName: (CustomPetID) -> String
  ) -> [PetRoomResident] {
    let ids = Set(records.keys).union(roomPetIDs).union([petID])
    let kinds = PetKind.allCases.filter { ids.contains($0.rawValue) }.map { kind in
      PetRoomResident(
        id: kind.rawValue, name: kind.displayName,
        look: PetLook(
          record: records[kind.rawValue] ?? PetGrowthRecord(),
          outfit: outfits[kind.rawValue] ?? []))
    }
    return kinds
      + customPets.filter { ids.contains($0.rawValue) }.map {
        PetRoomResident(id: $0.rawValue, name: customName($0), look: nil)
      }
  }
}
