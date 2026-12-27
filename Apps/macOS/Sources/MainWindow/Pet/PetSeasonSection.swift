import SwiftUI
import UtterCore

/// ペット画面の「季節のイベント」（PET-11）。開いているイベントのミッションと報酬を出す。開いていなければ、次のイベントを知らせる
struct PetSeasonSection: View {
  let model: PetGrowthModel
  let snapshot: PetGrowthModel.Snapshot

  /// 報酬の絵の一辺（pt）
  private static let figureSide = 52.0

  var body: some View {
    VStack(alignment: .leading, spacing: UtterSpacing.medium) {
      if let progress = snapshot.season {
        let season = progress.season
        UtterSectionHeader(
          title: "季節のイベント：\(season.displayName)",
          subtitle: "\(season.periodText)。この間の、ペットを表示しているときの音声入力だけを数えます。"
            + "報酬は、期間が終わると受け取れません")
        UtterCard {
          ForEach(PetSeasonMission.allCases, id: \.self) { mission in
            if mission != PetSeasonMission.allCases.first { UtterCardDivider() }
            row(mission, progress)
          }
        }
      } else if let next = model.nextSeason {
        UtterSectionHeader(
          title: "季節のイベント", subtitle: "期間中のミッションで、季節の着せ替えや家具がもらえます")
        caption("いま開いているイベントはありません。次は「\(next.displayName)」（\(next.periodText)）です")
      }
      // 受け取った直後に期間が終わることもあるので、開いているかによらず出す
      if let notice { caption(notice) }
    }
    // 離れた場所に文が増えるだけなので、VoiceOver では読み上げる
    .onChange(of: model.goalNotice) {
      if let notice { AccessibilityNotification.Announcement(notice).post() }
    }
  }

  private var notice: String? {
    switch model.goalNotice {
    case .season(let reward):
      reward.notice(canDress: snapshot.kind != nil, itemName: \.displayName)
    case .seasonEnded(let season):
      "「\(season.displayName)」の期間が終わったため、報酬は受け取れませんでした"
    default: nil
    }
  }

  private func row(_ mission: PetSeasonMission, _ progress: PetSeasonProgress) -> some View {
    let isClaimed = progress.claimed.contains(mission)
    return HStack(spacing: UtterSpacing.medium) {
      // 受け取ると持っているものが変わり、何をもらったかは分からなくなるため、受け取った印だけを出す
      figure(isClaimed ? nil : progress.reward(for: mission))
        .frame(width: Self.figureSide, height: Self.figureSide)
      PetGoalRow(
        title: mission.displayName,
        // 受け取った後は、もらえるものが次の年の分（ポイント）に変わるため出さない
        reward: isClaimed ? nil : progress.rewardText(for: mission, itemName: \.displayName),
        value: progress.value(for: mission), goal: mission.goal, isClaimed: isClaimed
      ) { await model.claim(mission, in: progress.season) }
    }
  }

  @ViewBuilder private func figure(_ reward: PetSeasonReward?) -> some View {
    switch reward {
    case .item(let item):
      PetView(
        kind: snapshot.kind ?? .cat, mood: .idle, size: Self.figureSide * 0.85,
        look: PetLook(stage: .growing, outfit: [item]), isAnimated: false)
    case .furniture(let furniture): PetFurnitureView(furniture: furniture, size: Self.figureSide)
    case .points: symbol("star.circle.fill")
    case nil: symbol("checkmark.seal.fill")
    }
  }

  private func symbol(_ name: String) -> some View {
    Image(systemName: name)
      .font(.system(size: Self.figureSide * 0.55))
      .foregroundStyle(UtterTheme.windowAccent)
      .accessibilityHidden(true)
  }

  private func caption(_ text: String) -> some View {
    Text(text)
      .font(UtterTypography.caption)
      .foregroundStyle(UtterTheme.windowText)
  }
}
