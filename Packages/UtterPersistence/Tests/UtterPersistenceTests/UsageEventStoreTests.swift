import Foundation
import GRDB
import Synchronization
import Testing
import UtterCore

@testable import UtterPersistence

/// 日時と暦を固定するための補助
private enum UsageTestClock {
  static var tokyo: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Tokyo")!
    return calendar
  }

  /// 東京の暦での日時
  static func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12) -> Date {
    tokyo.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
  }
}

struct UsageEventStoreTests {
  private let database: UtterDatabase
  private let store: UsageEventStore
  private let calendar = UsageTestClock.tokyo

  init() throws {
    database = try UtterDatabase.inMemory()
    store = UsageEventStore(database: database)
  }

  private func month(_ year: Int, _ month: Int) throws -> UsageMonth {
    try UsageMonth(year: year, month: month)
  }

  private func refinement(
    at date: Date, model: String = "claude-haiku-5-5", cost: String? = "0.0125",
    currency: String = "USD", outcome: UsageEvent.Outcome = .succeeded
  ) -> UsageEvent {
    UsageEvent(
      occurredAt: date, purpose: .refinement, destination: .claude, model: model,
      inputTokens: 100, outputTokens: 20,
      estimatedCost: cost.map {
        UsageEvent.EstimatedCost(
          amount: Decimal(string: $0)!, currencyCode: currency,
          priceTableUpdatedOn: UsageDate(year: 2026, month: 11, day: 1)!)
      },
      outcome: outcome)
  }

  private func dictation(at date: Date, seconds: Double, characters: Int) -> UsageEvent {
    UsageEvent(
      occurredAt: date, purpose: .dictation, outcome: .fellBack(.validationFailed),
      recordingSeconds: seconds, characterCount: characters)
  }

  @Test("AI-08: 記録した数を、日・月の区切りとともにそのまま読み戻せる")
  func roundTrips() throws {
    let refined = refinement(at: UsageTestClock.date(2026, 12, 1, hour: 0))
    let spoken = dictation(
      at: UsageTestClock.date(2026, 12, 2), seconds: 4.25, characters: 30)
    let speech = UsageEvent(
      occurredAt: UsageTestClock.date(2026, 12, 3), purpose: .cloudSpeechRecognition,
      destination: .openAIAPIKey, model: "gpt-4o-mini-transcribe", audioSeconds: 7.5,
      outcome: .cancelled)
    let chatGPT = UsageEvent(
      occurredAt: UsageTestClock.date(2026, 12, 4), purpose: .edit, destination: .chatGPTSignIn,
      model: "gpt-5", outcome: .failed(.quotaExceeded))
    for event in [refined, spoken, speech, chatGPT] {
      try store.record(event, calendar: calendar)
    }

    let records = try store.records(from: month(2026, 12), through: month(2026, 12))

    #expect(records.map(\.event) == [refined, spoken, speech, chatGPT])
    // 東京の 12月1日 0時（UTC では 11月30日）は、記録した暦で 12月1日に数える
    #expect(records.first?.day == UsageDate(year: 2026, month: 12, day: 1))
    #expect(records.allSatisfy { $0.month == (try? month(2026, 12)) })
  }

  @Test("AI-05, AI-08: 0 円で残っていた以前の記録は、移行で1回だけ「単価なし」にする。費用のある記録とトークン数が 0 の記録は変えない")
  func migratesZeroCostToUnpriced() throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent("v16.sqlite")
    let queue = try DatabaseQueue(path: url.path)
    try UtterDatabase.migrator.migrate(queue, upTo: "v16")
    // 費用・入力・出力のトークン数。最後はトークン数の届かなかった失敗
    let rows: [(cost: String, input: Int?, output: Int?)] = [
      ("0", 100, 20), ("0.0125", 100, 20), ("0", 0, 0), ("0", nil, nil),
    ]
    try queue.write { db in
      for (index, row) in rows.enumerated() {
        try db.execute(
          sql: """
            INSERT INTO usageEvent (
              occurredAt, monthIndex, dayIndex, purpose, destination, model, inputTokens,
              outputTokens, costAmount, currencyCode, priceTableUpdatedOn, outcome
            ) VALUES (?, ?, 20261205, 'refinement', 'claude', 'm', ?, ?, ?, 'USD', 20261205, 'succeeded')
            """,
          arguments: [index, 2026 * 12 + 11, row.input, row.output, row.cost])
      }
    }
    try queue.close()

