/// 読む Task が取り消されたら、溜まっている要素も返さずに終わる並び（#436）。
///
/// `AsyncStream` は、読む Task が取り消されても、それまでに溜まった要素を返してから終わる。
/// 「止めた後は何も返さない」を守るため、`next` の前後で取り消しを確かめる。
/// 終わる（`nil` を返す）と元の並びを捨て、元の並びの `onTermination` が呼ばれる。
public struct StoppableAsyncStream<Element: Sendable>: AsyncSequence, Sendable {
  private let base: AsyncStream<Element>

  public init(_ base: AsyncStream<Element>) {
    self.base = base
  }

  public func makeAsyncIterator() -> AsyncIterator {
    AsyncIterator(base: base.makeAsyncIterator())
  }

  public struct AsyncIterator: AsyncIteratorProtocol {
    private var base: AsyncStream<Element>.AsyncIterator?

    init(base: AsyncStream<Element>.AsyncIterator) {
      self.base = base
    }

    public mutating func next() async -> Element? {
      await next(isolation: nil)
    }

    public mutating func next(isolation actor: isolated (any Actor)?) async -> Element? {
      guard var iterator = base else { return nil }
      if Task.isCancelled {
        // 取り消された Task で元の並びを1回読むと、元の並びが取り消しを受けて `onTermination` を呼ぶ。
        // 溜まっていた要素が返っても捨てる
        _ = await iterator.next(isolation: actor)
        base = nil
        return nil
      }
      let element = await iterator.next(isolation: actor)
      guard let element, !Task.isCancelled else {
        // 読んでいる間に取り消されたときは、元の並びがすでに取り消しを受けている
        base = nil
        return nil
      }
      base = iterator
      return element
    }
  }
}
