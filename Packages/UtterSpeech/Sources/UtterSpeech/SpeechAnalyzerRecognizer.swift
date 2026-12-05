import Foundation
import Speech
import UtterCore

/// Apple SpeechAnalyzer / SpeechTranscriber による音声認識（4章）。
///
/// Phase 0（#48）の結果が決めるのは標準 STT をどちらにするかで、このアダプターは標準でも代替でも使う。
/// 使い方（暫定・確定結果の扱い、音声形式の変換、キャンセル）は Verification/SpeechAnalyzerProbe で確かめたものに合わせる。
///
/// - モデルは取得しない。未対応・未取得なら `failed(.modelUnavailable)` を流して終える。取得は `SpeechAnalyzerAssets.install()` を
///   利用者の明示的な操作で呼ぶ（PERM-03）
/// - 音声は `AudioChunkConverter` で SpeechAnalyzer の形式（`bestAvailableAudioFormat`）に変換して渡す
/// - 結果は `TranscriptionEventMapper` で `partial` / `confirmed` に変換し、音声の終わりで残りを確定させて
///   確定テキスト全体を `completed` で流す。確定されないまま残った末尾の暫定結果は `completed` の末尾に含める
///   （進め方は `TranscriptionRun`）
/// - 受け手がストリームを破棄したら `cancelAndFinishNow()` で止める
/// - 認識テキストはログにもエラーにも出さない
public struct SpeechAnalyzerRecognizer: SpeechRecognizer {
  /// 既定のロケール（日本語）
  public static let defaultLocale = Locale(identifier: "ja_JP")

  public let locale: Locale
  /// 端末に入っているロケールのモデルを、認識の間だけこのプロセスで予約して使うか（STT Worker, `InstalledLocaleReservations`）
  public let reservesInstalledLocale: Bool
  let reservations: InstalledLocaleReservations

  public init(locale: Locale = Self.defaultLocale, reservesInstalledLocale: Bool = false) {
    self.init(
      locale: locale, reservesInstalledLocale: reservesInstalledLocale, reservations: .shared)
  }

  init(locale: Locale, reservesInstalledLocale: Bool, reservations: InstalledLocaleReservations) {
    self.locale = locale
    self.reservesInstalledLocale = reservesInstalledLocale
    self.reservations = reservations
  }

  public func recognize(
    _ audio: AsyncStream<AudioChunk>, session: SessionID
  ) -> AsyncStream<RecognitionEvent> {
    let locale = locale
    let makeEvents: @Sendable () -> AsyncStream<RecognitionEvent> = {
      TranscriptionRun.events(audio: audio, session: session) {
        await SpeechAnalyzerSession.make(locale: locale)
      }
    }
    guard reservesInstalledLocale else { return makeEvents() }
    return Self.holdingReservation(
      reservations: reservations, acquire: { await Self.installedLocale(equivalentTo: locale) },
      events: makeEvents)
  }

  /// 端末に入っている、`locale` に対応するロケール。なければ `nil`（予約しない）
  private static func installedLocale(equivalentTo locale: Locale) async -> Locale? {
    guard SpeechTranscriber.isAvailable,
      let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale),
      SpeechAnalyzerAssets.contains(supported, in: await SpeechTranscriber.installedLocales)
    else { return nil }
    return supported
  }

  /// `acquire` が返したロケールを予約してから `events` を流し、流し終えたら（キャンセルを含む）予約を解除する。
  /// 終端イベントの後や受け手がいなくなった後は、解析器の後始末（`cancelAndFinishNow`）の完了を待たずに解除する
  /// （解除しても macOS がすぐにモデルを消すわけではなく、本体アプリの予約もあるため）
  static func holdingReservation(
    reservations: InstalledLocaleReservations,
    acquire: @escaping @Sendable () async -> Locale?,
    events: @escaping @Sendable () -> AsyncStream<RecognitionEvent>
  ) -> AsyncStream<RecognitionEvent> {
    let (stream, continuation) = AsyncStream.makeStream(of: RecognitionEvent.self)
    let task = Task {
      let held = await acquire()
      if let held { await reservations.acquire(held) }
      for await event in events() {
        continuation.yield(event)
      }
      if let held { await reservations.release(held) }
      continuation.finish()
    }
    continuation.onTermination = { _ in task.cancel() }
    return stream
  }
}