    let migrated = UsageEventStore(database: try UtterDatabase.open(at: url))
    let events = try migrated.records(from: month(2026, 12), through: month(2026, 12)).map(\.event)

    #expect(events.map { $0.estimatedCost?.amount } == [nil, Decimal(string: "0.0125")!, 0, nil])
    #expect(events.map(\.inputTokens) == [100, 100, 0, nil])

    // 移行の後に、単価 0 で記録した 0 円は、開き直しても消えない
    let free = refinement(at: UsageTestClock.date(2026, 12, 6), cost: "0")
    try migrated.record(free, calendar: calendar)
    let reopened = UsageEventStore(database: try UtterDatabase.open(at: url))
    #expect(
      try reopened.records(from: month(2026, 12), through: month(2026, 12)).last?.event == free)
  }

  @Test("AI-05: 単価なしの送信の有無は、月ごとに、音声入力・ChatGPT プラン・送らなかったものを除いて調べる")
  func findsUnpricedEvents() throws {
    let day = UsageTestClock.date(2026, 12, 5)
    let ignored = [
      refinement(at: day), dictation(at: day, seconds: 1, characters: 1),
      UsageEvent(
        occurredAt: day, purpose: .refinement, destination: .chatGPTSignIn, model: "m",
        inputTokens: 1, outputTokens: 1, outcome: .succeeded),
      UsageEvent(
        occurredAt: day, purpose: .refinement, destination: .claude, model: "m",
        outcome: .fellBack(.budgetExceeded)),
      // 受け付けられず課金されなかった音声の送信は、秒数が残っていても単価なしにしない
      cloudSpeech(at: day, outcome: .failed(.authenticationExpired)),
      cloudSpeech(at: day, outcome: .failed(.quotaExceeded)),
    ]
    #expect(!ignored.contains(where: UsageStatisticsReport.isUnpriced))
    for event in ignored { try store.record(event, calendar: calendar) }
    #expect(try !store.hasUnpricedEvents(in: month(2026, 12)))

    // 課金されている可能性がある失敗は含める
    let timedOut = cloudSpeech(at: day, outcome: .failed(.timeout))
    #expect(UsageStatisticsReport.isUnpriced(timedOut))
    try store.record(timedOut, calendar: calendar)
    #expect(try store.hasUnpricedEvents(in: month(2026, 12)))
    #expect(try !store.hasUnpricedEvents(in: month(2026, 11)))
  }

  private func cloudSpeech(at date: Date, outcome: UsageEvent.Outcome) -> UsageEvent {
    UsageEvent(
      occurredAt: date, purpose: .cloudSpeechRecognition, destination: .openAIAPIKey, model: "m",
      audioSeconds: 3, outcome: outcome)
  }

  @Test("AI-08, #435: どの用途の記録も読み戻せる（翻訳・質問を含む）", arguments: UsageEvent.Purpose.allCases)
  func roundTripsEveryPurpose(_ purpose: UsageEvent.Purpose) throws {
    let event = UsageEvent(
      occurredAt: UsageTestClock.date(2026, 12, 5), purpose: purpose, destination: .claude,
      model: "claude-haiku-5-5", inputTokens: 10, outputTokens: 5, outcome: .succeeded)
    try store.record(event, calendar: calendar)

    let records = try store.records(from: month(2026, 12), through: month(2026, 12))

    #expect(records.map(\.event) == [event])
  }

  @Test("AI-08, #435: 用途の保存値は変えない（前に記録した統計を読める）")
  func purposeRawValuesAreStable() {
    #expect(
      UsageEvent.Purpose.allCases.map(\.rawValue) == [
        "dictation", "refinement", "cloudSpeechRecognition", "edit", "compose", "translation",
        "ask", "translationFollowUp",
      ])
  }

  @Test("AI-08: 期間で絞り、用途・送信先・モデル・結果・日・月の区分ごとに合計する")
  func totalsByGrouping() throws {
    try store.record(refinement(at: UsageTestClock.date(2026, 11, 30)), calendar: calendar)
    try store.record(
      refinement(at: UsageTestClock.date(2026, 12, 1), cost: "0.5"), calendar: calendar)
    try store.record(
      refinement(
        at: UsageTestClock.date(2026, 12, 1), model: "other", cost: "100", currency: "JPY",
        outcome: .fellBack(.timeout)), calendar: calendar)
    try store.record(
      refinement(at: UsageTestClock.date(2026, 12, 2), cost: nil), calendar: calendar)
    try store.record(
      dictation(at: UsageTestClock.date(2026, 12, 2), seconds: 2.5, characters: 10),
      calendar: calendar)
    try store.record(
      dictation(at: UsageTestClock.date(2026, 12, 3), seconds: 1.5, characters: 5),
      calendar: calendar)
    let december = try month(2026, 12)

    let byPurpose = try store.totals(from: december, through: december, by: .purpose)
    #expect(byPurpose.map(\.key) == [.purpose(.refinement), .purpose(.dictation)])
    let refinements = try #require(byPurpose.first)
    #expect(refinements.count == 3)
    #expect(refinements.inputTokens == 300)
    #expect(refinements.outputTokens == 60)
    // 通貨ごとに分け、為替換算しない
    #expect(refinements.estimatedCosts == ["USD": Decimal(string: "0.5")!, "JPY": 100])
    #expect(refinements.countWithoutCost == 1)
    let dictations = try #require(byPurpose.last)
    #expect(dictations.count == 2)
    #expect(dictations.recordingSeconds == 4)
    #expect(dictations.characterCount == 15)

    let byModel = try store.totals(from: december, through: december, by: .model)
    #expect(byModel.map(\.key) == [.model("claude-haiku-5-5"), .model("other"), .model(nil)])
    let byOutcome = try store.totals(from: december, through: december, by: .outcome)
    #expect(
      byOutcome.map(\.key) == [
        .outcome(.succeeded), .outcome(.fellBack(.timeout)), .outcome(.fellBack(.validationFailed)),
      ])
    let byDestination = try store.totals(from: december, through: december, by: .destination)
    #expect(byDestination.map(\.key) == [.destination(.claude), .destination(nil)])
    let byDay = try store.totals(from: december, through: december, by: .day)
    #expect(byDay.map(\.count) == [2, 2, 1])

    let byMonth = try store.totals(from: month(2026, 11), through: december, by: .month)
    #expect(byMonth.map(\.key) == [.month(try month(2026, 11)), .month(december)])
    #expect(byMonth.map(\.count) == [1, 5])
  }

  @Test("AI-08: 今月を含めて 13 か月より古い記録を消し、13 か月目は残す")
  func removesRecordsOlderThanThirteenMonths() throws {
    // 今月は 2026年12月。2025年12月が 13 か月目（残す）、2025年11月は 14 か月目（消す）
    let kept = refinement(at: UsageTestClock.date(2025, 12, 1, hour: 0))
    let expired = refinement(at: UsageTestClock.date(2025, 11, 30, hour: 23))
    let current = refinement(at: UsageTestClock.date(2026, 12, 1))
    for event in [expired, kept, current] {
      try store.record(event, calendar: calendar)
    }

    try store.removeExpired(asOf: UsageTestClock.date(2026, 12, 15), calendar: calendar)

    #expect(
      try store.records(from: month(2000, 1), through: month(2100, 1)).map(\.event) == [
        kept, current,
      ])
  }

  @Test("AI-08: 負の数・有限でない秒数・不正な通貨の記録は拒否し、何も残さない")
  func rejectsInvalidEvents() throws {
    let date = UsageTestClock.date(2026, 12, 1)
    let invalid = [
      UsageEvent(occurredAt: date, purpose: .refinement, inputTokens: -1, outcome: .succeeded),
      UsageEvent(occurredAt: date, purpose: .dictation, outcome: .succeeded, characterCount: -1),
      UsageEvent(
        occurredAt: date, purpose: .dictation, outcome: .succeeded, recordingSeconds: .infinity),
      UsageEvent(
        occurredAt: date, purpose: .cloudSpeechRecognition, audioSeconds: .nan,
        outcome: .succeeded),
      refinement(at: date, currency: "usd"),
      refinement(at: date, cost: "-1"),
    ]
    for event in invalid {
      #expect(throws: UsageEventStoreError.invalidEvent) {
        try store.record(event, calendar: calendar)
      }
    }
    #expect(throws: UsageEventStoreError.invalidDate) {
      try store.record(
        refinement(at: Date(timeIntervalSince1970: 400_000_000_000)), calendar: calendar)
    }
    #expect(try store.records(from: month(1, 1), through: month(9999, 12)).isEmpty)
  }

  @Test("AI-08: 表には本文・入力先の列を持たない")
  func tableHasNoTextColumns() throws {
    let columns = try database.writer.read { db in
      try db.columns(in: "usageEvent").map(\.name)
    }
    #expect(
      Set(columns) == [
        "id", "occurredAt", "monthIndex", "dayIndex", "purpose", "destination", "model",
        "inputTokens", "outputTokens", "audioSeconds", "costAmount", "currencyCode",
        "priceTableUpdatedOn", "outcome", "failure", "recordingSeconds", "characterCount",
      ])
  }
}

