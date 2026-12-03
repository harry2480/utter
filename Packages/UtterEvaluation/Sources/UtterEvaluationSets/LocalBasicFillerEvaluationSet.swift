import UtterEvaluation

/// Local Basic のフィラー除去の評価セット（9章, TXT-02, #290）。音声を使わず、STT の出力を模した文を直接整形する。
///
/// - `fillers`: 整形で除くべきフィラー（`EvaluationSample.fillers` と同じ書き方）
/// - `keeps`: 残すべき語（「あの人」「まあまあ」など、フィラーと同じ文字列を含む普通の語）。
///   `EvaluationSample.terms` として渡し、整形後の用語の誤りを誤除去の件数として数える
///
/// 発話はすべて架空で、実在の個人情報を含めない。規則と結果は docs/精度評価.md の
/// 「Local Basic のフィラー除去の評価セット」と一致させる。
/// 自動テスト（`LocalBasicFillerEvaluationTests`）と、クラウド整形で評価する検証用の道具
/// （`Verification/CloudRefinementEval`, #342）が同じ評価セットを使えるよう、テストではなくライブラリに置く。
public struct LocalBasicFillerSample: Sendable {
  public enum Kind: String, CaseIterable, Sendable {
    /// 句読点・空白でフィラーが区切られている
    case punctuated
    /// 句読点のない STT の出力の、文頭・文の途中のフィラー
    case unpunctuated
    /// フィラーが続く（紛れのないものと普通の語にもなるものの組み合わせを含む）
    case consecutive
    /// 普通の語にもなるもの（あの・その・まあ など）をフィラーとして使った発話
    case contextual
    /// 残すべき語（フィラーと同じ文字列を含む普通の語・感嘆・引用）
    case keep
  }

  public let id: String
  public let kind: Kind
  public let utterance: String
  public var fillers: [String] = []
  public var keeps: [String] = []

  /// `utter-eval` が読む形（`EvaluationSample`）にする。
  ///
  /// 区分は英字を含む発話を日英混在、それ以外を日本語とする。残すべき語は `terms`、フィラーは `fillers` に入れる
  /// - Parameter refinedOutput: 整形後の結果。未実施なら `nil`
  public func evaluationSample(refinedOutput: String? = nil) -> EvaluationSample {
    EvaluationSample(
      id: id,
      category: utterance.contains(where: \.isASCII) ? .mixedJapaneseEnglish : .japanese,
      reference: utterance,
      terms: keeps.isEmpty ? nil : keeps,
      refinedOutput: refinedOutput,
      fillers: fillers.isEmpty ? nil : fillers)
  }
}

public enum LocalBasicFillerEvaluationSet {
  public static let samples: [LocalBasicFillerSample] =
    punctuated + unpunctuated + consecutive + contextual + keep

  public static let punctuated: [LocalBasicFillerSample] = [
    .init(id: "FP01", kind: .punctuated, utterance: "えー、明日は三時に集合です", fillers: ["えー"]),
    .init(id: "FP02", kind: .punctuated, utterance: "えーと、資料を送ります", fillers: ["えーと"]),
    .init(id: "FP03", kind: .punctuated, utterance: "明日は、えっと、休みます", fillers: ["えっと"]),
    .init(id: "FP04", kind: .punctuated, utterance: "うーん、どうしようかな", fillers: ["うーん"]),
    .init(id: "FP05", kind: .punctuated, utterance: "あのー、すみません", fillers: ["あのー"]),
    .init(id: "FP06", kind: .punctuated, utterance: "う〜ん、難しいですね", fillers: ["う〜ん"]),
    .init(id: "FP07", kind: .punctuated, utterance: "あー、そういうことか", fillers: ["あー"]),
    .init(id: "FP08", kind: .punctuated, utterance: "Um, I think so", fillers: ["Um"]),
    .init(id: "FP09", kind: .punctuated, utterance: "会議は、んーと、午後です", fillers: ["んーと"]),
    .init(id: "FP10", kind: .punctuated, utterance: "了解です。えーっと、次は何ですか", fillers: ["えーっと"]),
    // 全角チルダ（U+FF5E）の波線
    .init(id: "FP11", kind: .punctuated, utterance: "う～ん、どうかな", fillers: ["う～ん"]),
  ]

