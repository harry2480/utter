import Foundation
import UtterCore

/// 統計の画面（macOS・iOS, #297）に出す名前。両方の画面で同じ言葉にする
extension UsageStatisticsPeriod {
  public var displayName: String {
    switch self {
    case .thisMonth: "今月"
    case .lastMonth: "先月"
    case .last12Months: "直近12か月"
    }
  }
}

extension UsageEvent.Purpose {
  public var displayName: String {
    switch self {
    case .dictation: "音声入力"
    case .refinement: "文章を整える"
    case .cloudSpeechRecognition: "クラウド音声認識"
    case .edit: "声で編集"
    case .compose: "話して文章を作る"
    case .translation: "翻訳"
    case .ask: "質問"
    case .translationFollowUp: "翻訳の質問"
    }
  }
}

extension UsageEvent.Destination {
  public var displayName: String {
    switch self {
    case .claude: "Claude（API キー）"
    case .chatGPTSignIn: "Sign in with ChatGPT"
    case .openAIAPIKey: "OpenAI（API キー）"
    }
  }
}

extension UsageEvent.Failure {
  public var displayName: String {
    switch self {
    case .timeout: "タイムアウト"
    case .authenticationExpired: "認証の失効"
    case .quotaExceeded: "利用枠の不足"
    case .budgetExceeded: "月の上限の超過"
    case .budgetUnverifiable: "月の上限を確認できない"
    case .networkUnavailable: "ネットワークの切断"
    case .invalidResponse: "応答の不正"
    case .providerCancelled: "送信の中断"
    case .validationFailed: "応答の検証の失敗"
    }
  }
}

extension UsageStatisticsReport.Line {
  /// 内訳の行の名前
  public var displayName: String {
    switch key {
    case .destination(let destination): destination?.displayName ?? "不明"
    case .model(let model): model ?? "不明"
    case .purpose(let purpose): purpose.displayName
    case .outcome, .day, .month: "不明"
    }
  }
}

extension UsageStatisticsReport.FailureCount {
  public var displayName: String {
    failure?.displayName ?? "理由不明"
  }
}

extension UsageStatisticsReport.Bucket {
  /// 推移の区切りの短い名前（例：「12/2」「2026/12」）
  public var shortLabel: String {
    switch key {
    case .day(let date): "\(date.month)/\(date.day)"
    case .month(let month): "\(month.year)/\(month.month)"
    }
  }
}

extension UsageDate {
  /// 年月日（例：「2026/12/2」）
  public var displayText: String {
    "\(year)/\(month)/\(day)"
  }
}

/// 統計の画面の数の書式（#297）。端末の言語設定に左右されないよう、日本語の書式に固定する
public enum UsageStatisticsText {
  private static let locale = Locale(identifier: "ja_JP")

  /// 通貨ごとの金額を「 / 」でつなぐ（通貨コードの順。足し合わせない）。空なら `nil`
  public static func costs(_ costs: [String: Decimal]) -> String? {
    guard !costs.isEmpty else { return nil }
    return costs.keys.sorted().map { currency($0, costs[$0] ?? 0) }.joined(separator: " / ")
  }

  /// 金額（例：「$1.23」「￥150」）。0 でないのに通貨の最小の桁に満たない額は「<$0.01」のように出す（0 と見せない）
  public static func currency(_ code: String, _ amount: Decimal) -> String {
    let style = Decimal.FormatStyle.Currency(code: code).locale(locale)
    let formatter = NumberFormatter()
    formatter.numberStyle = .currency
    formatter.currencyCode = code
    formatter.locale = locale
    let digits = formatter.maximumFractionDigits
    var unit = Decimal(1)
    for _ in 0..<digits { unit /= 10 }
    let magnitude = amount < 0 ? -amount : amount
    if magnitude > 0, magnitude < unit / 2 {
      return "<" + unit.formatted(style)
    }
    return amount.formatted(style)
  }

  /// 3桁ごとに区切った数
  public static func number(_ value: Int) -> String {
    value.formatted(.number.locale(locale))
  }

  /// 時間（例：「1時間2分」「3分4秒」「5秒」）。1秒未満は切り捨て
  public static func duration(_ seconds: Double) -> String {
    let total = seconds.isFinite ? Int(min(max(seconds, 0), 1e15)) : 0
    let hours = total / 3600
    let minutes = total % 3600 / 60
    let rest = total % 60
    if hours > 0 { return "\(number(hours))時間\(minutes)分" }
    if minutes > 0 { return "\(minutes)分\(rest)秒" }
    return "\(rest)秒"
  }
}
