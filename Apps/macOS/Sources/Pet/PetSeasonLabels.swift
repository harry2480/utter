import UtterCore

extension PetSeason {
  /// 画面に出す名前
  var displayName: String {
    switch self {
    case .newYear: "お正月"
    case .valentine: "バレンタイン"
    case .cherryBlossom: "お花見"
    case .rainy: "梅雨"
    case .summerFestival: "夏祭り"
    case .moonViewing: "お月見"
    case .halloween: "ハロウィン"
    case .christmas: "クリスマス"
    }
  }

  /// 「12月1日〜12月25日」
  var periodText: String {
    let (start, end) = period
    return "\(start.month)月\(start.day)日〜\(end.month)月\(end.day)日"
  }
}

extension PetSeasonMission {
  var displayName: String {
    switch metric {
    case .inputs: "期間中に音声入力を \(goal) 回する"
    case .characters: "期間中に \(goal.formatted()) 文字を入れる"
    case .days: "期間中に \(goal) 日、音声入力をする"
    }
  }
}

extension PetSeasonReward {
  /// 画面に出す報酬の名前
  func displayName(itemName: (PetItem) -> String) -> String {
    switch self {
    case .item(let item): itemName(item)
    case .furniture(let furniture): furniture.displayName
    case .points(let points): "\(points.formatted()) ポイント"
    }
  }
}
