import SwiftUI
import UtterCore

/// ペット画面の「ミッション」と「実績」（PET-09）。届いたものの報酬を受け取る
struct PetGoalSection: View {
  let model: PetGrowthModel
  let snapshot: PetGrowthModel.Snapshot

  private var progress: PetGoalProgress { snapshot.goals }

  var body: some View {
    let achievements = PetAchievement.series(progress)
    return VStack(alignment: .leading, spacing: UtterSpacing.medium) {
      UtterSectionHeader(
        title: "ミッション",
        subtitle: "経験値は、選んでいるペットに入ります。受け取らないまま日や週が変わると、やり直しになります。"
          + "ミッションも実績も、ペットを表示している間の音声入力だけを数えます")
      missionCard("今日", missions: PetMission.allCases.filter { !$0.isWeekly })
      missionCard("今週（月曜から）", missions: PetMission.allCases.filter(\.isWeekly))
      if !isAchievementNotice, let notice { caption(notice) }
      UtterSectionHeader(
        title: "実績",
        subtitle:
          "\(PetAchievement.allCases.count) 個のうち \(progress.claimedAchievements.count) 個を受け取りました")
      UtterCard {
        ForEach(achievements, id: \.self) { achievement in
          if achievement != achievements.first { UtterCardDivider() }
          achievementRow(achievement)
        }
      }
      if isAchievementNotice, let notice { caption(notice) }
    }
    // 離れた場所に文が増えるだけなので、VoiceOver では読み上げる
    .onChange(of: model.goalNotice) {
      if let notice { AccessibilityNotification.Announcement(notice).post() }
    }
  }

  private var isAchievementNotice: Bool {
    if case .achievement = model.goalNotice { true } else { false }
  }

  private var notice: String? {
    switch model.goalNotice {
    case .achievement(let achievement):
      "「\(achievement.displayName)」の報酬 \(achievement.points.formatted()) ポイントを受け取りました"
    case .mission(let mission):
      "「\(mission.displayName)」の報酬 \(mission.points) ポイントと経験値 \(mission.experience) を受け取りました"
    case .expired(let mission):
      "\(mission.isWeekly ? "週" : "日付")が変わったため、「\(mission.displayName)」の報酬は受け取れませんでした"
    // 「季節のイベント」が出す
    case .season, .seasonEnded, nil: nil
    }
  }

  private func missionCard(_ title: String, missions: [PetMission]) -> some View {
    UtterCard {
      Text(title)
        .font(UtterTypography.caption)
        .foregroundStyle(UtterTheme.windowSecondaryText)
        .padding(.top, UtterSpacing.small)
        .accessibilityAddTraits(.isHeader)
      ForEach(missions, id: \.self) { mission in
        if mission != missions.first { UtterCardDivider() }
        PetGoalRow(
          title: mission.displayName, reward: "\(mission.points) ポイント・経験値 \(mission.experience)",
          value: progress.value(for: mission), goal: mission.goal,
          isClaimed: progress.claimedMissions.contains(mission)
        ) { await model.claim(mission, petID: snapshot.petID) }
      }
    }
  }

  private func achievementRow(_ achievement: PetAchievement) -> some View {
    PetGoalRow(
      title: "\(achievement.displayName)：\(achievement.condition)",
      reward: "\(achievement.points.formatted()) ポイント",
      value: progress.value(for: achievement), goal: achievement.goal,
      // 判定に使うのは、今続いている日数ではなく、これまでの最長
      countLabel: achievement.metric == .streak ? "これまでの最長 " : "",
      // 段階は数で見せても伝わらない
      showsCount: achievement.metric != .stage,
      isClaimed: progress.claimedAchievements.contains(achievement)
    ) { await model.claim(achievement) }
  }

  private func caption(_ text: String) -> some View {
    Text(text)
      .font(UtterTypography.caption)
      .foregroundStyle(UtterTheme.windowText)
  }
}

/// 進み具合と「受け取る」の行。季節のイベント（PET-11）と共用する
struct PetGoalRow: View {
  let title: String
  /// もらえるもの。`nil` なら出さない
  let reward: String?
  let value: Int
  let goal: Int
  var countLabel = ""
  var showsCount = true
  let isClaimed: Bool
  let claim: () async -> Void

  var body: some View {
    let count = "\(countLabel)\(min(value, goal).formatted()) / \(goal.formatted())"
    VStack(alignment: .leading, spacing: 0) {
      UtterSettingRow(
        title: title,
        detail: [showsCount ? count : nil, reward].compactMap { $0 }.joined(separator: "・")
      ) {
        if isClaimed {
          Label("受け取りました", systemImage: "checkmark")
            .font(UtterTypography.caption)
            .foregroundStyle(UtterTheme.windowSecondaryText)
        } else {
          Button("受け取る") { Task { await claim() } }
            .disabled(value < goal)
            .accessibilityLabel("\(title)、報酬を受け取る")
        }
      }
      if showsCount, !isClaimed {
        // 数は上の行に文字で出している
        ProgressView(value: Double(min(value, goal)), total: Double(goal))
          .tint(UtterTheme.windowAccent)
          .padding(.bottom, UtterSpacing.small)
          .accessibilityHidden(true)
      }
    }
  }
}
