import SwiftUI
import UtterCore

/// 部屋の絵（PET-10）。幅に合わせて伸び縮みする。様子は下の一覧に文で出すため、読み上げからは外す
struct PetRoomScene: View {
  let room: PetRoom
  let time: PetRoomTime
  let residents: [PetRoomResident]
  let spots: [PetRoomSpot]

  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    Color.clear
      .aspectRatio(Double(PetRoom.width) / Double(PetRoom.height), contentMode: .fit)
      // 高さはいつも幅から決める。まわりの部品と高さを分け合って縮まないように
      .fixedSize(horizontal: false, vertical: true)
      .overlay {
        GeometryReader { proxy in
          content.scaleEffect(proxy.size.width / Double(PetRoom.width), anchor: .topLeading)
        }
      }
      .clipShape(RoundedRectangle(cornerRadius: UtterCornerRadius.card, style: .continuous))
      // もとの大きさより拡大すると線がぼやける
      .frame(maxWidth: Double(PetRoom.width))
      .accessibilityHidden(true)
  }

  private var content: some View {
    ZStack {
      Canvas { context, size in
        let floorTop = Double(PetRoom.floorTop)
        let unit = 120.0
        PetRoomSurface.draw(
          room.wallpaper, in: CGRect(x: 0, y: 0, width: size.width, height: floorTop), unit: unit,
          context: context)
        PetRoomSurface.draw(
          room.flooring,
          in: CGRect(x: 0, y: floorTop, width: size.width, height: size.height - floorTop),
          unit: unit, context: context)
        // 壁と床の境目の板
        context.fill(
          Path(CGRect(x: 0, y: floorTop - 3, width: size.width, height: 6)),
          with: .color(UtterTheme.itemWhite))
      }
      ForEach(room.itemsFromBack, id: \.furniture) { item in
        PetFurnitureView(furniture: item.furniture, size: Double(item.furniture.size), time: time)
          .position(x: Double(item.x), y: Double(item.y))
      }
      // 夜と夕方は、部屋の全体に影をかける
      shade.allowsHitTesting(false)
      ForEach(Array(zip(residents, spots)), id: \.0.id) { resident, spot in
        PetView(
          kind: resident.kind, mood: spot.activity.mood, size: Double(PetRoomSpot.petSize),
          custom: resident.custom, look: resident.look, isAnimated: false
        )
        .overlay(alignment: .topTrailing) {
          if spot.activity == .sleep {
            Text(verbatim: "z z")
              .font(.system(size: 16, weight: .bold, design: .rounded))
              .foregroundStyle(UtterTheme.itemWhite)
              .shadow(color: UtterTheme.petInk, radius: 1)
              .offset(x: 10, y: -4)
          }
        }
        .position(x: Double(spot.x), y: Double(spot.y))
        .zIndex(Double(spot.y))
      }
      .animation(reduceMotion ? nil : .easeInOut(duration: 1.2), value: spots)
    }
    .frame(width: Double(PetRoom.width), height: Double(PetRoom.height))
  }

  private var shade: Color {
    switch time {
    case .day: .clear
    case .evening: UtterTheme.itemOrange.opacity(0.18)
    case .night: time.sky.air.opacity(0.45)
    }
  }
}
