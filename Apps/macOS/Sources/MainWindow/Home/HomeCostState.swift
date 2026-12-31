import UtterAI

/// ホームの「今月の料金（目安）」に出す文字（WIN-04, AI-05）。
///
/// 設定の「AIと料金」と同じ今月の推定費用から作る。詳しい理由や内訳は「AIと料金」に出し、ここでは短く案内する
struct HomeCostState: Equatable, Sendable {
  let value: String
  let detail: String

  @MainActor
  init(cost: SettingsModel.CostState, display: (EstimatedCostSummary) -> CostDisplay) {
    switch cost {
    case .loading:
      value = "読み込み中…"
      detail = ""
    case .summary(let summary):
      let display = display(summary)
      value = display.amount(summary.estimatedSpent)
      let base: String
      if let limit = display.limit, let remaining = display.remaining {
        base =
          summary.estimatedRemaining > 0
          ? "上限 \(limit) まで、あと \(remaining)" : "上限 \(limit) に達したため、料金がかかる送信を止めています"
      } else {
        base = "月の上限は決めていません"
      }
      detail = summary.excludesUnpricedUsage ? "\(base)。単価がないモデルの分は含みません" : base
    case .unavailable(.priceTableIncomplete):
      value = "—"
      detail = "「AIと料金」でモデルの単価を入れると表示します。この Mac の中だけで使うなら要りません"
    case .unavailable(.exchangeRateUnavailable):
      value = "—"
      detail = "為替レートを取れるまで、料金がかかる送信を止めています"
    case .unavailable:
      value = "—"
      detail = "まだ計算できません。足りないものは「AIと料金」で確かめられます"
    case .unreadable:
      value = "—"
      detail = "料金の記録を読み込めませんでした"
    }
  }
}
