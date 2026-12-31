import UtterCore

/// 入力欄の値の中の範囲。位置と長さは UTF-16 のコード単位で数える（AX の `NSRange` / `CFRange` と同じ単位）。
///
/// `RealtimeDirectSession` が返す範囲は、置き換える前の入力欄の値でも置き換えた後の値でも書記素クラスター
/// （Character）の境界にある。書き込むテキストが入力欄の前後の文字とつながる場合は、書き込まずに止める。
public struct UTF16TextRange: Hashable, Sendable {
  public let location: Int
  public let length: Int

  /// 負の値や、終わりが `Int` に収まらない範囲は `nil`。読み取った範囲が不正なら、確かめられない範囲として扱う。
  public init?(location: Int, length: Int) {
    guard location >= 0, length >= 0, !location.addingReportingOverflow(length).overflow else {
      return nil
    }
    self.location = location
    self.length = length
  }

  /// 入力欄の値の中から求めた、正しいとわかっている範囲。
  init(validLocation location: Int, length: Int) {
    self.location = location
    self.length = length
  }

  /// 範囲の終わり（含まない）
  public var upperBound: Int {
    location + length
  }
}

/// 書き込みの直前・取り消しの直前に読み取った入力欄の状態（AC-15）。アプリ側が AX などから作る。
///
/// 読み取れなかった値は `nil` にする。`nil` を含む場合、範囲を確かめられないとして書き込みをやめる。
/// 入力欄の値は照合だけに使い、送信・保存・ログ出力はしない。
public struct RealtimeDirectFieldObservation: Hashable, Sendable {
  /// フォーカスのある入力対象
  public var target: InsertionTargetID?
  /// 入力欄の値全体。書き込んだ範囲の外の変更も検出するため、範囲だけでなく全体を読む
  public var value: String?
  /// 選択範囲。選択がなければ長さ 0 のカーソル位置
  public var selectedRange: UTF16TextRange?

  public init(target: InsertionTargetID?, value: String?, selectedRange: UTF16TextRange?) {
    self.target = target
    self.value = value
    self.selectedRange = selectedRange
  }
}

/// 直接の書き込みをやめた理由（AC-09, AC-15）。
public enum RealtimeDirectStopReason: Hashable, Sendable, CaseIterable {
  /// 入力対象が見つからない
  case targetMissing
  /// フォーカスが別の入力対象に移った
  case targetChanged
  /// 入力欄が外部で変更された（値全体が、開始時の値に書き込んだテキストを挟んだものと違う）
  case fieldChanged
  /// カーソルが書き込んだ範囲の末尾から動いた、またはテキストが選択された
  case selectionMoved
  /// 入力欄の値・選択範囲を読み取れない
  case rangeUnverifiable
  /// 呼び出し側が書き込みの失敗を検出した
  case writeFailed
  /// 呼び出し側がフォーカスの変化などを検出した
  case interrupted
  /// 書き込むテキストの端が入力欄の前後の文字と書記素クラスターとしてつながり、範囲が文字の途中を指す
  /// （例: 国旗の前半の地域指示記号の直後に後半を書き込む）
  case rangeSplitsCharacter
}

