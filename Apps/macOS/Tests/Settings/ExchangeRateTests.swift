import Foundation
import Synchronization
import Testing
import UtterAI
import UtterPersistence

/// 為替レートの応答を返す送信部。実ネットワークには出ない
private final class RateTransport: HTTPTransport {
  private let status: Int
  private let body: String
  private let sent = Mutex<[URLRequest]>([])

  init(status: Int = 200, body: String) {
    self.status = status
    self.body = body
  }

  var requests: [URLRequest] { sent.withLock { $0 } }

  func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
    sent.withLock { $0.append(request) }
    let response = try #require(
      HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil))
    return (Data(body.utf8), response)
  }
}

/// 呼ばれた回数を数える為替レートの口
private final class CountingRateSource: ExchangeRateSource {
  private let result: Result<ExchangeRateQuote, ExchangeRateError>
  private let calls = Mutex(0)

  init(_ result: Result<ExchangeRateQuote, ExchangeRateError>) {
    self.result = result
  }

  var count: Int { calls.withLock { $0 } }

  func latestYenPerDollar() async throws -> ExchangeRateQuote {
    calls.withLock { $0 += 1 }
    return try result.get()
  }
}

struct FrankfurterExchangeRateSourceTests {
  @Test("AI-05: 公表レートと公表日を読み、送るのは通貨の組だけ（本文なし・GET）")
  func readsQuote() async throws {
    let transport = RateTransport(
      body: #"{"amount":1.0,"base":"USD","date":"2026-12-04","rates":{"JPY":161.05}}"#)
    let quote = try await FrankfurterExchangeRateSource(transport: transport).latestYenPerDollar()

    #expect(quote.yenPerDollar == Decimal(string: "161.05")!)
    #expect(quote.publishedOn == CalendarDay(year: 2026, month: 12, day: 4))
    let request = try #require(transport.requests.first)
    #expect(request.httpMethod == "GET")
    #expect(request.httpBody == nil)
    #expect(request.url == FrankfurterExchangeRateSource.endpoint)
  }

  @Test(
    "AI-05: 形の違う応答・正でないレートは使わない",
    arguments: [
      #"{"base":"EUR","date":"2026-12-04","rates":{"JPY":161.05}}"#,
      #"{"base":"USD","date":"2026-12-04","rates":{"JPY":0}}"#,
      #"{"base":"USD","date":"2026-12-04","rates":{}}"#,
      #"{"base":"USD","date":"12/04/2026","rates":{"JPY":161.05}}"#,
      "not json",
    ])
  func rejectsInvalidResponse(body: String) async throws {
    await #expect(throws: ExchangeRateError.invalidResponse) {
      try await FrankfurterExchangeRateSource(transport: RateTransport(body: body))
        .latestYenPerDollar()
    }
  }

  @Test("AI-05: 200 以外の応答は使わない")
  func rejectsErrorStatus() async throws {
    await #expect(throws: ExchangeRateError.unexpectedStatus(503)) {
      try await FrankfurterExchangeRateSource(transport: RateTransport(status: 503, body: ""))
        .latestYenPerDollar()
    }
  }
}

@MainActor
struct ExchangeRateRefresherTests {
  private let suite: TestDefaults
  private let quote = ExchangeRateQuote(
    yenPerDollar: 150, publishedOn: CalendarDay(year: 2026, month: 12, day: 4)!)

  init() throws {
    suite = try TestDefaults()
  }

  private var store: AppSettingsStore { AppSettingsStore(defaults: suite.defaults) }

  private func saveYenBudget() throws {
    try store.save(
      AppSettings(monthlyBudget: MonthlyBudgetSetting(limitAmount: 3000, currencyCode: "JPY")))
  }

  @Test("AI-05: 円の予算がなければネットワークに出ない")
  func doesNotFetchWithoutYenBudget() async throws {
    let source = CountingRateSource(.success(quote))
    let refresher = ExchangeRateRefresher(store: store, source: source)

    #expect(await refresher.refreshIfNeeded() == false)
    try store.save(
      AppSettings(monthlyBudget: MonthlyBudgetSetting(limitAmount: 10, currencyCode: "USD")))
    #expect(await refresher.refreshIfNeeded() == false)
    #expect(source.count == 0)
  }

  @Test("AI-05: 円の予算があれば取って保存し、間隔をあけるまで取り直さない")
  func fetchesAndSavesForYenBudget() async throws {
    try saveYenBudget()
    let source = CountingRateSource(.success(quote))
    let refresher = ExchangeRateRefresher(store: store, source: source)

    #expect(await refresher.refreshIfNeeded())
    #expect(store.load().yenPerDollar == 150)
    #expect(store.load().yenPerDollarPublishedOn == CalendarDay(year: 2026, month: 12, day: 4))
    #expect(store.load().monthlyBudget?.limitAmount == 3000)

    #expect(await refresher.refreshIfNeeded() == false)
    #expect(source.count == 1)
  }

  @Test("AI-05: 取れなければ前のレートを残し、すぐには取り直さない")
  func keepsPreviousRateOnFailure() async throws {
    var settings = AppSettings(
      monthlyBudget: MonthlyBudgetSetting(limitAmount: 3000, currencyCode: "JPY"))
    settings.yenPerDollar = 140
    try store.save(settings)
    let source = CountingRateSource(.failure(.invalidResponse))
    let refresher = ExchangeRateRefresher(store: store, source: source)

    #expect(await refresher.refreshIfNeeded() == false)
    #expect(store.load().yenPerDollar == 140)
    #expect(await refresher.refreshIfNeeded() == false)
    #expect(source.count == 1)
  }
}
