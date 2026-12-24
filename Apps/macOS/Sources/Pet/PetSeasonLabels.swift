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
