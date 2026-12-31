import Foundation

/// 使用量と費用の統計の1件（AI-08, AC-22）。端末の中だけに記録し、外部へ送らない。
///
/// 本文・音声・入力先（アプリ・ウィンドウ・URL）・API キーは持たない。持つのは日時・用途・送信先とモデル・数・結果の区分だけ。
/// 推定費用は記録した時点の単価表で計算した**推定値**で、実際の請求額ではない（AI-05）。単価表を後で変えても計算し直さない。
public struct UsageEvent: Hashable, Sendable {
  /// 用途
  public enum Purpose: String, Hashable, Sendable, CaseIterable {
    /// 音声入力の1回（録音の時間・入れた文字数・ローカルへの退避か）
    case dictation
    /// 音声入力の整形のクラウドへの送信
    case refinement
    /// クラウド STT への音声の送信
    case cloudSpeechRecognition
    /// Edit（選択テキスト・自分の発話の書き換え）の送信
    case edit
    /// Compose（#276）の送信
    case compose
    /// 翻訳（TRN-*）の送信
    case translation
    /// 気軽に聞く（ASK-*）の質問の送信
    case ask
    /// 翻訳ウィンドウの続きの質問（TRN-17）の送信。同意は翻訳と同じだが、翻訳そのものとは分けて数える
    case translationFollowUp
  }

  /// 送信先。同じ OpenAI でも、課金方式が違うため Sign in with ChatGPT と API キー方式を分ける
  public enum Destination: String, Hashable, Sendable, CaseIterable {
    /// Claude API（利用者の API キー）
    case claude
    /// Sign in with ChatGPT（ChatGPT プランの利用枠。トークン課金ではないため推定費用は対象外）
    case chatGPTSignIn
    /// OpenAI API キー方式（整形・クラウド STT）
    case openAIAPIKey
  }

  /// 失敗の種類（AI-06 の分け方と、応答の検証失敗）
  public enum Failure: String, Hashable, Sendable, CaseIterable {
    case timeout
    case authenticationExpired
    case quotaExceeded
    case budgetExceeded
    /// 月次予算に収まるかを確かめられず、送らなかった（単価表にないモデルなど）
    case budgetUnverifiable
    case networkUnavailable
    case invalidResponse
    /// 呼び出し元はキャンセルしていないのに、送信部がキャンセルされた
    case providerCancelled
    /// 応答が検証を通らなかった
    case validationFailed

    /// 課金されないとわかっている失敗か（送っていない・受け付けられなかった）。`AIProviderError.isUnbilled` と同じ分け方
    public var isUnbilled: Bool {
      switch self {
      case .authenticationExpired, .quotaExceeded, .budgetExceeded, .budgetUnverifiable: true
      case .timeout, .networkUnavailable, .invalidResponse, .providerCancelled, .validationFailed:
        false
      }
    }
  }

  /// 結果の区分
  public enum Outcome: Hashable, Sendable {
    /// クラウドの結果を使った。音声入力ではローカルへ退避せずに入れた
    case succeeded
    /// ローカル（Local Basic など）の結果に退避した。理由がわからなければ `nil`
    case fellBack(Failure?)
    /// 失敗し、代わりの結果を作らなかった
    case failed(Failure)
    /// 送った後に利用者が取り消した
    case cancelled
  }

  /// 記録した時点の単価表で計算した推定費用（AI-05）
  public struct EstimatedCost: Hashable, Sendable {
    /// 金額。0 以上
    public let amount: Decimal
    /// ISO 4217 の3文字の通貨コード（大文字）
    public let currencyCode: String
    /// 計算に使った単価表の更新日
    public let priceTableUpdatedOn: UsageDate

    public init(amount: Decimal, currencyCode: String, priceTableUpdatedOn: UsageDate) {
      self.amount = amount
      self.currencyCode = currencyCode
      self.priceTableUpdatedOn = priceTableUpdatedOn
    }
  }

  /// 記録した日時
  public let occurredAt: Date
  public let purpose: Purpose
  /// 送信先。音声入力の1回（`dictation`）では `nil`
  public let destination: Destination?
  /// モデル名（利用者の設定値）。音声入力の1回では `nil`
  public let model: String?
  public let inputTokens: Int?
  public let outputTokens: Int?
  /// クラウド STT へ送った音声の秒数
  public let audioSeconds: Double?
  /// 推定費用。単価表がない・トークン課金ではない（Sign in with ChatGPT）・送らなかったときは `nil`
  public let estimatedCost: EstimatedCost?
  public let outcome: Outcome
  /// 音声入力1回の録音の時間（秒）
  public let recordingSeconds: Double?
  /// 音声入力1回で入れた文字数
  public let characterCount: Int?

