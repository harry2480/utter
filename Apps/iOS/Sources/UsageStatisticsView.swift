import Charts
import SwiftUI
import UtterAI
import UtterCore
import UtterPersistence
import UtteriOSKit

/// 設定の「使用量」（AI-08, AC-22, AI-05, #297）。
///
/// 選んだ期間（今月・先月・直近12か月）の料金・料金の移り変わりと内訳・回数と量・失敗と退避の回数と、
/// 音声入力の文字数の日ごとの推移と過去30日の合計（期間によらない, #298）を出す。
/// 推定費用は記録した時点の単価表で計算した推定値で、請求額ではない。読むだけで、記録・送信はしない
struct UsageStatisticsView: View {
  @Bindable var statistics: UsageStatisticsModel
  /// 音声入力の文字数の日ごとの推移と過去30日の合計（#298）
  let dailyCharacterCounts: DailyCharacterCountsModel
  /// 今月の推定費用と、「統計を記録する」の設定がある画面（文章を整える設定と予算）
  let refinementSettings: RefinementSettingsModel
  /// 円での表示（#298）。表示のための換算で、予算の判定と記録はドルのまま。オフ・レート未設定なら `nil`
  @State private var yen: YenDisplay?

  var body: some View {
    List {
      Section {
        Picker("期間", selection: $statistics.period) {
          ForEach(UsageStatisticsPeriod.allCases, id: \.self) { Text($0.displayName).tag($0) }
        }
        .pickerStyle(.segmented)
      }
      switch statistics.state {
      case .loading:
        ProgressView()
      case .notRecording:
        Section {
          Text("統計を記録しない設定のため、使用量の統計はありません。「文章を整える設定と予算」で「統計を記録する」をオンにすると、その後の利用から記録します。")
            .foregroundStyle(.secondary)
          NavigationLink("文章を整える設定と予算を開く") {
            RefinementSettingsView(model: refinementSettings)
          }
        }
      case .failed:
        Text("統計を読み込めませんでした。").foregroundStyle(.red)
      case .recorded(let report):
        costSection(report)
        characterCountsSection
        trendSection(report)
        breakdownSection(report)
        countsSection(report)
        failuresSection(report)
        notesSection(report)
      }
    }
    .utterListStyle()
    .navigationTitle("使用量")
    .onAppear { yen = YenDisplay(settings: AppSettingsStore(defaults: .standard).load()) }
    // 文字数の推移は期間によらないため、開くたびに読む
    .task { await dailyCharacterCounts.reload() }
    .task(id: statistics.period) {
      await statistics.reload()
      // 統計と同じ時点の使用額で予算の進みを出すため、推定費用も読み直す。記録しない設定のときは読まない
      if statistics.state != .notRecording {
        await refinementSettings.refreshCost()
      }
    }
  }

  // MARK: - 料金

  /// 選んだ期間に使った金額。月末の見込みと月の上限は今月だけに出す
  @ViewBuilder private func costSection(_ report: UsageStatisticsReport) -> some View {
    Section("料金") {
      if report.period == .thisMonth, refinementSettings.cost == .loading {
        // 上限の判定に使う合計を読み終えるまで、統計だけの金額を出さない（読み終えると変わりうるため）
        LabeledContent("使った金額（目安）", value: "読み込んでいます")
      } else {
        let progress = statistics.budgetProgress(cost: refinementSettings.cost)
        let overview = statistics.costOverview(report, progress: progress)
        LabeledContent(
          "使った金額（目安）",
          value: amounts(overview.spent)
            ?? (report.unpricedCount > 0 ? "単価表がなく出せません" : "ありません"))
        if !overview.spent.isEmpty, report.unpricedCount > 0 {
          note("単価表がない \(UsageStatisticsText.number(report.unpricedCount)) 回の分は含みません。")
        }
        if let projected = overview.projectedMonthEnd, !overview.spent.isEmpty {
          LabeledContent("月末の見込み（目安）", value: amounts(projected) ?? "3日目から出します")
        }
        if report.period == .thisMonth {
          limitRows(overview: overview, progress: progress)
        }
      }
    }
  }

