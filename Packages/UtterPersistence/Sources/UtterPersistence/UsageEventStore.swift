import Foundation
import GRDB
import UtterCore

/// 使用量と費用の統計の保存層（AI-08, AC-22）。
///
/// `UsageEvent` を1件ずつ `usageEvent` 表に残す。本文・音声・入力先は持たない。
/// 日・月の区切りは予算と同じく、記録した時点の端末の暦とタイムゾーンで決めて保存する（`UsageMonth`・`UsageDate`）。
/// 予算の判定に使う月の合計（`monthlyUsage` 表・`MonthlyUsageStore`）とは別の表で、ここで消しても月の合計は変わらない。
/// 削除した行がファイルに残らないよう、`UtterDatabase` は削除した領域を上書きする設定で開く。
public struct UsageEventStore: Sendable {
  /// 残す月数。今月を含めて 13 か月（今月と前の 12 か月）より古い記録は `removeExpired` で消す
  public static let retainedMonths = 13

  private let database: UtterDatabase

  public init(database: UtterDatabase) {
    self.database = database
  }

  /// 1件を記録する。日・月は `event.occurredAt` を `calendar` で区切って決める
  public func record(_ event: UsageEvent, calendar: Calendar) throws {
    try Self.validate(event)
    guard let day = UsageDate(event.occurredAt, in: calendar),
      let month = try? UsageMonth(year: day.year, month: day.month)
    else { throw UsageEventStoreError.invalidDate }
    let cost = event.estimatedCost
    let (outcome, failure) = Self.encode(event.outcome)
    try database.writer.write { db in
      try db.execute(
        sql: """
          INSERT INTO usageEvent (
            occurredAt, monthIndex, dayIndex, purpose, destination, model, inputTokens, outputTokens,
            audioSeconds, costAmount, currencyCode, priceTableUpdatedOn, outcome, failure,
            recordingSeconds, characterCount
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
          """,
        arguments: [
          event.occurredAt.timeIntervalSince1970, month.index, day.index, event.purpose.rawValue,
          event.destination?.rawValue, event.model, event.inputTokens, event.outputTokens,
          event.audioSeconds, cost.map { Self.encode($0.amount) }, cost?.currencyCode,
          cost?.priceTableUpdatedOn.index, outcome, failure, event.recordingSeconds,
          event.characterCount,
        ])
    }
  }

  /// `start` から `end` まで（両端を含む）の月の記録。古い順
  public func records(from start: UsageMonth, through end: UsageMonth) throws -> [UsageEventRecord]
  {
    guard start <= end else { return [] }
    return try database.writer.read { db in
      try Row.fetchAll(
        db,
        sql: """
          SELECT * FROM usageEvent WHERE monthIndex BETWEEN ? AND ?
          ORDER BY occurredAt, id
          """,
        arguments: [start.index, end.index]
      ).map(Self.decode)
    }
  }

  /// `start` から `end` まで（両端を含む）の月の記録を、`grouping` の区分ごとに合計する。区分の並びは最初に現れた順
  public func totals(
    from start: UsageMonth, through end: UsageMonth, by grouping: UsageEventGrouping
  ) throws -> [UsageEventTotal] {
    UsageEventTotal.totals(of: try records(from: start, through: end), by: grouping)
  }

  /// `month` に、単価がなく推定費用を出せなかった送信があるか。条件は `UsageStatisticsReport.isUnpriced` と同じ
  public func hasUnpricedEvents(in month: UsageMonth) throws -> Bool {
    let unbilled = UsageEvent.Failure.allCases.filter(\.isUnbilled).map(\.rawValue)
    return try database.writer.read { db in
      try Bool.fetchOne(
        db,
        sql: """
          SELECT EXISTS (
            SELECT 1 FROM usageEvent
            WHERE monthIndex = ? AND purpose <> ? AND destination <> ? AND costAmount IS NULL
              AND COALESCE(inputTokens, outputTokens, audioSeconds) IS NOT NULL
              AND COALESCE(failure, '') NOT IN (\(databaseQuestionMarks(count: unbilled.count)))
          )
          """,
        arguments: [
          month.index, UsageEvent.Purpose.dictation.rawValue,
          UsageEvent.Destination.chatGPTSignIn.rawValue,
        ] + StatementArguments(unbilled)) ?? false
    }
  }