  public init(
    occurredAt: Date,
    purpose: Purpose,
    destination: Destination? = nil,
    model: String? = nil,
    inputTokens: Int? = nil,
    outputTokens: Int? = nil,
    audioSeconds: Double? = nil,
    estimatedCost: EstimatedCost? = nil,
    outcome: Outcome,
    recordingSeconds: Double? = nil,
    characterCount: Int? = nil
  ) {
    self.occurredAt = occurredAt
    self.purpose = purpose
    self.destination = destination
    self.model = model
    self.inputTokens = inputTokens
    self.outputTokens = outputTokens
    self.audioSeconds = audioSeconds
    self.estimatedCost = estimatedCost
    self.outcome = outcome
    self.recordingSeconds = recordingSeconds
    self.characterCount = characterCount
  }
}

// ログに出しても本文・入力先・モデル名が漏れないよう、文字列表現とリフレクションには区分と数だけを出す。
extension UsageEvent: CustomStringConvertible, CustomReflectable {
  public var description: String {
    let fields = Self.numericFields(of: self).map { "\($0.0): \($0.1)" }
    return "UsageEvent(" + fields.joined(separator: ", ") + ")"
  }

  public var customMirror: Mirror {
    Mirror(
      self, children: Self.numericFields(of: self).map { (label: $0.0, value: $0.1 as Any) })
  }

  private static func numericFields(of event: UsageEvent) -> [(String, String)] {
    func text<T>(_ value: T?) -> String { value.map { "\($0)" } ?? "nil" }
    return [
      ("purpose", event.purpose.rawValue),
      ("destination", text(event.destination?.rawValue)),
      ("outcome", event.outcome.description),
      ("inputTokens", text(event.inputTokens)),
      ("outputTokens", text(event.outputTokens)),
      ("audioSeconds", text(event.audioSeconds)),
      ("estimatedCost", text(event.estimatedCost.map { "\($0.amount) \($0.currencyCode)" })),
      ("recordingSeconds", text(event.recordingSeconds)),
      ("characterCount", text(event.characterCount)),
    ]
  }
}

extension UsageEvent.Outcome: CustomStringConvertible {
  public var description: String {
    switch self {
    case .succeeded: "succeeded"
    case .fellBack(let failure): "fellBack(\(failure?.rawValue ?? "nil"))"
    case .failed(let failure): "failed(\(failure.rawValue))"
    case .cancelled: "cancelled"
    }
  }
}

/// 暦の日付（年・月・日）。統計の日の区切りと、単価表の更新日に使う（AI-08）。時刻とタイムゾーンは持たない
public struct UsageDate: Hashable, Comparable, Sendable, CustomStringConvertible {
  public let year: Int
  public let month: Int
  public let day: Int

  /// 年が 1〜9999、月が 1〜12、日が 1〜31 の範囲外なら `nil`
  public init?(year: Int, month: Int, day: Int) {
    guard (1...9999).contains(year), (1...12).contains(month), (1...31).contains(day) else {
      return nil
    }
    self.year = year
    self.month = month
    self.day = day
  }

  /// `date` を `calendar`（端末の暦とタイムゾーン）で区切った日
  public init?(_ date: Date, in calendar: Calendar) {
    let components = calendar.dateComponents([.year, .month, .day], from: date)
    guard let year = components.year, let month = components.month, let day = components.day
    else { return nil }
    self.init(year: year, month: month, day: day)
  }

  /// 並べ替えと保存に使う通し番号（YYYYMMDD）
  public var index: Int { year * 10_000 + month * 100 + day }

  public init?(index: Int) {
    self.init(year: index / 10_000, month: index / 100 % 100, day: index % 100)
  }

  public static func < (lhs: UsageDate, rhs: UsageDate) -> Bool {
    lhs.index < rhs.index
  }

  public var description: String {
    "\(year)-\(month)-\(day)"
  }
}

/// 使用量と費用の統計の記録の口（AI-08）。
///
/// アプリの各所（整形・クラウド STT・Edit・Compose の送信の後と、音声入力の終わり）から呼ぶ。
/// 呼び出し側を待たせない（停止→挿入の時間に乗せない）よう同期で受け取り、実装は内部の待ち行列で順に書く。
/// 実装は「統計を記録する」の設定を確かめ、記録しない間は何もしない。記録に失敗してもセッションには影響させない（エラーを返さない）。
/// 外部へは送らない。
public protocol UsageEventRecording: Sendable {
  func record(_ event: UsageEvent)
}
