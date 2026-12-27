import Foundation

/// 着せ替えのアイテム（PET-08）。保存した識別子なので、`rawValue` は変えない
public enum PetItem: String, Codable, Hashable, Sendable, CaseIterable {
  case strawHat, headphones, beret, knitHat, wizardHat, crown, santaHat
  case roundGlasses, sunglasses, monocle, goggles, starGlasses
  case microphone, coffee, book, laptop, balloon, umbrella
  case backpack, cape, butterflyWings, angelWings, batWings
  case cushion, flowerBed, cloud, skateboard, magicCircle
  case pastelColor, mintColor, nightColor, goldColor
  case hoodie, raincoat, suit, sweater, workVest, kimono
  case lightAura, starAura, fireAura, noteAura, rainbowAura
  case heartAura, petalAura, moonAura, snowAura

  /// 付ける場所。1か所に1つだけ付けられる
  public enum Slot: String, Codable, Hashable, Sendable, CaseIterable {
    case head
    case face
    case hand
    case back
    case feet
    /// 体の色
    case color
    case clothes
    /// 体のまわり
    case aura
  }

  /// 手に入れ方。お金は使わず、使ったアプリと話した言葉も条件にしない
  public enum Source: Hashable, Sendable {
    /// 最初から使える
    case free
    /// ためたポイントと交換する
    case points(Int)
    /// 音声入力の回数
    case inputs(Int)
    /// 入れた文字数
    case characters(Int)
    /// 音声入力をした日数。続いていなくてよい
    case days(Int)
    /// 続けて音声入力をした日数（いちばん長かったとき）
    case streak(Int)
    /// いちばん仲のよいペットの親密度
    case bond(Int)
    /// 音声入力で育てたペットの数
    case raisedPets(Int)
    /// 報酬を受け取った実績の数（PET-09）
    case achievements(Int)
    /// 季節のイベントの報酬として受け取る（PET-11）
    case season(PetSeason)
  }

  public var slot: Slot {
    switch self {
    case .strawHat, .headphones, .beret, .knitHat, .wizardHat, .crown, .santaHat: .head
    case .roundGlasses, .sunglasses, .monocle, .goggles, .starGlasses: .face
    case .microphone, .coffee, .book, .laptop, .balloon, .umbrella: .hand
    case .backpack, .cape, .butterflyWings, .angelWings, .batWings: .back
    case .cushion, .flowerBed, .cloud, .skateboard, .magicCircle: .feet
    case .pastelColor, .mintColor, .nightColor, .goldColor: .color
    case .hoodie, .raincoat, .suit, .sweater, .workVest, .kimono: .clothes
    case .lightAura, .starAura, .fireAura, .noteAura, .rainbowAura, .heartAura, .petalAura,
      .moonAura, .snowAura:
      .aura
    }
  }

  public var source: Source {
    switch self {
    case .strawHat, .roundGlasses, .microphone, .backpack, .cushion, .hoodie: .free
    case .beret: .points(320)
    case .knitHat: .points(280)
    case .wizardHat: .points(850)
    case .sunglasses: .points(350)
    case .monocle: .points(700)
    case .coffee: .points(200)
    case .laptop: .points(950)
    case .cape: .points(520)
    case .flowerBed: .points(260)
    case .cloud: .points(480)
    case .magicCircle: .points(1_800)
    case .pastelColor: .points(300)
    case .nightColor: .points(900)
    case .raincoat: .points(380)
    case .suit: .points(600)
    case .lightAura: .points(300)
    case .starAura: .points(650)
    case .balloon: .inputs(100)
    case .mintColor: .inputs(300)
    case .noteAura: .inputs(1_000)
    case .headphones: .inputs(500)
    case .book: .characters(50_000)
    case .goggles: .characters(200_000)
    case .workVest: .characters(100_000)
    case .goldColor: .characters(1_000_000)
    case .sweater: .days(30)
    case .skateboard: .streak(14)
    case .fireAura: .streak(20)
    case .crown: .streak(30)
    case .angelWings: .bond(90)
    case .butterflyWings: .raisedPets(6)
    case .rainbowAura: .raisedPets(16)
    case .starGlasses: .achievements(12)
    case .kimono: .season(.newYear)
    case .heartAura: .season(.valentine)
    case .petalAura: .season(.cherryBlossom)
    case .umbrella: .season(.rainy)
    case .moonAura: .season(.moonViewing)
    case .batWings: .season(.halloween)
    case .santaHat, .snowAura: .season(.christmas)
    }
  }
}

