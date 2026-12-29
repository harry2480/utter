/// 音声認識が日本語と数字の間に入れる空白（会議は 5月 4日から）を詰める（TXT-02）。
///
/// 英単語と数字の間（iPhone 15）、数字どうしの間、改行は変えない。
public enum NumberSpacing {
  public static func removingSpaces(from text: String) -> String {
    text
      .replacing(/([\p{Script=Han}ぁ-ゖゝゞァ-ヺヽヾー々、。])[ 　]+(?=[0-9０-９])/) { $0.output.1 }
      .replacing(/([0-9０-９])[ 　]+(?=[\p{Script=Han}ぁ-ゖゝゞァ-ヺヽヾー々、。])/) { $0.output.1 }
  }
}