/// Realtime Direct の1セッション分の、入力欄への逐次の書き込み（2.2節, AC-15）。
///
/// 開始時のカーソル位置（`anchor`）から書き込んだテキスト（`writtenText`）を記録し、
/// 新しいテキストを受け取るたびに、書き込んだ範囲のうち置き換える部分と置き換え後の文字列を返す。
/// 書き込む前と取り消す前には、呼び出し側が読み取った入力欄の状態を記録と照合し、入力対象・値全体
/// （開始時の値の `anchor` の位置に `writtenText` を挟んだもの）・カーソル位置のどれかが合わなければ書き込みをやめる。
/// やめた後は入力欄に触れず、呼び出し側はコピー可能なプレビューへ退避する（AC-09）。
///
/// 位置はすべて UTF-16 のコード単位で、差分の区切りは Character（書記素クラスター）の境界に合わせる。
/// 結合文字や絵文字の途中で区切った置き換えはしない。値型で、入力欄の読み書きは行わない。
///
/// ```
/// writing ──finish──▶ finished
///    │ │                 │
///    │ └──────undo───────┼──▶ undone
///    │                   │
///    └─照合の失敗・stop──▶ stopped ◀─照合の失敗（undo）
/// ```
public struct RealtimeDirectSession: Hashable, Sendable {
  /// セッションの段階。
  public enum State: Hashable, Sendable {
    /// 書き込み中。新しいテキストを受け付ける
    case writing
    /// 認識を終えた。書き込みは受け付けず、取り消しだけ行える
    case finished
    /// 範囲を確かめられず、直接の書き込みをやめた。以降は入力欄に触れない
    case stopped(RealtimeDirectStopReason)
    /// 書き込んだテキストを取り除いた
    case undone

    public var kind: Kind {
      switch self {
      case .writing: .writing
      case .finished: .finished
      case .stopped: .stopped
      case .undone: .undone
      }
    }

    /// 理由を除いた段階の種類（エラーに使う）。
    public enum Kind: Hashable, Sendable, CaseIterable {
      case writing
      case finished
      case stopped
      case undone
    }
  }

  /// 状態を進める操作。
  public enum Action: Hashable, Sendable, CaseIterable {
    case update
    case finish
    case undo
  }

  /// 書き込み先の入力対象
  public let target: InsertionTargetID
  /// 書き込みを始めた位置（開始時のカーソル位置, UTF-16）。選択範囲の数え方での位置
  public let anchor: Int
  /// 書き込みを始めた位置の、入力欄の値の中での位置。値と選択範囲で数え方が違う入力欄（複数行の Web の入力欄は、
  /// 行の区切りを値にだけ数えることがある）では `anchor` と違う。最初の書き込みが入った位置を測って合わせる
  public private(set) var valueAnchor: Int
  /// 次に読み取った値で、入った位置を測り直してよいか。何も書き込んでいない状態からの最初の書き込みの後だけ
  private var canRealign = false
  /// 基準に取り直す候補として、直前に読み取った値。同じ値を続けて読み取るまで取り直さない
  private var unsettledValue: String?
  /// 書き込みを始める前の入力欄の値。照合だけに使う
  private(set) var initialValue: String
  /// 最初の書き込みの後に、読み取った値を基準に取り直した内容。取り直していなければ `nil`。
  /// 取り直した後の `initialValue` は、読み取った値から書き込んだテキストを除いたもの
  public private(set) var rebase: RealtimeDirectRebase?
  /// これまでに入力欄へ書き込んだテキスト。`anchor` から始まる
  public private(set) var writtenText = ""
  public private(set) var state = State.writing

  /// 使える条件と開始時の入力欄の状態を確かめて始める（AC-15）。
  ///
  /// 条件を満たさない場合や、入力対象・カーソル位置を確かめられない場合は、該当する理由をすべて含むエラーにする。
  /// 呼び出し側は Realtime Preview（停止後に一括挿入）で処理する。
  public init(
    requirements: RealtimeDirectRequirements, observation: RealtimeDirectFieldObservation
  ) throws(RealtimeDirectSessionError) {
    var reasons = requirements.unavailableReasons
    if observation.target == nil {
      reasons.insert(.targetUnknown)
    }
    if let value = observation.value, let selection = observation.selectedRange,
      Self.isCharacterBoundary(selection.location, in: value),
      Self.isCharacterBoundary(selection.upperBound, in: value)
    {
      if selection.length != 0 {
        reasons.insert(.selectionNotEmpty)
      }
    } else {
      reasons.insert(.fieldUnreadable)
    }
    guard reasons.isEmpty, let target = observation.target,
      let value = observation.value, let selection = observation.selectedRange
    else {
      throw .unavailable(reasons)
    }
    self.target = target
    anchor = selection.location
    valueAnchor = selection.location
    initialValue = value
  }

