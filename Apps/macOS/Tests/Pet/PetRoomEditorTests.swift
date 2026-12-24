import Foundation
import Testing
import UtterCore
import UtterPersistence

@Suite("ペットの部屋の模様替え")
@MainActor
struct PetRoomEditorTests {
  private func item(_ furniture: PetFurniture, in editor: PetRoomEditor) -> PetRoom.Item? {
    editor.room.items.first { $0.furniture == furniture }
  }

  @Test("PET-10: 置いていない家具は置いて選び、置いてある家具は動かさずに選ぶ。壁紙は貼り替える")
  func chooses() {
    var editor = PetRoomEditor(room: .initial)
    editor.choose(.bed)
    #expect(editor.room == .initial)
    #expect(editor.selected == .bed)
    editor.choose(.lamp)
    #expect(item(.lamp, in: editor) != nil)
    #expect(editor.selected == .lamp)
    editor.choose(.skyWallpaper)
    #expect(editor.room.wallpaper == .skyWallpaper)
    #expect(editor.selected == nil)
    editor.reset()
    #expect(editor.room == .initial)
  }

  @Test("PET-10: ボタンで、ほかの家具を飛び越して部屋の端から端まで動かせる")
  func nudgesPastOthers() throws {
    var editor = PetRoomEditor(room: .initial)
    editor.choose(.bed)
    for _ in 0..<60 { editor.nudge(.right) }
    let right = try #require(item(.bed, in: editor))
    #expect(right.x > 600)
    #expect(editor.message == "ベッドは、これ以上右へ動かせません")
    for _ in 0..<60 { editor.nudge(.left) }
    let left = try #require(item(.bed, in: editor))
    #expect(left.x < 60)
    #expect(editor.room.items.allSatisfy { editor.room.problem(with: $0) == nil })
  }

  @Test("PET-10: ドラッグで置けない場所へ動かすと、縦か横だけ動かし、床の家具は壁に上がらない")
  func dragsAlongEdges() throws {
    var editor = PetRoomEditor(room: PetRoom(items: [PetRoom.Item(.sofa, x: 300, y: 240)]))
    editor.choose(.sofa)
    editor.drag(toX: 400, y: 20)
    #expect(item(.sofa, in: editor) == PetRoom.Item(.sofa, x: 400, y: 240))
    editor.drag(toX: 9_999, y: 250)
    #expect(item(.sofa, in: editor) == PetRoom.Item(.sofa, x: 400, y: 250))
    editor.drag(toX: 9_999, y: 9_999)
    #expect(item(.sofa, in: editor) == PetRoom.Item(.sofa, x: 400, y: 250))
  }

  @Test("PET-10: しまうと選択も外れ、重なる家具がなければ前後は変わらないと知らせる")
  func putsAwayAndReorders() {
    var editor = PetRoomEditor(room: PetRoom(items: [PetRoom.Item(.sofa, x: 300, y: 240)]))
    editor.choose(.sofa)
    let before = editor.room
    editor.reorder(forward: true)
    #expect(editor.room == before)
    #expect(editor.message == "手前に回せる、重なっている家具がありません")
    editor.putAway()
    #expect(editor.room.items.isEmpty)
    #expect(editor.selected == nil)
  }

  @Test("PET-10: 模様替えと交換した家具を残す。まだ使えない家具があれば残さず知らせる")
  func savesRoom() async throws {
    let store = PetGrowthStore(database: try UtterDatabase.inMemory())
    let day = try #require(UsageDate(year: 2026, month: 12, day: 25))
    let model = PetGrowthModel(
      settings: { AppSettings(petEnabled: true) }, openStore: { store },
      calendar: Calendar(identifier: .gregorian))
    var editor = PetRoomEditor(room: .initial)
    editor.choose(.chair)
    #expect(await !model.saveRoom(editor.room))
    #expect(model.failure == .room)
    #expect(try store.room() == .initial)

    // 60 文字で 1 ポイント。いすは 160 ポイント
    try store.recordInput(characterCount: 60 * 200, petID: "cat", on: day)
    await model.purchase(.chair)
    #expect(model.roomNotice == .chair)
    #expect(model.failure == nil)
    #expect(await model.saveRoom(editor.room))
    #expect(try store.room() == editor.room)
    #expect(try store.points() == 40)
  }
}
