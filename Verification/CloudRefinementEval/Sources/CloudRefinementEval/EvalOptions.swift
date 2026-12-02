import Foundation
import UtterAI
import UtterCore

/// `cloud-refinement-eval` の引数。
///
/// 送信件数・費用の上限と単価は既定値を持たず、必ず引数で決める（AI-04, AI-05。単価はコードに固定しない）。
/// `--yes` がなければ dry-run（送信しない）。
public struct EvalOptions: Hashable, Sendable {
  /// 評価セットの読み込み元
  public enum Source: Hashable, Sendable {
    /// 組み込みの評価セット
    case builtIn(BuiltInSet)
    /// `EvaluationSample` の配列の JSON（utter-eval が読む形）
    case file(String)
  }

  /// 組み込みの評価セット
  public enum BuiltInSet: String, CaseIterable, Hashable, Sendable {
    /// Local Basic のフィラー除去の評価セット（`LocalBasicFillerEvaluationSet`, #290）
    case localBasicFiller = "local-basic-filler"
  }

  /// 整形に送る本文
  public enum TextSource: String, CaseIterable, Hashable, Sendable {
    /// 発話どおりの正解（`reference`）。STT の出力を模した評価セット向け
    case reference
    /// STT 単体の結果（`sttOutput`）。ない発話は送らない
    case sttOutput = "stt-output"
  }

  /// API キーの読み出し元。キーの値は持たない
  public enum APIKeySource: Hashable, Sendable {
    /// 環境変数（変数名）
    case environment(String)
    /// ログインキーチェーンの汎用パスワード
    case keychain(service: String, account: String)
  }

  public static let defaultAPIKeyEnvironmentVariable = "ANTHROPIC_API_KEY"
  public static let defaultKeychainAccount = "claude-api-key"

  public var source: Source
  /// 結果の JSON の書き出し先。リポジトリの外でなければならない（発話本文を含むため）
  public var output: String
  /// 整形用モデル名（AI-07）。単価表の照合にも使う
  public var model: String
  /// 100万トークンあたりの入力の単価
  public var inputPricePerMillionTokens: Decimal
  /// 100万トークンあたりの出力の単価
  public var outputPricePerMillionTokens: Decimal
  /// 単価と費用の上限の通貨コード
  public var currency: String
  /// 推定費用の上限。送る前の最大見込み費用の合計がこれを超えたら送らない
  public var maxCost: Decimal
  /// 送信件数の上限。送る件数がこれを超えたら送らない
  public var maxRequests: Int
  /// 応答の最大トークン数（`ClaudeProvider.Configuration.maxTokens`）。見込み費用の出力側にも使う
  public var maxOutputTokens: Int
  public var mode: RefinementMode
  public var style: RefinementStyle
  /// 追加の辞書語（組み込みの評価セットの辞書語には足す）
  public var dictionaryTerms: [String]
  public var text: TextSource
  public var apiKeySource: APIKeySource
  /// クラウド整形の応答待ちの上限時間（秒、`RefinementRouter.timeout`）
  public var timeoutSeconds: Int
  /// `--yes`。`false` なら dry-run
  public var confirmed: Bool

  public init(
    source: Source,
    output: String,
    model: String,
    inputPricePerMillionTokens: Decimal,
    outputPricePerMillionTokens: Decimal,
    currency: String = "USD",
    maxCost: Decimal,
    maxRequests: Int,
    maxOutputTokens: Int = EvalOptions.defaultMaxOutputTokens,
    mode: RefinementMode = .natural,
    style: RefinementStyle = .standard,
    dictionaryTerms: [String] = [],
    text: TextSource = .reference,
    apiKeySource: APIKeySource = .environment(EvalOptions.defaultAPIKeyEnvironmentVariable),
    timeoutSeconds: Int = EvalOptions.defaultTimeoutSeconds,
    confirmed: Bool = false
  ) {
    self.source = source
    self.output = output
    self.model = model
    self.inputPricePerMillionTokens = inputPricePerMillionTokens
    self.outputPricePerMillionTokens = outputPricePerMillionTokens
    self.currency = currency
    self.maxCost = maxCost
    self.maxRequests = maxRequests
    self.maxOutputTokens = maxOutputTokens
    self.mode = mode
    self.style = style
    self.dictionaryTerms = dictionaryTerms
    self.text = text
    self.apiKeySource = apiKeySource
    self.timeoutSeconds = timeoutSeconds
    self.confirmed = confirmed
  }

