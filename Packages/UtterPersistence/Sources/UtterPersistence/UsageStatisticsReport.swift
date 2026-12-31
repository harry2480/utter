import Foundation
import UtterCore

/// 統計の画面で選ぶ期間（AI-08, AC-22, #297）
public enum UsageStatisticsPeriod: String, Hashable, Sendable, CaseIterable {
  /// 今月（1日から今日まで。日ごと）
  case thisMonth
  /// 先月（月の全日。日ごと）
  case lastMonth
  /// 直近 12 か月（今月を含む。月ごと）
  case last12Months
}

/// 統計の画面に出す集計（AI-08, AC-22, #297）。画面から切り離した値で、数・日付・送信先・モデル名だけを持ち、本文は持たない。
///
/// 推定費用は記録した時点の単価表で計算した**推定値**で、請求額ではない（AI-05）。通貨ごとに分け、足し合わせない。
/// 単価表がなく費用を出せなかった送信は 0 円として数えず、`unpricedCount` に数える
public struct UsageStatisticsReport: Hashable, Sendable {
  /// 推定費用の推移の区切り
  public enum Granularity: Hashable, Sendable {
    case day
    case month
  }

  /// 推移の1区切り（1日または1か月）
  public struct Bucket: Hashable, Sendable {
    public enum Key: Hashable, Sendable {
      case day(UsageDate)
      case month(UsageMonth)
    }

    public let key: Key
    /// 通貨ごとの推定費用
    public let costs: [String: Decimal]
    /// トークン課金の送信先へ送ったが、単価表がなく推定費用を出せなかった件数
    public let unpricedCount: Int

    public init(key: Key, costs: [String: Decimal], unpricedCount: Int) {
      self.key = key
      self.costs = costs
      self.unpricedCount = unpricedCount
    }

    /// 単価表がなく、費用を1件も出せなかった区切り（0 円と区別する）
    public var isUnpriced: Bool {
      costs.isEmpty && unpricedCount > 0
    }

    /// 費用を出せた送信と、単価表がなく出せなかった送信が混ざる区切り（棒の高さに含まれない分がある）
    public var isPartiallyUnpriced: Bool {
      !costs.isEmpty && unpricedCount > 0
    }
  }

  /// 内訳の1行（送信先・モデル・用途のどれか1つ）
  public struct Line: Hashable, Sendable {
    public let key: UsageEventGroupKey
    /// 件数
    public let count: Int
    /// 通貨ごとの推定費用
    public let costs: [String: Decimal]
    /// 単価表がなく推定費用を出せなかった件数
    public let unpricedCount: Int
    /// トークン課金ではない送信先（Sign in with ChatGPT）の件数。推定費用は「対象外」
    public let notApplicableCount: Int

    public init(
      key: UsageEventGroupKey, count: Int, costs: [String: Decimal], unpricedCount: Int,
      notApplicableCount: Int
    ) {
      self.key = key
      self.count = count
      self.costs = costs
      self.unpricedCount = unpricedCount
      self.notApplicableCount = notApplicableCount
    }
  }

  /// 失敗・退避の種類ごとの回数
  public struct FailureCount: Hashable, Sendable {
    /// 種類。退避で理由がわからないときは `nil`
    public let failure: UsageEvent.Failure?
    public let count: Int

    public init(failure: UsageEvent.Failure?, count: Int) {
      self.failure = failure
      self.count = count
    }
  }

  public let period: UsageStatisticsPeriod
  public let granularity: Granularity
  /// 期間のすべての日（または月）。古い順。記録のない区切りも費用なし・0 件で入れる
  public let buckets: [Bucket]
  /// クラウドへの送信の、送信先ごとの内訳。件数の多い順
  public let byDestination: [Line]
  /// クラウドへの送信の、モデルごとの内訳。件数の多い順
  public let byModel: [Line]
  /// クラウドへの送信の、用途ごとの内訳（整形・クラウド STT・Edit・Compose）。件数の多い順
  public let byPurpose: [Line]
  /// 音声入力の回数
  public let dictationCount: Int
  /// クラウドへの送信の回数
  public let cloudSendCount: Int
  /// 録音の合計時間（秒）
  public let recordingSeconds: Double
  /// 入れた文字数
  public let characterCount: Int
  public let inputTokens: Int
  public let outputTokens: Int
  /// クラウド STT へ送った音声の合計（秒）
  public let audioSeconds: Double
  /// 失敗の種類ごとの回数（AI-06）。多い順
  public let failures: [FailureCount]
  /// ローカルへの退避の理由ごとの回数。多い順
  public let fallbacks: [FailureCount]
  /// 送った後に利用者が取り消した回数
  public let cancelledCount: Int
  /// 通貨ごとの推定費用の合計
  public let costTotals: [String: Decimal]
  /// 単価表がなく推定費用を出せなかった送信の件数
  public let unpricedCount: Int
  /// Sign in with ChatGPT への送信の件数（推定費用は対象外）
  public let notApplicableCount: Int
  /// 推定費用の計算に使った単価表の更新日。新しい順
  public let priceTableDates: [UsageDate]