  /// 月の上限と、上限までの残り
  @ViewBuilder private func limitRows(
    overview: UsageCostOverview, progress: MonthlyBudgetProgress?
  ) -> some View {
    switch refinementSettings.cost {
    case .summary(let summary):
      LabeledContent("月の上限", value: amount(summary.currency.code, summary.limitAmount))
    case .unavailable(.budgetNotSet):
      LabeledContent("月の上限", value: "決めていません")
    case .loading:
      LabeledContent("月の上限", value: "読み込んでいます")
    case .unavailable:
      Text("月の上限と単価表を「文章を整える設定と予算」で確かめると、上限までの残りを出します。")
        .foregroundStyle(.secondary)
    case .unreadable:
      Text("月の上限までの残りを読み込めませんでした。").foregroundStyle(.red)
    }
    if let progress {
      let code = progress.currency.code
      LabeledContent("上限までの残り（目安）", value: amount(code, progress.remaining))
      if let spent = overview.spent[code], spent > progress.spent {
        note("残りは、上限を決めてから使った分で計算しています。使った金額には、統計を記録しない間の分が入っていないことがあります。")
      }
      if let unattributed = progress.unattributed {
        LabeledContent("内訳に含まれない分", value: amount(code, unattributed))
        note(
          "今月の合計のうち、下の内訳に入っていない分です（統計を消した・記録しない間に送ったなど）。使った金額には、上限を決める前の分が入っていないことがあります。")
      }
    }
  }

  private func note(_ text: String) -> some View {
    Text(text).font(.footnote).foregroundStyle(.secondary)
  }

  /// 通貨ごとの金額（通貨の順）。なければ `nil`
  private func amounts(_ costs: [String: Decimal]) -> String? {
    guard !costs.isEmpty else { return nil }
    return costs.keys.sorted().map { amount($0, costs[$0] ?? 0) }.joined(separator: " / ")
  }

  // MARK: - 音声入力の文字数

  @ViewBuilder private var characterCountsSection: some View {
    Section("音声入力の文字数（過去30日）") {
      switch dailyCharacterCounts.state {
      case .loading:
        ProgressView()
      case .notRecording:
        Text("統計を記録しない設定のため、文字数はありません。").foregroundStyle(.secondary)
      case .failed:
        Text("文字数を読み込めませんでした。").foregroundStyle(.red)
      case .recorded(let summary):
        LabeledContent(
          "過去30日の合計",
          value: "\(UsageStatisticsText.number(summary.totalCharacterCount)) 文字")
        LabeledContent(
          "今日", value: "\(UsageStatisticsText.number(summary.todayCharacterCount)) 文字")
        CharacterCountChart(summary: summary)
      }
    }
  }

  // MARK: - 料金の移り変わり

  private func trendSection(_ report: UsageStatisticsReport) -> some View {
    Section("料金の移り変わり") {
      if report.currencies.isEmpty {
        Text(report.unpricedCount > 0 ? "単価表がないため、この期間の料金を出せません。" : "この期間の料金はありません。")
          .foregroundStyle(.secondary)
      }
      ForEach(report.currencies, id: \.self) { code in
        VStack(alignment: .leading) {
          if report.hasMultipleCurrencies {
            Text(code).font(.headline)
          }
          CostChart(report: report, currency: code)
        }
      }
      let unit = report.granularity == .day ? "日" : "月"
      let unpriced = report.buckets.filter(\.isUnpriced).map(\.shortLabel)
      if !unpriced.isEmpty {
        // グラフがないとき（すべて未算定）は、区切りごとに×を付けて並べる
        Text(
          report.currencies.isEmpty
            ? "単価表がなく費用を出せない\(unit)：\(unpriced.map { "× \($0)" }.joined(separator: "、"))"
            : "単価表がなく費用を出せない\(unit)（×の印）：\(unpriced.joined(separator: "、"))"
        )
        .font(.footnote).foregroundStyle(.secondary)
      }
      let partial = report.buckets.filter(\.isPartiallyUnpriced).map(\.shortLabel)
      if !partial.isEmpty {
        Text("単価表がなく費用に含まれない送信がある\(unit)：\(partial.joined(separator: "、"))")
          .font(.footnote).foregroundStyle(.secondary)
      }
    }
  }

