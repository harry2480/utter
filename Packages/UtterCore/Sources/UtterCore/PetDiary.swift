/// 日記に載せる育成のできごと（PET-11）。話した内容・入力先・時刻は持たない
public enum PetEvent: Hashable, Sendable {
  /// `level` は `levelStep` の倍数だけ
  case reachedLevel(petID: String, level: Int)
  case evolved(petID: String, stage: PetStage)
  case hatched(petID: String)
  /// 実績の報酬を受け取った
  case achievement(PetAchievement)
  /// ポイントと交換した
  case item(PetItem)
  case furniture(PetFurniture)
  /// 季節のイベントの報酬を受け取った
  case season(PetSeasonReward)

  /// 日記に載せるレベルの間隔
  public static let levelStep = 5

  /// `old` から `new` に上がったときに載せるレベル。区切りを越えていなければ nil
  public static func milestone(from old: Int, to new: Int) -> Int? {
    let level = new / levelStep * levelStep
    return level > old ? level : nil
  }
}

/// 日記の1日分（PET-11）。その日の音声入力の量と、育成のできごと
public struct PetDiaryDay: Hashable, Sendable {
  public let day: UsageDate
  public let characterCount: Int
  public let inputCount: Int
  /// 起きた順
  public let events: [PetEvent]

  public init(day: UsageDate, characterCount: Int, inputCount: Int, events: [PetEvent]) {
    self.day = day
    self.characterCount = characterCount
    self.inputCount = inputCount
    self.events = events
  }
}
