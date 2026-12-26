import SwiftUI
import UtterCore
import UtterPersistence

/// 部屋の模様替え（PET-10）。家具を選んで置き、ドラッグかボタンで動かす。「保存」を押すまで部屋は変わらない
struct PetRoomDecorateView: View {
  let model: PetGrowthModel
  let snapshot: PetGrowthModel.Snapshot
  let time: PetRoomTime

  @State private var placement = PetFurniture.Placement.floor
  /// ポイントと交換してよいかを確かめている家具
  @State private var pendingPurchase: PetFurniture?

  var body: some View {
    if let current = model.roomEditor {
      VStack(alignment: .leading, spacing: UtterSpacing.medium) {
        PetRoomScene(
          room: current.room, time: time, residents: [], spots: [], selected: current.selected,
          onDrag: { furniture, x, y in
            if model.roomEditor?.selected != furniture { model.roomEditor?.choose(furniture) }
            model.roomEditor?.drag(toX: x, y: y)
          },
          onSelect: { model.roomEditor?.choose($0) })
        controls(current)
        Text(current.message)
          .font(UtterTypography.caption)
          .foregroundStyle(current.isFailure ? UtterTheme.windowWarning : UtterTheme.windowText)
        Text("ためたポイント \(snapshot.points.formatted())")
          .font(UtterTypography.caption)
          .foregroundStyle(UtterTheme.windowSecondaryText)
        Picker("家具の種類", selection: $placement) {
          ForEach(PetFurniture.Placement.allCases, id: \.self) { Text($0.displayName).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        LazyVGrid(
          columns: [GridItem(.adaptive(minimum: 120), spacing: UtterSpacing.small)],
          spacing: UtterSpacing.small
        ) {
          ForEach(PetFurniture.allCases.filter { $0.placement == placement }, id: \.self) {
            card($0, current: current)
          }
        }
        HStack {
          Button("最初の部屋に戻す") { model.roomEditor?.reset() }
          Spacer()
          Button("やめる") { model.roomEditor = nil }
          Button("保存") {
            Task {
              // 編集の画面は閉じるので、ここで読み上げる
              if await model.saveRoom() {
                AccessibilityNotification.Announcement("部屋を保存しました").post()
              }
            }
          }
          .buttonStyle(.borderedProminent)
        }
      }
      .disabled(current.isSaving)
      // 離れた場所に文が出るだけなので、VoiceOver では読み上げる
      .onChange(of: current.noticeCount) {
        AccessibilityNotification.Announcement(current.message).post()
      }
      .confirmationDialog(
        pendingPurchase.map { "\($0.displayName)と交換しますか？" } ?? "",
        isPresented: Binding(
          get: { pendingPurchase != nil }, set: { if !$0 { pendingPurchase = nil } }),
        presenting: pendingPurchase
      ) { furniture in
        Button("交換する") { Task { await model.purchase(furniture) } }
      } message: { furniture in
        if case .points(let price) = furniture.source {
          Text("\(price.formatted()) ポイントを使います。交換した後は元に戻せません")
        }
      }
    }
  }

  /// 狭いウィンドウでは2段に分ける
  private func controls(_ current: PetRoomEditor) -> some View {
    ViewThatFits(in: .horizontal) {
      HStack {
        moveButtons
        Divider().frame(height: 16)
        orderButtons
      }
      VStack(alignment: .leading) {
        HStack { moveButtons }
        HStack { orderButtons }
      }
    }
    .disabled(current.selected == nil)
  }

  private var moveButtons: some View {
    ForEach(PetRoomEditor.Direction.allCases, id: \.self) { direction in
      Button(direction.displayName) { model.roomEditor?.nudge(direction) }
    }
  }

  @ViewBuilder private var orderButtons: some View {
    Button("手前に回す") { model.roomEditor?.reorder(forward: true) }
    Button("後ろに回す") { model.roomEditor?.reorder(forward: false) }
    Button("しまう") { model.roomEditor?.putAway() }
  }

  private func card(_ furniture: PetFurniture, current: PetRoomEditor) -> some View {
    let isOwned = snapshot.items.owns(furniture)
    let isPlaced = current.room.furniture.contains(furniture)
    let isSelected = current.selected == furniture
    let shape = RoundedRectangle(cornerRadius: UtterCornerRadius.card, style: .continuous)
    let detail =
      isPlaced ? "使っています" : isOwned ? "使えます" : furniture.source.condition(snapshot.items)
    return Button {
      if isOwned { model.roomEditor?.choose(furniture) } else { pendingPurchase = furniture }
    } label: {
      VStack(spacing: UtterSpacing.extraSmall) {
        PetFurnitureView(furniture: furniture, size: 56, time: .day)
          .opacity(isOwned ? 1 : 0.5)
          .accessibilityHidden(true)
        HStack(spacing: UtterSpacing.extraSmall) {
          if isPlaced {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(UtterTheme.windowAccent)
          }
          Text(furniture.displayName).foregroundStyle(UtterTheme.windowText)
        }
        Text(detail)
          .foregroundStyle(UtterTheme.windowSecondaryText)
          .multilineTextAlignment(.center)
      }
      .font(UtterTypography.caption)
      .padding(UtterSpacing.small)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
      .background(UtterTheme.windowCard, in: shape)
      .overlay(
        shape.strokeBorder(
          isSelected ? UtterTheme.windowAccent : UtterTheme.windowStroke,
          lineWidth: isSelected ? 2 : 1)
      )
      .contentShape(shape)
    }
    .buttonStyle(.plain)
    .disabled(!isOwned && !snapshot.items.canPurchase(furniture))
    .accessibilityLabel(furniture.displayName)
    .accessibilityValue(detail)
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }
}

extension PetFurniture.Placement {
  fileprivate var displayName: String {
    switch self {
    case .floor: "床に置く"
    case .wall: "壁に掛ける"
    case .wallpaper: "壁紙"
    case .flooring: "床"
    }
  }
}
