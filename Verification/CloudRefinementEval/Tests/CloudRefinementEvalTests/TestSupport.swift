import Foundation
import Synchronization
import UtterAI
import UtterEvaluation

/// 標準出力・標準エラーの書き込みを集める
final class OutputCollector: Sendable {
  private let text = Mutex("")

  var value: String { text.withLock { $0 } }

  func append(_ string: String) {
    text.withLock { $0 += string }
  }
}

/// 呼ばれた回数を数える
final class CallCounter: Sendable {
  private let count = Mutex(0)

  var value: Int { count.withLock { $0 } }

  func increment() {
    count.withLock { $0 += 1 }
  }
}

/// 後から決まるパスを、先に作るクロージャから読むための入れ物
final class PathBox: Sendable {
  private let path = Mutex<URL?>(nil)

  var url: URL? { path.withLock { $0 } }

  func set(_ url: URL) {
    path.withLock { $0 = url }
  }
}

/// Claude API の代わりに応答する送信部。ネットワークに出ず、受け取ったリクエストを記録する
final class StubMessagesTransport: HTTPTransport {
  private let requests = Mutex<[URLRequest]>([])
  private let respond: @Sendable (_ userContent: String) -> (status: Int, body: String)

  /// - Parameter respond: 送られた user メッセージ（発話を含む）から、状態コードと応答本文を返す
  init(respond: @escaping @Sendable (_ userContent: String) -> (status: Int, body: String)) {
    self.respond = respond
  }

  var receivedRequests: [URLRequest] { requests.withLock { $0 } }

  func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
    requests.withLock { $0.append(request) }
    let body = try JSONDecoder().decode(SentBody.self, from: request.httpBody ?? Data())
    let (status, responseBody) = respond(body.messages.first?.content ?? "")
    let response = HTTPURLResponse(
      url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
    return (Data(responseBody.utf8), response)
  }

  /// 整形結果を返す Messages API の応答本文
  static func message(_ text: String, inputTokens: Int = 120, outputTokens: Int = 20) -> String {
    let encoded = String(
      data: try! JSONEncoder().encode(text), encoding: .utf8)!
    return """
      {"content":[{"type":"text","text":\(encoded)}],"stop_reason":"end_turn",\
      "usage":{"input_tokens":\(inputTokens),"output_tokens":\(outputTokens)}}
      """
  }

  private struct SentBody: Decodable {
    struct Message: Decodable {
      let content: String
    }
    let messages: [Message]
  }
}

/// テスト用の一時ディレクトリ（リポジトリの外）
func makeTemporaryDirectory() throws -> URL {
  let url = FileManager.default.temporaryDirectory
    .appending(
      path: "cloud-refinement-eval-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
  try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
  return url.resolvingSymlinksInPath()
}

/// 架空の発話の評価セット
let sampleSet: [EvaluationSample] = [
  EvaluationSample(
    id: "S1", category: .japanese, reference: "えーと明日の会議は延期です", fillers: ["えーと"]),
  EvaluationSample(
    id: "S2", category: .japanese, reference: "あの人に資料を送ります", terms: ["あの人"]),
  EvaluationSample(
    id: "S3", category: .japanese, reference: "うーん、来週の予定は未定です", fillers: ["うーん"]),
]
