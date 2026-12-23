import Charts
import SwiftUI
import UtterAI
import UtterCore
import UtterPersistence

/// 設定画面の「AIと料金」に出す使用量（AI-08, AC-22, AI-05, #297）。
///
/// 選んだ期間（今月・先月・直近12か月）の推定費用の推移・内訳・回数と量・失敗と退避の回数と、上限までの残りを出す。
/// 推定費用は記録した時点の単価表で計算した推定値で、請求額ではない。読むだけで、記録・送信はしない
struct UsageStatisticsSections: View {
  @Bindable var statistics: UsageStatisticsModel
  /// 今月の推定費用（予算・単価表から作ったもの。「今月の料金」と同じ）
  let cost: SettingsModel.CostState
  /// 推定費用の表示（円の予算なら円を並べる）
  let display: (EstimatedCostSummary) -> CostDisplay
  /// 「プライバシー」（「使用量を記録する」がある）を出す
  let openPrivacy: () -> Void
  /// 今月の推定費用を読み直す（統計と同じ時点の使用額で予算の進みを出すため）
  let refreshCost: @MainActor () async -> Void

  var body: some View {
    Group {
      switch statistics.state {
      case .loading:
        SettingsCardSection(title: "使用量") {
          SettingsPlainRow { ProgressView().controlSize(.small) }
        }
      case .notRecording:
        SettingsCardSection(title: "使用量") {
          UtterSettingRow(title: "使用量を記録していません", detail: "オンにすると、その後に使った分から記録します。") {
            Button("「プライバシー」を開く", action: openPrivacy)
          }
        }
      case .failed:
        SettingsCardSection(title: "使用量") { SettingsErrorText("使用量を読み込めませんでした。") }
      case .recorded(let report):
        BudgetProgressSection(
          progress: statistics.budgetProgress(summary: summary),
          display: summary.map(display))
        SettingsCardSection(title: "使用量") {
          UtterSettingRow(title: "期間") {
            Picker("期間", selection: $statistics.period) {
              ForEach(UsageStatisticsPeriod.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
          }
          CostTrendSection(report: report)
          CountsSection(report: report)
          DisclosureGroup("くわしい内訳") {
            CostBreakdownSection(report: report)
            FailuresSection(report: report)
          }
          .foregroundStyle(UtterTheme.windowText)
          .padding(.vertical, UtterSpacing.small)
        }
        NotesSection(report: report)
      }
    }
    .task(id: statistics.period) {
      await statistics.reload()
      // 記録しない設定のときは、今月の推定費用も読まない
      if statistics.state != .notRecording {
        await refreshCost()
      }
    }
  }

  private var summary: EstimatedCostSummary? {
    if case .summary(let summary) = cost { return summary }
    return nil
  }
}

/// 月の上限までの残り。上限がないとき・今月の統計を読めないときは出さない（理由は「今月の料金」に出る）
private struct BudgetProgressSection: View {
  let progress: MonthlyBudgetProgress?
  let display: CostDisplay?

  var body: some View {
    if let progress, let display {
      SettingsCardSection(title: "月の上限までの残り") {
        UtterValueRow(title: "残り（目安）", value: display.amount(progress.remaining))
        UtterCardDivider()
        UtterValueRow(
          title: "月末の見込み（目安）", detail: "今のペースで使い続けた場合です。",
          value: progress.projectedMonthEnd.map(display.amount) ?? "3日目から出します")
        if let unattributed = progress.unattributed {
          UtterCardDivider()
          UtterValueRow(
            title: "内訳に含まれない分",
            detail: "今月の合計のうち、使用量の内訳に入っていない分です（記録を消した・記録しない間に送ったなど）。",
            value: display.amount(unattributed))
        }
      }
    }
  }
}

/// 推定費用の推移（今月・先月は日ごと、12か月は月ごと）。通貨が混ざるときは通貨ごとにグラフを分ける
private struct CostTrendSection: View {
  let report: UsageStatisticsReport

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      SettingsSubheading("料金の移り変わり")
      if report.currencies.isEmpty {
        Text(report.unpricedCount > 0 ? "モデルの単価がないため、この期間の推定費用を出せません。" : "この期間の推定費用はありません。")
          .foregroundStyle(.secondary)
      }
      ForEach(report.currencies, id: \.self) { code in
        if report.hasMultipleCurrencies {
          Text(code).font(.headline)
        }
        CostChart(report: report, currency: code)
      }
      let unit = report.granularity == .day ? "日" : "月"
      let unpriced = report.buckets.filter(\.isUnpriced).map(\.shortLabel)
      if !unpriced.isEmpty {
        // グラフがないとき（すべて未算定）は、区切りごとに×を付けて並べる
        Text(
          report.currencies.isEmpty
            ? "モデルの単価がなく費用を出せない\(unit)：\(unpriced.map { "× \($0)" }.joined(separator: "、"))"
            : "モデルの単価がなく費用を出せない\(unit)（×の印）：\(unpriced.joined(separator: "、"))"
        )
        .font(.caption).foregroundStyle(.secondary)
      }
      let partial = report.buckets.filter(\.isPartiallyUnpriced).map(\.shortLabel)
      if !partial.isEmpty {
        Text("モデルの単価がなく費用に含まれない送信がある\(unit)：\(partial.joined(separator: "、"))")
          .font(.caption).foregroundStyle(.secondary)
      }
    }
  }
}

private struct CostChart: View {
  let report: UsageStatisticsReport
  let currency: String

