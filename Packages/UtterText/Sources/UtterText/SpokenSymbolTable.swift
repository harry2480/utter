/// 記号の名前と記号の組み込みの対応表（TXT-05）。版を持ち、名前・条件を変えたら `version` を上げる。
///
/// 表記ゆれ（カタカナ・ひらがな・漢字）は、STT が返しうる書き方を別の名前として並べる。
/// いつ変えるかの規則は `SpokenSymbolConverter` を参照。
public struct SpokenSymbolTable: Hashable, Sendable {
  /// 組み込みの表の版
  public static let version = 1

  /// 名前ごとの行
  public struct Entry: Hashable, Sendable {
    /// 記号を変えるかどうかの条件（名前の前後の空白を除いた隣の文字で判定する）
    public enum Condition: Hashable, Sendable {
      /// 条件なし
      case none
      /// 直後が数字のときだけ（マイナス）
      case beforeDigit
      /// 直前が数字のときだけ（パーセント）
      case afterDigit
      /// 前後とも英数字のときだけ（ピリオド・プラス）
      case betweenAlphanumerics
    }

    public let symbol: SpokenSymbol
    /// 話した名前
    public let name: String
    /// 変えた後の記号（半角）
    public let output: Character
    /// 前後とも日本語の文字（または文の端）のときにも変えるか。普通の語にもなる名前は `false`
    public let convertsBetweenJapanese: Bool
    public let condition: Condition

    public init(
      symbol: SpokenSymbol, name: String, output: Character, convertsBetweenJapanese: Bool,
      condition: Condition = .none
    ) {
      self.symbol = symbol
      self.name = name
      self.output = output
      self.convertsBetweenJapanese = convertsBetweenJapanese
      self.condition = condition
    }
  }

  public let version: Int
  public let entries: [Entry]
  /// 記号の名前を含むが、語のまま残す言い回し（大なり小なり）
  public let keptPhrases: [String]

  public init(version: Int, entries: [Entry], keptPhrases: [String] = []) {
    self.version = version
    self.entries = entries
    self.keptPhrases = keptPhrases
  }

  /// 組み込みの表（初版, #288）
  public static let builtIn = SpokenSymbolTable(
    version: version, entries: builtInEntries, keptPhrases: ["大なり小なり", "だいなりしょうなり"])