struct UsageEventRecorderTests {
  private let database: UtterDatabase
  private let calendar = UsageTestClock.tokyo

  init() throws {
    database = try UtterDatabase.inMemory()
  }

  private func makeRecorder(
    isEnabled: @escaping @Sendable () -> Bool, now: Date = UsageTestClock.date(2026, 12, 15)
  ) -> UsageEventRecorder {
    let database = database
    return UsageEventRecorder(
      isEnabled: isEnabled, database: { database }, calendar: calendar, now: { now })
  }

  private func records() throws -> [UsageEvent] {
    try UsageEventStore(database: database).records(
      from: try UsageMonth(year: 2000, month: 1), through: try UsageMonth(year: 2100, month: 1)
    ).map(\.event)
  }

  private func event(_ date: Date) -> UsageEvent {
    UsageEvent(
      occurredAt: date, purpose: .dictation, outcome: .succeeded, recordingSeconds: 1,
      characterCount: 3)
  }

  @Test("AI-08, AC-22: 「記録しない」の間は記録しない")
  func doesNotRecordWhileDisabled() async throws {
    let enabled = Mutex(false)
    let recorder = makeRecorder(isEnabled: { enabled.withLock { $0 } })

    recorder.record(event(UsageTestClock.date(2026, 12, 1)))
    await recorder.flush()
    #expect(try records().isEmpty)

    enabled.withLock { $0 = true }
    let recorded = event(UsageTestClock.date(2026, 12, 2))
    recorder.record(recorded)
    await recorder.flush()
    #expect(try records() == [recorded])
  }