  /// UTF-16 の位置が値の範囲内で、書記素クラスター（Character）の境界にあるか。
  private static func isCharacterBoundary(_ offset: Int, in value: String) -> Bool {
    guard offset <= value.utf16.count else { return false }
    let index = value.utf16.index(value.utf16.startIndex, offsetBy: offset)
    return index.samePosition(in: value) != nil
  }

  /// これまでに書き込んだ範囲（入力欄全体での位置）。
  public var trackedRange: UTF16TextRange {
    UTF16TextRange(validLocation: anchor, length: writtenText.utf16.count)
  }

  /// 書き込んだ範囲の末尾にあるはずのカーソル位置。
  var caretLocation: Int {
    trackedRange.upperBound
  }

  /// 入力欄に書かれているべきテキストを受け取り、次に行う書き込みを返す（2.2節）。
  ///
  /// `text` はこのセッションで書き込むテキスト全体（例: それまでの確定済みテキストの連結）で、差分ではない。
  /// 暫定の認識結果や完了時の全体の確定テキストのように、書き込み済みの部分が変わったテキストも渡せる。
  ///
  /// 照合に失敗したら直接の書き込みをやめ、以降は同じ理由で `showPreview` を返す。
  /// それまでに書き込んだテキストは入力欄に残るため、呼び出し側はプレビューに全体を出す。
  /// `write` を返したら記録は書き込み後のテキストに進む。呼び出し側は書き込みに失敗したら
  /// `stop(.writeFailed)` を呼ぶ（呼ばなくても次の照合で止まる）。
  public mutating func update(
    to text: String, observation: RealtimeDirectFieldObservation
  ) throws(RealtimeDirectSessionError) -> RealtimeDirectStep {
    switch state {
    case .writing:
      break
    case .stopped(let reason):
      return .showPreview(reason)
    case .finished, .undone:
      throw .invalidTransition(from: state.kind, action: .update)
    }
    if let reason = mismatch(observation) {
      state = .stopped(reason)
      return .showPreview(reason)
    }
    guard let edit = Self.edit(anchor: anchor, from: writtenText, to: text) else {
      return .unchanged
    }
    guard keepsCharacterBoundaries(edit, writing: text) else {
      state = .stopped(.rangeSplitsCharacter)
      return .showPreview(.rangeSplitsCharacter)
    }
    canRealign = writtenText.isEmpty
    unsettledValue = nil
    writtenText = text
    return .write(edit)
  }

  /// 置き換える範囲の両端が置き換え前の値で、置き換えた範囲と書き込んだ範囲の両端が置き換え後の値で、
  /// どちらも Character の境界にあるか。照合に通った直後（入力欄の値が記録どおり）に呼ぶ。
  private func keepsCharacterBoundaries(_ edit: RealtimeDirectEdit, writing text: String) -> Bool {
    let current = value(writing: writtenText)
    let next = value(writing: text)
    let replacedEnd = edit.range.location + edit.replacement.utf16.count
    // 置き換えの範囲は選択範囲の数え方のため、値の中の位置に直して確かめる
    let shift = valueAnchor - anchor
    return [edit.range.location, edit.range.upperBound].allSatisfy {
      Self.isCharacterBoundary($0 + shift, in: current)
    }
      && [anchor, edit.range.location, replacedEnd, edit.caretLocation].allSatisfy {
        Self.isCharacterBoundary($0 + shift, in: next)
      }
  }

  /// 開始時の値の `valueAnchor` の位置に `text` を挟んだ値。
  private func value(writing text: String) -> String {
    let split = String.Index(utf16Offset: valueAnchor, in: initialValue)
    return String(initialValue[..<split]) + text + String(initialValue[split...])
  }