  private static var builtInEntries: [Entry] {
    func rows(
      _ symbol: SpokenSymbol, _ output: Character, _ names: [String], japanese: Bool,
      _ condition: Entry.Condition = .none
    ) -> [Entry] {
      names.map {
        Entry(
          symbol: symbol, name: $0, output: output, convertsBetweenJapanese: japanese,
          condition: condition)
      }
    }
    /// 「かっこ開き」「括弧閉じ」などの表記ゆれ
    func brackets(
      _ symbol: SpokenSymbol, prefixes: [String], open: Character, close: Character
    ) -> [Entry] {
      let bodies = ["かっこ", "カッコ", "括弧"]
      let names = { (suffixes: [String]) in
        prefixes.flatMap { prefix in
          bodies.flatMap { body in suffixes.map { prefix + body + $0 } }
        }
      }
      return rows(symbol, open, names(["開き", "ひらき"]), japanese: true)
        + rows(symbol, close, names(["閉じ", "とじ"]), japanese: true)
    }

    return rows(.slash, "/", ["スラッシュ", "すらっしゅ"], japanese: true)
      + rows(.backslash, "\\", ["バックスラッシュ", "ばっくすらっしゅ"], japanese: true)
      + rows(.hyphen, "-", ["ハイフン", "はいふん"], japanese: true)
      + rows(.hyphen, "-", ["マイナス", "まいなす"], japanese: false, .beforeDigit)
      + rows(.underscore, "_", ["アンダーバー", "あんだーばー", "アンダースコア", "あんだーすこあ"], japanese: true)
      + rows(.dot, ".", ["ドット", "どっと"], japanese: false)
      + rows(.dot, ".", ["ピリオド", "ぴりおど"], japanese: false, .betweenAlphanumerics)
      + rows(.comma, ",", ["カンマ", "かんま", "コンマ", "こんま"], japanese: false)
      + rows(.colon, ":", ["コロン", "ころん"], japanese: false)
      + rows(.semicolon, ";", ["セミコロン", "せみころん"], japanese: true)
      + rows(.at, "@", ["アットマーク", "あっとまーく"], japanese: true)
      + rows(.hash, "#", ["シャープ", "しゃーぷ", "ハッシュ", "はっしゅ", "ハッシュタグ記号"], japanese: false)
      + rows(.percent, "%", ["パーセント", "ぱーせんと"], japanese: true, .afterDigit)
      + rows(.ampersand, "&", ["アンパサンド", "あんぱさんど"], japanese: true)
      + rows(.ampersand, "&", ["アンド記号"], japanese: false)
      + rows(.equals, "=", ["イコール", "いこーる"], japanese: false)
      + rows(.plus, "+", ["プラス", "ぷらす"], japanese: false, .betweenAlphanumerics)
      + rows(.asterisk, "*", ["アスタリスク", "あすたりすく"], japanese: true)
      + rows(.tilde, "~", ["チルダ"], japanese: true)
      // 「落ちるだろう」「満ちるだけ」の一部になるため、前後とも日本語のときは変えない（表から変えた点）
      + rows(.tilde, "~", ["ちるだ"], japanese: false)
      // チルド室・チルド食品があるため、前後とも日本語のときは変えない（表から変えた点）
      + rows(.tilde, "~", ["チルド", "ちるど"], japanese: false)
      + rows(.caret, "^", ["キャレット", "きゃれっと"], japanese: true)
      + rows(.pipe, "|", ["パイプ", "ぱいぷ"], japanese: false)
      // グラフの縦棒などの普通の語にもなるため、前後とも日本語のときは変えない（表から変えた点）
      + rows(.pipe, "|", ["縦棒", "たてぼう"], japanese: false)
      + rows(.dollar, "$", ["ドルマーク", "どるまーく", "ドル記号"], japanese: true)
      + rows(
        .question, "?", ["クエスチョンマーク", "くえすちょんまーく", "はてなマーク", "ハテナマーク"], japanese: true)
      + rows(
        .exclamation, "!",
        ["エクスクラメーションマーク", "えくすくらめーしょんまーく", "ビックリマーク", "びっくりマーク", "びっくりまーく"],
        japanese: true)
      + rows(.backquote, "`", ["バッククォート", "バッククオート", "ばっくくぉーと"], japanese: true)
      + rows(.singleQuote, "'", ["シングルクォート", "シングルクオート", "しんぐるくぉーと"], japanese: true)
      + rows(.doubleQuote, "\"", ["ダブルクォート", "ダブルクオート", "だぶるくぉーと"], japanese: true)
      // 「偉大なり」「大なり小なり」の一部になるため、記号と言わない形は前後とも日本語のとき変えない（表から変えた点）
      + rows(.angleBrackets, "<", ["小なり記号"], japanese: true)
      + rows(.angleBrackets, "<", ["小なり", "しょうなり"], japanese: false)
      + rows(.angleBrackets, ">", ["大なり記号"], japanese: true)
      + rows(.angleBrackets, ">", ["大なり", "だいなり"], japanese: false)
      + brackets(.parentheses, prefixes: ["", "丸", "まる"], open: "(", close: ")")
      + brackets(.squareBrackets, prefixes: ["角", "かく"], open: "[", close: "]")
      + brackets(.curlyBrackets, prefixes: ["波", "なみ"], open: "{", close: "}")
  }
}

// MARK: - 設定画面に並べる一覧

extension SpokenSymbolTable {
  /// 設定画面で記号ごとのオン・オフに並べる1行（#289）。記号と、変える話し方の一覧
  public struct SymbolSummary: Hashable, Sendable, Identifiable {
    public let symbol: SpokenSymbol
    /// 変えた後の記号（対になる記号は両方）。表の順に重複を除く
    public let outputs: [Character]
    /// 話し方（表の名前）。表の順に重複を除く
    public let names: [String]

    public var id: SpokenSymbol { symbol }
  }

  /// 表に載っている記号ごとの一覧。並びは `SpokenSymbol.allCases` の順で、表にない記号は含めない
  public var symbolSummaries: [SymbolSummary] {
    SpokenSymbol.allCases.compactMap { symbol in
      let rows = entries.filter { $0.symbol == symbol }
      guard !rows.isEmpty else { return nil }
      var outputs: [Character] = []
      var names: [String] = []
      for row in rows {
        if !outputs.contains(row.output) { outputs.append(row.output) }
        if !names.contains(row.name) { names.append(row.name) }
      }
      return SymbolSummary(symbol: symbol, outputs: outputs, names: names)
    }
  }
}