  /// 本番の `ClaudeProvider.Configuration` の既定と同じ値
  public static let defaultMaxOutputTokens = 4096
  /// 本番の `RefinementRouter.defaultTimeout` と同じ値
  public static let defaultTimeoutSeconds = 10
}

/// 引数の解釈の結果
public enum ParsedCommand: Hashable, Sendable {
  case help
  case run(EvalOptions)
}

/// 引数の誤り。値はそのまま出さず、オプション名だけを持つ
public enum EvalOptionsError: Error, Hashable, Sendable {
  case unknownOption(String)
  /// オプションでない引数（値は持たない。API キーなどを誤って渡したときに出さないため）
  case unexpectedArgument
  case missingValue(String)
  case invalidValue(String)
  case missingRequired(String)
  case duplicate(String)
  case conflicting(String, String)

  public var message: String {
    switch self {
    case .unknownOption(let option): "不明な引数です: \(option)"
    case .unexpectedArgument: "オプションでない引数は受け付けません"
    case .missingValue(let option): "\(option) に値がありません"
    case .invalidValue(let option): "\(option) の値が正しくありません"
    case .missingRequired(let option): "\(option) は必須です"
    case .duplicate(let option): "\(option) が2回以上指定されています"
    case .conflicting(let first, let second): "\(first) と \(second) は同時に指定できません"
    }
  }
}

extension EvalOptions {
  public static let usage = """
    使い方: cloud-refinement-eval (--set <名前> | --input <評価セット.json>) --output <結果.json>
              --model <モデル名> --input-price <単価> --output-price <単価> --max-cost <上限> --max-requests <件数>
              [オプション] [--yes]

    評価セットの発話を、アプリと同じ経路（RefinementRouter・ClaudeProvider の指示文・検証・仕上げ）で Claude で整形し、
    utter-eval が読む結果の JSON（refinedOutput）を書き出す。--yes がなければ送らずに、送る件数と見込み費用だけを表示する（dry-run）。

    評価セット（どちらか1つ）:
      --set local-basic-filler     Local Basic のフィラー除去の評価セット（辞書語も評価セットのものを使う）
      --input <パス>               EvaluationSample の配列の JSON（refinedOutput・meaningChanges は書き直す）

    必須:
      --output <パス>              結果の JSON。発話本文を含むため、リポジトリ（git の作業ツリー）の外で、まだないファイル
      --model <モデル名>           整形用モデル名（例: アプリの既定の整形用モデル）
      --input-price <単価>         100万トークンあたりの入力の単価（--currency の通貨。0 より大きい）
      --output-price <単価>        100万トークンあたりの出力の単価（0 より大きい）
      --max-cost <上限>            推定費用の上限。最大見込み費用の合計がこれを超えたら送らない
      --max-requests <件数>        送信件数の上限。送る件数がこれを超えたら送らない

    オプション:
      --currency <通貨>            単価と上限の通貨コード（英字3文字。既定: USD）
      --max-output-tokens <数>     応答の最大トークン数（既定: 4096。アプリと同じ）。見込み費用の出力側にも使う
      --mode natural|structured    整形モード（既定: natural）
      --style <文体>               standard|concise|polite|technical|command|document（既定: standard）
      --dictionary-term <語>       辞書語（複数回指定できる）
      --text reference|stt-output  整形に送る本文（既定: reference。stt-output は sttOutput がない発話を送らない）
      --timeout <秒>               応答待ちの上限時間（既定: 10。アプリと同じ）
      --api-key-env <変数名>       API キーを読む環境変数の名前（既定: ANTHROPIC_API_KEY。キーの値は渡さない）
      --keychain-service <名前>    API キーをログインキーチェーンの汎用パスワードから読む（環境変数は読まない。英数字と . _ - の64文字まで）
      --keychain-account <名前>    キーチェーンのアカウント名（既定: claude-api-key。英数字と . _ - の64文字まで）
      --yes                        実際に送る。なければ dry-run
      --help                       この説明を表示する
    """

