import UtterText

/// ルールベースのローカル整形（Local Basic, AI-03）。
///
/// オフラインで使え、失敗しないため、クラウド整形の退避先にも使う（4.1節）。
/// チャット（`concise`）とターミナル（`command`）では文末の「。」を補わない。
/// ターミナルではコマンドを変えないよう、日本語のフィラーと前後の空白の除去だけを行う（CTX-01）。
public struct LocalBasicRefiner: LocalRefiner {
  public init() {}

  public func refine(_ request: RefinementRequest) -> String {
    let formatter = BasicFormatter(
      // 記号の名前から変えた語（TXT-05）も、空白・句読点の規則で壊さないよう保護する
      dictionaryTerms: request.termsToPreserve,
      options: BasicFormatter.Options(
        addsSentenceEnd: request.style != .concise && request.style != .command,
        preservesCommands: request.style == .command))
    switch request.mode {
    case .raw:
      return request.text
    case .natural:
      return formatter.natural(request.text)
    case .structured:
      return formatter.structured(request.text)
    }
  }
}
