import SwiftUI
import UtterCore

/// ペット画面の「部屋」（PET-10）。飾った部屋で過ごすペットを見て、部屋に入れるペットを選ぶ
struct PetRoomSection: View {
  let model: PetGrowthModel
  let snapshot: PetGrowthModel.Snapshot
  let customPets: [CustomPetID]
  let customName: (CustomPetID) -> String

  @State private var time = PetRoomTime(hour: Calendar.current.component(.hour, from: Date()))
  /// 「過ごし方を変える」を押した回数
  @State private var turn = 0
  /// 模様替えの途中の状態。していないときは nil
  @State private var editor: PetRoomEditor?

  var body: some View {
    let candidates = snapshot.roomCandidates(customPets: customPets, customName: customName)
    let residents = candidates.filter { snapshot.roomPetIDs.contains($0.id) }
    let spots = PetRoomSpot.spots(
      count: residents.count, in: snapshot.room, time: time, turn: turn)
    VStack(alignment: .leading, spacing: UtterSpacing.medium) {
      UtterSectionHeader(title: "部屋", subtitle: "音声入力で育てたペットを入れられます。画面に出すペットとは別に選べます")
      HStack {
        Picker("時間帯", selection: $time) {
          ForEach(PetRoomTime.allCases, id: \.self) { Text($0.displayName).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        Spacer()
        if editor == nil {
          Button("模様替え") { editor = PetRoomEditor(room: snapshot.room) }
          Button("過ごし方を変える") {
            turn += 1
            // 様子は離れた一覧に出るので、変わったことを読み上げる
            AccessibilityNotification.Announcement("過ごし方を変えました").post()
          }
          .disabled(residents.isEmpty)
        }
      }
      if editor != nil {
        PetRoomDecorateView(model: model, snapshot: snapshot, time: time, editor: $editor)
      } else {
        PetRoomScene(room: snapshot.room, time: time, residents: residents, spots: spots)
        UtterCard {
          ForEach(candidates) { pet in
            if pet != candidates.first { UtterCardDivider() }
            UtterToggleRow(
              title: pet.name,
              detail: residents.firstIndex(of: pet).map { spots[$0].activity.displayName }
                ?? "部屋にいません",
              isOn: Binding(
                get: { snapshot.roomPetIDs.contains(pet.id) },
                set: { isInRoom in Task { await model.setInRoom(isInRoom, petID: pet.id) } }))
          }
        }
      }
    }
  }
}