  // MARK: - 内訳

  @ViewBuilder private func breakdownSection(_ report: UsageStatisticsReport) -> some View {
    if report.cloudSendCount == 0 {
      Section("料金の内訳") {
        Text("この期間のクラウドへの送信はありません。").foregroundStyle(.secondary)
      }
    } else {
      breakdownGroup("料金の内訳（用途ごと）", lines: report.byPurpose)
      breakdownGroup("料金の内訳（送信先ごと）", lines: report.byDestination)
      breakdownGroup("料金の内訳（モデルごと）", lines: report.byModel)
    }
  }

  private func breakdownGroup(_ title: String, lines: [UsageStatisticsReport.Line]) -> some View {
    Section(title) {
      ForEach(lines, id: \.key) { line in
        LabeledContent(line.displayName) {
          VStack(alignment: .trailing, spacing: 2) {
            Text(costText(line))
            Text("\(UsageStatisticsText.number(line.count)) 回").font(.caption)
          }
        }
      }
    }
  }

  /// 金額。Sign in with ChatGPT は「対象外」、単価表がない分はその件数を添える
  private func costText(_ line: UsageStatisticsReport.Line) -> String {
    var parts: [String] = []
    // 通貨ごとに分け、ドルには円を並べる（足し合わせない）
    if let costs = amounts(line.costs) { parts.append(costs) }
    if line.notApplicableCount > 0 { parts.append("対象外") }
    if line.unpricedCount > 0 {
      parts.append("単価表がない \(UsageStatisticsText.number(line.unpricedCount)) 回")
    }
    return parts.isEmpty ? "—" : parts.joined(separator: "、")
  }

  // MARK: - 回数と量・失敗と退避・注意書き

  private func countsSection(_ report: UsageStatisticsReport) -> some View {
    Section("回数と量") {
      LabeledContent("音声入力", value: "\(UsageStatisticsText.number(report.dictationCount)) 回")
      LabeledContent("クラウドへの送信", value: "\(UsageStatisticsText.number(report.cloudSendCount)) 回")
      LabeledContent("録音の合計時間", value: UsageStatisticsText.duration(report.recordingSeconds))
      LabeledContent("入れた文字数", value: "\(UsageStatisticsText.number(report.characterCount)) 文字")
      LabeledContent("入力トークン", value: UsageStatisticsText.number(report.inputTokens))
      LabeledContent("出力トークン", value: UsageStatisticsText.number(report.outputTokens))
      if report.audioSeconds > 0 {
        LabeledContent("クラウド音声認識へ送った音声", value: UsageStatisticsText.duration(report.audioSeconds))
      }
    }
  }

  private func failuresSection(_ report: UsageStatisticsReport) -> some View {
    Section("失敗と退避") {
      if report.failures.isEmpty, report.fallbacks.isEmpty, report.cancelledCount == 0 {
        Text("この期間の失敗と退避はありません。").foregroundStyle(.secondary)
      }
      ForEach(report.failures, id: \.self) { item in
        LabeledContent(
          "失敗：\(item.displayName)", value: "\(UsageStatisticsText.number(item.count)) 回")
      }
      ForEach(report.fallbacks, id: \.self) { item in
        LabeledContent(
          "ローカルへの退避：\(item.displayName)", value: "\(UsageStatisticsText.number(item.count)) 回")
      }
      if report.cancelledCount > 0 {
        LabeledContent("送った後の取消", value: "\(UsageStatisticsText.number(report.cancelledCount)) 回")
      }
    }
  }

