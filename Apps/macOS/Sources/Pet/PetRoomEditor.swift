import UtterCore

/// 模様替えの途中の状態（PET-10）。保存するまで部屋には反映しない
struct PetRoomEditor: Equatable {
  enum Direction: CaseIterable {
    case left, right, up, down

    var displayName: String {
      switch self {
      case .left: "左へ"
      case .right: "右へ"
      case .up: "上へ"
      case .down: "下へ"
      }
    }

    fileprivate var step: (x: Int, y: Int) {
      switch self {
      case .left: (-1, 0)
      case .right: (1, 0)
      case .up: (0, -1)
      case .down: (0, 1)
      }
    }
  }

  private(set) var room: PetRoom
  /// 動かす家具。部屋に置いてあるものだけを選べる
  private(set) var selected: PetFurniture?
  /// 直前の操作の結果
  private(set) var message = "家具を押して選び、ドラッグかボタンで動かします"
  private(set) var isFailure = false
  /// 知らせた回数。同じ文が続いても読み上げられるように数える
  private(set) var noticeCount = 0

  init(room: PetRoom) { self.room = room }

  var selectedItem: PetRoom.Item? { room.items.first { $0.furniture == selected } }

  /// 操作の結果を知らせる
  mutating func notify(_ text: String, isFailure: Bool = false) {
    message = text
    self.isFailure = isFailure
    noticeCount += 1
  }

  /// 置いてあれば選び、なければ空いている場所に置いて選ぶ。壁紙と床は貼り替える
  mutating func choose(_ furniture: PetFurniture) {
    guard room.furniture.contains(furniture) || room.add(furniture) else {
      notify("\(furniture.displayName)を置ける場所がありません。ほかの家具を動かすか、しまってください")
      return
    }
    selected = furniture.size > 0 ? furniture : nil
    notify("\(furniture.displayName)\(furniture.size > 0 ? "を選んでいます" : "にしました")")
  }

  /// ドラッグした先へ動かす。置けない場所では、縦か横だけでも動かせるだけ動かす
  mutating func drag(toX x: Int, y: Int) {
    guard let item = selectedItem else { return }
    for (x, y) in [(x, y), (x, item.y), (item.x, y)]
    where room.move(item.furniture, toX: x, y: y) == nil { return }
  }

  /// ボタンで少しずつ動かす。ほかの家具があれば、その向こうの空いている場所まで飛び越す
  mutating func nudge(_ direction: Direction) {
    guard let item = selectedItem else { return }
    let (dx, dy) = direction.step
    // ふつうは20ずつ。端の手前では残りの分だけ動かす
    for distance in [20, 10, 5] + Array(stride(from: 30, through: PetRoom.width, by: 10)) {
      let (x, y) = (item.x + dx * distance, item.y + dy * distance)
      if room.move(item.furniture, toX: x, y: y) == nil {
        notify("\(item.furniture.displayName)を\(direction.displayName)動かしました")
        return
      }
    }
    notify("\(item.furniture.displayName)は、これ以上\(direction.displayName)動かせません")
  }

  /// 重なっている家具の手前か後ろへ回す
  mutating func reorder(forward: Bool) {
    guard let selected else { return }
    let side = forward ? "手前" : "後ろ"
    let isMoved = forward ? room.bringForward(selected) : room.sendBackward(selected)
    notify(
      isMoved
        ? "\(selected.displayName)を\(side)に回しました" : "\(side)に回せる、重なっている家具がありません")
  }

  mutating func putAway() {
    guard let selected else { return }
    room.remove(selected)
    self.selected = nil
    notify("\(selected.displayName)をしまいました")
  }

  /// 模様替えをする前の部屋に戻す
  mutating func reset() {
    room = .initial
    selected = nil
    notify("最初の部屋に戻しました")
  }
}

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
    case .window: "窓"
    case .clock: "時計"
    case .picture: "絵"
    case .starMobile: "星のモビール"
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