  /// 引数を解釈する。`arguments` は `CommandLine.arguments` と同じ形（先頭はコマンド名）
  public static func parse(_ arguments: [String]) throws(EvalOptionsError) -> ParsedCommand {
    var values: [String: String] = [:]
    var dictionaryTerms: [String] = []
    var confirmed = false
    var index = arguments.index(after: arguments.startIndex)
    let valued: Set<String> = [
      "--set", "--input", "--output", "--model", "--input-price", "--output-price", "--max-cost",
      "--max-requests", "--currency", "--max-output-tokens", "--mode", "--style", "--text",
      "--timeout", "--api-key-env", "--keychain-service", "--keychain-account",
    ]
    while index < arguments.endIndex {
      let argument = arguments[index]
      index = arguments.index(after: index)
      switch argument {
      case "--help", "-h":
        return .help
      case "--yes":
        guard !confirmed else { throw .duplicate(argument) }
        confirmed = true
      case "--dictionary-term":
        guard index < arguments.endIndex else { throw .missingValue(argument) }
        let term = arguments[index]
        index = arguments.index(after: index)
        guard !term.isEmpty else { throw .invalidValue(argument) }
        dictionaryTerms.append(term)
      case let option where valued.contains(option):
        guard index < arguments.endIndex else { throw .missingValue(option) }
        guard values[option] == nil else { throw .duplicate(option) }
        values[option] = arguments[index]
        index = arguments.index(after: index)
      case let option where option.hasPrefix("--") && option.allSatisfy(Self.isOptionCharacter):
        throw .unknownOption(option)
      default:
        throw .unexpectedArgument
      }
    }
    return .run(try options(from: values, dictionaryTerms: dictionaryTerms, confirmed: confirmed))
  }

  private static func options(
    from values: [String: String], dictionaryTerms: [String], confirmed: Bool
  ) throws(EvalOptionsError) -> EvalOptions {
    func required(_ option: String) throws(EvalOptionsError) -> String {
      guard let value = values[option] else { throw .missingRequired(option) }
      guard !value.isEmpty else { throw .invalidValue(option) }
      return value
    }

    let source: Source
    switch (values["--set"], values["--input"]) {
    case (.some, .some):
      throw .conflicting("--set", "--input")
    case (let name?, nil):
      guard let set = BuiltInSet(rawValue: name) else { throw .invalidValue("--set") }
      source = .builtIn(set)
    case (nil, let path?):
      guard !path.isEmpty else { throw .invalidValue("--input") }
      source = .file(path)
    case (nil, nil):
      throw .missingRequired("--set または --input")
    }

    let apiKeySource: APIKeySource
    switch (values["--api-key-env"], values["--keychain-service"]) {
    case (.some, .some):
      throw .conflicting("--api-key-env", "--keychain-service")
    case (nil, let service?):
      guard isKeychainName(service) else { throw .invalidValue("--keychain-service") }
      let account = values["--keychain-account"] ?? defaultKeychainAccount
      guard isKeychainName(account) else { throw .invalidValue("--keychain-account") }
      apiKeySource = .keychain(service: service, account: account)
    case (let name, nil):
      guard values["--keychain-account"] == nil else {
        throw .conflicting("--keychain-account", "--api-key-env")
      }
      let variable = name ?? defaultAPIKeyEnvironmentVariable
      guard isEnvironmentVariableName(variable) else { throw .invalidValue("--api-key-env") }
      apiKeySource = .environment(variable)
    }

    let mode: RefinementMode
    switch values["--mode"] ?? "natural" {
    case "natural": mode = .natural
    case "structured": mode = .structured
    // Raw は整形しないため送らない。評価に使えないので受け付けない
    default: throw .invalidValue("--mode")
    }
    guard
      let style = RefinementStyle.allCases.first(where: {
        "\($0)" == values["--style"] ?? "standard"
      })
    else {
      throw .invalidValue("--style")
    }
    guard let text = TextSource(rawValue: values["--text"] ?? TextSource.reference.rawValue) else {
      throw .invalidValue("--text")
    }

    return EvalOptions(
      source: source,
      output: try required("--output"),
      model: try required("--model"),
      // 単価 0 では見込み費用が 0 になり、費用の上限が効かないため、正の値だけを受け付ける
      inputPricePerMillionTokens: try positiveDecimal(
        required("--input-price"), option: "--input-price"),
      outputPricePerMillionTokens: try positiveDecimal(
        required("--output-price"), option: "--output-price"),
      currency: try currencyCode(values["--currency"] ?? "USD"),
      maxCost: try positiveDecimal(required("--max-cost"), option: "--max-cost"),
      maxRequests: try positiveInteger(required("--max-requests"), option: "--max-requests"),
      maxOutputTokens: try positiveInteger(
        values["--max-output-tokens"] ?? String(defaultMaxOutputTokens),
        option: "--max-output-tokens"),
      mode: mode,
      style: style,
      dictionaryTerms: dictionaryTerms,
      text: text,
      apiKeySource: apiKeySource,
      timeoutSeconds: try positiveInteger(
        values["--timeout"] ?? String(defaultTimeoutSeconds), option: "--timeout"),
      confirmed: confirmed)
  }

