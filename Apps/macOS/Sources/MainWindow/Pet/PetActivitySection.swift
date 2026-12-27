import Charts
import SwiftUI
import UtterCore

/// ペット画面の「活動記録」（PET-11）。期間ごとの量と、続けた日・日ごとの濃淡を出す
struct PetActivitySection: View {
  let activity: PetActivity
  /// 全期間の量と、最長の連続日数
  let totals: PetItemProgress

  @State private var period = PetActivity.Period.month

  private static let cellSide = 16.0

  var body: some View {
    let days = Array(activity.days(in: period))
    let total = PetActivity.Total(days)
    VStack(alignment: .leading, spacing: UtterSpacing.medium) {
      UtterSectionHeader(
        title: "活動記録", subtitle: "ペットを表示している間の音声入力の、文字数・回数・日数です")
      if totals.inputCount == 0 {
        Text("まだ記録はありません。ペットを表示して音声入力をすると、ここに出ます")
          .font(UtterTypography.caption)
          .foregroundStyle(UtterTheme.windowSecondaryText)
      } else {
        Picker("活動記録の期間", selection: $period) {
          ForEach(PetActivity.Period.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        UtterCard {
          UtterValueRow(
            title: "この\(period.title)", detail: comparison,
            value: Self.text(total.characterCount, total.inputCount, total.dayCount))
          chart(days)
            .padding(.vertical, UtterSpacing.small)
        }
        UtterCard {
          UtterValueRow(
            title: "続けた日", detail: "これまでの最長 \(totals.longestStreak.formatted()) 日",
            value: "いま \(streak)")
          UtterCardDivider()
          heatmap
          UtterCardDivider()
          UtterValueRow(
            title: "全期間",
            value: Self.text(totals.characterCount, totals.inputCount, totals.dayCount))
        }
      }
    }
  }

  private var comparison: String {
    guard let change = activity.change(in: period) else { return "前の\(period.title)の記録はありません" }
    // 使い始めは前の期間が少なく、増えた割合が大きくなりすぎる
    guard change < 900 else { return "文字数は、前の\(period.title)の 10 倍以上" }
    return "文字数は、前の\(period.title)より \(change > 0 ? "+" : "")\(change.formatted())%"
  }

  private var streak: String {
    let streak = activity.currentStreak
    return "\(streak.count.formatted()) 日\(streak.isCapped ? "以上" : "")"
  }

  /// VoiceOver では1つの要素として、いちばん多い日を読む（合計は上の行で読む）
  private func chart(_ days: [PetActivity.Day]) -> some View {
    let best = days.max { $0.characterCount < $1.characterCount }.flatMap {
      $0.inputCount > 0 ? $0 : nil
    }
    return Chart(days) { day in
      BarMark(x: .value("日", day.date, unit: .day), y: .value("文字数", day.characterCount))
        .foregroundStyle(UtterTheme.windowAccent)
    }
    .chartXAxis {
      AxisMarks(values: .stride(by: .day, count: max(1, period.rawValue / 6))) { _ in
        AxisGridLine()
        AxisValueLabel(format: .dateTime.month(.defaultDigits).day())
      }
    }
    .frame(height: 140)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("\(period.title)の文字数のグラフ")
    .accessibilityValue(
      best.map {
        "いちばん多い日は \($0.day.diaryTitle)、\($0.characterCount.formatted()) 文字。前の期間との比較は、\(comparison)"
      } ?? "音声入力なし")
  }

  private var heatmap: some View {
    VStack(alignment: .leading, spacing: UtterSpacing.small) {
      Text("日ごとの濃さ（\(PetActivity.weekCount)週間）").foregroundStyle(UtterTheme.windowText)
      HStack(alignment: .top, spacing: UtterSpacing.extraSmall) {
        ForEach(Array(activity.weeks.enumerated()), id: \.offset) { _, week in
          VStack(spacing: UtterSpacing.extraSmall) {
            ForEach(week) { day in
              RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(Self.color(PetActivity.level(day.characterCount)))
                .frame(width: Self.cellSide, height: Self.cellSide)
                .help("\(day.day.diaryTitle) \(day.characterCount.formatted()) 文字")
            }
          }
        }
      }
      Text("左が古い週、上が月曜です。文字数の多い日ほど、色がはっきりします")
        .font(UtterTypography.caption)
        .foregroundStyle(UtterTheme.windowSecondaryText)
    }
    .font(UtterTypography.rowTitle)
    .padding(.vertical, UtterSpacing.small)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("日ごとの濃さ")
    .accessibilityValue(
      "\(PetActivity.weekCount)週間のうち \(PetActivity.Total(activity.weeks.joined()).dayCount) 日、音声入力をしました"
    )
  }

  private static func color(_ level: Int) -> Color {
    level == 0
      ? UtterTheme.windowSecondaryText.opacity(0.18)
      : UtterTheme.windowAccent.opacity(0.1 + 0.225 * Double(level))
  }

  private static func text(_ characters: Int, _ inputs: Int, _ days: Int) -> String {
    "\(characters.formatted()) 文字・\(inputs.formatted()) 回・\(days.formatted()) 日"
  }
}
