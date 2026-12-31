import Foundation
import Synchronization
import UtterCore
import UtterSpeech

/// 最初の `start` だけ、録音を始めてから `release()` まで戻らない録音の Stub。
/// 開始を待つ間のキャンセルと、その後に遅れて届く停止を決まった順番で起こすために使う
final class LateReturningRecorder: AudioRecorder {
  let base = StubAudioRecorder()
  private let released: AsyncStream<Void>
  private let releaser: AsyncStream<Void>.Continuation
  private let counts = Mutex<(starts: Int, stops: Int)>((0, 0))

  init() {
    (released, releaser) = AsyncStream.makeStream(of: Void.self)
  }

  /// 終わった停止の数
  var stopCount: Int { counts.withLock { $0.stops } }

  func release() { releaser.finish() }

  func start(buffer: AudioStreamBuffer) async throws(AudioRecorderError) -> AudioRecording {
    let isFirst = counts.withLock { counts in
      counts.starts += 1
      return counts.starts == 1
    }
    let recording = try await base.start(buffer: buffer)
    if isFirst {
      // キャンセルされたタスクの中でも `release()` まで待てるよう、別のタスクで待つ
      let released = released
      await Task { for await _ in released {} }.value
    }
    return recording
  }

  func stop() async {
    await base.stop()
    counts.withLock { $0.stops += 1 }
  }

  func stop(recordingID: UUID) async {
    await base.stop(recordingID: recordingID)
    counts.withLock { $0.stops += 1 }
  }
}