  /// 期間の記録がない
  public var isEmpty: Bool {
    dictationCount == 0 && cloudSendCount == 0
  }

  /// 通貨が2つ以上ある
  public var hasMultipleCurrencies: Bool {
    costTotals.count > 1
  }

  /// 出てくる通貨（通貨コードの順）
  public var currencies: [String] {
    costTotals.keys.sorted()
  }

  /// 記録から集計する。`records` は期間の記録（ほかの期間の記録が混ざっていたら除く）
  ///
  /// - Parameters:
  ///   - today: 集計する時点の今日（端末の暦とタイムゾーン）
  public init(
    period: UsageStatisticsPeriod, records: [UsageEventRecord], today: UsageDate
  ) throws {
    self.period = period
    let range = try Self.range(of: period, today: today)
    let inRange = records.filter { range.months.contains($0.month) && $0.day <= today }
    let records =
      period == .last12Months
      ? inRange : inRange.filter { range.days.contains($0.day) }

    granularity = period == .last12Months ? .month : .day
    let keys: [Bucket.Key] =
      period == .last12Months ? range.months.map { .month($0) } : range.days.map { .day($0) }
    var bucketCosts: [Bucket.Key: [String: Decimal]] = [:]
    var bucketUnpriced: [Bucket.Key: Int] = [:]

    var dictationCount = 0
    var recordingSeconds: Double = 0
    var characterCount = 0
    var cloud: [UsageEventRecord] = []
    var failures: [UsageEvent.Failure?: Int] = [:]
    var fallbacks: [UsageEvent.Failure?: Int] = [:]
    var cancelledCount = 0
    var priceTableDates: Set<UsageDate> = []

    for record in records {
      let event = record.event
      switch event.outcome {
      case .succeeded: break
      case .fellBack(let failure): fallbacks[failure, default: 0] += 1
      case .failed(let failure): failures[failure, default: 0] += 1
      case .cancelled: cancelledCount += 1
      }
      if event.purpose == .dictation {
        dictationCount += 1
        recordingSeconds += event.recordingSeconds ?? 0
        characterCount = Self.sum(characterCount, event.characterCount ?? 0)
        continue
      }
      cloud.append(record)
      let key: Bucket.Key = period == .last12Months ? .month(record.month) : .day(record.day)
      if let cost = event.estimatedCost {
        bucketCosts[key, default: [:]][cost.currencyCode, default: 0] += cost.amount
        priceTableDates.insert(cost.priceTableUpdatedOn)
      } else if Self.isUnpriced(event) {
        bucketUnpriced[key, default: 0] += 1
      }
    }

    buckets = keys.map {
      Bucket(key: $0, costs: bucketCosts[$0] ?? [:], unpricedCount: bucketUnpriced[$0] ?? 0)
    }
    byDestination = Self.lines(of: cloud, by: .destination)
    byModel = Self.lines(of: cloud, by: .model)
    byPurpose = Self.lines(of: cloud, by: .purpose)
    self.dictationCount = dictationCount
    cloudSendCount = cloud.count
    self.recordingSeconds = recordingSeconds
    self.characterCount = characterCount
    inputTokens = cloud.reduce(0) { Self.sum($0, $1.event.inputTokens ?? 0) }
    outputTokens = cloud.reduce(0) { Self.sum($0, $1.event.outputTokens ?? 0) }
    audioSeconds = cloud.reduce(0) { $0 + ($1.event.audioSeconds ?? 0) }
    self.failures = Self.sorted(failures)
    self.fallbacks = Self.sorted(fallbacks)
    self.cancelledCount = cancelledCount
    var costTotals: [String: Decimal] = [:]
    for costs in bucketCosts.values {
      costTotals.merge(costs, uniquingKeysWith: +)
    }
    self.costTotals = costTotals
    unpricedCount = cloud.filter { Self.isUnpriced($0.event) }.count
    notApplicableCount = cloud.filter { $0.event.destination == .chatGPTSignIn }.count
    self.priceTableDates = priceTableDates.sorted(by: >)
  }

  /// トークン課金の送信先へ送り、トークン数（音声の秒数）が分かったのに推定費用がない（単価表がない・単価表にモデルがない）。
  /// 課金されない失敗（認証の失効・利用枠の不足など）は、送った音声の秒数が残っていても含めない
  static func isUnpriced(_ event: UsageEvent) -> Bool {
    guard event.purpose != .dictation, event.estimatedCost == nil,
      let destination = event.destination, destination != .chatGPTSignIn
    else { return false }
    switch event.outcome {
    case .failed(let failure), .fellBack(let failure?):
      if failure.isUnbilled { return false }
    case .succeeded, .fellBack(nil), .cancelled: break
    }
    return event.inputTokens != nil || event.outputTokens != nil || event.audioSeconds != nil
  }

