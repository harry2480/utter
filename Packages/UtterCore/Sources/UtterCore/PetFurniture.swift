/// 部屋に飾る家具・壁紙・床（PET-10）。保存した識別子なので、`rawValue` は変えない
public enum PetFurniture: String, Codable, Hashable, Sendable, CaseIterable {
  case bed, sofa, desk, computer, plant, bookshelf, rug, trophy, lamp, chair, roundTable
  case starCushion, guitar, radio, fishTank
  case kadomatsu, pumpkin, christmasTree
  case window, clock, picture, starMobile, windChime
  case creamWallpaper, skyWallpaper, stripedWallpaper, nightWallpaper
  case woodFloor, tatamiFloor, tileFloor, grassFloor

  public enum Placement: Hashable, Sendable, CaseIterable {
    case floor
    case wall
    /// 壁一面。1つだけ選ぶ
    case wallpaper
    /// 床一面。1つだけ選ぶ
    case flooring
  }

  public var placement: Placement {
    switch self {
    case .bed, .sofa, .desk, .computer, .plant, .bookshelf, .rug, .trophy, .lamp, .chair,
      .roundTable, .starCushion, .guitar, .radio, .fishTank, .kadomatsu, .pumpkin,
      .christmasTree:
      .floor
    case .window, .clock, .picture, .starMobile, .windChime: .wall
    case .creamWallpaper, .skyWallpaper, .stripedWallpaper, .nightWallpaper: .wallpaper
    case .woodFloor, .tatamiFloor, .tileFloor, .grassFloor: .flooring
    }
  }

  /// 部屋（`PetRoom.width`×`PetRoom.height`）の中での一辺の長さ。壁紙と床は一面なので 0
  public var size: Int {
    switch self {
    case .bed: 130
    case .sofa: 120
    case .desk, .bookshelf, .window: 110
    case .computer: 70
    case .plant: 74
    case .rug: 150
    case .trophy, .starCushion: 60
    case .lamp, .guitar, .picture: 84
    case .chair, .starMobile: 78
    case .roundTable: 96
    case .radio: 62
    case .fishTank: 76
    case .clock: 56
    case .kadomatsu: 84
    case .pumpkin: 70
    case .christmasTree: 130
    case .windChime: 60
    case .creamWallpaper, .skyWallpaper, .stripedWallpaper, .nightWallpaper, .woodFloor,
      .tatamiFloor, .tileFloor, .grassFloor:
      0
    }
  }

  public var source: PetItem.Source {
    switch self {
    case .bed, .sofa, .desk, .plant, .bookshelf, .rug, .lamp, .window, .clock, .creamWallpaper,
      .skyWallpaper, .woodFloor, .tatamiFloor:
      .free
    case .computer: .points(500)
    case .chair: .points(160)
    case .roundTable: .points(240)
    case .starCushion: .points(180)
    case .picture: .points(420)
    case .guitar: .points(560)
    case .fishTank: .points(780)
    case .starMobile: .points(360)
    case .stripedWallpaper, .tileFloor: .points(200)
    case .nightWallpaper: .points(700)
    case .grassFloor: .points(450)
    case .radio: .inputs(400)
    case .trophy: .achievements(10)
    case .kadomatsu: .season(.newYear)
    case .windChime: .season(.summerFestival)
    case .pumpkin: .season(.halloween)
    case .christmasTree: .season(.christmas)
    }
  }
}
