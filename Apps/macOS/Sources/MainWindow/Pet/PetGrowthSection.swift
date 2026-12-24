import SwiftUI
import UtterCore
import UtterPersistence

/// ペット画面の「育ち具合」（PET-05, PET-06）。選んでいるペットのレベル・親密度・進化と、ポイント・今日の量を出す
struct PetGrowthSection: View {
  let model: PetGrowthModel
  let isPetEnabled: Bool

  @State private var isConfirmingRemoval = false

  var body: some View {
    VStack(alignment: .leading, spacing: UtterSpacing.medium) {
      UtterSectionHeader(
        title: "育ち具合",
        subtitle: isPetEnabled
          ? "音声入力をするたびに育ちます。使わない日があっても減りません"
          : "ペットを表示している間の音声入力で育ちます。今はオフのため育ちません")
      switch model.state {
      case .loading:
        ProgressView().controlSize(.small)
      case .unavailable:
        warning("育成の記録を読み込めませんでした")
      case .loaded(let snapshot):
        card(snapshot)
        if let kind = snapshot.kind {
          evolutionCard(kind, snapshot: snapshot)
        }
      }
      if let failure = model.failure {
        warning(failure.message)
      }
      HStack(alignment: .firstTextBaseline) {
        Text("使うのは文字数・回数・日付だけです。話した内容や使ったアプリは記録しません。記録はこの Mac の中だけに残します")
          .font(UtterTypography.caption)
          .foregroundStyle(UtterTheme.windowSecondaryText)
          .fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: UtterSpacing.small)
        Button("育成の記録を消す…", role: .destructive) { isConfirmingRemoval = true }
      }
    }
    // 離れた場所に文が増えるだけなので、VoiceOver では読み上げる
    .onChange(of: model.failure) { _, failure in
      if let failure { AccessibilityNotification.Announcement(failure.message).post() }
    }
    .onChange(of: model.evolution) { _, evolution in
      guard let evolution else { return }
      AccessibilityNotification.Announcement(Self.message(evolution)).post()
    }
    .confirmationDialog("育成の記録を消しますか？", isPresented: $isConfirmingRemoval) {
      Button("消す", role: .destructive) { Task { await model.removeAll() } }
    } message: {
      Text(
        "すべてのペットのレベルと親密度、ポイント、たまご、着せ替え、ミッションと実績、季節のイベント、部屋と家具、日記、日ごとの記録が消え、たまごから生まれたペットも、今選んでいるペットのほかは選べなくなります。元に戻せません。使用量の統計と自作の画像は残ります"
      )
    }
  }

  private func card(_ snapshot: PetGrowthModel.Snapshot) -> some View {
    let growth = snapshot.record.growth
    return UtterCard {
      UtterValueRow(
        title: "レベル", detail: snapshot.kind == nil ? nil : growth.stage.displayName,
        value: "Lv \(growth.level)")
      gauge(
        "次のレベルまで", value: growth.experience, total: growth.experienceForNextLevel,
        text: "あと \((growth.experienceForNextLevel - growth.experience).formatted())")
      UtterCardDivider()
      gauge(
        "親密度", value: growth.bond, total: PetGrowth.maximumBond,
        text: "\(growth.bond) / \(PetGrowth.maximumBond)")
      UtterCardDivider()
      UtterValueRow(title: "ポイント", value: snapshot.points.formatted())
      UtterCardDivider()
      UtterValueRow(
        title: "今日の音声入力",
        value: "\(snapshot.todayCharacters.formatted()) 文字・\(snapshot.todayInputs.formatted()) 回")
    }
  }

  /// 次の進化と、見た目の姿
  private func evolutionCard(
    _ kind: PetKind, snapshot: PetGrowthModel.Snapshot
  ) -> some View {
    let record = snapshot.record
    let stage = record.growth.stage
    return UtterCard {
      if let next = stage.next, let requirement = record.growth.evolutionRequirement {
        // 条件に届くまでは、どの姿になるかを出さずに段階だけを出す
        UtterSettingRow(
          title: "次の進化：\(next.displayName)",
          detail: record.growth.canEvolve
            ? "\(kind.formName(PetLook(stage: next, finalForm: record.finalForm)))に進化できます"
            : "レベル \(requirement.level) と親密度 \(requirement.bond) で進化できます"
        ) {
          Button("進化させる") { Task { await model.evolve(petID: snapshot.petID, from: stage) } }
            .disabled(!record.growth.canEvolve)
        }
      } else {
        UtterSettingRow(title: "次の進化", detail: "最後の姿まで育ちました")
      }
      if let evolution = model.evolution, evolution.petID == snapshot.petID {
        Text(Self.message(evolution))
          .font(UtterTypography.caption)
          .foregroundStyle(UtterTheme.windowText)
          .padding(.bottom, UtterSpacing.small)
      }
      if stage > .baby {
        UtterCardDivider()
        UtterSettingRow(title: "見た目の姿", detail: "前の姿に戻しても、レベルや親密度は変わりません") {
          Picker(
            "見た目の姿",
            selection: Binding(
              get: { record.shownStage },
              set: { stage in Task { await model.show(stage, petID: snapshot.petID) } })
          ) {
            ForEach(PetStage.allCases.filter { $0 <= stage }, id: \.self) {
              Text($0.displayName).tag($0)
            }
          }
          .labelsHidden()
          .fixedSize()
        }
      }
    }
  }

  private static func message(_ evolution: PetGrowthModel.PetAndLook) -> String {
    "\(PetKind(id: evolution.petID).formName(evolution.look))に進化しました。前の姿にも、いつでも戻せます"
  }

  /// 名前と値を1つの要素として読ませる進み具合の棒
  private func gauge(_ title: String, value: Int, total: Int, text: String) -> some View {
    ProgressView(value: Double(value), total: Double(total)) {
      HStack {
        Text(title).foregroundStyle(UtterTheme.windowText)
        Spacer(minLength: UtterSpacing.small)
        Text(text).foregroundStyle(UtterTheme.windowSecondaryText)
      }
      .font(UtterTypography.caption)
    }
    .tint(UtterTheme.windowAccent)
    .padding(.vertical, UtterSpacing.small)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(title)
    .accessibilityValue(text)
  }

  private func warning(_ text: String) -> some View {
    Text(text)
      .font(UtterTypography.caption)
      .foregroundStyle(UtterTheme.windowWarning)
  }
}

extension PetGrowthModel.Failure {
  /// 画面に出し、VoiceOver で読み上げる文
  fileprivate var message: String {
    switch self {
    case .removal: "育成の記録を消せませんでした。もう一度試してください"
    case .egg: "たまごの操作ができませんでした。もう一度試してください"
    case .item: "着せ替えやおやつの操作ができませんでした。もう一度試してください"
    case .goal: "報酬を受け取れませんでした。もう一度試してください"
    case .room: "部屋を変えられませんでした。もう一度試してください"
    case .change: "ペットの姿を変えられませんでした。もう一度試してください"
    }
  }
}
