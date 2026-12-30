import UtterCore
import UtterText

/// Realtime Direct の入力欄の読み書き（Accessibility, 2.2節, AC-15）。
///
/// 値・選択範囲の読み取りは挿入と同じ `snapshot(of:)` を使い、指定した範囲だけを置き換える操作を足す。
/// 本番は `AccessibilityInsertionTarget`、テストは Stub。入力欄の値は照合にだけ使い、記録・表示しない。
@MainActor
protocol RealtimeDirectFieldAccess: InsertionFieldAccess {
  /// `range`（UTF-16）を選択して `replacement` に置き換え、カーソルを `caretLocation` に置く。
  ///
  /// 選択範囲の設定に失敗したら何も書き込まずに `rejectedBeforeSend` を返す。書き込んだ後のカーソルの設定に
  /// 失敗した場合も、範囲を確かめられないため `failedAfterSend` を返す。
  func replace(
    _ range: UTF16TextRange, with replacement: String, caretLocation: Int,
    in target: InsertionTargetID
  ) -> InsertionResponse
  /// 選択範囲を変える（UTF-16）。変えられたら `true`。反映は読み戻して確かめる
  func select(_ range: FieldSnapshot.Selection, in target: InsertionTargetID) -> Bool
}

/// 空の行に入る見えない文字（U+FEFF）を除いた読み書き。
///
/// Discord などの書式付きの入力欄は、空の行に U+FEFF を1つ置いてカーソルをその後ろに置き、文字が入ると取り除く。
/// そのまま比べると、書き込みが反映されても値と位置が記録と合わないため、除いた値と位置で照合し、選ぶときに元の位置へ戻す。
extension RealtimeDirectFieldAccess {
  func visibleSnapshot(of target: InsertionTargetID) -> FieldSnapshot {
    let snapshot = snapshot(of: target)
    guard let value = snapshot.value, value.utf16.contains(Self.filler) else { return snapshot }
    let units = Array(value.utf16)
    func visible(_ offset: Int) -> Int {
      offset - units.prefix(max(offset, 0)).count { $0 == Self.filler }
    }
    return FieldSnapshot(
      value: String(decoding: units.filter { $0 != Self.filler }, as: UTF16.self),
      selection: snapshot.selection.map {
        let start = visible($0.location)
        return FieldSnapshot.Selection(
          location: start, length: visible($0.location + $0.length) - start)
      })
  }

  /// `visibleSnapshot(of:)` の位置の範囲を選ぶ
  func selectVisible(_ range: FieldSnapshot.Selection, in target: InsertionTargetID) -> Bool {
    guard let actual = fieldRange(range, in: target) else { return false }
    return select(actual, in: target)
  }

  /// `visibleSnapshot(of:)` の位置の範囲を置き換える
  func replaceVisible(
    _ range: UTF16TextRange, with replacement: String, caretLocation: Int,
    in target: InsertionTargetID
  ) -> InsertionResponse {
    guard
      let actual = fieldRange(
        FieldSnapshot.Selection(location: range.location, length: range.length), in: target),
      let actualRange = UTF16TextRange(location: actual.location, length: actual.length)
    else {
      return .rejectedBeforeSend
    }
    return replace(
      actualRange, with: replacement,
      caretLocation: caretLocation + actual.location - range.location, in: target)
  }

  private static var filler: UInt16 { 0xFEFF }

  /// 見えない文字を除いた位置の範囲を、入力欄の位置に戻す。始まりは見えない文字の後ろに置く（カーソルが置かれる位置）。
  /// 照合した後に入力欄が短くなり、範囲の終わりが文字の外に出たら、別の文字を置き換えないよう `nil`
  private func fieldRange(_ range: FieldSnapshot.Selection, in target: InsertionTargetID)
    -> FieldSnapshot.Selection?
  {
    guard let units = value(of: target).map({ Array($0.utf16) }), units.contains(Self.filler)
    else { return range }
    let visible = units.indices.filter { units[$0] != Self.filler }
    let start = range.location < visible.count ? visible[range.location] : units.count
    guard range.length > 0 else { return FieldSnapshot.Selection(location: start, length: 0) }
    let last = range.location + range.length - 1
    guard last < visible.count else { return nil }
    return FieldSnapshot.Selection(location: start, length: visible[last] + 1 - start)
  }
}