  /// 認識を終え、書き込みを締める。直接の書き込みをやめた後なら何もしない。
  public mutating func finish() throws(RealtimeDirectSessionError) {
    switch state {
    case .writing:
      state = .finished
    case .stopped:
      break
    case .finished, .undone:
      throw .invalidTransition(from: state.kind, action: .finish)
    }
  }

  /// 呼び出し側が検出した理由で直接の書き込みをやめる。書き込み中でなければ何もしない。
  public mutating func stop(_ reason: RealtimeDirectStopReason) {
    if state == .writing {
      state = .stopped(reason)
    }
  }

  /// 書き込んだテキストを取り除き、開始前の入力欄に戻すための置き換えを返す（取り消し, AC-15）。一度だけ行える。
  ///
  /// 書き込み中（セッションのキャンセル）と認識の終了後に行える。照合に失敗したら入力欄に触れずに
  /// 直接の書き込みをやめ、`unavailable` を返す。利用者が書き込み後に入力欄を変えていた場合も戻さない。
  public mutating func undo(
    observation: RealtimeDirectFieldObservation
  ) throws(RealtimeDirectSessionError) -> RealtimeDirectUndo {
    switch state {
    case .writing, .finished:
      break
    case .stopped(let reason):
      return .unavailable(reason)
    case .undone:
      throw .invalidTransition(from: state.kind, action: .undo)
    }
    // 何も書き込んでいなければ入力欄に触れないため、照合しない
    guard !writtenText.isEmpty else {
      state = .undone
      return .nothingToRevert
    }
    if let reason = mismatch(observation) {
      state = .stopped(reason)
      return .unavailable(reason)
    }
    let edit = Self.edit(anchor: anchor, from: writtenText, to: "")
    writtenText = ""
    state = .undone
    return edit.map(RealtimeDirectUndo.revert) ?? .nothingToRevert
  }

  /// 入力対象が同じで、値が書き込みを始める前のままか。成功を返しても反映しないアプリ（INS-05）を見分けるのに使う。
  /// 読み取れなければ、変わっていないとは言えないため `false`
  public func isUntouched(_ observation: RealtimeDirectFieldObservation) -> Bool {
    guard observation.target == target, let value = observation.value else { return false }
    return Self.isSame(value, initialValue)
  }

  /// 読み取った値が、これまでに書き込んだテキストを挟んだ値になっているか
  public func isWritten(_ value: String) -> Bool {
    Self.isSame(value, self.value(writing: writtenText))
  }

  /// 読み取った入力欄の状態が、記録とどこで食い違うかを調べる。書き込みを確かめられなかった原因の調査に使う
  public func diagnose(_ observation: RealtimeDirectFieldObservation)
    -> RealtimeDirectWriteDiagnosis
  {
    let expected = Array(value(writing: writtenText).utf16)
    let actual = observation.value.map { Array($0.utf16) }
    let prefix = actual.map { zip($0, expected).prefix { $0 == $1 }.count }
    let suffix = actual.flatMap { actual in
      prefix.map { prefix in
        zip(actual.dropFirst(prefix).reversed(), expected.dropFirst(prefix).reversed())
          .prefix { $0 == $1 }.count
      }
    }
    return RealtimeDirectWriteDiagnosis(
      isSameTarget: observation.target == target,
      anchor: anchor,
      valueAnchor: valueAnchor,
      writtenOccurrences: observation.value.map {
        Self.positions(of: Array(writtenText.utf16), in: Array($0.utf16)).count
      },
      initialLength: initialValue.utf16.count,
      expectedLength: expected.count,
      actualLength: actual?.count,
      matchingPrefixLength: prefix,
      matchingSuffixLength: suffix,
      isWritten: observation.value.map(isWritten) ?? false,
      isUntouched: isUntouched(observation),
      expectedCaretLocation: caretLocation,
      selection: observation.selectedRange)
  }

