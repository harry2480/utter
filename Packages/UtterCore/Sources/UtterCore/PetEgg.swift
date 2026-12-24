/// たまごの種類（PET-07）。保存した識別子なので、`rawValue` は変えない
public enum PetEggKind: String, Codable, Hashable, Sendable, CaseIterable {
  /// 森のたまご
  case forest
  /// 空のたまご
  case sky
  /// お祝いのたまご
  case celebration
  /// ことばのたまご
  case word

  /// 手に入れ方。お金は使わない
  public enum Source: Hashable, Sendable {
    /// ためたポイントと交換する
    case points(Int)
    /// 音声入力をした日数が届いたらもらえる
    case days(Int)
    /// 音声入力の回数が届いたらもらえる
    case inputs(Int)
  }

  public var source: Source {
    switch self {
    case .forest: .points(800)
    case .sky: .points(1_200)
    case .celebration: .days(90)
    case .word: .inputs(2_000)
    }
  }

  /// かえるまでに要る音声入力の回数
  public var requiredInputs: Int {
    switch self {
    case .forest, .sky, .celebration: 20
    case .word: 100
    }
  }

  /// 生まれるペットの識別子（組み込みの種類）。まだ出会っていないものが、この順に生まれる
  public var petIDs: [String] {
    switch self {
    case .forest: ["rabbit", "fox"]
    case .sky: ["penguin", "owl"]
    case .celebration: ["dragon"]
    case .word: ["kotodama"]
    }
  }

  /// `petID` のペットが生まれるたまご。最初から選べるペットなら `nil`
  public init?(hatching petID: String) {
    guard let kind = Self.allCases.first(where: { $0.petIDs.contains(petID) }) else { return nil }
    self = kind
  }
}

/// 温めているたまご（PET-07）
public struct PetEgg: Hashable, Sendable, Identifiable {
  public let id: Int64
  public let kind: PetEggKind
  /// 手に入れてからの音声入力の回数。かえるのに要る回数を超えない
  public let inputCount: Int

  public init(id: Int64, kind: PetEggKind, inputCount: Int) {
    self.id = id
    self.kind = kind
    self.inputCount = min(max(0, inputCount), kind.requiredInputs)
  }

  public var canHatch: Bool {
    inputCount >= kind.requiredInputs
  }
}

/// たまごを手に入れられるかを決める値（PET-07）
public struct PetEggProgress: Hashable, Sendable {
  /// ためたポイント
  public var points: Int
  /// 音声入力をした日数
  public var dayCount: Int
  /// 音声入力の回数
  public var inputCount: Int
  /// 育成の記録があるペット
  public var metPetIDs: Set<String>
  /// 温めているたまご
  public var eggs: [PetEgg]

  public init(
    points: Int = 0, dayCount: Int = 0, inputCount: Int = 0, metPetIDs: Set<String> = [],
    eggs: [PetEgg] = []
  ) {
    self.points = points
    self.dayCount = dayCount
    self.inputCount = inputCount
    self.metPetIDs = metPetIDs
    self.eggs = eggs
  }

  /// 次に `kind` から生まれるペット。全部に出会っていれば `nil`
  public func nextPetID(from kind: PetEggKind) -> String? {
    kind.petIDs.first { !metPetIDs.contains($0) }
  }

  /// まだ出会っていないペットの分だけ、たまごが残っているか（温めているたまごの分は除く）
  public func hasRemaining(_ kind: PetEggKind) -> Bool {
    let unmet = kind.petIDs.filter { !metPetIDs.contains($0) }.count
    return unmet > eggs.filter { $0.kind == kind }.count
  }

  /// 今 `kind` を手に入れられるか
  public func canObtain(_ kind: PetEggKind) -> Bool {
    guard hasRemaining(kind) else { return false }
    return switch kind.source {
    case .points(let price): points >= price
    case .days(let count): dayCount >= count
    case .inputs(let count): inputCount >= count
    }
  }
}
