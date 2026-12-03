import Foundation
import Testing
import UtterAI
import UtterEvaluation

@testable import CloudRefinementEval

/// 本番の `ClaudeProvider` を、Claude API の代わりに応答する送信部で動かす（ネットワークに出ない）
@Suite("コマンド全体（ClaudeProvider と Stub の送信部）")
struct CloudRefinementEvalCommandTests {
  private static let apiKey = "sk-test-not-a-real-key-123"

  private struct Harness {
    let directory: URL
    let stdout = OutputCollector()
    let stderr = OutputCollector()
    let transport: StubMessagesTransport
    let providerMade = CallCounter()
    let keychainRead = CallCounter()

    init(respond: @escaping @Sendable (String) -> (status: Int, body: String)) throws {
      directory = try makeTemporaryDirectory()
      transport = StubMessagesTransport(respond: respond)
      try JSONEncoder().encode(sampleSet).write(to: directory.appending(path: "set.json"))
    }

    var output: URL { directory.appending(path: "result.json") }

    func command(
      _ extra: [String], environment: [String: String] = ["ANTHROPIC_API_KEY": apiKey],
      maxCost: String = "1", maxRequests: String = "10"
    ) -> CloudRefinementEvalCommand {
      let transport = transport
      let providerMade = providerMade
      let keychainRead = keychainRead
      let stdout = stdout
      let stderr = stderr
      return CloudRefinementEvalCommand(
        arguments: [
          "cloud-refinement-eval", "--input", "set.json", "--output", "result.json",
          "--model", "model-x", "--input-price", "1", "--output-price", "5",
          "--max-cost", maxCost, "--max-requests", maxRequests, "--max-output-tokens", "256",
        ] + extra,
        environment: environment,
        currentDirectory: directory.path,
        standardOutput: { stdout.append($0) },
        standardError: { stderr.append($0) },
        keychain: { _, _ in
          keychainRead.increment()
          return nil
        },
        makeProvider: { configuration, key in
          providerMade.increment()
          return ClaudeProvider(
            apiKey: key.value, configuration: configuration, transport: transport)
        },
        repositoryRoots: [])
    }

    /// 出力に発話本文・整形結果・API キーが出ていないこと
    func expectNoSensitiveOutput() {
      for text in [stdout.value, stderr.value] {
        #expect(!text.contains(apiKey))
        for sample in sampleSet {
          #expect(!text.contains(sample.reference))
        }
        #expect(!text.contains("延期"))
      }
    }
  }

  /// 発話からフィラーを除いた整形結果を返す
  private static func refine(_ userContent: String) -> (status: Int, body: String) {
    for sample in sampleSet where userContent.contains(sample.reference) {
      var text = sample.reference
      for filler in sample.fillers ?? [] {
        text = text.replacingOccurrences(of: filler + "、", with: "")
          .replacingOccurrences(of: filler, with: "")
      }
      return (200, StubMessagesTransport.message(text + "。"))
    }
    return (200, StubMessagesTransport.message(""))
  }

  @Test("dry-run は件数と見込み費用を出すだけで、API キーを読まず、送信部を作らず、ファイルも作らない")
  func dryRun() async throws {
    let harness = try Harness(respond: Self.refine)

    let code = await harness.command(["--keychain-service", "svc"]).run()

    #expect(code == 0)
    #expect(harness.providerMade.value == 0)
    #expect(harness.keychainRead.value == 0)
    #expect(harness.transport.receivedRequests.isEmpty)
    #expect(!FileManager.default.fileExists(atPath: harness.output.path))
    #expect(harness.stdout.value.contains("送る件数: 3 件"))
    #expect(harness.stdout.value.contains("dry-run"))
    harness.expectNoSensitiveOutput()
  }