  @Test("AI-08, AC-22: データベースを開くのを待つ間に「記録しない」へ変えたら記録しない")
  func doesNotRecordWhenDisabledWhileOpening() async throws {
    let enabled = Mutex(true)
    let database = database
    let recorder = UsageEventRecorder(
      isEnabled: { enabled.withLock { $0 } },
      database: {
        // 開くのを待つ間に設定を変える
        enabled.withLock { $0 = false }
        return database
      }, calendar: calendar, now: { UsageTestClock.date(2026, 12, 15) })

    recorder.record(event(UsageTestClock.date(2026, 12, 1)))
    await recorder.flush()

    #expect(try records().isEmpty)
  }

  @Test("AI-05: 単価なしの送信を書いた後だけ、表示の読み直しを知らせる")
  func notifiesAfterRecordingUnpriced() async throws {
    let database = database
    let date = UsageTestClock.date(2026, 12, 1)
    let month = try UsageMonth(year: 2026, month: 12)
    let found = Mutex<[Bool]>([])
    let recorder = UsageEventRecorder(
      isEnabled: { true }, database: { database }, calendar: calendar,
      now: { UsageTestClock.date(2026, 12, 15) },
      didRecordUnpriced: {
        let saved = (try? UsageEventStore(database: database).hasUnpricedEvents(in: month)) ?? false
        found.withLock { $0.append(saved) }
      })

    recorder.record(event(date))
    await recorder.flush()
    #expect(found.withLock { $0 }.isEmpty)

    recorder.record(
      UsageEvent(
        occurredAt: date, purpose: .translation, destination: .claude, model: "m",
        inputTokens: 10, outputTokens: 5, outcome: .succeeded))
    await recorder.flush()
    #expect(found.withLock { $0 } == [true])
  }

