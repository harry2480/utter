import UtterAI
import UtterCore

/// 話しながら入れる録音（iOS-13）で、入力欄に入れてよい文字の全体を組み立てる。
///
/// 認識が確定した部分ごとに、端末内のルールベースの処理（フィラーの除去・辞書の置換・記号の名前の変換）をかけて
/// 後ろに足す。前に足した部分は変えない（キーボードが入れた文字を後から変えないため）。クラウドには送らない。
/// 言葉の途中の間で確定することがあるため、文の終わりの「。」は補わない。Raw では何も変えない
struct StreamedDictation {
  let preparer: RefinementRequestPreparer
  let refiner: any LocalRefiner
  let mode: RefinementMode
  /// 入れてよい文字の全体
  private(set) var text = ""
  /// 受け取った確定部分（処理する前）をつないだもの
  private var confirmed = ""

  init(preparer: RefinementRequestPreparer, refiner: any LocalRefiner, mode: RefinementMode) {
    self.preparer = preparer
    self.refiner = refiner
    self.mode = mode
  }

  /// 確定した部分を足す
  mutating func append(confirmed chunk: String) {
    confirmed += chunk
    text += processed(chunk)
  }

  /// 認識の完了で、まだ確定として受け取っていない末尾を足す。
  /// - Parameters:
  ///   - completed: 完了時の全体。確定した部分で始まるとは限らない（`RecognitionEvent.Kind.completed`）
  ///   - provisional: 最後の暫定の部分。完了時の全体が確定した部分で始まらないとき、入れた文字を変えずに末尾へ足す
  mutating func finish(completed: String, provisional: String) {
    let scalars = completed.unicodeScalars
    if scalars.starts(with: confirmed.unicodeScalars) {
      let rest = scalars.dropFirst(confirmed.unicodeScalars.count)
      append(confirmed: String(String.UnicodeScalarView(rest)))
    } else {
      append(confirmed: provisional)
    }
  }

  /// 処理は前後の空白を除くため、英語の語の間が詰まらないよう、部分の前後の空白を戻す
  private func processed(_ chunk: String) -> String {
    guard mode != .raw else { return chunk }
    let refined = refiner.refine(
      preparer.prepare(transcript: chunk, mode: .natural, style: .concise))
    guard !refined.isEmpty else { return "" }
    let leading = text.isEmpty ? "" : String(chunk.prefix(while: \.isWhitespace))
    let trailing = String(chunk.reversed().prefix(while: \.isWhitespace).reversed())
    return leading + refined + trailing
  }
}