  public static let unpunctuated: [LocalBasicFillerSample] = [
    .init(id: "FU01", kind: .unpunctuated, utterance: "えーと明日の会議は延期です", fillers: ["えーと"]),
    .init(id: "FU02", kind: .unpunctuated, utterance: "これはえーとテストです", fillers: ["えーと"]),
    .init(id: "FU03", kind: .unpunctuated, utterance: "会議はえっと三時からです", fillers: ["えっと"]),
    .init(id: "FU04", kind: .unpunctuated, utterance: "明日うーん雨かもしれない", fillers: ["うーん"]),
    .init(id: "FU05", kind: .unpunctuated, utterance: "資料をんーと金曜日までに送ります", fillers: ["んーと"]),
    .init(id: "FU06", kind: .unpunctuated, utterance: "今日はえー晴れです", fillers: ["えー"]),
    .init(id: "FU07", kind: .unpunctuated, utterance: "駅前のあのーカフェに行きました", fillers: ["あのー"]),
    .init(id: "FU08", kind: .unpunctuated, utterance: "予定はあーっと来週です", fillers: ["あーっと"]),
    .init(id: "FU09", kind: .unpunctuated, utterance: "原因はう〜んまだ分かりません", fillers: ["う〜ん"]),
    .init(
      id: "FU10", kind: .unpunctuated, utterance: "その件はえーっと確認します", fillers: ["えーっと"], keeps: ["その件"]
    ),
    .init(
      id: "FU11", kind: .unpunctuated, utterance: "次の sprint はえーと二週間です", fillers: ["えーと"],
      keeps: ["sprint"]),
    .init(id: "FU12", kind: .unpunctuated, utterance: "明日はえー休みます", fillers: ["えー"]),
    // 「ええと」は句読点がないと「ええとても」と区別できず残す（迷う形は残す）
    .init(id: "FU13", kind: .unpunctuated, utterance: "ええと明日は休みです", fillers: ["ええと"]),
    // 長音・波線の表記ゆれと連続
    .init(id: "FU14", kind: .unpunctuated, utterance: "えーーと明日は休みです", fillers: ["えーーと"]),
    .init(id: "FU15", kind: .unpunctuated, utterance: "え〜と資料を送ります", fillers: ["え〜と"]),
    .init(id: "FU16", kind: .unpunctuated, utterance: "うーーーん難しいですね", fillers: ["うーーーん"]),
    .init(id: "FU17", kind: .unpunctuated, utterance: "えｰと会議は三時です", fillers: ["えｰと"]),
    // 空白の後のフィラー。空白を詰めると「して」に付いたとみなされて残っていた（#338）
    .init(id: "FU18", kind: .unpunctuated, utterance: "確認して えーと 送ります", fillers: ["えーと"]),
  ]

  public static let consecutive: [LocalBasicFillerSample] = [
    .init(id: "FC01", kind: .consecutive, utterance: "えーとあのー明日は休みです", fillers: ["えーと", "あのー"]),
    .init(id: "FC02", kind: .consecutive, utterance: "えー、あのー、資料を送ります", fillers: ["えー", "あのー"]),
    .init(id: "FC03", kind: .consecutive, utterance: "えーえーと確認します", fillers: ["えー", "えーと"]),
    .init(id: "FC04", kind: .consecutive, utterance: "これはえーとうーんテストです", fillers: ["えーと", "うーん"]),
    .init(
      id: "FC05", kind: .consecutive, utterance: "あの、えーと、その、明日です", fillers: ["あの", "えーと", "その"]),
    .init(id: "FC06", kind: .consecutive, utterance: "あのえーと明日の件です", fillers: ["あの", "えーと"]),
    .init(id: "FC07", kind: .consecutive, utterance: "まあ、うーん、いいでしょう", fillers: ["まあ", "うーん"]),
    // 文の途中の「あの」は句読点がないと指示語と区別できず残す（迷う形は残す）
    .init(id: "FC08", kind: .consecutive, utterance: "これはあのえーとテストです", fillers: ["あの", "えーと"]),
  ]

  public static let contextual: [LocalBasicFillerSample] = [
    .init(id: "FX01", kind: .contextual, utterance: "あの、明日の件です", fillers: ["あの"]),
    .init(id: "FX02", kind: .contextual, utterance: "その、資料を送ります", fillers: ["その"]),
    .init(id: "FX03", kind: .contextual, utterance: "まあ、いいでしょう", fillers: ["まあ"]),
    .init(id: "FX04", kind: .contextual, utterance: "なんか、変な音がします", fillers: ["なんか"]),
    .init(id: "FX05", kind: .contextual, utterance: "っていうか、明日は休みです", fillers: ["っていうか"]),
    .init(id: "FX06", kind: .contextual, utterance: "ええと、確認します", fillers: ["ええと"]),
    .init(id: "FX07", kind: .contextual, utterance: "あのう、すみません", fillers: ["あのう"]),
    .init(id: "FX08", kind: .contextual, utterance: "そのう、少し遅れます", fillers: ["そのう"]),
    .init(id: "FX09", kind: .contextual, utterance: "明日は、あの、雨らしいです", fillers: ["あの"]),
    .init(id: "FX10", kind: .contextual, utterance: "えーとあの、来週の予定です", fillers: ["えーと", "あの"]),
  ]

