import Foundation
import UtterAI
import UtterEvaluation

/// `cloud-refinement-eval` の処理。標準出力・標準エラー・ファイル・送信部は呼び出し側から渡す（テストで差し替える）。
///
/// 順序: 引数 → 評価セット → 出力先の検査 → 計画（件数・見込み費用）の表示 → 上限の判定 →
/// `--yes` がなければここで終わる（dry-run。API キーを読まず、送信部も作らない）→ API キー → 送信 → 書き出し。
/// 標準出力・標準エラーには件数・識別子・区分・費用だけを出し、発話本文・整形結果・API キーは出さない。
public struct CloudRefinementEvalCommand: Sendable {
  /// 送信部を作る。本番は `ClaudeProvider(apiKey:configuration:)`（URLSession で Claude API へ送る）
  public typealias MakeProvider =
    @Sendable (ClaudeProvider.Configuration, APIKey) -> any AIProvider

  public var arguments: [String]
  public var environment: [String: String]
  public var currentDirectory: String
  public var standardOutput: @Sendable (String) -> Void
  public var standardError: @Sendable (String) -> Void
  public var readFile: @Sendable (URL) throws -> Data
  public var keychain: APIKeyLoader.KeychainLookup
  public var makeProvider: MakeProvider
  public var now: @Sendable () -> Date
  /// 中に書いてはいけないディレクトリ（`.git` の検査とは別に）
  public var repositoryRoots: [URL]

  public init(
    arguments: [String],
    environment: [String: String],
    currentDirectory: String,
    standardOutput: @escaping @Sendable (String) -> Void,
    standardError: @escaping @Sendable (String) -> Void,
    readFile: @escaping @Sendable (URL) throws -> Data = { try Data(contentsOf: $0) },
    keychain: @escaping APIKeyLoader.KeychainLookup = APIKeyLoader.loginKeychainPassword,
    makeProvider: @escaping MakeProvider = { configuration, key in
      ClaudeProvider(apiKey: key.value, configuration: configuration)
    },
    now: @escaping @Sendable () -> Date = { Date() },
    repositoryRoots: [URL] = [OutputLocation.buildRepositoryRoot]
  ) {
    self.arguments = arguments
    self.environment = environment
    self.currentDirectory = currentDirectory
    self.standardOutput = standardOutput
    self.standardError = standardError
    self.readFile = readFile
    self.keychain = keychain
    self.makeProvider = makeProvider
    self.now = now
    self.repositoryRoots = repositoryRoots
  }

  /// 終了コード（sysexits.h に合わせる）
  public enum ExitCode {
    public static let success: Int32 = 0
    /// 上限を超える・API キーがない・送信部を作れないなど、送らずに止めた
    public static let refused: Int32 = 1
    public static let usage: Int32 = 64
    public static let dataError: Int32 = 65
    public static let noInput: Int32 = 66
    public static let cannotCreate: Int32 = 73
  }

