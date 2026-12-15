/// 変更の順に増える番号を付けて受け取る値。届く順が変更の順と食い違っても、最後の変更の値を保つ（REC-07 の入力感度）
struct LatestRevisionValue<Value: Sendable>: Sendable {
  private(set) var value: Value
  private var revision: UInt64 = 0

  init(_ initial: Value) {
    value = initial
  }

  /// `revision` が受け取った番号より新しければ値を置き換えて `true`。古ければ捨てて `false`
  @discardableResult
  mutating func apply(_ newValue: Value, revision newRevision: UInt64) -> Bool {
    guard newRevision > revision else { return false }
    revision = newRevision
    value = newValue
    return true
  }
}
