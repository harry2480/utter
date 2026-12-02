import Charts
import SwiftUI

/// 本体ウィンドウの「ホーム」画面（WIN-04, AI-08, #313）。
///
/// 今日の文字数・過去30日の文字数の棒グラフ・連続日数を出す。挨拶（名前は出さない）は画面の見出しに出す（`MainWindowDetail`）。
/// 「統計を記録しない」設定のときは、その旨と設定（プライバシー）への案内を出す
struct HomeScreen: View {
  let model: HomeScreenModel
  /// 設定の「プライバシー」（「統計を記録する」がある）を出す
  let openPrivacySettings: () -> Void

  var body: some View {
    content
      .task { await model.reload() }
      // 開いたまま日付が変わったら、今日と30日の並びを読み直す
      .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
        Task { await model.reload() }
      }
  }

  @ViewBuilder private var content: some View {
    switch model.state {
    case .loading:
      ProgressView()
        .controlSize(.small)
        .accessibilityLabel("文字数を読み込んでいます")
    case .notRecording:
      UtterCard {
        UtterSettingRow(
          title: "統計を記録していません",
          detail: "今日の文字数や30日の推移を出すには、設定の「プライバシー」で「統計を記録する」をオンにします。オンにした後の音声入力から数えます"
        ) {
          Button("設定で開く", action: openPrivacySettings)
        }
      }
    case .failed:
      Text("文字数を読み込めませんでした。画面を開き直してください")
        .font(UtterTypography.caption)
        .foregroundStyle(UtterTheme.windowWarning)
        .padding(UtterSpacing.small)
        .background(
          UtterTheme.windowWarningFill,
          in: RoundedRectangle(cornerRadius: UtterCornerRadius.row, style: .continuous))
    case .recorded(let overview):
      HomeUsageView(overview: overview)
    }
  }
}

/// 今日の文字数・連続日数・30日の推移
private struct HomeUsageView: View {
  let overview: HomeUsageOverview

  var body: some View {
    VStack(alignment: .leading, spacing: UtterSpacing.extraLarge) {
      UtterCard {
        UtterValueRow(title: "今日の文字数", value: overview.todayText)
        UtterCardDivider()
        UtterValueRow(
          title: "連続日数", detail: "音声入力した日が続いている日数です", value: overview.streakText)
      }

      VStack(alignment: .leading, spacing: UtterSpacing.medium) {
        UtterSectionHeader(
          title: "過去30日の文字数",
          subtitle: "\(overview.periodText)　合計 \(overview.totalText)")
        UtterCard {
          if overview.isEmpty {
            Text("まだ音声入力の記録がありません")
              .font(UtterTypography.caption)
              .foregroundStyle(UtterTheme.windowSecondaryText)
              .padding(.vertical, UtterSpacing.small)
          }
          HomeUsageChart(overview: overview)
            .padding(.vertical, UtterSpacing.small)
        }
      }
    }
  }
}

/// 過去30日の棒グラフ。VoiceOver では1つの要素として、期間と合計を読む
private struct HomeUsageChart: View {
  let overview: HomeUsageOverview

  var body: some View {
    Chart(overview.bars) { bar in
      BarMark(
        x: .value("日", bar.day, unit: .day),
        y: .value("文字数", bar.characterCount)
      )
      .foregroundStyle(UtterTheme.windowAccent)
    }
    .chartXAxis {
      AxisMarks(values: .stride(by: .day, count: 7)) { _ in
        AxisGridLine()
        AxisValueLabel(format: .dateTime.month(.defaultDigits).day())
      }
    }
    .frame(height: 180)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(overview.chartAccessibilityLabel)
    .accessibilityValue(overview.chartAccessibilityValue)
  }
}
