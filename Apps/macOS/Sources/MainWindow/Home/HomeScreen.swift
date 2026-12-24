import AppKit
import Charts
import SwiftUI
import UtterCore

/// ホーム画面に出す状態一式（#313, #328）
@MainActor
struct HomeScreenModels {
  /// 文字数の読み込み（#313）
  let usage: HomeScreenModel
  /// 最近の入力の読み込み（#328）
  let recentInputs: HomeRecentInputsModel
  /// いま登録している録音ショートカット（メニューと同じ）。画面の中で読み、変わったら出し直す
  let shortcutStatus: @MainActor () -> GlobalShortcutStatus
}

/// 本体ウィンドウの「ホーム」画面（WIN-04, AI-08, #313, #328）。
///
/// 上から、録音ショートカットの案内・今日の文字数と連続日数と今月の料金・過去30日の文字数の棒グラフ・最近の入力を出す。
/// 挨拶（名前は出さない）は画面の見出しに出す（`MainWindowDetail`）。
/// 「使用量を記録しない」設定のときは、その旨と設定（プライバシー）への案内を出す。
/// 最近の入力は入力履歴が有効なときだけ出し、無効なときは入力履歴のウインドウへの案内を出す。最近の入力はコピー・削除できる。記録・送信はしない
struct HomeScreen: View {
  let models: HomeScreenModels
  /// 今月の推定費用（設定の「AIと料金」と同じもの）
  let settings: SettingsModel
  /// 設定の「AIと料金」を出す
  let openCostSettings: () -> Void
  /// 設定の「プライバシー」（「使用量を記録する」がある）を出す
  let openPrivacySettings: () -> Void
  /// 設定の「一般」を出す
  let openRecordingSettings: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: UtterSpacing.extraLarge) {
      HomeShortcutCard(
        guide: HomeShortcutGuide(status: models.shortcutStatus()),
        openRecordingSettings: openRecordingSettings)
      usage
      HomeRecentInputsView(model: models.recentInputs)
    }
    .onAppear { models.recentInputs.open() }
    // 最近の入力は文字数の読み込みを待たずに読む（待つ間に画面を離れても、離れた後に読み始めない）
    .task { await models.usage.reload() }
    .task { await models.recentInputs.reload() }
    // 為替レートなど、ほかで保存された値を取り込んでから計算する。設定の保存が後になっても、変わったら計算し直す
    .task(id: settings.costInputsVersion) {
      // 設定を一度も開いていなくても、後から取れた為替レートを料金に反映する
      settings.followStoreChanges()
      settings.adoptExternalChanges()
      await settings.refreshCost()
    }
    // 開いたまま日付が変わったら、今日と30日の並びと、今月の料金（月が変わったとき）を読み直す
    .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
      Task { await models.usage.reload() }
      Task { await settings.refreshCost() }
    }
    // 入力履歴のウインドウでの変更は `InputHistoryScene` の知らせで読み直す。念のため、ウインドウが前面に来るたびにも読み直す
    .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
      Task { await models.recentInputs.reload() }
      Task { await settings.refreshCost() }
    }
    // 開いたまま録音で入力履歴に保存されたら読み直す
    .onReceive(NotificationCenter.default.publisher(for: .utterInputHistorySaved)) { _ in
      Task { await models.recentInputs.reload() }
    }
    // 開いたままクラウドへ送って費用が増えたら、料金と予算の残りを読み直す
    .onReceive(NotificationCenter.default.publisher(for: .utterMonthlyCostRecorded)) { _ in
      Task { await settings.refreshCost() }
    }
    // 画面を離れたら最近の入力の本文を手放す
    .onDisappear { models.recentInputs.close() }
  }

  @ViewBuilder private var usage: some View {
    switch models.usage.state {
    case .loading:
      ProgressView()
        .controlSize(.small)
        .accessibilityLabel("文字数を読み込んでいます")
    case .notRecording:
      UtterCard {
        UtterSettingRow(
          title: "使用量を記録していません",
          detail: "今日の文字数や30日の推移を出すには、設定の「プライバシー」で「使用量を記録する」をオンにします。オンにした後の音声入力から数えます"
        ) {
          Button("設定で開く", action: openPrivacySettings)
        }
        UtterCardDivider()
        costRow
      }
    case .failed:
      HomeFailureText(text: "文字数を読み込めませんでした。画面を開き直してください")
      UtterCard { costRow }
    case .recorded(let overview):
      HomeUsageView(overview: overview, costRow: costRow)
    }
  }

  /// 今月の料金。文字数の記録とは別に数えているため、記録しない設定でも出す
  private var costRow: HomeCostRow {
    HomeCostRow(
      state: HomeCostState(cost: settings.cost, display: settings.costDisplay(for:)),
      openCostSettings: openCostSettings)
  }
}

/// 読み込めなかったときの表示
private struct HomeFailureText: View {
  let text: String

  var body: some View {
    Text(text)
      .font(UtterTypography.caption)
      .foregroundStyle(UtterTheme.windowWarning)
      .padding(UtterSpacing.small)
      .background(
        UtterTheme.windowWarningFill,
        in: RoundedRectangle(cornerRadius: UtterCornerRadius.row, style: .continuous))
  }
}

/// 録音ショートカットの案内のカード。「変更する」で設定の「一般」を開く
private struct HomeShortcutCard: View {
  let guide: HomeShortcutGuide
  let openRecordingSettings: () -> Void

