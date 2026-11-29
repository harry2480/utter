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
/// 保存値（UtterPersistence の `AppSettings`）からは `init(isEnabled:disabledSymbolNames:)` で作る。
public struct SpokenSymbolSettings: Hashable, Sendable {
  /// 変換の全体のオン・オフ
  public var isEnabled: Bool
  /// オフにした記号
  public var disabledSymbols: Set<SpokenSymbol>

  public init(isEnabled: Bool = true, disabledSymbols: Set<SpokenSymbol> = []) {
    self.isEnabled = isEnabled
    self.disabledSymbols = disabledSymbols
  }

  /// 保存した記号の名前（`SpokenSymbol` の rawValue）から作る。表から消えた記号など、知らない名前は無視する
  public init(isEnabled: Bool, disabledSymbolNames: some Sequence<String>) {
    self.init(
      isEnabled: isEnabled, disabledSymbols: Set(disabledSymbolNames.compactMap(SpokenSymbol.init)))
  }

  /// `symbol` を変えるか
  public func converts(_ symbol: SpokenSymbol) -> Bool {
    isEnabled && !disabledSymbols.contains(symbol)
  }
}