  /// 金額。円での表示がオンで、ドルのときは円を並べる（例：「$0.42（約 ¥63）」）
  private func amount(_ code: String, _ value: Decimal) -> String {
    let text = UsageStatisticsText.currency(code, value)
    guard let yenText = yen?.text(for: value, currencyCode: code) else { return text }
    return "\(text)（\(yenText)）"
  }

  /// ドルの金額を画面に出しているか（使った金額か、今月の月の上限）
  private func showsDollars(_ report: UsageStatisticsReport) -> Bool {
    if report.costTotals["USD"] != nil { return true }
    guard report.period == .thisMonth, case .summary(let summary) = refinementSettings.cost else {
      return false
    }
    return summary.currency.code == "USD"
  }

  private func notesSection(_ report: UsageStatisticsReport) -> some View {
    Section {
      Text("推定費用は、記録した時点の単価表とトークン数から計算した推定値です。サービスの請求額ではありません。通貨が違う金額は足し合わせません。")
      // 円を実際に並べたとき（ドルの推定費用があるとき）だけ書く
      if let yen, showsDollars(report) {
        Text("円は表示のための換算です（\(yen.rateText)）。予算の判定と記録はドルで行います。")
      }
      if !report.priceTableDates.isEmpty {
        Text("計算に使った単価表の更新日：\(report.priceTableDates.map(\.displayText).joined(separator: "、"))")
      }
      Text("Sign in with ChatGPT はトークン課金ではないため、推定費用は対象外です。")
      Text("統計はこの iPhone の中だけに記録し、外部へ送りません。")
    }
    .font(.footnote)
    .foregroundStyle(.secondary)
  }
}

/// 推定費用の棒グラフ（1つの通貨）。VoiceOver では1つの要素として期間と合計を読む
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
      "\(report.period.displayName)の料金の棒グラフ（\(currency)）、\(report.buckets.first?.shortLabel ?? "")〜\(report.buckets.last?.shortLabel ?? "")"
    )
    .accessibilityValue(
      "合計 \(UsageStatisticsText.currency(currency, report.costTotals[currency] ?? 0))")
  }

  /// 横軸の名前は間引く（日ごとは7日おき、月ごとは3か月おき）
  private var axisLabels: [String] {
    let step = report.granularity == .day ? 7 : 3
    return report.buckets.map(\.shortLabel).enumerated().filter { $0.offset % step == 0 }.map(
      \.element)
  }
}

/// 音声入力の文字数の日ごとの棒グラフ（過去30日, #298）。VoiceOver では1つの要素として期間と合計を読む
private struct CharacterCountChart: View {
  let summary: HomeUsageSummary

  var body: some View {
    Chart(summary.days, id: \.date) { day in
      BarMark(
        x: .value("日", Self.label(day.date)),
        y: .value("文字数", day.characterCount)
      )
    }
    .chartXAxis {
      AxisMarks(values: axisLabels) { _ in
        AxisValueLabel()
      }
    }
    .frame(height: 160)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(
      "過去30日の音声入力の文字数の棒グラフ、\(summary.days.first.map { Self.label($0.date) } ?? "")〜\(summary.days.last.map { Self.label($0.date) } ?? "")"
    )
    .accessibilityValue("合計 \(UsageStatisticsText.number(summary.totalCharacterCount)) 文字")
  }

  /// 横軸の名前（例：「1/15」）
  private static func label(_ date: UsageDate) -> String {
    "\(date.month)/\(date.day)"
  }

  /// 横軸の名前は7日おきに間引く（最後が今日になるよう、今日から数える）
  private var axisLabels: [String] {
    let count = summary.days.count
    return summary.days.enumerated().filter { (count - 1 - $0.offset) % 7 == 0 }.map {
      Self.label($0.element.date)
    }
  }
}
