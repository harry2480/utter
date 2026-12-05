import Foundation
import Synchronization
import Testing
import UtterCore

@testable import UtterSpeech

/// OS への予約・解除の記録。解除のたびに `releases` へ知らせる
private final class ReservationLog: Sendable {
  enum Entry: Hashable, Sendable {
    case reserve(String)
    case release(String)
    case releaseAll
  }

  private let entries = Mutex<[Entry]>([])
  let releases: AsyncStream<Void>
  private let releasesContinuation: AsyncStream<Void>.Continuation
  /// 予約の途中で待たせる（再入のテスト用）
  private let reserveGate: (@Sendable () async -> Void)?

  init(reserveGate: (@Sendable () async -> Void)? = nil) {
    (releases, releasesContinuation) = AsyncStream.makeStream(of: Void.self)
    self.reserveGate = reserveGate
  }

  var all: [Entry] { entries.withLock { $0 } }
  /// 起動時の後始末を除いた記録
  var calls: [Entry] { all.filter { $0 != .releaseAll } }

  var operations: InstalledLocaleReservations.Operations {
    InstalledLocaleReservations.Operations(
      reserve: { locale in
        await self.reserveGate?()
        self.entries.withLock { $0.append(.reserve(locale.identifier(.bcp47))) }
      },
      release: { locale in
        self.entries.withLock { $0.append(.release(locale.identifier(.bcp47))) }
        self.releasesContinuation.yield()
      },
      releaseAll: { self.entries.withLock { $0.append(.releaseAll) } })
  }
}

@Suite(.timeLimit(.minutes(1)))
struct InstalledLocaleReservationsTests {
  private let japan = Locale(identifier: "ja_JP")

  @Test("PERM-03 STT Worker: 認識の間だけ予約し、終わったら解除する")
  func reservesWhileHeld() async {
    let log = ReservationLog()
    let reservations = InstalledLocaleReservations(operations: log.operations)

    await reservations.acquire(japan)
    #expect(log.calls == [.reserve("ja-JP")])
    await reservations.release(japan)

    #expect(log.calls == [.reserve("ja-JP"), .release("ja-JP")])
    #expect(await reservations.holderCount(of: japan) == 0)
  }