  /// `date` の月（`calendar` で区切る）を含めて `retainedMonths` か月より古い記録を消す
  public func removeExpired(asOf date: Date, calendar: Calendar) throws {
    let components = calendar.dateComponents([.year, .month], from: date)
    guard let year = components.year, let monthNumber = components.month,
      let month = try? UsageMonth(year: year, month: monthNumber)
    else { throw UsageEventStoreError.invalidDate }
    let oldestKept = month.index - (Self.retainedMonths - 1)
    try database.writer.write { db in
      try db.execute(sql: "DELETE FROM usageEvent WHERE monthIndex < ?", arguments: [oldestKept])
    }
  }

  /// 統計をすべて消す（「統計を消す」）。予算の判定に使う月の合計（`monthlyUsage`）は消さない
  public func removeAll() throws {
    try database.writer.write { db in
      try db.execute(sql: "DELETE FROM usageEvent")
    }
  }

  // MARK: - 変換

  private static func validate(_ event: UsageEvent) throws {
    let counts = [event.inputTokens, event.outputTokens, event.characterCount].compactMap { $0 }
    let seconds = [event.audioSeconds, event.recordingSeconds].compactMap { $0 }
    guard counts.allSatisfy({ $0 >= 0 }), seconds.allSatisfy({ $0.isFinite && $0 >= 0 }),
      event.occurredAt.timeIntervalSince1970.isFinite
    else { throw UsageEventStoreError.invalidEvent }
    if let cost = event.estimatedCost {
      guard !cost.amount.isNaN, cost.amount >= 0,
        cost.currencyCode.count == 3,
        cost.currencyCode.allSatisfy({ $0.isASCII && $0.isUppercase })
      else { throw UsageEventStoreError.invalidEvent }
    }
  }

  private static func encode(_ outcome: UsageEvent.Outcome) -> (String, String?) {
    switch outcome {
    case .succeeded: ("succeeded", nil)
    case .fellBack(let failure): ("fellBack", failure?.rawValue)
    case .failed(let failure): ("failed", failure.rawValue)
    case .cancelled: ("cancelled", nil)
    }
  }

  private static func decodeOutcome(_ outcome: String, failure: String?) throws
    -> UsageEvent.Outcome
  {
    let parsed = try failure.map { raw in
      guard let value = UsageEvent.Failure(rawValue: raw) else {
        throw UsageEventStoreError.corruptedRecord
      }
      return value
    }
    switch (outcome, parsed) {
    case ("succeeded", nil): return .succeeded
    case ("fellBack", _): return .fellBack(parsed)
    case ("failed", let failure?): return .failed(failure)
    case ("cancelled", nil): return .cancelled
    default: throw UsageEventStoreError.corruptedRecord
    }
  }

  private static func decode(_ row: Row) throws -> UsageEventRecord {
    guard let purpose = UsageEvent.Purpose(rawValue: row["purpose"]),
      let day = UsageDate(index: row["dayIndex"])
    else { throw UsageEventStoreError.corruptedRecord }
    let month = try UsageMonth(index: row["monthIndex"])
    var destination: UsageEvent.Destination?
    if let raw: String = row["destination"] {
      guard let value = UsageEvent.Destination(rawValue: raw) else {
        throw UsageEventStoreError.corruptedRecord
      }
      destination = value
    }
    var cost: UsageEvent.EstimatedCost?
    if let amountText: String = row["costAmount"] {
      guard let currencyCode: String = row["currencyCode"],
        let updatedIndex: Int = row["priceTableUpdatedOn"],
        let updatedOn = UsageDate(index: updatedIndex)
      else { throw UsageEventStoreError.corruptedRecord }
      cost = UsageEvent.EstimatedCost(
        amount: try decode(amountText), currencyCode: currencyCode, priceTableUpdatedOn: updatedOn)
    }
    let event = UsageEvent(
      occurredAt: Date(timeIntervalSince1970: row["occurredAt"]), purpose: purpose,
      destination: destination, model: row["model"], inputTokens: row["inputTokens"],
      outputTokens: row["outputTokens"], audioSeconds: row["audioSeconds"], estimatedCost: cost,
      outcome: try decodeOutcome(row["outcome"], failure: row["failure"]),
      recordingSeconds: row["recordingSeconds"], characterCount: row["characterCount"])
    return UsageEventRecord(event: event, month: month, day: day)
  }

