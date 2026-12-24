/// ペットの部屋（PET-10）。家具は1種類につき1つだけ置ける
public struct PetRoom: Hashable, Sendable {
  /// 置いてある家具。`x`・`y` は、左上を原点とした家具の中心
  public struct Item: Hashable, Sendable {
    public let furniture: PetFurniture
    public var x: Int
    public var y: Int
    /// 重なりの順を決める奥行きに足す量。大きいほど手前
    public var layer: Int

    public init(_ furniture: PetFurniture, x: Int, y: Int, layer: Int = 0) {
      self.furniture = furniture
      self.x = x
      self.y = y
      self.layer = layer
    }

    /// 床か壁に付く下の端。ラグは平たいので、絵の枠より上になる
    var bottom: Int {
      y + (furniture == .rug ? furniture.size * 2 / 5 : furniture.size / 2)
    }

    /// 大きいほど手前に描く。ラグはいつもいちばん下に敷く
    var depth: Int { furniture == .rug ? .min : bottom + layer }

    /// 絵の枠が重なるか
    func overlaps(_ other: Item) -> Bool {
      let reach = (furniture.size + other.furniture.size) / 2
      return abs(x - other.x) < reach && abs(y - other.y) < reach
    }
  }

  /// 家具をその場所に置けない理由
  public enum Problem: Hashable, Sendable {
    /// 部屋の外にはみ出す
    case outside
    /// 壁に掛けるものが、床にかかる
    case notOnWall
    /// 床に置くものが、床に付いていない
    case notOnFloor
    case overlaps(PetFurniture)
  }

  public static let width = 740
  public static let height = 340
  /// 壁と床の境目
  public static let floorTop = 200

  public private(set) var items: [Item]
  public private(set) var wallpaper: PetFurniture
  public private(set) var flooring: PetFurniture

  /// 同じ家具は最初の1つだけを使い、床と壁に置けないものは除く。壁紙と床に別のものを渡したときは最初のものにする
  public init(
    items: [Item] = [], wallpaper: PetFurniture = .creamWallpaper,
    flooring: PetFurniture = .woodFloor
  ) {
    var seen: Set<PetFurniture> = []
    self.items = items.filter {
      [.floor, .wall].contains($0.furniture.placement) && seen.insert($0.furniture).inserted
    }
    self.wallpaper = wallpaper.placement == .wallpaper ? wallpaper : .creamWallpaper
    self.flooring = flooring.placement == .flooring ? flooring : .woodFloor
  }

  /// 模様替えをする前の部屋。最初から使える家具だけを置く
  public static let initial = PetRoom(items: [
    Item(.window, x: 200, y: 78), Item(.clock, x: 340, y: 62), Item(.bookshelf, x: 660, y: 200),
    Item(.rug, x: 380, y: 270), Item(.bed, x: 110, y: 232), Item(.desk, x: 520, y: 226),
    Item(.plant, x: 598, y: 236), Item(.sofa, x: 300, y: 228),
  ])

  /// 使っているもの（壁紙と床を含む）
  public var furniture: Set<PetFurniture> {
    Set(items.map(\.furniture)).union([wallpaper, flooring])
  }

  /// 奥から手前へ並べた家具
  public var itemsFromBack: [Item] {
    items.enumerated().sorted { first, second in
      (first.element.depth, first.offset) < (second.element.depth, second.offset)
    }.map(\.element)
  }

  /// `item` をその場所に置けない理由。置けるなら nil
  public func problem(with item: Item) -> Problem? {
    let size = item.furniture.size
    // 絵の枠の左右には余白があるので、少しはみ出してもよい
    let reach = size * 7 / 20
    guard item.x >= reach, item.x + reach <= Self.width, item.y >= size / 2 else { return .outside }
    switch item.furniture.placement {
    case .wall: if item.y + size / 2 > Self.floorTop - 10 { return .notOnWall }
    case .floor:
      if item.bottom < Self.floorTop - 4 || item.bottom > Self.height - 4 { return .notOnFloor }
    case .wallpaper, .flooring: return nil
    }
    guard item.furniture != .rug else { return nil }
    return items.first { other in
      guard other.furniture != item.furniture, other.furniture != .rug,
        other.furniture.placement == item.furniture.placement
      else { return false }
      let sizes = size + other.furniture.size
      if item.furniture.placement == .wall {
        // 壁には奥行きがないので、縦にも横にも離す
        return max(abs(other.x - item.x), abs(other.y - item.y)) * 100 < sizes * 45
      }
      // 奥と手前に置いたものは重なってよい。同じ奥行きで近すぎるものだけを止める
      return abs(other.x - item.x) * 100 < sizes * 27 && abs(other.bottom - item.bottom) < 22
    }.map { .overlaps($0.furniture) }
  }

  /// 家具を空いている場所に置く。壁紙と床は貼り替える
  /// - Returns: 置いたか。もう置いてある・空きがないときは false
  @discardableResult
  public mutating func add(_ furniture: PetFurniture) -> Bool {
    guard !self.furniture.contains(furniture) else { return false }
    let half = furniture.size / 2
    let rows: [Int]
    switch furniture.placement {
    case .wallpaper:
      wallpaper = furniture
      return true
    case .flooring:
      flooring = furniture
      return true
    case .wall: rows = [80, 104, 128]
    case .floor: rows = [330, 306, 282, 258, 234, 210].map { $0 - half }
    }
    // 真ん中から左右へ探す
    for y in rows {
      for offset in stride(from: 0, through: Self.width / 2, by: 10) {
        for x in [Self.width / 2 - offset, Self.width / 2 + offset] {
          let item = Item(furniture, x: x, y: y)
          if problem(with: item) == nil {
            items.append(item)
            return true
          }
        }
      }
    }
    return false
  }

  public mutating func remove(_ furniture: PetFurniture) {
    items.removeAll { $0.furniture == furniture }
  }

  /// 家具を動かす。置けない場所なら動かさない
  /// - Returns: 動かせなかった理由。動かしたとき・置いていないときは nil
  @discardableResult
  public mutating func move(_ furniture: PetFurniture, toX x: Int, y: Int) -> Problem? {
    guard let index = items.firstIndex(where: { $0.furniture == furniture }) else { return nil }
    var item = items[index]
    item.x = x
    item.y = y
    if let problem = problem(with: item) { return problem }
    items[index] = item
    return nil
  }

  /// 重なっている家具を1つ追い越して、手前に出す
  /// - Returns: 順が変わったか。手前に重なる家具がなければ false
  @discardableResult
  public mutating func bringForward(_ furniture: PetFurniture) -> Bool {
    pass(furniture, among: itemsFromBack, by: 1)
  }

  /// 重なっている家具を1つ追い越して、奥へ下げる
  /// - Returns: 順が変わったか。奥に重なる家具がなければ false
  @discardableResult
  public mutating func sendBackward(_ furniture: PetFurniture) -> Bool {
    pass(furniture, among: itemsFromBack.reversed(), by: -1)
  }

  private mutating func pass(
    _ furniture: PetFurniture, among order: [Item], by step: Int
  ) -> Bool {
    guard furniture != .rug, let index = items.firstIndex(where: { $0.furniture == furniture }),
      let next = order.drop(while: { $0.furniture != furniture }).dropFirst()
        .first(where: { $0.furniture != .rug && $0.overlaps(items[index]) })
    else { return false }
    items[index].layer = next.depth + step - items[index].bottom
    return true
  }
}