  @Test("PERM-03 STT Worker: 異常終了で残った予約を、プロセスで最初の予約の前に一度だけ片付ける")
  func cleansUpStaleReservationsOnce() async {
    let log = ReservationLog()
    let reservations = InstalledLocaleReservations(operations: log.operations)

    await reservations.acquire(japan)
    await reservations.release(japan)
    await reservations.acquire(japan)

    #expect(
      log.all == [.releaseAll, .reserve("ja-JP"), .release("ja-JP"), .reserve("ja-JP")])
  }

  @Test("PERM-03 STT Worker: 認識が重なったら、最後の認識が終わるまで解除しない")
  func keepsReservationUntilLastHolder() async {
    let log = ReservationLog()
    let reservations = InstalledLocaleReservations(operations: log.operations)

    await reservations.acquire(japan)
    await reservations.acquire(japan)
    await reservations.release(japan)
    #expect(log.calls == [.reserve("ja-JP")])
    await reservations.release(japan)

    #expect(log.calls == [.reserve("ja-JP"), .release("ja-JP")])
  }

  @Test("PERM-03 STT Worker: 後から来た認識も、先の認識の予約が済むまで待つ")
  func laterHolderWaitsForReservation() async {
    let (opened, open) = AsyncStream.makeStream(of: Void.self)
    let (entered, enter) = AsyncStream.makeStream(of: Void.self)
    let log = ReservationLog(reserveGate: {
      enter.yield()
      for await _ in opened { break }
    })
    let reservations = InstalledLocaleReservations(operations: log.operations)
    let japan = japan

    let first = Task { await reservations.acquire(japan) }
    for await _ in entered { break }  // 1つ目の予約が OS の呼び出しの途中
    let second = Task {
      await reservations.acquire(japan)
      // 戻った時点で予約が済んでいる
      return log.calls
    }
    while await reservations.holderCount(of: japan) < 2 { await Task.yield() }
    open.yield()

    await first.value
    #expect(await second.value == [.reserve("ja-JP")])
  }

  @Test("PERM-03 STT Worker: 持っていないロケールの解除では OS を呼ばない")
  func ignoresReleaseWithoutHolder() async {
    let log = ReservationLog()
    let reservations = InstalledLocaleReservations(operations: log.operations)

    await reservations.release(japan)

    #expect(log.all.isEmpty)
  }

  @Test("PERM-03 STT Worker: 予約してから認識のイベントを流し、流し終えたら解除する")
  func holdsReservationAroundEvents() async {
    let log = ReservationLog()
    let reservations = InstalledLocaleReservations(operations: log.operations)
    let session = SessionID()
    let japan = japan

    let stream = SpeechAnalyzerRecognizer.holdingReservation(
      reservations: reservations, acquire: { japan },
      events: {
        AsyncStream { continuation in
          // イベントを流す時点で予約が済んでいる
          #expect(log.calls == [.reserve("ja-JP")])
          continuation.yield(
            RecognitionEvent(sessionID: session, sequence: 0, kind: .completed("")))
          continuation.finish()
        }
      })
    var kinds: [RecognitionEvent.Kind] = []
    for await event in stream { kinds.append(event.kind) }

    #expect(kinds == [.completed("")])
    #expect(log.calls == [.reserve("ja-JP"), .release("ja-JP")])
  }

  @Test("PERM-03 STT Worker: 端末にモデルがなければ予約せずに認識する（認識は modelUnavailable で終わる）")
  func skipsReservationWithoutInstalledLocale() async {
    let log = ReservationLog()
    let reservations = InstalledLocaleReservations(operations: log.operations)
    let session = SessionID()

    let stream = SpeechAnalyzerRecognizer.holdingReservation(
      reservations: reservations, acquire: { nil },
      events: {
        AsyncStream { continuation in
          continuation.yield(
            RecognitionEvent(sessionID: session, sequence: 0, kind: .failed(.modelUnavailable)))
          continuation.finish()
        }
      })
    for await _ in stream {}

    #expect(log.all.isEmpty)
  }

  @Test("PERM-03 STT Worker: 受け手が読むのをやめても、予約を解除する")
  func releasesOnCancel() async {
    let log = ReservationLog()
    let reservations = InstalledLocaleReservations(operations: log.operations)
    let japan = japan
    let (started, start) = AsyncStream.makeStream(of: Void.self)

    let stream = SpeechAnalyzerRecognizer.holdingReservation(
      reservations: reservations, acquire: { japan },
      events: {
        // 終わらない認識
        AsyncStream { _ in start.yield() }
      })
    let reader = Task {
      for await _ in stream {}
    }
    for await _ in started { break }
    reader.cancel()
    for await _ in log.releases { break }

    #expect(log.calls == [.reserve("ja-JP"), .release("ja-JP")])
  }
}

@Suite(.timeLimit(.minutes(1)))
struct ModelAvailabilityGatedRecognizerTests {
  @Test("PERM-03: 本体アプリのモデルが使えなければ、Worker に頼まず modelUnavailable で終える")
  func failsWithoutModel() async {
    let called = Mutex(false)
    let recognizer = ModelAvailabilityGatedRecognizer(
      base: StubSpeechRecognizer(steps: [.completed("明日は")]),
      isModelAvailable: {
        called.withLock { $0 = true }
        return false
      })
    let session = SessionID()

    var events: [RecognitionEvent] = []
    for await event in recognizer.recognize(AsyncStream { $0.finish() }, session: session) {
      events.append(event)
    }

    #expect(called.withLock { $0 })
    #expect(events.map(\.kind) == [.failed(.modelUnavailable)])
    #expect(events.map(\.sequence) == [0])
    #expect(events.allSatisfy { $0.sessionID == session })
  }

  @Test("PERM-03: 本体アプリのモデルが使えれば、そのまま認識する")
  func forwardsWithModel() async {
    let recognizer = ModelAvailabilityGatedRecognizer(
      base: StubSpeechRecognizer(steps: [.confirmed("明日は"), .completed("明日は")]),
      isModelAvailable: { true })

    var kinds: [RecognitionEvent.Kind] = []
    for await event in recognizer.recognize(AsyncStream { $0.finish() }, session: SessionID()) {
      kinds.append(event.kind)
    }

    #expect(kinds == [.confirmed("明日は"), .completed("明日は")])
  }
}
