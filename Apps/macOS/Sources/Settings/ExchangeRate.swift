import Foundation
import OSLog
import UtterAI
import UtterPersistence

/// 1 ドルあたりの円の公表レート（AI-05 の macOS の例外）。
///
/// 円で入れた月次予算を、判定の直前にドルへ直すために使う。推定費用と月の累計はドルのまま記録する
struct ExchangeRateQuote: Hashable, Sendable {
  let yenPerDollar: Decimal
  /// レートの公表日
  let publishedOn: CalendarDay
}

/// 公開の為替レートを取る口。本番は `FrankfurterExchangeRateSource`、テストは `StubExchangeRateSource`
protocol ExchangeRateSource: Sendable {
  /// 最新の 1 ドルあたりの円。送るのは通貨の組だけで、発話・使用量・設定の値は送らない
  func latestYenPerDollar() async throws -> ExchangeRateQuote
}

enum ExchangeRateError: Error, Hashable, Sendable {
  /// 200 以外の応答
  case unexpectedStatus(Int)
  /// 応答の形が違う、またはレートが正の有限の値でない
  case invalidResponse
}

/// Frankfurter（欧州中央銀行の公表レートを配る公開 API。キー不要）から、1 ドルあたりの円を取る。
///
/// リダイレクトに従わず、Cookie・キャッシュをディスクに残さない送信部を使う
struct FrankfurterExchangeRateSource: ExchangeRateSource {
  static let endpoint = URL(string: "https://api.frankfurter.dev/v1/latest?base=USD&symbols=JPY")!

  private let transport: any HTTPTransport

  init(transport: any HTTPTransport = RedirectRefusingURLSessionTransport()) {
    self.transport = transport
  }

  func latestYenPerDollar() async throws -> ExchangeRateQuote {
    var request = URLRequest(
      url: Self.endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
    request.httpMethod = "GET"
    request.httpShouldHandleCookies = false
    let (data, response) = try await transport.send(request)
    guard response.statusCode == 200 else {
      throw ExchangeRateError.unexpectedStatus(response.statusCode)
    }
    return try Self.quote(from: data)
  }

  /// 応答の本文（`{"base":"USD","date":"2026-12-04","rates":{"JPY":161.05}}`）を読む
  static func quote(from data: Data) throws(ExchangeRateError) -> ExchangeRateQuote {
    struct Body: Decodable {
      let base: String
      let date: String
      let rates: [String: Decimal]
    }
    guard let body = try? JSONDecoder().decode(Body.self, from: data), body.base == "USD",
      let rate = body.rates["JPY"], !rate.isNaN, rate > 0,
      let publishedOn = day(from: body.date)
    else { throw .invalidResponse }
    return ExchangeRateQuote(yenPerDollar: rate, publishedOn: publishedOn)
  }

  /// `yyyy-MM-dd` を日付にする
  private static func day(from text: String) -> CalendarDay? {
    let parts = text.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3 else { return nil }
    return CalendarDay(year: parts[0], month: parts[1], day: parts[2])
  }
}

/// 決まった結果を返す（テスト用）
struct StubExchangeRateSource: ExchangeRateSource {
  let result: Result<ExchangeRateQuote, ExchangeRateError>

  func latestYenPerDollar() async throws -> ExchangeRateQuote {
    try result.get()
  }
}

/// 円の月次予算があるときだけ、為替レートを取って設定に入れる（AI-05 の macOS の例外）。
///
/// 円の予算がなければネットワークに出ない。取ったら `AppSettings.yenPerDollar` に保存し、予算の判定
/// （`CloudCostBridge`）はそれを読む。取れなかったときは前に取ったレートを使い続ける（一度も取れていなければ、
/// 円の予算を判定できないため送らない）
@MainActor
final class ExchangeRateRefresher {
  /// 前に取ってから、次に取り直すまでの間隔
  static let refreshInterval: Duration = .seconds(6 * 60 * 60)
  /// レートがまだないときに、取れなかった後で取り直すまでの間隔
  static let retryInterval: Duration = .seconds(10 * 60)

  private static let logger = Logger(subsystem: "com.harry2480.utter", category: "ExchangeRate")

  private let store: AppSettingsStore
  private let source: any ExchangeRateSource
  private let clock: ContinuousClock
  private var lastAttempt: ContinuousClock.Instant?
  private var inFlight = false
  private var loop: Task<Void, Never>?
  private var observer: (any NSObjectProtocol)?

  init(store: AppSettingsStore, source: any ExchangeRateSource, clock: ContinuousClock = .init()) {
    self.store = store
    self.source = source
    self.clock = clock
  }

  /// 起動時に1回確かめ、その後は設定が変わったときと1時間ごとに確かめる
  func start() {
    guard loop == nil else { return }
    loop = Task { [weak self] in
      while !Task.isCancelled {
        await self?.refreshIfNeeded()
        try? await Task.sleep(for: .seconds(60 * 60))
      }
    }
    // 設定画面で円の予算を入れたら、すぐに取る
    observer = NotificationCenter.default.addObserver(
      forName: UserDefaults.didChangeNotification, object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self else { return }
        Task { await self.refreshIfNeeded() }
      }
    }
  }

  /// 円の予算があり、前に取ってから `refreshInterval`（レートがまだなければ `retryInterval`）たったなら取る。
  /// 取って保存したら `true`
  @discardableResult
  func refreshIfNeeded() async -> Bool {
    let settings = store.load()
    guard settings.monthlyBudget?.currencyCode == CloudCostBridge.yenCode, !inFlight else {
      return false
    }
    let interval = settings.yenPerDollar == nil ? Self.retryInterval : Self.refreshInterval
    if let lastAttempt, lastAttempt.duration(to: clock.now) < interval {
      return false
    }
    // 取れなかったときも、すぐには取り直さない（応答しない相手に繰り返し送らない）
    lastAttempt = clock.now
    inFlight = true
    defer { inFlight = false }
    let quote: ExchangeRateQuote
    do {
      quote = try await source.latestYenPerDollar()
    } catch {
      Self.logger.notice("為替レートを取れませんでした。前に取ったレートを使います")
      return false
    }
    var latest = store.load()
    latest.yenPerDollar = quote.yenPerDollar
    latest.yenPerDollarPublishedOn = quote.publishedOn
    do {
      try store.save(latest)
    } catch {
      Self.logger.notice("為替レートを保存できませんでした")
      return false
    }
    return true
  }
}