  @Test("AI-08: 記録の前に 13 か月より古い記録を消す")
  func removesExpiredBeforeRecording() async throws {
    let store = UsageEventStore(database: database)
    try store.record(event(UsageTestClock.date(2025, 11, 1)), calendar: calendar)
    let kept = event(UsageTestClock.date(2025, 12, 1))
    try store.record(kept, calendar: calendar)
    let recorder = makeRecorder(isEnabled: { true })

    let recorded = event(UsageTestClock.date(2026, 12, 15))
    recorder.record(recorded)
    await recorder.flush()

    #expect(try records() == [kept, recorded])
  }

  @Test("AI-08: 起動時の整理は、記録しない設定でも古い記録を消す")
  func removesExpiredOnLaunchEvenWhenDisabled() async throws {
    let store = UsageEventStore(database: database)
    try store.record(event(UsageTestClock.date(2025, 1, 1)), calendar: calendar)
    let kept = event(UsageTestClock.date(2026, 6, 1))
    try store.record(kept, calendar: calendar)

    let recorder = makeRecorder(isEnabled: { false })
    recorder.removeExpired()
    await recorder.flush()

    #expect(try records() == [kept])
  }

  @Test("AI-08, AC-22: 統計を消しても予算の判定に使う月の合計は残る")
  func removeAllKeepsMonthlyUsage() async throws {
    let usage = MonthlyUsageStore(database: database)
    let december = try UsageMonth(year: 2026, month: 12)
    try usage.record(3, currencyCode: "JPY", in: december)
    let recorder = makeRecorder(isEnabled: { true })
    recorder.record(event(UsageTestClock.date(2026, 12, 1)))

    // 先に受け取った記録を書いてから消す
    #expect(await recorder.removeAll())

    #expect(try records().isEmpty)
    #expect(try usage.spent(in: december, currencyCode: "JPY") == 3)
  }

  @Test("AI-08: データベースを開けなければ記録せず、消せなかったと返す")
  func toleratesUnavailableDatabase() async {
    struct Unavailable: Error {}
    let recorder = UsageEventRecorder(
      isEnabled: { true }, database: { throw Unavailable() }, calendar: calendar)

    recorder.record(event(UsageTestClock.date(2026, 12, 1)))
    recorder.removeExpired()
    #expect(await recorder.removeAll() == false)
  }
}
