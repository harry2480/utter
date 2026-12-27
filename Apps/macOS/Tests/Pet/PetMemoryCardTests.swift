import AppKit
import Foundation
import Testing
import UtterCore

@Suite("ペットの記念カード")
@MainActor
struct PetMemoryCardTests {
  private func card(
    characters: Int = 1_200, eventTexts: [String] = ["一", "二", "三", "四", "五"],
    custom: CustomPetID? = nil
  ) throws -> PetMemoryCard {
    let day = try #require(UsageDate(year: 2026, month: 12, day: 5))
    return PetMemoryCard(
      entry: PetDiaryDay(
        day: day, characterCount: characters, inputCount: characters > 0 ? 9 : 0, events: []),
      pet: .init(kind: .cat, custom: custom),
      eventTexts: eventTexts.map { .init(named: $0, nameless: $0) })
  }

  @Test("PET-11: 載せるものを選べ、多いできごとは件数にまとめる")
  func details() throws {
    var card = try card()
    #expect(card.title == "2026年12月5日(土)")
    #expect(card.fileName == "utter-2026-12-05.png")
    #expect(card.details == ["\(1_200.formatted()) 文字・9 回", "一", "二", "三", "ほか 2 件"])
    card.showsAmount = false
    card.showsEvents = false
    #expect(card.details.isEmpty)
    #expect(try self.card(characters: 0, eventTexts: ["一"]).details == ["一"])
  }

  @Test("PET-11: 名前を外すと読み上げにも出さず、自作のペットには番号を載せない")
  func names() throws {
    var card = try card()
    #expect(card.accessibilityText.contains("ねこ"))
    card.showsName = false
    #expect(!card.accessibilityText.contains("ねこ"))
    #expect(try self.card(custom: CustomPetID()).pet.name == nil)
  }

  @Test("PET-11: 自作のペットのカードでも、できごとの文に名前があれば外せる")
  func hasName() throws {
    let custom = CustomPetID()
    #expect(try card().hasName)
    #expect(try !card(custom: custom).hasName)
    var card = PetMemoryCard(
      entry: try self.card().entry, pet: .init(kind: .cat, custom: custom),
      eventTexts: PetMemoryCard.EventText.texts(
        of: [.hatched(petID: "owl")], itemName: { _ in "" }))
    #expect(card.hasName)
    #expect(card.accessibilityText.contains("ふくろう"))
    card.showsName = false
    #expect(!card.accessibilityText.contains("ふくろう"))
  }

  @Test("PET-11: 名前を外すとできごとの文にも名前を入れず、成長のできごとから先に載せる")
  func eventTexts() throws {
    let custom = CustomPetID().rawValue
    let texts = PetMemoryCard.EventText.texts(
      of: [
        .item(.beret), .achievement(.firstInput), .reachedLevel(petID: custom, level: 5),
        .evolved(petID: "cat", stage: .growing), .hatched(petID: "owl"),
      ], itemName: { _ in "ベレー帽" })
    #expect(
      texts.map(\.named) == [
        "レベル 5 になりました", "ねこが成長期に進化しました", "たまごからふくろうが生まれました",
        "実績「はじめの一言」の報酬を受け取りました", "ベレー帽と交換しました",
      ])
    #expect(
      texts.prefix(3).map(\.nameless) == ["レベル 5 になりました", "成長期に進化しました", "たまごがかえりました"])
    var card = PetMemoryCard(
      entry: try self.card().entry, pet: .init(kind: .cat), eventTexts: texts)
    #expect(card.accessibilityText.contains("ねこが成長期"))
    card.showsName = false
    #expect(!card.accessibilityText.contains("ねこ"))
    #expect(!card.accessibilityText.contains("ふくろう"))
  }

  @Test("PET-11: カードのペットは、記録のペットの今の姿にする")
  func snapshotPet() {
    let cat = PetGrowthModel.Snapshot(petID: "cat", outfit: [.beret])
    #expect(cat.cardPet == .init(kind: .cat, look: cat.look))
    let custom = CustomPetID()
    #expect(PetGrowthModel.Snapshot(petID: custom.rawValue).cardPet.custom == custom)
    #expect(PetGrowthModel.Snapshot(petID: custom.rawValue).cardPet.look == nil)
  }

  @Test("PET-11: どの背景と形でも、文字が読める色で画像を書き出せる")
  func rendersEveryStyle() throws {
    var card = try card()
    for background in PetMemoryCard.Background.allCases {
      #expect(SRGBColor.contrastRatio(background.fill, background.text) >= 4.5)
      card.background = background
      for layout in PetMemoryCard.Layout.allCases {
        card.layout = layout
        let data = try #require(card.pngData(customPetImages: .standard))
        let image = try #require(NSBitmapImageRep(data: data))
        #expect(image.pixelsWide == Int(layout.size.width) * 2)
        #expect(image.pixelsHigh == Int(layout.size.height) * 2)
      }
    }
  }
}