  /// 書き込みの直後に読み取った値が、書き込んだテキストを挟んだ値になっているか。`isWritten` と違い、最初の書き込みに
  /// 限って、読み取った値を基準に取り直す（`rebase`）。以後の照合は、取り直した値と位置（`valueAnchor`）で行う。
  ///
  /// 入力欄の値の出し方はアプリごとに違い、開始時の値に書き込んだテキストを挟んだ形になるとは限らない（値と選択範囲で
  /// 数え方が違う・空の行の改行が消える・空欄の案内文が値として読めていて消える、など）。値の形は予想せず、
  /// 書き込んだテキストが1回だけ増えていることだけを確かめ、それを除いた残りをそのまま以後の基準にする。
  /// 二重に入った値と、まだ反映されていない値は認めない。残りが開始時の値より長ければ、遅れて反映された前の書き込みや
  /// 利用者の入力が混ざっているため認めない（INS-03）。
  ///
  /// 反映の途中の値を基準にしないよう、同じ値を続けて2回読み取ってから取り直す（呼び出し側は間を置いて読み直す）
  public mutating func confirmWritten(_ value: String) -> Bool {
    if isWritten(value) {
      canRealign = false
      return true
    }
    guard canRealign, state == .writing else { return false }
    // 照合と同じく UTF-16 のコード単位で比べる（見た目が同じでも、並びが違えば位置が変わる）
    guard let unsettled = unsettledValue, unsettled.utf16.elementsEqual(value.utf16) else {
      unsettledValue = value
      return false
    }
    guard let found = landing(in: value),
      Self.lengthWithoutTrailingNewlines(found.rest)
        <= Self.lengthWithoutTrailingNewlines(initialValue)
    else { return false }
    rebase = RealtimeDirectRebase(
      shift: found.position - anchor,
      lengthChange: found.rest.utf16.count - initialValue.utf16.count)
    initialValue = found.rest
    valueAnchor = found.position
    canRealign = false
    unsettledValue = nil
    return true
  }

  /// 末尾の改行を除いた長さ（UTF-16）。末尾の改行は入力欄の都合で付いたり消えたりする（`isSame`）
  private static func lengthWithoutTrailingNewlines(_ value: String) -> Int {
    value.utf16.count - value.reversed().prefix(while: \.isNewline).map(\.utf16.count).reduce(0, +)
  }

  private static func withoutNewlines(_ value: String) -> [UInt16] {
    Array(value.filter { !$0.isNewline }.utf16)
  }

  /// 入った位置の候補として調べる数。同じ文字が長く続く値でも重くならないよう、食い違い始める位置に近いものだけを調べる
  private static let landingCandidateLimit = 8

  /// `value` の中で `writtenText` が入った位置と、それを除いた残りの値。`writtenText` の現れる回数が開始時の値より
  /// 増えていて（反映されている）、除いた残りでは増えていない（二重に入っていない）ときだけ返す。当てはまる位置が
  /// いくつもあれば（前後に同じ文字が続く）、開始時の値と食い違い始める位置に最も近いもの
  private func landing(in value: String) -> (position: Int, rest: String)? {
    let actual = Array(value.utf16)
    let initial = Array(initialValue.utf16)
    let text = Array(writtenText.utf16)
    let before = Self.positions(of: text, in: initial).count
    let positions = Self.positions(of: text, in: actual)
    guard positions.count > before else { return nil }
    let changedAt = Self.firstDifference(in: actual, from: initial)
    let nearest = positions.sorted { abs($0 - changedAt) < abs($1 - changedAt) }
    for position in nearest.prefix(Self.landingCandidateLimit) {
      let rest = Array(actual[..<position]) + actual[(position + text.count)...]
      guard Self.positions(of: text, in: rest).count <= before else { continue }
      let restValue = String(decoding: rest, as: UTF16.self)
      // 書き込んだ文字がもとから開始時の値にあれば、残りの出現がもとのものか二重に入ったものかを回数では見分けられない。
      // 改行のほかは開始時のままのときだけ認める（その文字を含む案内文が消えたときは認めない, INS-03）
      guard before == 0 || Self.withoutNewlines(restValue) == Self.withoutNewlines(initialValue)
      else { continue }
      if Self.isCharacterBoundary(position, in: restValue) {
        return (position, restValue)
      }
    }
    return nil
  }