  public func run() async -> Int32 {
    let options: EvalOptions
    do throws(EvalOptionsError) {
      switch try EvalOptions.parse(arguments) {
      case .help:
        standardOutput(EvalOptions.usage + "\n")
        return ExitCode.success
      case .run(let parsed):
        options = parsed
      }
    } catch {
      return fail(error.message + "\n\n" + EvalOptions.usage, ExitCode.usage)
    }

    // 評価セット
    var samples: [EvaluationSample]
    var dictionaryTerms: [String]
    let setName: String
    switch options.source {
    case .builtIn(let set):
      (samples, dictionaryTerms) = EvalPlan.builtIn(set)
      setName = set.rawValue
    case .file(let path):
      let data: Data
      do {
        data = try readFile(
          URL(
            fileURLWithPath: path,
            relativeTo: URL(fileURLWithPath: currentDirectory, isDirectory: true)))
      } catch {
        return fail("評価セットを読めません（\(type(of: error))）", ExitCode.noInput)
      }
      do throws(EvalPlanError) {
        samples = try EvalPlan.samples(fromJSON: data)
      } catch {
        return fail(error.message, ExitCode.dataError)
      }
      dictionaryTerms = []
      setName = "--input の JSON"
    }
    dictionaryTerms += options.dictionaryTerms

    // 出力先（送る前に確かめ、送った後に書けないことがないようにする）
    let destination: URL
    do throws(OutputLocationError) {
      destination = try OutputLocation.validate(
        options.output, currentDirectory: currentDirectory, repositoryRoots: repositoryRoots)
    } catch {
      return fail(error.message, ExitCode.cannotCreate)
    }

    // 計画と上限
    let plan: EvalPlan
    let maximumCost: Decimal
    let violation: EvalPlan.LimitViolation?
    do throws(EvalPlanError) {
      plan = try EvalPlan(samples: samples, dictionaryTerms: dictionaryTerms, options: options)
      maximumCost = try plan.maximumExpectedCost
      violation = try plan.limitViolation()
    } catch {
      return fail(error.message, ExitCode.dataError)
    }
    standardOutput(
      planLines(
        options: options, plan: plan, setName: setName, dictionaryTermCount: dictionaryTerms.count,
        maximumCost: maximumCost, destination: destination
      ).joined(separator: "\n") + "\n")
    switch violation {
    case .tooManyRequests?:
      return fail(
        "送る件数（\(plan.requestCount) 件）が --max-requests（\(options.maxRequests) 件）を超えるため送りません",
        ExitCode.refused)
    case .costLimitExceeded?:
      return fail(
        "最大見込み費用（\(maximumCost) \(options.currency)）が --max-cost（\(options.maxCost) \(options.currency)）を超えるため送りません。"
          + "--max-output-tokens を小さくするか、上限を見直してください",
        ExitCode.refused)
    case nil:
      break
    }
    guard options.confirmed else {
      standardOutput("dry-run のため送りません（API キーも読みません）。送るには --yes を付けて実行してください。\n")
      return ExitCode.success
    }
    guard plan.requestCount > 0 else {
      return fail("送る発話がありません", ExitCode.refused)
    }

    // ここから送信する
    let key: APIKey
    do throws(APIKeyLoadError) {
      key = try APIKeyLoader.load(
        from: options.apiKeySource, environment: environment, keychain: keychain)
    } catch {
      return fail(error.message(for: options.apiKeySource), ExitCode.refused)
    }
    let runner: EvalRunner
    do {
      let configuration = try ClaudeProvider.Configuration(
        model: options.model, maxTokens: options.maxOutputTokens)
      runner = try EvalRunner(
        provider: makeProvider(configuration, key),
        budgetGuard: BudgetGuard(
          budget: try MonthlyBudget(
            limitAmount: options.maxCost, currency: plan.priceTable.currency),
          estimator: CostEstimator(priceTable: plan.priceTable),
          ledger: MonthlyUsageLedger(currency: plan.priceTable.currency)),
        model: options.model, month: try month(of: now()),
        timeout: .seconds(options.timeoutSeconds))
    } catch {
      return fail("送信の準備ができません（\(error)）", ExitCode.refused)
    }

    let total = plan.items.count
    let output = standardOutput
    let records = await runner.run(plan) { index, record in
      let reason = record.status.reason.map { " (\($0))" } ?? ""
      output("\(index)/\(total) \(record.sample.id): \(record.status.name)\(reason)\n")
    }

    let summary = EvalSummary(records)
    let data: Data
    do {
      data = try ResultWriter.encode(records)
    } catch {
      return fail("結果を JSON にできません（\(type(of: error))）", ExitCode.cannotCreate)
    }
    let written: URL
    do throws(OutputLocationError) {
      // 送っている間に出力先が変わっていないかを確かめ直してから書く
      switch try OutputLocation.writeResult(
        data, path: options.output, currentDirectory: currentDirectory,
        repositoryRoots: repositoryRoots)
      {
      case .written(let url):
        written = url
      case .savedElsewhere(let url, let reason):
        standardOutput(summary.lines(currency: options.currency).joined(separator: "\n") + "\n")
        return fail(
          reason.message + "\n結果を失わないよう、別の名前で書きました（発話本文を含むため、確かめたら移すか消してください）: \(url.path)",
          ExitCode.cannotCreate)
      }
    } catch {
      standardOutput(summary.lines(currency: options.currency).joined(separator: "\n") + "\n")
      return fail(error.message + "\n結果を書き出せませんでした", ExitCode.cannotCreate)
    }
    standardOutput(
      (summary.lines(currency: options.currency) + [
        "書き出し: \(written.path)",
        "refinedOutput は検証を通った発話だけに書きました。検証で弾かれた・送れなかった発話は除去成功率の分母に入らないため、上の件数も記録してください。",
        "集計: swift run --package-path Packages/UtterEvaluation utter-eval \(Self.shellQuoted(written.path))",
      ]).joined(separator: "\n") + "\n")
    return ExitCode.success
  }

  /// 貼り付けて実行できるよう、シェルの1つの引数として単一引用符で囲む（中の単一引用符は `'\\''` にする）
  static func shellQuoted(_ value: String) -> String {
    "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
  }

  private func planLines(
    options: EvalOptions, plan: EvalPlan, setName: String, dictionaryTermCount: Int,
    maximumCost: Decimal, destination: URL
  ) -> [String] {
    let skipped = plan.items.count - plan.requestCount
    let keySource =
      switch options.apiKeySource {
      case .environment(let name): "環境変数 \(name)"
      case .keychain(let service, let account): "ログインキーチェーン（サービス \(service)、アカウント \(account)）"
      }
    return [
      "評価セット: \(setName)（\(plan.items.count) 件）",
      "送る件数: \(plan.requestCount) 件（送らない \(skipped) 件）／上限 \(options.maxRequests) 件",
      "送信先: Claude（モデル \(options.model)、整形モード \(options.mode)、文体 \(options.style)、辞書語 \(dictionaryTermCount) 語）",
      "単価: 入力 \(options.inputPricePerMillionTokens) / 出力 \(options.outputPricePerMillionTokens) \(options.currency)（100万トークンあたり）",
      "最大見込み費用（応答が最大 \(options.maxOutputTokens) トークンまで返った場合）: \(maximumCost) \(options.currency)／上限 \(options.maxCost) \(options.currency)",
      "API キー: \(keySource)",
      "書き出し先: \(destination.path)",
    ]
  }

  private func month(of date: Date) throws(PricingError) -> YearMonth {
    let components = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: date)
    return try YearMonth(year: components.year ?? 1970, month: components.month ?? 1)
  }

  private func fail(_ message: String, _ code: Int32) -> Int32 {
    standardError(message + "\n")
    return code
  }
}
