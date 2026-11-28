/// 話した名前から変える記号（TXT-05）。`SpokenSymbolTable` の行ごとに1つで、設定で記号ごとにオフにする単位。
///
/// 対になる記号（`<` `>`・`(` `)` など）と、全角にもなる `?` `!` は1つにまとめる。
/// 値は設定の保存に使うため、名前を変えない。
public enum SpokenSymbol: String, Hashable, Sendable, CaseIterable {
  /// `/`
  case slash
  /// `\`
  case backslash
  /// `-`（ハイフン・マイナス）
  case hyphen
  /// `_`
  case underscore
  /// `.`（ドット・ピリオド）
  case dot
  /// `,`
  case comma
  /// `:`
  case colon
  /// `;`
  case semicolon
  /// `@`
  case at
  /// `#`
  case hash
  /// `%`
  case percent
  /// `&`
  case ampersand
  /// `=`
  case equals
  /// `+`
  case plus
  /// `*`
  case asterisk
  /// `~`
  case tilde
  /// `^`
  case caret
  /// `|`
  case pipe
  /// `$`
  case dollar
  /// `?` / `？`
  case question
  /// `!` / `！`
  case exclamation
  /// `` ` ``
  case backquote
  /// `'`
  case singleQuote
  /// `"`
  case doubleQuote
  /// `<` `>`
  case angleBrackets
  /// `(` `)`
  case parentheses
  /// `[` `]`
  case squareBrackets
  /// `{` `}`
  case curlyBrackets
}

/// 記号の名前を記号にする変換の設定（TXT-05）。既定はすべてオン。
///
/// 設定画面（#289）ができるまでは、呼び出し側が既定値を渡す。
public struct SpokenSymbolSettings: Hashable, Sendable {
  /// 変換の全体のオン・オフ
  public var isEnabled: Bool
  /// オフにした記号
  public var disabledSymbols: Set<SpokenSymbol>

  public init(isEnabled: Bool = true, disabledSymbols: Set<SpokenSymbol> = []) {
    self.isEnabled = isEnabled
    self.disabledSymbols = disabledSymbols
  }

  /// `symbol` を変えるか
  public func converts(_ symbol: SpokenSymbol) -> Bool {
    isEnabled && !disabledSymbols.contains(symbol)
  }
}