  /// `actual` が `initial` と食い違い始める位置。改行の有無の違いは飛ばす（空の行の改行が消えただけの所を食い違いと
  /// みなすと、そこに近い同じ文字ばかりを調べ、実際に入った位置に届かない）
  private static func firstDifference(in actual: [UInt16], from initial: [UInt16]) -> Int {
    func skippingNewlines(_ units: [UInt16], from start: Int) -> Int {
      var index = start
      while index < units.count, Unicode.Scalar(units[index]).map(Character.init)?.isNewline == true
      {
        index += 1
      }
      return index
    }
    var actualIndex = skippingNewlines(actual, from: 0)
    var initialIndex = skippingNewlines(initial, from: 0)
    while actualIndex < actual.count, initialIndex < initial.count,
      actual[actualIndex] == initial[initialIndex]
    {
      actualIndex = skippingNewlines(actual, from: actualIndex + 1)
      initialIndex = skippingNewlines(initial, from: initialIndex + 1)
    }
    return actualIndex
  }

  /// `units` の中で `sought` が現れる位置（重なりも数える）
  private static func positions(of sought: [UInt16], in units: [UInt16]) -> [Int] {
    guard let first = sought.first, units.count >= sought.count else { return [] }
    return (0...(units.count - sought.count)).filter {
      units[$0] == first && units[$0..<($0 + sought.count)].elementsEqual(sought)
    }
  }

  /// 書き込みが反映されなかったことを呼び出し側が確かめたときに、記録を書き込む前に戻す。書き込み中でなければ何もしない
  public mutating func discardWrites() {
    if state == .writing {
      writtenText = ""
    }
  }

  /// 値が同じか。UTF-16 のコード単位で比べ、末尾の改行の有無だけは無視する。Web の書式付きの入力欄は、中身に応じて
  /// 末尾の改行が付いたり消えたりするため。利用者が末尾で改行したときは、カーソル位置の照合で見分ける
  private static func isSame(_ lhs: String, _ rhs: String) -> Bool {
    lhs.utf16.elementsEqual(rhs.utf16)
      || lhs.reversed().drop(while: \.isNewline).elementsEqual(
        rhs.reversed().drop(while: \.isNewline),
        by: { $0.unicodeScalars.elementsEqual($1.unicodeScalars) })
  }

  /// 読み取った入力欄の状態が記録と合わなければ、その理由を返す。
  private func mismatch(_ observation: RealtimeDirectFieldObservation) -> RealtimeDirectStopReason?
  {
    // 入力対象の照合は挿入と同じ規則（INS-01）を使う。記録した対象は必ずあるため、理由は消失か変更だけ
    switch InsertionTargetVerification.compare(recorded: target).previewReason(
      current: observation.target)
    {
    case nil: break
    case .targetMissing: return .targetMissing
    default: return .targetChanged
    }
    guard let value = observation.value, let selection = observation.selectedRange else {
      return .rangeUnverifiable
    }
    // 範囲の外の変更（前後での入力・同じ長さの書き換え）も検出するため、値全体を比べる。
    // アプリによる正規化（NFC など）も外部の変更として扱うため、UTF-16 のコード単位で比べる
    guard isWritten(value) else { return .fieldChanged }
    guard selection == UTF16TextRange(validLocation: caretLocation, length: 0) else {
      return .selectionMoved
    }
    return nil
  }

