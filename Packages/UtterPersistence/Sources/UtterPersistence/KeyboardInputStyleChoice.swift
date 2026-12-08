import Foundation

/// キーボード上で切り替えた入力方式と、本体アプリの設定のどちらを使うかを決める（iOS-IME-01・07）。
///
/// キーボード拡張は、上の行のボタンで選んだ方式と、最後に読めた本体アプリの設定を自分の領域に覚える。
/// 後から変えたほうを使う：
/// - 本体アプリで入力方式を選び直していれば（`KeyboardInputSettings.inputStyleChangeID` が最後に読めたときと違えば）、
///   本体アプリの設定を使う（キーボード上の選択は捨てる）。値が同じでも選び直せば本体アプリの設定を使う。
///   ただし両方の時刻があり、キーボード上で選んだほうが後なら（本体アプリの設定を読めない間に両方で選んだなど）、キーボード上の選択を使う
/// - 選び直していなければ、キーボード上の選択があればそれを、なければ本体アプリの設定を使う
/// - 初めて本体アプリの設定を読めたとき（フルアクセスがなかった間にキーボード上で選んでいたなど）は、本体アプリで選んだ時刻が
///   キーボード上で選んだ時刻より後なら本体アプリの設定を使う。どちらかの時刻がなければキーボード上の選択を使う
/// - 古い保存形式（識別子がない）では、最後に読めた値と比べて変わったかを決める
/// - 本体アプリの設定を読めないとき（フルアクセスがない・App Group がない・壊れている）は、キーボード上の選択があればそれを、
///   なければ既定（フリック）を使う。覚えている本体アプリの設定は変えない（読めない間の既定を「変更」と見なさない）
public struct KeyboardInputStyleChoice: Hashable, Sendable {
  /// キーボード上で選んだ方式。選んでいなければ `nil`
  public var chosenOnKeyboard: KeyboardInputStyle?
  /// キーボード上で選んだ時刻。選んでいない・時刻を覚える前に選んだときは `nil`
  public var chosenOnKeyboardAt: Date?
  /// 最後に読めた本体アプリの設定。一度も読めていなければ `nil`
  public var lastSeenAppStyle: KeyboardInputStyle?
  /// 最後に読めた本体アプリの入力方式の変更の識別子。読めていない・古い保存形式だったときは `nil`
  public var lastSeenAppChangeID: UUID?

  public init(
    chosenOnKeyboard: KeyboardInputStyle? = nil, chosenOnKeyboardAt: Date? = nil,
    lastSeenAppStyle: KeyboardInputStyle? = nil,
    lastSeenAppChangeID: UUID? = nil
  ) {
    self.chosenOnKeyboard = chosenOnKeyboard
    self.chosenOnKeyboardAt = chosenOnKeyboardAt
    self.lastSeenAppStyle = lastSeenAppStyle
    self.lastSeenAppChangeID = lastSeenAppChangeID
  }

  /// 表示のたびに、使う方式を決めて、覚える値を進める
  /// - Parameters:
  ///   - appStyle: 今読めた本体アプリの設定。読めなければ `nil`
  ///   - appChangeID: 今読めた本体アプリの入力方式の変更の識別子。古い保存形式・一度も選んでいなければ `nil`
  ///   - appChangedAt: 今読めた本体アプリで入力方式を選んだ時刻。古い保存形式・一度も選んでいなければ `nil`
  /// - Returns: 使う方式
  public mutating func resolve(
    appStyle: KeyboardInputStyle?, appChangeID: UUID? = nil, appChangedAt: Date? = nil
  ) -> KeyboardInputStyle {
    guard let appStyle else {
      return chosenOnKeyboard ?? KeyboardInputSettings.default.inputStyle
    }
    if appChanged(appStyle: appStyle, appChangeID: appChangeID, appChangedAt: appChangedAt) {
      chosenOnKeyboard = nil
      chosenOnKeyboardAt = nil
    }
    lastSeenAppStyle = appStyle
    lastSeenAppChangeID = appChangeID
    return chosenOnKeyboard ?? appStyle
  }

  /// キーボード上で方式を選ぶ
  public mutating func choose(_ style: KeyboardInputStyle, at date: Date = Date()) {
    chosenOnKeyboard = style
    chosenOnKeyboardAt = date
  }

  /// 最後に読めたときから、本体アプリで入力方式を選び直したか。
  /// 初めて読めたときは、キーボード上で選んだ時刻より後に本体アプリで選んでいたときだけ選び直したとする
  private func appChanged(appStyle: KeyboardInputStyle, appChangeID: UUID?, appChangedAt: Date?)
    -> Bool
  {
    guard let lastSeenAppStyle else {
      guard let appChangedAt, let chosenOnKeyboardAt else { return false }
      return appChangedAt > chosenOnKeyboardAt
    }
    if let appChangeID {
      // 識別子が初めて現れたとき（前に読んだのは古い保存形式）も、その間に本体アプリで選んだことになる
      guard appChangeID != lastSeenAppChangeID else { return false }
      // 読めない間に本体アプリで選び、その後キーボード上で選んでいたときは、後から選んだキーボード上の選択を使う
      if let appChangedAt, let chosenOnKeyboardAt { return appChangedAt > chosenOnKeyboardAt }
      return true
    }
    return lastSeenAppStyle != appStyle
  }
}
