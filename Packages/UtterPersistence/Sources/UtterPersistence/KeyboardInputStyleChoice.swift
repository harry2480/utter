/// キーボード上で切り替えた入力方式と、本体アプリの設定のどちらを使うかを決める（iOS-IME-01・07）。
///
/// キーボード拡張は、上の行のボタンで選んだ方式と、最後に読めた本体アプリの設定を自分の領域に覚える。
/// 後から変えたほうを使う：
/// - 本体アプリの設定が、最後に読めたときから変わっていれば、本体アプリの設定を使う（キーボード上の選択は捨てる）
/// - 変わっていなければ、キーボード上の選択があればそれを、なければ本体アプリの設定を使う
/// - 本体アプリの設定を読めないとき（フルアクセスがない・App Group がない・壊れている）は、キーボード上の選択があればそれを、
///   なければ既定（フリック）を使う。覚えている本体アプリの設定は変えない（読めない間の既定を「変更」と見なさない）
public struct KeyboardInputStyleChoice: Hashable, Sendable {
  /// キーボード上で選んだ方式。選んでいなければ `nil`
  public var chosenOnKeyboard: KeyboardInputStyle?
  /// 最後に読めた本体アプリの設定。一度も読めていなければ `nil`
  public var lastSeenAppStyle: KeyboardInputStyle?

  public init(
    chosenOnKeyboard: KeyboardInputStyle? = nil, lastSeenAppStyle: KeyboardInputStyle? = nil
  ) {
    self.chosenOnKeyboard = chosenOnKeyboard
    self.lastSeenAppStyle = lastSeenAppStyle
  }

  /// 表示のたびに、使う方式を決めて、覚える値を進める
  /// - Parameter appStyle: 今読めた本体アプリの設定。読めなければ `nil`
  /// - Returns: 使う方式
  public mutating func resolve(appStyle: KeyboardInputStyle?) -> KeyboardInputStyle {
    guard let appStyle else {
      return chosenOnKeyboard ?? KeyboardInputSettings.default.inputStyle
    }
    if let lastSeenAppStyle, lastSeenAppStyle != appStyle {
      chosenOnKeyboard = nil
    }
    lastSeenAppStyle = appStyle
    return chosenOnKeyboard ?? appStyle
  }

  /// キーボード上で方式を選ぶ
  public mutating func choose(_ style: KeyboardInputStyle) {
    chosenOnKeyboard = style
  }
}