  /// `anchor` から書き込んだ `old` を `new` にするための置き換えを求める。変更がなければ `nil`。
  ///
  /// 共通の先頭・末尾を Character 単位で除き、残りを置き換える。Character の比較は正準等価ではなく
  /// Unicode スカラーの一致で行い、入力欄のテキストが `new` とコード単位まで一致するようにする。
  static func edit(anchor: Int, from old: String, to new: String) -> RealtimeDirectEdit? {
    var oldStart = old.startIndex
    var newStart = new.startIndex
    while oldStart < old.endIndex, newStart < new.endIndex,
      old[oldStart].unicodeScalars.elementsEqual(new[newStart].unicodeScalars)
    {
      old.formIndex(after: &oldStart)
      new.formIndex(after: &newStart)
    }
    var oldEnd = old.endIndex
    var newEnd = new.endIndex
    while oldEnd > oldStart, newEnd > newStart {
      let oldLast = old.index(before: oldEnd)
      let newLast = new.index(before: newEnd)
      guard old[oldLast].unicodeScalars.elementsEqual(new[newLast].unicodeScalars) else { break }
      oldEnd = oldLast
      newEnd = newLast
    }
    guard oldStart != oldEnd || newStart != newEnd else { return nil }

    let range = UTF16TextRange(
      validLocation: anchor + old.utf16.distance(from: old.startIndex, to: oldStart),
      length: old.utf16.distance(from: oldStart, to: oldEnd))
    return RealtimeDirectEdit(
      range: range,
      expectedText: String(old[oldStart..<oldEnd]),
      replacement: String(new[newStart..<newEnd]),
      caretLocation: anchor + new.utf16.count)
  }
}

/// 入力欄の1回の置き換え。
///
/// セッションが照合に使った読み取りの直後に、`range`（今は `expectedText` が入っている）を `replacement` に
/// 置き換え、カーソルを `caretLocation` に置く。照合から置き換えまでの間に利用者の入力を挟まないよう、
/// 呼び出し側は読み取りと置き換えを同じ実行単位（メインスレッドの1回の処理など）で行う。
/// 置き換え後のカーソル位置は範囲の末尾とは限らない（書き込み済みの途中だけを直す場合）。
public struct RealtimeDirectEdit: Hashable, Sendable {
  /// 置き換える範囲（入力欄全体での位置, UTF-16）
  public let range: UTF16TextRange
  /// 置き換える前に `range` にあるはずのテキスト
  public let expectedText: String
  /// 置き換え後のテキスト。空なら削除
  public let replacement: String
  /// 置き換えた後に置くカーソルの位置（UTF-16）
  public let caretLocation: Int
}

/// 最初の書き込みの後に、読み取った値を基準に取り直した内容。本文は持たない（ログに出せる）。
public struct RealtimeDirectRebase: Hashable, Sendable {
  /// 値の中で入った位置と、選択範囲の数え方での開始位置の差（UTF-16）
  public let shift: Int
  /// 書き込んだテキストを除いた値の長さが、開始時の値から増えた数（UTF-16）。改行や空欄の案内文が消えていれば負
  public let lengthChange: Int
}

/// 書き込みを確かめられなかったときの、入力欄の状態と記録の食い違い（原因の調査用）。
///
/// 入力欄の値・書き込んだテキストは持たず、UTF-16 のコード単位で数えた長さと位置だけを持つ（ログに出せる）。
public struct RealtimeDirectWriteDiagnosis: Hashable, Sendable {
  /// フォーカスのある入力対象が、書き込み先と同じか
  public let isSameTarget: Bool
  /// 書き込みを始めた位置（選択範囲の数え方）
  public let anchor: Int
  /// 書き込みを始めた位置（値の中での位置）
  public let valueAnchor: Int
  /// 読み取った値の中に、書き込んだテキストが現れる回数。読み取れなければ `nil`
  public let writtenOccurrences: Int?
  /// 書き込みを始める前の値の長さ
  public let initialLength: Int
  /// 記録どおりなら入っているはずの値の長さ
  public let expectedLength: Int
  /// 読み取った値の長さ。読み取れなければ `nil`
  public let actualLength: Int?
  /// 読み取った値と、入っているはずの値が、先頭から一致している長さ
  public let matchingPrefixLength: Int?
  /// 先頭の一致を除いた残りが、末尾から一致している長さ
  public let matchingSuffixLength: Int?
  /// 読み取った値が記録どおりか（調べた時点。待ち時間の後に遅れて反映された場合は `true`）
  public let isWritten: Bool
  /// 読み取った値が、書き込みを始める前のままか
  public let isUntouched: Bool
  /// 記録どおりならカーソルがある位置
  public let expectedCaretLocation: Int
  /// 読み取った選択範囲。読み取れなければ `nil`
  public let selection: UTF16TextRange?
}