  private static func lines(
    of records: [UsageEventRecord], by grouping: UsageEventGrouping
  ) -> [Line] {
    UsageEventTotal.totals(of: records, by: grouping).map { total in
      let matching = records.filter { groupKey(of: $0, by: grouping) == total.key }
      return Line(
        key: total.key, count: total.count, costs: total.estimatedCosts,
        unpricedCount: matching.filter { isUnpriced($0.event) }.count,
        notApplicableCount: matching.filter { $0.event.destination == .chatGPTSignIn }.count)
    }
    // 件数の多い順。同じ件数なら最初に現れた順（安定ソート）
    .enumerated().sorted { ($0.element.count, -$0.offset) > ($1.element.count, -$1.offset) }
    .map(\.element)
  }

  private static func groupKey(
    of record: UsageEventRecord, by grouping: UsageEventGrouping
  ) -> UsageEventGroupKey? {
    switch grouping {
    case .destination: .destination(record.event.destination)
    case .model: .model(record.event.model)
    case .purpose: .purpose(record.event.purpose)
    default: nil
    }
  }

  private static func sorted(_ counts: [UsageEvent.Failure?: Int]) -> [FailureCount] {
    counts.map { FailureCount(failure: $0.key, count: $0.value) }
      .sorted {
        ($0.count, $1.failure?.rawValue ?? "") > ($1.count, $0.failure?.rawValue ?? "")
      }
  }

  private static func sum(_ total: Int, _ value: Int) -> Int {
    let (result, overflow) = total.addingReportingOverflow(value)
    return overflow ? .max : result
  }

  /// 期間の日と月（古い順）
  static func range(
    of period: UsageStatisticsPeriod, today: UsageDate
  ) throws -> (days: [UsageDate], months: [UsageMonth]) {
    let thisMonth = try UsageMonth(year: today.year, month: today.month)
    switch period {
    case .thisMonth:
      return (
        (1...today.day).compactMap { UsageDate(year: today.year, month: today.month, day: $0) },
        [thisMonth]
      )
    case .lastMonth:
      let last = try thisMonth.adding(months: -1)
      let days = (1...last.dayCount).compactMap {
        UsageDate(year: last.year, month: last.month, day: $0)
      }
      return (days, [last])
    case .last12Months:
      let months = try (0..<12).reversed().map { try thisMonth.adding(months: -$0) }
      return ([], months)
    }
  }
}

extension UsageMonth {
  /// `months` か月ずらした月
  func adding(months: Int) throws -> UsageMonth {
    let zeroBased = year * 12 + (month - 1) + months
    return try UsageMonth(year: zeroBased / 12, month: zeroBased % 12 + 1)
  }

  /// 月の日数（グレゴリオ暦）
  public var dayCount: Int {
    switch month {
    case 2:
      let leap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
      return leap ? 29 : 28
    case 4, 6, 9, 11: return 30
    default: return 31
    }
  }
}

/// 統計の画面の状態。「統計を記録しない」設定のときは、0 と区別して `notRecording` を返す
public enum UsageStatisticsStatus: Hashable, Sendable {
  /// 「統計を記録する」（`AppSettings.usageStatisticsEnabled`）がオフ
  case notRecording
  case recorded(UsageStatisticsReport)
}

extension UsageEventStore {
  /// 統計の画面に出す集計を `usageEvent` 表から求める（#297）。読むだけで、書かない。
  ///
  /// - Parameters:
  ///   - now: 現在時刻
  ///   - calendar: 「今日」を決める暦。記録の口（`UsageEventRecorder`）に渡したのと同じ `Calendar` の値を渡す
  ///   - isRecordingEnabled: 最新の「統計を記録する」の設定。オフならデータベースを読まずに `notRecording` を返す
  public func usageStatisticsStatus(
    period: UsageStatisticsPeriod, asOf now: Date, calendar: Calendar, isRecordingEnabled: Bool
  ) throws -> UsageStatisticsStatus {
    guard isRecordingEnabled else { return .notRecording }
    guard let today = UsageDate(now, in: calendar) else { throw UsageEventStoreError.invalidDate }
    let months = try UsageStatisticsReport.range(of: period, today: today).months
    guard let first = months.first, let last = months.last else {
      throw UsageEventStoreError.invalidDate
    }
    let report = try UsageStatisticsReport(
      period: period, records: try records(from: first, through: last), today: today)
    return .recorded(report)
  }
}