  public static let keep: [LocalBasicFillerSample] = [
    .init(id: "FK01", kind: .keep, utterance: "あの人に聞きます", keeps: ["あの人"]),
    .init(id: "FK02", kind: .keep, utterance: "その件は了解です", keeps: ["その件"]),
    .init(id: "FK03", kind: .keep, utterance: "まあまあの出来です", keeps: ["まあまあ"]),
    .init(id: "FK04", kind: .keep, utterance: "なんか変だね", keeps: ["なんか変"]),
    .init(id: "FK05", kind: .keep, utterance: "っていうかさ明日休みだよね", keeps: ["っていうかさ"]),
    .init(id: "FK06", kind: .keep, utterance: "ええとても良いです", keeps: ["ええとても"]),
    .init(id: "FK07", kind: .keep, utterance: "そのうち行きます", keeps: ["そのうち"]),
    .init(id: "FK08", kind: .keep, utterance: "えー！本当ですか", keeps: ["えー"]),
    .init(id: "FK09", kind: .keep, utterance: "「えー」と言った", keeps: ["えー"]),
    .init(id: "FK10", kind: .keep, utterance: "へえーそうなんだ", keeps: ["へえー"]),
    .init(id: "FK11", kind: .keep, utterance: "あーいう人が好きです", keeps: ["あーいう"]),
    .init(id: "FK12", kind: .keep, utterance: "えーっ本当に", keeps: ["えーっ"]),
    .init(id: "FK13", kind: .keep, utterance: "これっていうか、あれです", keeps: ["これっていうか"]),
    .init(id: "FK14", kind: .keep, utterance: "あの店のその料理が好きです", keeps: ["あの店", "その料理"]),
    .init(id: "FK15", kind: .keep, utterance: "それでまあいいか", keeps: ["まあいいか"]),
    .init(id: "FK16", kind: .keep, utterance: "umbrella を持っていきます", keeps: ["umbrella"]),
    // 辞書語に含まれるフィラーと同じ文字列
    .init(id: "FK17", kind: .keep, utterance: "えーと株式会社に連絡します", keeps: ["えーと株式会社"]),
    // 文の途中の、語の一部に読める長音の形
    .init(id: "FK18", kind: .keep, utterance: "いえーいと叫んだ", keeps: ["いえーい"]),
    .init(id: "FK19", kind: .keep, utterance: "夜道はこえーよ", keeps: ["こえーよ"]),
    .init(id: "FK20", kind: .keep, utterance: "それはこえー話だね", keeps: ["こえー話"]),
    .init(id: "FK21", kind: .keep, utterance: "うえーんと泣いた", keeps: ["うえーん"]),
    .init(id: "FK22", kind: .keep, utterance: "それほんーとに？", keeps: ["ほんーと"]),
    .init(id: "FK23", kind: .keep, utterance: "ゆーえーの話です", keeps: ["ゆーえー"]),
    // 規則（直後が読点なら除く）どおりに除くが、ここでは普通の語として使った発話。誤除去として数える
    .init(id: "FK24", kind: .keep, utterance: "なんか、ある？", keeps: ["なんか"]),
    .init(id: "FK25", kind: .keep, utterance: "まあ、きれい", keeps: ["まあ"]),
    .init(id: "FK26", kind: .keep, utterance: "その、赤い車です", keeps: ["その"]),
    // 括弧・引用符・泣き声
    .init(id: "FK27", kind: .keep, utterance: "“えー”と言った", keeps: ["えー"]),
    .init(id: "FK28", kind: .keep, utterance: "echo 'えー' と打つ", keeps: ["えー"]),
    .init(id: "FK29", kind: .keep, utterance: "えーんと泣いた", keeps: ["えーん"]),
  ]

  /// 辞書語（FK17）。整形するときは辞書語として渡す
  public static let dictionaryTerms = ["えーと株式会社"]
}