  /// 地域設定によらず、小数点を `.` にした文字列で保存する（`MonthlyUsageStore` と同じ形式）
  private static let posix = Locale(identifier: "en_US_POSIX")

  private static func encode(_ amount: Decimal) -> String {
    NSDecimalNumber(decimal: amount).description(withLocale: posix)
  }

  private static func decode(_ text: String) throws -> Decimal {
    guard let amount = Decimal(string: text, locale: posix), !amount.isNaN, encode(amount) == text
    else { throw UsageEventStoreError.corruptedRecord }
    return amount
  }
}

/// 保存されている統計の1件と、記録した時点の暦で区切った月・日
public struct UsageEventRecord: Hashable, Sendable {
  public let event: UsageEvent
  public let month: UsageMonth
  public let day: UsageDate
}

/// 統計を合計する区分
public enum UsageEventGrouping: Hashable, Sendable, CaseIterable {
  case purpose
  case destination
  case model
  case outcome
  case day
  case month
}

/// 合計の区分の値
public enum UsageEventGroupKey: Hashable, Sendable {
  case purpose(UsageEvent.Purpose)
  /// 送信先。音声入力の1回は `nil`
  case destination(UsageEvent.Destination?)
  /// モデル名。音声入力の1回は `nil`
  case model(String?)
  case outcome(UsageEvent.Outcome)
  case day(UsageDate)
  case month(UsageMonth)
}

/// 区分ごとの合計。数だけを持つ
public struct UsageEventTotal: Hashable, Sendable {
  public let key: UsageEventGroupKey
  /// 件数
  public var count = 0
  public var inputTokens = 0
  public var outputTokens = 0
  public var audioSeconds: Double = 0
  public var recordingSeconds: Double = 0
  public var characterCount = 0
  /// 推定費用の合計。通貨ごとに分け、為替換算はしない
  public var estimatedCosts: [String: Decimal] = [:]
  /// 推定費用のない件数（単価表がない・トークン課金ではない・送らなかった）
  public var countWithoutCost = 0

  public init(key: UsageEventGroupKey) {
    self.key = key
  }

  /// 記録を区分ごとに合計する。区分の並びは最初に現れた順
  public static func totals(
    of records: [UsageEventRecord], by grouping: UsageEventGrouping
  ) -> [UsageEventTotal] {
    var order: [UsageEventGroupKey] = []
    var totals: [UsageEventGroupKey: UsageEventTotal] = [:]
    for record in records {
      let key = groupKey(of: record, by: grouping)
      if totals[key] == nil {
        order.append(key)
        totals[key] = UsageEventTotal(key: key)
      }
      totals[key]?.add(record.event)
    }
    return order.compactMap { totals[$0] }
  }

  private static func groupKey(
    of record: UsageEventRecord, by grouping: UsageEventGrouping
  ) -> UsageEventGroupKey {
    switch grouping {
    case .purpose: .purpose(record.event.purpose)
    case .destination: .destination(record.event.destination)
    case .model: .model(record.event.model)
    case .outcome: .outcome(record.event.outcome)
    case .day: .day(record.day)
    case .month: .month(record.month)
    }
  }

  private mutating func add(_ event: UsageEvent) {
    count += 1
    inputTokens = Self.sum(inputTokens, event.inputTokens)
    outputTokens = Self.sum(outputTokens, event.outputTokens)
    characterCount = Self.sum(characterCount, event.characterCount)
    audioSeconds += event.audioSeconds ?? 0
    recordingSeconds += event.recordingSeconds ?? 0
    if let cost = event.estimatedCost {
      estimatedCosts[cost.currencyCode, default: 0] += cost.amount
    } else {
      countWithoutCost += 1
    }
  }

  /// 桁あふれしたら上限で止める
  private static func sum(_ total: Int, _ value: Int?) -> Int {
    let (result, overflow) = total.addingReportingOverflow(value ?? 0)
    return overflow ? .max : result
  }
}

/// 統計の保存エラー。本文や利用者の入力は含めない
public enum UsageEventStoreError: Error, Hashable, Sendable {
  /// 負の数・有限でない秒数・不正な通貨コードなど、記録できない値
  case invalidEvent
  /// 日時を暦で区切れない（年が 1〜9999 の範囲外など）
  case invalidDate
  /// 保存されている記録を読めない
  case corruptedRecord
}
