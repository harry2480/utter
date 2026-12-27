import SwiftUI
import UtterCore
import UtterPersistence

/// ペット画面の「着せ替え」と「おやつ」（PET-08）。アイテムを付け外しし、ポイントと交換する
struct PetItemSection: View {
  let model: PetGrowthModel
  let snapshot: PetGrowthModel.Snapshot

  @State private var slot = PetItem.Slot.head
  /// ポイントと交換してよいかを確かめているアイテム
  @State private var pendingPurchase: PetItem?

  var body: some View {
    VStack(alignment: .leading, spacing: UtterSpacing.medium) {
      UtterSectionHeader(
        title: "着せ替え",
        subtitle:
          "ためたポイント \(snapshot.points.formatted())。交換したものは、どのペットでも使えます。回数や日数は、ペットを表示している間だけ数えます")
      if let kind = snapshot.kind {
        Picker("付ける場所", selection: $slot) {
          ForEach(PetItem.Slot.allCases, id: \.self) { Text($0.displayName).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        LazyVGrid(
          columns: [GridItem(.adaptive(minimum: 120), spacing: UtterSpacing.small)],
          spacing: UtterSpacing.small
        ) {
          ForEach(PetItem.allCases.filter { $0.slot == slot }, id: \.self) { card($0, kind: kind) }
        }
      } else {
        caption("自分で作ったペットは画像が1つのため、着せ替えできません。組み込みのペットを選ぶと使えます")
      }
      if case .purchased = model.itemNotice, let notice { caption(notice) }
      UtterSectionHeader(title: "おやつ", subtitle: "ポイントと交換してあげると、親密度が増えます")
      UtterCard {
        ForEach(PetSnack.allCases, id: \.self) { snack in
          if snack != PetSnack.allCases.first { UtterCardDivider() }
          snackRow(snack)
        }
      }
      if case .fed = model.itemNotice, let notice { caption(notice) }
    }
    // 離れた場所に文が増えるだけなので、VoiceOver では読み上げる
    .onChange(of: model.itemNotice) {
      if let notice { AccessibilityNotification.Announcement(notice).post() }
    }
    .confirmationDialog(
      pendingPurchase.map { "\($0.displayName)と交換しますか？" } ?? "",
      isPresented: Binding(
        get: { pendingPurchase != nil }, set: { if !$0 { pendingPurchase = nil } }),
      presenting: pendingPurchase
    ) { item in
      Button("交換する") { Task { await model.purchase(item) } }
    } message: { item in
      if case .points(let price) = item.source {
        Text("\(price.formatted()) ポイントを使います。交換した後は元に戻せません")
      }
    }
  }

  private var notice: String? {
    switch model.itemNotice {
    case .purchased(let item): "\(item.displayName)と交換しました。押すと付けられます"
    case .fed(let snack, let petID, let bond) where petID == snapshot.petID:
      "\(snack.displayName)をあげました。親密度は \(bond) です"
    case .fed, nil: nil
    }
  }

  private func card(_ item: PetItem, kind: PetKind) -> some View {
    let isOwned = snapshot.items.owns(item)
    let isEquipped = snapshot.outfit.contains(item)
    let canPurchase = snapshot.items.canPurchase(item)
    let shape = RoundedRectangle(cornerRadius: UtterCornerRadius.card, style: .continuous)
    let detail = isEquipped ? "付けています" : isOwned ? "使えます" : item.source.condition(snapshot.items)
    return Button {
      if isOwned {
        Task { await model.setItem(item, isEquipped: !isEquipped, petID: snapshot.petID) }
      } else {
        pendingPurchase = item
      }
    } label: {
      VStack(spacing: UtterSpacing.extraSmall) {
        PetFigureView(
          kind: kind, expression: PetAppearance(mood: .idle, reduceMotion: true).expression,
          look: PetLook(record: snapshot.record, outfit: [item])
        )
        .frame(width: PetSize.medium.points, height: PetSize.medium.points)
        .opacity(isOwned ? 1 : 0.5)
        .accessibilityHidden(true)
        HStack(spacing: UtterSpacing.extraSmall) {
          if isEquipped {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(UtterTheme.windowAccent)
          }
          Text(item.displayName).foregroundStyle(UtterTheme.windowText)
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
          isEquipped ? UtterTheme.windowAccent : UtterTheme.windowStroke,
          lineWidth: isEquipped ? 2 : 1)
      )
      .contentShape(shape)
    }
    .buttonStyle(.plain)
    .disabled(!isOwned && !canPurchase)
    .accessibilityLabel(item.displayName)
    .accessibilityValue(detail)
    .accessibilityAddTraits(isEquipped ? .isSelected : [])
  }

  private func snackRow(_ snack: PetSnack) -> some View {
    // 上限の近くでは、上限までしか増えない
    let gain = min(snack.bond, PetGrowth.maximumBond - snapshot.record.growth.bond)
    let isFull = gain <= 0
    return UtterSettingRow(
      title: snack.displayName,
      detail: isFull ? "親密度は上限です" : "\(snack.price) ポイント・親密度 +\(gain)"
    ) {
      Button("あげる") { Task { await model.feed(snack, petID: snapshot.petID) } }
        .disabled(isFull || snapshot.points < snack.price)
        .accessibilityLabel("\(snack.displayName)をあげる")
    }
  }

  private func caption(_ text: String) -> some View {
    Text(text)
      .font(UtterTypography.caption)
      .foregroundStyle(UtterTheme.windowText)
  }
}

extension PetItem.Slot {
  fileprivate var displayName: String {
    switch self {
    case .head: "頭"
    case .face: "顔"
    case .hand: "手"
    case .back: "背中"
    case .feet: "足元"
    case .color: "体の色"
    case .clothes: "服"
    case .aura: "オーラ"
    }
  }
}

extension PetSnack {
  fileprivate var displayName: String {
    switch self {
    case .cookie: "クッキー"
    case .dango: "三色だんご"
    case .fish: "おさかな"
    case .cake: "ケーキ"
    }
  }
}

extension PetItem {
  var displayName: String {
    switch self {
    case .strawHat: "麦わら帽子"
    case .headphones: "ヘッドホン"
    case .beret: "ベレー帽"
    case .knitHat: "ニット帽"
    case .wizardHat: "魔法使いの帽子"
    case .crown: "王冠"
    case .santaHat: "サンタ帽"
    case .roundGlasses: "丸メガネ"
    case .sunglasses: "サングラス"
    case .monocle: "片メガネ"
    case .goggles: "ゴーグル"
    case .starGlasses: "星のメガネ"
    case .microphone: "マイク"
    case .coffee: "コーヒー"
    case .book: "本"
    case .laptop: "ノートPC"
    case .balloon: "風船"
    case .umbrella: "傘"
    case .backpack: "リュック"
    case .cape: "マント"
    case .butterflyWings: "ちょうの羽"
    case .angelWings: "天使の羽"
    case .batWings: "こうもりの羽"
    case .cushion: "座布団"
    case .flowerBed: "花だん"
    case .cloud: "雲"
    case .skateboard: "スケートボード"
    case .magicCircle: "魔法陣"
    case .pastelColor: "パステル"
    case .mintColor: "ミント"
    case .nightColor: "夜空"
    case .goldColor: "ゴールド"
    case .hoodie: "パーカー"
    case .raincoat: "レインコート"
    case .suit: "スーツ"
    case .sweater: "セーター"
    case .workVest: "作業ベスト"
    case .kimono: "着物"
    case .lightAura: "光のオーラ"
    case .starAura: "星のオーラ"
    case .fireAura: "炎のオーラ"
    case .noteAura: "音符のオーラ"
    case .rainbowAura: "虹のオーラ"
    case .heartAura: "ハートのオーラ"
    case .petalAura: "桜のオーラ"
    case .moonAura: "月のオーラ"
    case .snowAura: "雪のオーラ"
    }
  }

}

extension PetItem.Source {
  /// まだ使えないアイテム・家具の手に入れ方と、今の値
  func condition(_ progress: PetItemProgress) -> String {
    func text(
      _ title: String, _ goal: Int, _ unit: String, label: String = "今は", now: Int
    ) -> String {
      "\(title) \(goal.formatted()) \(unit)で使えます（\(label) \(now.formatted())）"
    }
    return switch self {
    case .free: "使えます"
    case .points(let price): "\(price.formatted()) ポイント"
    case .inputs(let goal): text("音声入力", goal, "回", now: progress.inputCount)
    case .characters(let goal): text("入力", goal, "文字", now: progress.characterCount)
    case .days(let goal):
      "音声入力をした日が \(goal) 日になると使えます（今は \(progress.dayCount) 日）"
    // 判定に使うのは、今の値ではなく、これまでの最長と、全部のペットでの最大
    case .streak(let goal):
      text("続けて", goal, "日の音声入力", label: "これまでの最長は", now: progress.longestStreak)
    case .bond(let goal):
      text("どれかのペットの親密度", goal, "", label: "いちばん高いペットは", now: progress.maximumBond)
    case .raisedPets(let goal): text("育てたペット", goal, "匹", now: progress.raisedPetCount)
    case .achievements(let goal): text("受け取った実績", goal, "個", now: progress.achievementCount)
    case .season(let season): "\(season.displayName)のイベント（\(season.periodText)）でもらえます"
    }
  }
}
