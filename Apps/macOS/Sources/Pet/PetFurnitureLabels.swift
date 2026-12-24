import UtterCore

extension PetFurniture {
  /// 画面に出す名前
  var displayName: String {
    switch self {
    case .bed: "ベッド"
    case .sofa: "ソファ"
    case .desk: "デスク"
    case .computer: "パソコン"
    case .plant: "観葉植物"
    case .bookshelf: "本棚"
    case .rug: "ラグ"
    case .trophy: "トロフィー"
    case .lamp: "ランプ"
    case .chair: "いす"
    case .roundTable: "丸テーブル"
    case .starCushion: "星のクッション"
    case .guitar: "ギター"
    case .radio: "ラジオ"
    case .fishTank: "水槽"
    case .kadomatsu: "門松"
    case .pumpkin: "かぼちゃのランタン"
    case .christmasTree: "クリスマスツリー"
    case .window: "窓"
    case .clock: "時計"
    case .picture: "絵"
    case .starMobile: "星のモビール"
    case .windChime: "風鈴"
    case .creamWallpaper: "クリームの壁紙"
    case .skyWallpaper: "空の壁紙"
    case .stripedWallpaper: "しまの壁紙"
    case .nightWallpaper: "夜空の壁紙"
    case .woodFloor: "木の床"
    case .tatamiFloor: "畳"
    case .tileFloor: "タイルの床"
    case .grassFloor: "芝生の床"
    }
  }
}