  @Test("--yes で送り、utter-eval が読める結果の JSON を所有者だけが読めるファイルに書く")
  func sendsAndWrites() async throws {
    let harness = try Harness(respond: Self.refine)

    let code = await harness.command(["--yes"]).run()

    #expect(code == 0, "\(harness.stderr.value)")
    let requests = harness.transport.receivedRequests
    #expect(requests.count == 3)
    // API キーはヘッダーにだけ載せる
    #expect(requests.allSatisfy { $0.value(forHTTPHeaderField: "x-api-key") == Self.apiKey })
    #expect(requests.allSatisfy { $0.url == ClaudeProvider.defaultEndpoint })

    let data = try Data(contentsOf: harness.output)
    #expect(!String(decoding: data, as: UTF8.self).contains(Self.apiKey))
    let samples = try JSONDecoder().decode([EvaluationSample].self, from: data)
    #expect(samples.map(\.id) == ["S1", "S2", "S3"])
    #expect(samples.map(\.refinedOutput) == ["明日の会議は延期です。", "あの人に資料を送ります。", "来週の予定は未定です。"])
    #expect(samples.map(\.reference) == sampleSet.map(\.reference))
    #expect(samples.map(\.fillers) == sampleSet.map(\.fillers))

    let attributes = try FileManager.default.attributesOfItem(atPath: harness.output.path)
    #expect((attributes[.posixPermissions] as? NSNumber)?.int16Value == 0o600)

    // utter-eval でそのまま集計できる
    let evaluated = EvaluationCommand.run(arguments: ["utter-eval", harness.output.path])
    #expect(evaluated.exitCode == 0, "\(evaluated.standardError)")
    #expect(harness.stdout.value.contains("refined: 3 件"))
    harness.expectNoSensitiveOutput()
  }

  @Test("検証で弾かれた・通信に失敗した発話は、区分と理由を記録し refinedOutput を書かない")
  func recordsFailures() async throws {
    let harness = try Harness { content in
      if content.contains(sampleSet[0].reference) {
        // 検証で弾かれる（発話と関係のない長い応答）
        return (
          200, StubMessagesTransport.message(String(repeating: "まったく別の話題の長い文章です。", count: 10))
        )
      }
      if content.contains(sampleSet[1].reference) {
        return (503, #"{"error":{"type":"overloaded_error"}}"#)
      }
      return Self.refine(content)
    }

    let code = await harness.command(["--yes"]).run()

    #expect(code == 0)
    let object = try JSONSerialization.jsonObject(with: Data(contentsOf: harness.output))
    let rows = try #require(object as? [[String: Any]])
    let refinements = rows.compactMap { $0["cloudRefinement"] as? [String: Any] }
    #expect(
      refinements.map { $0["status"] as? String } == [
        "validationFailed", "providerFailed", "refined",
      ])
    #expect(refinements[1]["reason"] as? String == "networkUnavailable")
    #expect(refinements[0]["reason"] as? String != nil)
    #expect(refinements[0]["inputTokens"] as? Int == 120)
    #expect(refinements[0]["currency"] as? String == "USD")
    #expect(rows.map { $0["refinedOutput"] as? String } == [nil, nil, "来週の予定は未定です。"])
    harness.expectNoSensitiveOutput()
  }

  @Test("--api-key-env に API キーそのものを渡しても、標準出力・エラーに出さない")
  func doesNotEchoKeyPassedAsVariableName() async throws {
    let harness = try Harness(respond: Self.refine)
    let key = "sk-ant-api03-not-a-real-key-ABCDEF"

    for extra in [["--api-key-env", key], ["--api-key-env", key, "--yes"]] {
      let code = await harness.command(extra).run()

      #expect(code == CloudRefinementEvalCommand.ExitCode.usage)
      #expect(!harness.stdout.value.contains(key))
      #expect(!harness.stderr.value.contains(key))
      #expect(harness.stderr.value.contains("--api-key-env の値が正しくありません"))
    }
    #expect(harness.transport.receivedRequests.isEmpty)
  }