/// 新しいテキストを受け取った後に行うこと。
public enum RealtimeDirectStep: Hashable, Sendable {
  /// 入力欄を置き換える
  case write(RealtimeDirectEdit)
  /// 書き込み済みのテキストと同じで、何もしない
  case unchanged
  /// 直接の書き込みをやめ、コピー可能なプレビューへ退避する（AC-09）
  case showPreview(RealtimeDirectStopReason)
}

/// 取り消しで行うこと。
public enum RealtimeDirectUndo: Hashable, Sendable {
  /// 入力欄を置き換えて、書き込んだテキストを取り除く
  case revert(RealtimeDirectEdit)
  /// 何も書き込んでいないため、戻すものがない
  case nothingToRevert
  /// 範囲を確かめられないため、入力欄に触れない
  case unavailable(RealtimeDirectStopReason)
}

/// Realtime Direct の操作エラー。入力欄のテキストを含めない。
public enum RealtimeDirectSessionError: Error, Hashable, Sendable {
  /// 使えない。該当する理由をすべて含む
  case unavailable(Set<RealtimeDirectUnavailableReason>)
  /// その段階では行えない操作
  case invalidTransition(
    from: RealtimeDirectSession.State.Kind, action: RealtimeDirectSession.Action)
}

// 発話本文をログに出さないよう、文字列表現とリフレクションには段階・位置・文字数だけを出す。
extension RealtimeDirectSession: CustomStringConvertible, CustomReflectable {
  public var description: String {
    "RealtimeDirectSession(state: \(state), trackedRange: \(trackedRange))"
  }

  public var customMirror: Mirror {
    Mirror(self, children: ["state": state, "trackedRange": trackedRange])
  }
}

extension RealtimeDirectFieldObservation: CustomStringConvertible, CustomReflectable {
  public var description: String {
    "RealtimeDirectFieldObservation(target: \(target.map(String.init(describing:)) ?? "nil"), "
      + "valueLength: \(value.map { String($0.utf16.count) } ?? "nil"), "
      + "selectedRange: \(selectedRange.map(String.init(describing:)) ?? "nil"))"
  }

  public var customMirror: Mirror {
    Mirror(self, children: ["description": description])
  }
}

extension RealtimeDirectEdit: CustomStringConvertible, CustomReflectable {
  public var description: String {
    "RealtimeDirectEdit(range: \(range), replacementLength: \(replacement.utf16.count), "
      + "caretLocation: \(caretLocation))"
  }

  public var customMirror: Mirror {
    Mirror(
      self,
      children: [
        "range": range, "replacementLength": replacement.utf16.count,
        "caretLocation": caretLocation,
      ])
  }
}

extension RealtimeDirectStep: CustomStringConvertible, CustomReflectable {
  public var description: String {
    switch self {
    case .write(let edit): "write(\(edit))"
    case .unchanged: "unchanged"
    case .showPreview(let reason): "showPreview(\(reason))"
    }
  }

  public var customMirror: Mirror {
    Mirror(self, children: ["description": description])
  }
}

extension RealtimeDirectUndo: CustomStringConvertible, CustomReflectable {
  public var description: String {
    switch self {
    case .revert(let edit): "revert(\(edit))"
    case .nothingToRevert: "nothingToRevert"
    case .unavailable(let reason): "unavailable(\(reason))"
    }
  }

  public var customMirror: Mirror {
    Mirror(self, children: ["description": description])
  }
}
