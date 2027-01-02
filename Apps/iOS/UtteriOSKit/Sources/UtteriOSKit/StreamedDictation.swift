import UtterAI
import UtterCore

/// 話しながら入れる録音（iOS-13）で、入力欄に入れてよい文字の全体を組み立てる。
///
/// 認識が確定した部分ごとに、端末内のルールベースの処理（フィラーの除去・辞書の置換・記号の名前の変換）をかけて
/// 後ろに足す。前に足した部分は変えない（キーボードが確定して入れた文字を後から変えないため）。まだ変わりうる部分は足さずに、処理した文字だけを返す。クラウドには送らない。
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
    // 部分の境目が会社名などの途中に来ると（「東京」「エレクトロン」）判定を誤り、後から直せないため、製品名は変えない（TXT-06）
    var preparer = preparer
    preparer.convertsProductNames = false
    self.preparer = preparer
    self.refiner = refiner
    self.mode = mode
  }

  /// 確定した部分を足す
  mutating func append(confirmed chunk: String) {
    confirmed += chunk
    text += processed(chunk)
  }

  /// まだ変わりうる部分を、確定したときと同じように処理したもの。後ろに足さない
  func provisional(_ chunk: String) -> String {
    processed(chunk)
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

  /// 処理は、渡した文の前後の空白と、文の初めの句読点・終わりの読点を除く。部分の境目は文の境目とは限らないため、
  /// 境目の空白と句読点は処理に渡さずに残す（「明日は、」と「休みます」の間の読点など）
  private func processed(_ chunk: String) -> String {
    guard mode != .raw else { return chunk }
    var leading = String(chunk.prefix(while: Self.isBoundary))
    let body = chunk.dropFirst(leading.count)
    // 文の終わりの「。」は処理しても残るため、処理に渡す
    let trailing = String(body.reversed().prefix { Self.isBoundary($0) && $0 != "。" }.reversed())
    // 句読点を文の初めに置かず、続けて重ねない
    if text.isEmpty {
      leading = ""
    } else if let last = text.last(where: { !$0.isWhitespace }), "、，,。！？!?".contains(last) {
      leading.removeAll { !$0.isWhitespace }
    }
    guard !body.isEmpty else { return leading }
    let refined = refiner.refine(
      preparer.prepare(
        transcript: String(body.dropLast(trailing.count)), mode: .natural, style: .concise))
    return refined.isEmpty ? "" : leading + refined + trailing
  }

  private static func isBoundary(_ character: Character) -> Bool {
    character.isWhitespace || "、，,。".contains(character)
  }
}
