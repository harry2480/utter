import Foundation
import UtterCore

/// モデルが使えるときだけ `base` で認識する（PERM-03）。
///
/// 本体アプリが「モデルを削除」で予約を解除した後も、macOS がモデルを消すまでは端末に残る。その間に STT Worker が
/// 認識のために予約し直すと（`InstalledLocaleReservations`）削除が進まないため、本体アプリ自身の取得状態
/// （`SpeechAnalyzerAssets.availability()`）が `.installed` のときだけ Worker に認識を頼む。
/// 使えなければ `base` を呼ばず、`failed(.modelUnavailable)` を流して終える。
/// 確認の間に届いた音声は `audio` に溜まり、`base` がそのまま読む
public struct ModelAvailabilityGatedRecognizer: SpeechRecognizer {
  let base: any SpeechRecognizer
  let isModelAvailable: @Sendable () async -> Bool

  /// - Parameters:
  ///   - base: モデルが使えるときに認識する
  ///   - isModelAvailable: 認識のたびに呼ぶ。ネットワークを使わずに確かめる
  public init(
    base: any SpeechRecognizer, isModelAvailable: @escaping @Sendable () async -> Bool
  ) {
    self.base = base
    self.isModelAvailable = isModelAvailable
  }

  public func recognize(
    _ audio: AsyncStream<AudioChunk>, session: SessionID
  ) -> AsyncStream<RecognitionEvent> {
    let (stream, continuation) = AsyncStream.makeStream(of: RecognitionEvent.self)
    let base = base
    let isModelAvailable = isModelAvailable
    let task = Task {
      guard await isModelAvailable() else {
        if !Task.isCancelled {
          continuation.yield(
            RecognitionEvent(sessionID: session, sequence: 0, kind: .failed(.modelUnavailable)))
        }
        continuation.finish()
        return
      }
      // 確かめている間に受け手がいなくなったら、Worker に頼まない
      guard !Task.isCancelled else {
        continuation.finish()
        return
      }
      for await event in base.recognize(audio, session: session) {
        continuation.yield(event)
      }
      continuation.finish()
    }
    continuation.onTermination = { _ in task.cancel() }
    return stream
  }
}