  var body: some View {
    Chart(Array(report.buckets.enumerated()), id: \.offset) { _, bucket in
      let label = report.granularity == .day ? "日" : "月"
      if bucket.isUnpriced {
        // 単価表がなく費用を出せない区切りは 0 の棒にせず、印を置く
        PointMark(x: .value(label, bucket.shortLabel), y: .value("推定費用", 0))
          .symbol(.cross)
          .foregroundStyle(.secondary)
      } else {
        BarMark(
          x: .value(label, bucket.shortLabel),
          y: .value("推定費用", NSDecimalNumber(decimal: bucket.costs[currency] ?? 0).doubleValue)
        )
        .foregroundStyle(UtterTheme.accent)
      }
    }
    .chartXAxis {
      AxisMarks(values: axisLabels) { _ in
        AxisValueLabel()
      }
    }
    .frame(height: 160)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(
      "\(report.period.displayName)の推定費用の棒グラフ（\(currency)）、\(report.buckets.first?.shortLabel ?? "")〜\(report.buckets.last?.shortLabel ?? "")"
    )
    .accessibilityValue(
      "合計 \(UsageStatisticsText.currency(currency, report.costTotals[currency] ?? 0))")
  }

  /// 横軸の名前は間引く（日ごとは7日おき、月ごとは3か月おき。iOS と同じ）
  private var axisLabels: [String] {
    let step = report.granularity == .day ? 7 : 3
    return report.buckets.map(\.shortLabel).enumerated().filter { $0.offset % step == 0 }.map(
      \.element)
  }
}

/// 推定費用の内訳（送信先・モデル・用途ごと）
private struct CostBreakdownSection: View {
  let report: UsageStatisticsReport

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if report.cloudSendCount == 0 {
        Text("この期間のクラウドへの送信はありません。").foregroundStyle(.secondary)
      } else {
        BreakdownGroup(title: "送信先", lines: report.byDestination)
        BreakdownGroup(title: "モデル", lines: report.byModel)
        BreakdownGroup(title: "用途", lines: report.byPurpose)
      }
    }
  }
}

private struct BreakdownGroup: View {
  let title: String
  let lines: [UsageStatisticsReport.Line]

  var body: some View {
    SettingsSubheading(title)
    ForEach(lines, id: \.key) { line in
      LabeledContent(line.displayName) {
        VStack(alignment: .trailing, spacing: 2) {
          Text(Self.costText(line))
          Text("\(UsageStatisticsText.number(line.count)) 回").font(.caption)
        }
      }
    }
  }

  /// 金額。Sign in with ChatGPT は「対象外」、単価表がない分はその件数を添える
  static func costText(_ line: UsageStatisticsReport.Line) -> String {
    var parts: [String] = []
    if let costs = UsageStatisticsText.costs(line.costs) { parts.append(costs) }
    if line.notApplicableCount > 0 { parts.append("対象外") }
    if line.unpricedCount > 0 {
      parts.append("モデルの単価がない \(UsageStatisticsText.number(line.unpricedCount)) 回")
    }
    return parts.isEmpty ? "—" : parts.joined(separator: "、")
  }
}

/// 回数と量
private struct CountsSection: View {
  let report: UsageStatisticsReport

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      UtterValueRow(title: "音声入力", value: "\(UsageStatisticsText.number(report.dictationCount)) 回")
      UtterValueRow(title: "外への送信", value: "\(UsageStatisticsText.number(report.cloudSendCount)) 回")
      UtterValueRow(title: "録音した時間", value: UsageStatisticsText.duration(report.recordingSeconds))
      UtterValueRow(
        title: "入れた文字", value: "\(UsageStatisticsText.number(report.characterCount)) 文字")
      UtterValueRow(title: "入力トークン", value: UsageStatisticsText.number(report.inputTokens))
      UtterValueRow(title: "出力トークン", value: UsageStatisticsText.number(report.outputTokens))
      if report.audioSeconds > 0 {
        UtterValueRow(
          title: "クラウド音声認識へ送った音声", value: UsageStatisticsText.duration(report.audioSeconds))
      }
    }
  }
}

/// 失敗と退避の回数（AI-06 の種類ごと）
private struct FailuresSection: View {
  let report: UsageStatisticsReport

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      SettingsSubheading("失敗と、この Mac での処理への切り替え")
      if report.failures.isEmpty, report.fallbacks.isEmpty, report.cancelledCount == 0 {
        Text("この期間の失敗と切り替えはありません。").foregroundStyle(.secondary)
      }
      ForEach(report.failures, id: \.self) { item in
        UtterValueRow(
          title: "失敗：\(item.displayName)", value: "\(UsageStatisticsText.number(item.count)) 回")
      }
      ForEach(report.fallbacks, id: \.self) { item in
        UtterValueRow(
          title: "この Mac での処理へ切り替え：\(item.displayName)",
          value: "\(UsageStatisticsText.number(item.count)) 回")
      }
      if report.cancelledCount > 0 {
        UtterValueRow(
          title: "送った後の取消", value: "\(UsageStatisticsText.number(report.cancelledCount)) 回")
      }
    }
  }
}

/// 推定費用の注意書き（AI-05）
private struct NotesSection: View {
  let report: UsageStatisticsReport

  var body: some View {
    VStack(alignment: .leading, spacing: UtterSpacing.extraSmall) {
      Text("推定費用は、記録した時点のモデルの単価とトークン数から計算した推定値です。プロバイダーの請求額ではありません。通貨が違う金額は足し合わせません。")
      if !report.priceTableDates.isEmpty {
        Text("計算に使ったモデルの単価の更新日：\(report.priceTableDates.map(\.displayText).joined(separator: "、"))")
      }
      Text("Sign in with ChatGPT はトークン課金ではないため、推定費用は対象外です。")
      Text("使用量はこの Mac の中だけに記録し、外部へ送りません。")
    }
    .font(.caption)
    .foregroundStyle(.secondary)
  }
}
