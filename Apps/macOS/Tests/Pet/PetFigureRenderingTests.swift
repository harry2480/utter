import AppKit
import SwiftUI
import Testing
import UtterCore

/// 組み込みのペットの描画（PET-02, #318, #330）
@MainActor
struct PetFigureRenderingTests {
  private let side = 64

  /// 描いた絵の画素（RGBA）。描けなければ `nil`
  private func pixels(_ kind: PetKind, _ mood: PetMood, look: PetLook? = nil) -> [UInt8]? {
    let expression = PetAppearance(mood: mood, reduceMotion: true).expression
    return pixels(PetFigureView(kind: kind, expression: expression, look: look))
  }

  private func pixels(_ view: some View) -> [UInt8]? {
    let renderer = ImageRenderer(
      content: view.frame(width: Double(side), height: Double(side)))
    renderer.scale = 1
    guard let image = renderer.cgImage else { return nil }
    var buffer = [UInt8](repeating: 0, count: side * side * 4)
    let drawn = buffer.withUnsafeMutableBytes { bytes -> Bool in
      guard
        let context = CGContext(
          data: bytes.baseAddress, width: side, height: side, bitsPerComponent: 8,
          bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
      else { return false }
      context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
      return true
    }
    return drawn ? buffer : nil
  }

  /// 不透明に近い画素の割合
  private func coverage(_ pixels: [UInt8]) -> Double {
    let alphas = stride(from: 3, to: pixels.count, by: 4).map { pixels[$0] }
    return Double(alphas.filter { $0 > 128 }.count) / Double(alphas.count)
  }

  @Test("全種類 × 全状態を描け、枠の多くを埋める", arguments: PetKind.allCases)
  func drawsEveryMood(kind: PetKind) throws {
    for mood in PetMood.allCases {
      let drawn = try #require(pixels(kind, mood))
      #expect(coverage(drawn) > 0.3, "\(kind) \(mood)")
    }
  }

  @Test("全種類 × 全状態で、絵が枠の上と左右の端に届かない（動きのはみ出しの上限の前提）", arguments: PetKind.allCases)
  func staysInsideFrame(kind: PetKind) throws {
    expectInsideFrame(try PetMood.allCases.map { try #require(pixels(kind, $0)) }, "\(kind)")
  }

  private static let looks =
    PetStage.allCases.map { PetLook(stage: $0, finalForm: .longTalk) }
    + [PetLook(stage: .final, finalForm: .shortTalk)]

  @Test("PET-06: 段階と最終進化の姿ごとに絵が変わり、枠の上と左右の端に届かない", arguments: PetKind.allCases)
  func stagesLookDifferent(kind: PetKind) throws {
    let images = try Self.looks.map { try #require(pixels(kind, .idle, look: $0)) }
    #expect(Set(images).count == Self.looks.count)
    expectInsideFrame(images, "\(kind)")
    #expect(Set(Self.looks.map(kind.formName)).count == Self.looks.count)
  }

  @Test("PET-08: どの種類でも、アイテムごとに絵が変わり、枠の上と左右の端に届かない", arguments: PetKind.allCases)
  func outfitsLookDifferent(kind: PetKind) throws {
    let looks =
      [PetLook(stage: .mature)] + PetItem.allCases.map { PetLook(stage: .mature, outfit: [$0]) }
    let images = try looks.map { try #require(pixels(kind, .idle, look: $0)) }
    #expect(Set(images).count == looks.count)
    expectInsideFrame(images, "\(kind)")
  }

  @Test("PET-01, PET-08: 体の色を変えても、状態ごとに絵が変わる", arguments: PetKind.allCases)
  func tintedMoodsLookDifferent(kind: PetKind) throws {
    for color in PetItem.allCases where color.slot == .color {
      let look = PetLook(stage: .mature, outfit: [color])
      let images = try PetMood.allCases.map { try #require(pixels(kind, $0, look: look)) }
      #expect(Set(images).count == PetMood.allCases.count, "\(kind) \(color)")
    }
  }

  @Test("PET-08: 服は体の形からはみ出さない", arguments: PetKind.allCases)
  func clothesStayOnBody(kind: PetKind) throws {
    let bare = try #require(pixels(kind, .idle, look: PetLook(stage: .mature)))
    for item in PetItem.allCases where item.slot == .clothes {
      let dressed = try #require(
        pixels(kind, .idle, look: PetLook(stage: .mature, outfit: [item])))
      let outside = stride(from: 3, to: bare.count, by: 4).filter {
        bare[$0] == 0 && dressed[$0] > 0
      }
      #expect(outside.isEmpty, "\(kind) \(item)")
    }
  }

  @Test("PET-08: 服は顔にかからない", arguments: PetKind.allCases)
  func clothesStayBelowFace(kind: PetKind) throws {
    // 目と口が収まる高さ。口のいちばん低い種類に合わせる。ことだまは口が高く、服も上げて着せる
    let rows = kind == .kotodama ? 42 : 48
    func face(_ outfit: Set<PetItem>) throws -> [UInt8] {
      let drawn = try #require(pixels(kind, .idle, look: PetLook(stage: .mature, outfit: outfit)))
      return Array(drawn.prefix(side * rows * 4))
    }
    let bare = try face([])
    for item in PetItem.allCases where item.slot == .clothes {
      #expect(try face([item]) == bare, "\(kind) \(item)")
    }
  }

  @Test("PET-06, PET-08: 最終進化で服を着ると、首巻きで隠さずネクタイまで見せる")
  func suitIsVisibleOnFinalForm() throws {
    let drawn = try #require(
      pixels(.cat, .idle, look: PetLook(stage: .final, finalForm: .longTalk, outfit: [.suit])))
    // ネクタイの真ん中
    let index = (Int(0.86 * Double(side)) * side + side / 2) * 4
    #expect(drawn[index] > 140)
    #expect(drawn[index + 1] < 130)
  }

  @Test("PET-10: 家具・壁紙・床は、どれも違う絵になり、家具は枠の上と左右の端に届かない")
  func furnitureLooksDifferent() throws {
    let images = try PetFurniture.allCases.map {
      try #require(pixels(PetFurnitureView(furniture: $0, size: Double(side))))
    }
    #expect(Set(images).count == PetFurniture.allCases.count)
    expectInsideFrame(images, "家具")
  }

  @Test("PET-10: 窓は時間帯で空が変わり、照明は夕方と夜に光る")
  func furnitureChangesWithTime() throws {
    func images(_ furniture: PetFurniture) throws -> [[UInt8]] {
      try [PetRoomTime.day, .evening, .night].map {
        try #require(pixels(PetFurnitureView(furniture: furniture, size: Double(side), time: $0)))
      }
    }
    #expect(try Set(images(.window)).count == 3)
    #expect(try Set(images(.bed)).count == 1)
    let lamp = try images(.lamp)
    #expect(lamp[0] != lamp[1])
    #expect(lamp[1] == lamp[2])
  }

  @Test("PET-10: 壁紙と床の模様は、渡した範囲の中だけに描く")
  func surfaceStaysInsideFrame() throws {
    for surface in PetFurniture.allCases where surface.size == 0 {
      let half = Double(side) / 2
      let drawn = try #require(
        pixels(
          Canvas { context, size in
            PetRoomSurface.draw(
              surface, in: CGRect(x: 0, y: half, width: size.width, height: half), unit: 24,
              context: context)
          }))
      let alphas = stride(from: 3, to: drawn.count, by: 4).map { drawn[$0] }
      #expect(alphas.prefix(side * side / 2).allSatisfy { $0 == 0 }, "\(surface)")
      #expect(alphas.suffix(side * side / 2).allSatisfy { $0 == 255 }, "\(surface)")
    }
  }

  @Test("PET-08: 頭に何か付けると、最終進化の頭の飾りを出さない", arguments: PetKind.allCases)
  func headItemHidesFinalOrnament(kind: PetKind) throws {
    // 最終進化の2つの姿は首巻きの色も違うため、首より上だけを比べる
    func head(_ form: PetFinalForm, _ outfit: Set<PetItem>) throws -> [UInt8] {
      let look = PetLook(stage: .final, finalForm: form, outfit: outfit)
      let drawn = try #require(pixels(kind, .idle, look: look))
      expectInsideFrame([drawn], "\(kind) \(form)")
      return Array(drawn.prefix(side * 40 * 4))
    }
    #expect(try head(.longTalk, [.beret]) == head(.shortTalk, [.beret]))
    #expect(try head(.longTalk, [.cushion]) != head(.shortTalk, [.cushion]))
  }

  private func expectInsideFrame(_ images: [[UInt8]], _ comment: Comment) {
    // 下の端は体が枠の近くまであり、端の行にアンチエイリアスがかかるため見ない
    func alpha(_ pixels: [UInt8], x: Int, y: Int) -> UInt8 { pixels[(y * side + x) * 4 + 3] }
    for drawn in images {
      let top = (0..<side).map { alpha(drawn, x: $0, y: 0) }
      let left = (0..<side).map { alpha(drawn, x: 0, y: $0) }
      let right = (0..<side).map { alpha(drawn, x: side - 1, y: $0) }
      #expect((top + left + right).allSatisfy { $0 == 0 }, comment)
    }
  }

  @Test("同じ種類でも、状態ごとに絵が変わる", arguments: PetKind.allCases)
  func moodsLookDifferent(kind: PetKind) throws {
    let images = try PetMood.allCases.map { try #require(pixels(kind, $0)) }
    #expect(Set(images).count == PetMood.allCases.count)
  }

  @Test("種類ごとに絵が違う")
  func kindsLookDifferent() throws {
    let images = try PetKind.allCases.map { try #require(pixels($0, .idle)) }
    #expect(Set(images).count == PetKind.allCases.count)
  }
}