/// おやつ（PET-08）。ポイントと交換して、その場でペットにあげる
public enum PetSnack: String, Hashable, Sendable, CaseIterable {
  case cookie
  case dango
  case fish
  case cake

  /// 使うポイント
  public var price: Int {
    switch self {
    case .cookie: 30
    case .dango, .fish: 60
    case .cake: 150
    }
  }

  /// 増える親密度
  public var bond: Int {
    switch self {
    case .cookie: 4
    case .dango, .fish: 7
    case .cake: 15
    }
  }
}

/// アイテムを手に入れられるか・持っているかを決める値（PET-08）
public struct PetItemProgress: Hashable, Sendable {
  public var points: Int
  public var inputCount: Int
  public var characterCount: Int
  public var dayCount: Int
  public var longestStreak: Int
  public var maximumBond: Int
  public var raisedPetCount: Int
  /// 報酬を受け取った実績の数
  public var achievementCount: Int
  /// ポイントと交換したか、季節のイベントで受け取ったアイテム
  public var purchased: Set<PetItem>
  /// ポイントと交換したか、季節のイベントで受け取った家具（PET-10）
  public var purchasedFurniture: Set<PetFurniture>

  public init(
    points: Int = 0, inputCount: Int = 0, characterCount: Int = 0, dayCount: Int = 0,
    longestStreak: Int = 0, maximumBond: Int = 0, raisedPetCount: Int = 0,
    achievementCount: Int = 0, purchased: Set<PetItem> = [],
    purchasedFurniture: Set<PetFurniture> = []
  ) {
    self.points = points
    self.inputCount = inputCount
    self.characterCount = characterCount
    self.dayCount = dayCount
    self.longestStreak = longestStreak
    self.maximumBond = maximumBond
    self.raisedPetCount = raisedPetCount
    self.achievementCount = achievementCount
    self.purchased = purchased
    self.purchasedFurniture = purchasedFurniture
  }

  /// 使えるか。条件のあるアイテムは、届いたときから使える。どの条件の値も減らないため、一度使えたら使えなくならない
  public func owns(_ item: PetItem) -> Bool {
    meets(item.source, isPurchased: purchased.contains(item))
  }

  public func owns(_ furniture: PetFurniture) -> Bool {
    meets(furniture.source, isPurchased: purchasedFurniture.contains(furniture))
  }

  private func meets(_ source: PetItem.Source, isPurchased: Bool) -> Bool {
    switch source {
    case .free: true
    case .points, .season: isPurchased
    case .inputs(let count): inputCount >= count
    case .characters(let count): characterCount >= count
    case .days(let count): dayCount >= count
    case .streak(let count): longestStreak >= count
    case .bond(let value): maximumBond >= value
    case .raisedPets(let count): raisedPetCount >= count
    case .achievements(let count): achievementCount >= count
    }
  }

  /// 今ポイントと交換できるか
  public func canPurchase(_ item: PetItem) -> Bool {
    guard case .points(let price) = item.source else { return false }
    return !purchased.contains(item) && points >= price
  }

  public func canPurchase(_ furniture: PetFurniture) -> Bool {
    guard case .points(let price) = furniture.source else { return false }
    return !purchasedFurniture.contains(furniture) && points >= price
  }
}

/// 続けて音声入力をした日数（PET-08）
public enum PetStreak {
  /// いちばん長く続いた日数。`days` の順番と重なりは問わない
  public static func longest(in days: [UsageDate]) -> Int {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    // 暦の日付だけの差なので、端末のタイムゾーンや夏時間によらない
    let numbers = Set(
      days.compactMap { day in
        calendar.date(from: DateComponents(year: day.year, month: day.month, day: day.day))
          .map { Int(($0.timeIntervalSinceReferenceDate / 86_400).rounded()) }
      }
    ).sorted()
    var longest = 0
    var current = 0
    var previous: Int?
    for number in numbers {
      current = previous == number - 1 ? current + 1 : 1
      longest = max(longest, current)
      previous = number
    }
    return longest
  }
}
