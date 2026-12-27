import Foundation
import UtterCore

/// 日記の画面に出す1日の様子（PET-11）。使った量と育成のできごとだけから決める
extension PetDiaryDay {
  /// 「大事な日」に出すか。成長と実績のあった日
  var isMemorable: Bool {
    events.contains {
      switch $0 {
      case .reachedLevel, .evolved, .hatched, .achievement: true
      case .item, .furniture, .season: false
      }
    }
  }

  /// ペットの一言
  var message: String {
    if events.contains(where: \.isGrowth) { return "今日は特別な日。ずっとおぼえているよ。" }
    if events.contains(where: { if case .achievement = $0 { true } else { false } }) {
      return "目標に届いたね。おめでとう！"
    }
    if events.contains(where: \.isGift) { return "新しいものをもらったよ。ありがとう！" }
    return switch characterCount {
    case ...0: "今日はゆっくり休もうね。"
    case ..<900: "少しだけでも、声が聞けてうれしかった。"
    case ..<1_700: "今日の声も、いい調子だったよ。"
    default: "今日はたくさんお話ししたね！"
    }
  }
}

extension PetEvent {
  var isGrowth: Bool {
    switch self {
    case .reachedLevel, .evolved, .hatched: true
    case .achievement, .item, .furniture, .season: false
    }
  }

  fileprivate var isGift: Bool {
    switch self {
    case .item, .furniture, .season(.item), .season(.furniture): true
    case .reachedLevel, .evolved, .hatched, .achievement, .season(.points): false
    }
  }
}

extension PetEvent {
  /// 画面に出す文
  /// - Parameter petName: 識別子からペットの名前を返す。`nil` なら名前を入れない文にする
  func text(petName: (String) -> String?, itemName: (PetItem) -> String) -> String {
    func subject(_ petID: String) -> String { petName(petID).map { "\($0)が" } ?? "" }
    return switch self {
    case .reachedLevel(let petID, let level): "\(subject(petID))レベル \(level) になりました"
    case .evolved(let petID, .final): "\(subject(petID))最終進化しました"
    case .evolved(let petID, let stage): "\(subject(petID))\(stage.displayName)に進化しました"
    case .hatched(let petID):
      petName(petID).map { "たまごから\($0)が生まれました" } ?? "たまごがかえりました"
    case .achievement(let achievement): "実績「\(achievement.displayName)」の報酬を受け取りました"
    case .item(let item): "\(itemName(item))と交換しました"
    case .furniture(let furniture): "\(furniture.displayName)と交換しました"
    case .season(let reward): "季節のイベントで\(reward.displayName(itemName: itemName))をもらいました"
    }
  }

  /// できごとのペットの名前。自作のペットの番号は削除すると詰まるので、消したペットに番号を付けると別のペットに見える
  static func petName(
    _ petID: String, customPets: [CustomPetID], customName: (CustomPetID) -> String
  ) -> String {
    guard let custom = CustomPetID(rawValue: petID) else { return PetKind(id: petID).displayName }
    return customPets.contains(custom) ? customName(custom) : "削除した自作のペット"
  }
}

extension UsageDate {
  /// 「12月25日(金)」
  var diaryTitle: String {
    guard let date = Calendar(identifier: .gregorian).date(from: components) else {
      return description
    }
    let style = Date.FormatStyle(
      locale: Locale(identifier: "ja_JP"), calendar: Calendar(identifier: .gregorian))
    return date.formatted(style.month().day().weekday())
  }

  /// 先月の1日。日記はここから読む
  var startOfPreviousMonth: UsageDate? {
    month == 1
      ? UsageDate(year: year - 1, month: 12, day: 1)
      : UsageDate(year: year, month: month - 1, day: 1)
  }

  private var components: DateComponents { DateComponents(year: year, month: month, day: day) }
}

/// 月ごとの振り返り（PET-11）
struct PetMonthSummary: Equatable, Identifiable {
  let year: Int
  let month: Int
  let characterCount: Int
  let inputCount: Int
  /// 音声入力をした日の数
  let dayCount: Int
  /// いちばん多く入れた日。同じ量なら新しい日
  let bestDay: PetDiaryDay

  var id: Int { year * 100 + month }

  /// 新しい月から並べる。音声入力のなかった月は出さない
  /// - Parameter days: 新しい順の日記
  static func summaries(of days: [PetDiaryDay]) -> [PetMonthSummary] {
    let months = Dictionary(grouping: days.filter { $0.inputCount > 0 }) {
      $0.day.year * 100 + $0.day.month
    }
    return months.keys.sorted(by: >).compactMap { key in
      guard let days = months[key], let first = days.first else { return nil }
      return PetMonthSummary(
        year: first.day.year, month: first.day.month,
        characterCount: days.reduce(0) { $0 + $1.characterCount },
        inputCount: days.reduce(0) { $0 + $1.inputCount }, dayCount: days.count,
        bestDay: days.reduce(first) { $1.characterCount > $0.characterCount ? $1 : $0 })
    }
  }
}
