import Synchronization
import UtterCore

/// テスト用の `AIStreamingProvider`（#436）。ネットワークに出ない。
///
/// 決めた手順（断片・使用量・終わりの出来事・待ち）を順に返す。途中で失敗する・終わらない手順も作れる。
/// 受け取った送信と、読む側が止めた回数を記録する。
public final class StubAIStreamingProvider: AIStreamingProvider {
  /// 返す手順の1つ
  public enum Step: Hashable, Sendable {
    /// 出来事を返す。`finished`・`failed` を返したら、そこで並びを終える
    case event(AIStreamEvent)
    /// 待つ
    case wait(Duration)
    /// 読む側が止めるまで何も返さない
    case hang
  }

  private struct State {
    var receivedRequests: [AIMessagesRequest] = []
    var stoppedCount = 0
  }

  public let destination: CloudAIProviderKind
  public let steps: [Step]
  private let state = Mutex(State())

  public init(steps: [Step], destination: CloudAIProviderKind = .claude) {
    self.steps = steps
    self.destination = destination
  }

  /// 本文を断片ごとに返し、使用量つきで最後まで届けるスタブ
  public static func chunks(
    _ texts: [String], usage: TokenUsage? = nil, destination: CloudAIProviderKind = .claude
  ) -> StubAIStreamingProvider {
    StubAIStreamingProvider(
      steps: texts.map { .event(.text($0)) } + [.event(.finished(usage))],
      destination: destination)
  }

  /// 本文を断片ごとに返したあと、失敗するスタブ
  public static func failing(
    after texts: [String], with failure: AIStreamFailure, usage: TokenUsage? = nil,
    destination: CloudAIProviderKind = .claude
  ) -> StubAIStreamingProvider {
    StubAIStreamingProvider(
      steps: texts.map { .event(.text($0)) } + (usage.map { [.event(.usage($0))] } ?? [])
        + [.event(.failed(failure))],
      destination: destination)
  }

  /// 受け取った送信（呼び出し順）
  public var receivedRequests: [AIMessagesRequest] {
    state.withLock { $0.receivedRequests }
  }

  /// 送信の回数
  public var callCount: Int { receivedRequests.count }

  /// 終わりの出来事を返す前に、読む側が止めた回数
  public var stoppedCount: Int {
    state.withLock { $0.stoppedCount }
  }

  public func stream(_ request: AIMessagesRequest) -> StoppableAsyncStream<AIStreamEvent> {
    state.withLock { $0.receivedRequests.append(request) }
    let steps = steps
    return StoppableAsyncStream(
      AsyncStream { continuation in
        let task = Task {
          for step in steps {
            if Task.isCancelled { break }
            switch step {
            case .event(let event):
              continuation.yield(event)
              switch event {
              case .finished, .failed:
                continuation.finish()
                return
              case .text, .usage, .pageContentLimited:
                continue
              }
            case .wait(let duration):
              try? await Task.sleep(for: duration)
            case .hang:
              while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3600))
              }
            }
          }
          continuation.finish()
        }
        continuation.onTermination = { termination in
          if case .cancelled = termination {
            self.state.withLock { $0.stoppedCount += 1 }
          }
          task.cancel()
        }
      })
  }
}