  /// オプション名に使う文字（英小文字・数字・ハイフン）。それ以外を含む引数は名前として出さない
  private static func isOptionCharacter(_ character: Character) -> Bool {
    character == "-" || ("a"..."z").contains(character) || character.isASCII && character.isNumber
  }

  /// API キーの読み出し元の名前は表示するため、キーそのものを誤って渡したときに出さないよう、形を限る。
  ///
  /// 環境変数名はシェルの変数名の形（英字か `_` で始まり、英数字と `_`）。API キー（`-` を含む）は当てはまらない
  static func isEnvironmentVariableName(_ value: String) -> Bool {
    value.count <= 64 && value.wholeMatch(of: /[A-Za-z_][A-Za-z0-9_]*/) != nil
  }

  /// キーチェーンのサービス名・アカウント名は英数字と `.` `_` `-` の64文字まで（API キーより短い）
  static func isKeychainName(_ value: String) -> Bool {
    value.count <= 64 && value.wholeMatch(of: /[A-Za-z0-9._-]+/) != nil
  }

  /// 通貨コードは英字3文字（表示するため、ほかの値を受け付けない）
  private static func currencyCode(_ value: String) throws(EvalOptionsError) -> String {
    guard value.wholeMatch(of: /[A-Za-z]{3}/) != nil else { throw .invalidValue("--currency") }
    return value
  }

  /// 0 以上の10進数（`12`・`0.8` の形だけを受け付ける。指数や桁区切りは受け付けない）
  static func decimal(_ value: String, option: String) throws(EvalOptionsError) -> Decimal {
    guard value.wholeMatch(of: /[0-9]+(\.[0-9]+)?/) != nil,
      let decimal = Decimal(string: value, locale: Locale(identifier: "en_US_POSIX"))
    else {
      throw .invalidValue(option)
    }
    return decimal
  }

  private static func positiveDecimal(_ value: String, option: String) throws(EvalOptionsError)
    -> Decimal
  {
    let decimal = try decimal(value, option: option)
    guard decimal > 0 else { throw .invalidValue(option) }
    return decimal
  }

  private static func positiveInteger(_ value: String, option: String) throws(EvalOptionsError)
    -> Int
  {
    guard value.wholeMatch(of: /[0-9]+/) != nil, let integer = Int(value), integer > 0 else {
      throw .invalidValue(option)
    }
    return integer
  }
}
