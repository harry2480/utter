/// 端末の外へ送信する内容と送信先の組み合わせ（7章, 2.2節）。
///
/// それぞれ別の同意を必要とする。値には送信する本文を持たない。
public enum CloudTransmission: Hashable, Sendable, CaseIterable, Codable {
  /// AI 整形のため、STT テキストをクラウド AI へ送信する
  case textRefinement(CloudAIProviderKind)
  /// クラウド STT へ音声を送信する
  case speechRecognition
  /// Edit のため、選択テキストをクラウド AI へ送信する（v1.1）
  case editSelection(CloudAIProviderKind)
  /// Compose（iOS-11）のため、話した指示の STT テキストをクラウド AI へ送信し、文章を作ってもらう。整形とは別の同意
  case compose(CloudAIProviderKind)
  /// 翻訳（TRN-*, #439）のため、選択テキストをクラウド AI へ送信する。整形・Edit・質問とは別の同意
  case translation(CloudAIProviderKind)
  /// 気軽に聞く（ASK-*, #444）のため、打った質問と、添えた選択テキスト・クリップボードをクラウド AI へ送信する。
  /// 整形・Edit・翻訳とは別の同意
  case ask(CloudAIProviderKind)

  public static var allCases: [CloudTransmission] {
    CloudAIProviderKind.allCases.map(Self.textRefinement)
      + [.speechRecognition]
      + CloudAIProviderKind.allCases.map(Self.editSelection)
      + CloudAIProviderKind.allCases.map(Self.compose)
      + CloudAIProviderKind.allCases.map(Self.translation)
      + CloudAIProviderKind.allCases.map(Self.ask)
  }
}