  var body: some View {
    UtterCard {
      UtterSettingRow(title: HomeShortcutGuide.title, detail: guide.detail) {
        HStack(spacing: UtterSpacing.medium) {
          Text(guide.shortcutText)
            .font(UtterTypography.rowTitle.monospaced())
            .foregroundStyle(guide.isAvailable ? UtterTheme.windowText : UtterTheme.windowWarning)
            .padding(.horizontal, UtterSpacing.small)
            .padding(.vertical, UtterSpacing.hairline)
            .background(
              UtterTheme.windowRaised,
              in: RoundedRectangle(cornerRadius: UtterCornerRadius.control, style: .continuous)
            )
            .accessibilityLabel(HomeShortcutGuide.title)
            .accessibilityValue(guide.shortcutText)
          Button(guide.actionTitle, action: openRecordingSettings)
        }
      }
    }
  }
}

/// 最近の入力。入力履歴が無効なときは、入力履歴のウインドウへの案内を出す。
/// 1件ごとにコピー・削除でき、5件より前の履歴と全削除は「すべて見る」で開く入力履歴のウインドウで行う
private struct HomeRecentInputsView: View {
  let model: HomeRecentInputsModel

  @Environment(\.openWindow) private var openWindow
  /// 削除してよいか確かめている1件（本文は持たない）
  @State private var removing: SessionID?

  var body: some View {
    VStack(alignment: .leading, spacing: UtterSpacing.medium) {
      HStack(alignment: .top) {
        UtterSectionHeader(title: "最近の入力", subtitle: subtitle)
        if case .recent = model.state {
          Button("すべて見る", action: openInputHistory)
        }
      }
      if model.removeFailed {
        HomeFailureText(text: "履歴を削除できませんでした。もう一度お試しください")
      }
      content
    }
    .confirmationDialog(
      "この履歴を削除しますか？",
      isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
      titleVisibility: .visible, presenting: removing
    ) { id in
      Button("削除", role: .destructive) {
        Task { await model.remove(id) }
      }
    } message: { _ in
      Text("削除した履歴は元に戻せません。")
    }
  }

  private var subtitle: String? {
    guard case .recent = model.state else { return nil }
    return "新しい順に\(HomeRecentInputsState.limit)件まで出します。この Mac の中だけに保存しています"
  }

  @ViewBuilder private var content: some View {
    switch model.state {
    case .loading:
      ProgressView()
        .controlSize(.small)
        .accessibilityLabel("最近の入力を読み込んでいます")
    case .historyDisabled:
      UtterCard {
        UtterSettingRow(
          title: "入力履歴はオフです",
          detail: "最近の入力を出すには、「入力履歴」のウインドウで履歴を有効にします。有効にした後の入力から、この Mac の中だけに保存します"
        ) {
          Button("入力履歴を開く", action: openInputHistory)
        }
      }
    case .failed:
      HomeFailureText(text: "最近の入力を読み込めませんでした。画面を開き直してください")
    case .recent(let inputs):
      UtterCard {
        if inputs.isEmpty {
          Text("まだ入力履歴がありません")
            .font(UtterTypography.caption)
            .foregroundStyle(UtterTheme.windowSecondaryText)
            .frame(minHeight: UtterMetrics.rowMinHeight)
        }
        ForEach(Array(inputs.enumerated()), id: \.element.id) { index, input in
          if index > 0 { UtterCardDivider() }
          HomeRecentInputRow(input: input) { removing = input.id }
        }
      }
    }
  }

  private func openInputHistory() {
    openWindow(id: InputHistoryScene.windowID)
    bringToFront()
  }
}

/// 最近の入力の1件。日時と本文（2行まで）と、コピー・削除のボタンを出す。コピーは省いた分も含む全文
private struct HomeRecentInputRow: View {
  let input: HomeRecentInput
  let remove: () -> Void

  var body: some View {
    HStack(spacing: UtterSpacing.small) {
      text
      HistoryCopyButton(text: input.text)
      Button("削除", role: .destructive, action: remove)
    }
    .padding(.vertical, UtterSpacing.extraSmall)
  }

  private var text: some View {
    VStack(alignment: .leading, spacing: UtterSpacing.hairline) {
      Text(input.timeText)
        .font(UtterTypography.caption)
        .foregroundStyle(UtterTheme.windowSecondaryText)
      Text(input.text)
        .font(UtterTypography.rowTitle)
        .foregroundStyle(UtterTheme.windowText)
        .lineLimit(2)
        .truncationMode(.tail)
    }
    .frame(maxWidth: .infinity, minHeight: UtterMetrics.rowMinHeight, alignment: .leading)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(input.accessibilityLabel)
  }
}

/// 今月の料金（目安）。「内訳を見る」で設定の「AIと料金」を開く
private struct HomeCostRow: View {
  let state: HomeCostState
  let openCostSettings: () -> Void

  var body: some View {
    UtterSettingRow(
      title: "今月の料金（目安）", detail: state.detail.isEmpty ? nil : state.detail
    ) {
      HStack(spacing: UtterSpacing.medium) {
        Text(state.value)
          .font(UtterTypography.rowTitle.weight(.semibold))
          .foregroundStyle(UtterTheme.windowText)
          .accessibilityLabel("今月の料金")
          .accessibilityValue(state.value)
        Button("内訳を見る", action: openCostSettings)
      }
    }
  }
}

/// 今日の文字数・連続日数・今月の料金・30日の推移
private struct HomeUsageView: View {
  let overview: HomeUsageOverview
  let costRow: HomeCostRow

  var body: some View {
    VStack(alignment: .leading, spacing: UtterSpacing.extraLarge) {
      UtterCard {
        UtterValueRow(title: "今日の文字数", value: overview.todayText)
        UtterCardDivider()
        UtterValueRow(
          title: "連続日数", detail: "音声入力した日が続いている日数です", value: overview.streakText)
        UtterCardDivider()
        costRow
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