  @Test("送っている間に出力先にファイルが作られたら上書きせず、結果を別名に書いてそのパスを示す")
  func savesResultElsewhereWhenDestinationAppears() async throws {
    let destination = PathBox()
    let harness = try Harness { content in
      if let url = destination.url, !FileManager.default.fileExists(atPath: url.path) {
        try? Data("other".utf8).write(to: url)
      }
      return Self.refine(content)
    }
    destination.set(harness.output)

    let code = await harness.command(["--yes"]).run()

    #expect(code == CloudRefinementEvalCommand.ExitCode.cannotCreate)
    #expect(try Data(contentsOf: harness.output) == Data("other".utf8))
    let partials = try FileManager.default.contentsOfDirectory(atPath: harness.directory.path)
      .filter { $0.hasPrefix("result.json.partial-") }
    #expect(partials.count == 1)
    let partial = harness.directory.appending(path: try #require(partials.first))
    let samples = try JSONDecoder().decode([EvaluationSample].self, from: Data(contentsOf: partial))
    #expect(samples.map(\.id) == ["S1", "S2", "S3"])
    #expect(harness.stderr.value.contains(partial.path))
    // 一時ファイルは残さない
    #expect(
      try FileManager.default.contentsOfDirectory(atPath: harness.directory.path)
        .allSatisfy { !$0.contains(".tmp-") })
    harness.expectNoSensitiveOutput()
  }

  @Test("API キーがなければ送らず、ファイルも作らない")
  func missingKey() async throws {
    let harness = try Harness(respond: Self.refine)

    let code = await harness.command(["--yes"], environment: [:]).run()

    #expect(code == CloudRefinementEvalCommand.ExitCode.refused)
    #expect(harness.providerMade.value == 0)
    #expect(harness.transport.receivedRequests.isEmpty)
    #expect(!FileManager.default.fileExists(atPath: harness.output.path))
    #expect(harness.stderr.value.contains("ANTHROPIC_API_KEY"))
  }

  @Test("キーチェーンから読むときは環境変数を読まない")
  func keychainSource() async throws {
    let harness = try Harness(respond: Self.refine)

    let code = await harness.command(["--yes", "--keychain-service", "svc"]).run()

    #expect(code == CloudRefinementEvalCommand.ExitCode.refused)
    #expect(harness.keychainRead.value == 1)
    #expect(harness.transport.receivedRequests.isEmpty)
  }

  @Test("件数・費用の上限を超えるなら --yes でも送らない")
  func limits() async throws {
    for (maxCost, maxRequests) in [("1", "2"), ("0.0001", "10")] {
      let harness = try Harness(respond: Self.refine)

      let code = await harness.command(["--yes"], maxCost: maxCost, maxRequests: maxRequests).run()

      #expect(code == CloudRefinementEvalCommand.ExitCode.refused)
      #expect(harness.providerMade.value == 0)
      #expect(harness.transport.receivedRequests.isEmpty)
      #expect(!FileManager.default.fileExists(atPath: harness.output.path))
    }
  }

  @Test("出力先がリポジトリの中なら、dry-run でも止める")
  func rejectsOutputInsideRepository() async throws {
    let harness = try Harness(respond: Self.refine)
    try FileManager.default.createDirectory(
      at: harness.directory.appending(path: ".git"), withIntermediateDirectories: false)

    let code = await harness.command(["--yes"]).run()

    #expect(code == CloudRefinementEvalCommand.ExitCode.cannotCreate)
    #expect(harness.transport.receivedRequests.isEmpty)
  }

  @Test("集計のコマンドに出すパスは、空白や単一引用符を含んでもシェルの1つの引数になるよう引用する")
  func quotesPathForShell() {
    #expect(
      CloudRefinementEvalCommand.shellQuoted("/out/Cloud Results/r.json")
        == "'/out/Cloud Results/r.json'")
    #expect(CloudRefinementEvalCommand.shellQuoted("/out/it's.json") == "'/out/it'\\''s.json'")
  }
}
