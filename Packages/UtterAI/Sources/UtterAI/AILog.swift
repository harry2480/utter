import OSLog
import UtterCore

/// クラウド AI への送信と応答のログ（OSLog）。
///
/// どこにログを出し、どこに出さないかの方針はアプリ全体で共通で、macOS アプリの `AppLog` に書く。ここでは要点だけを繰り返す。
/// - 出す: 1回の送信の始まりと終わり（結果の区分・かかった時間・トークン数）、送らなかった理由、HTTP の状態、
///   応答の終わり方、応答を使えなかった理由と応答の形（区切りの名前・文字数）
/// - 出さない: 本文・URL・辞書語・API キー・トークン、ストリームの断片ごとの出来事
/// - `privacy: .public` は case 名・数・真偽にだけ付ける。本文を持つ型は補間しない
enum AILog {
  /// 送信の始まりと終わり・送らなかった理由
  static let send = Logger(subsystem: "utter.ai", category: "send")
  /// 応答の中身の判定（終わり方・使えなかった理由）
  static let response = Logger(subsystem: "utter.ai", category: "response")

  /// 本文を持たない値（case 名だけの enum など）を、モジュール名を除いてログ向けの短い文字列にする。
  /// 本文・URL を持つ型には使わない
  static func label(_ value: some Sendable) -> String {
    var text = String(describing: value)
    for module in ["UtterAI.", "UtterCore.", "UtterText.", "UtterSpeech.", "UtterPersistence."] {
      text = text.replacingOccurrences(of: module, with: "")
    }
    return text
  }

  /// 送信先が成功以外の HTTP の状態を返したことを残す。本文・メッセージは残さず、状態と種類の文字列だけ
  static func httpFailure(_ service: String, status: Int, code: String?) {
    response.notice(
      "HTTP の失敗: 相手=\(service, privacy: .public) 状態=\(status, privacy: .public) 種類=\(token(code), privacy: .public)"
    )
  }

  /// 応答を待つ送信（整形・Edit Mode・Compose）の終わりを残す。結果の区分・かかった時間・トークン数だけ
  static func requestFinished(
    _ transmission: CloudTransmission, result: Result<RefinementResponse, AIProviderError>,
    elapsed: Duration
  ) {
    let outcome: String
    let usage: TokenUsage?
    switch result {
    case .success(let response):
      outcome = "succeeded"
      usage = response.usage
    case .failure(let error):
      outcome = "failed(\(label(error)))"
      usage = nil
    }
    send.notice(
      "送信を終えました: 用途=\(label(transmission), privacy: .public) 結果=\(outcome, privacy: .public) 全体=\(milliseconds(elapsed), privacy: .public)ms 入力=\(usage?.inputTokens ?? -1, privacy: .public) 出力=\(usage?.outputTokens ?? -1, privacy: .public)"
    )
  }

  /// 経過時間をミリ秒の整数にする
  static func milliseconds(_ duration: Duration) -> Int {
    Int((duration / .milliseconds(1)).rounded())
  }

  /// 送信先が返したエラーの種類の文字列を、知っている種類ならそのまま、それ以外は「不明」にする。
  /// 種類の文字列は相手が自由に決められるため、想定外の文字列（利用者の情報を含みうる）は残さない
  static func token(_ value: String?, known: Set<String> = knownErrorCodes) -> String {
    guard let value, !value.isEmpty else { return "なし" }
    return known.contains(value) ? value : "不明"
  }

  /// ログに残してよい応答の終わり方（Claude の `stop_reason`）
  static let knownStopReasons: Set<String> = [
    "end_turn", "stop_sequence", "max_tokens", "refusal", "pause_turn", "tool_use",
  ]

  /// ログに残してよいページの取得の失敗の種類（Claude の web fetch の `error_code`）
  static let knownWebFetchErrorCodes: Set<String> = [
    "invalid_tool_input", "url_too_long", "url_not_allowed", "url_not_in_prior_context",
    "url_not_accessible", "too_many_requests", "unsupported_content_type", "content_too_large",
    "max_uses_exceeded", "unavailable",
  ]

  /// ログに残してよいエラーの種類（Claude の `error.type`、OpenAI・ChatGPT の `error.code`・`error.type`）
  static let knownErrorCodes: Set<String> = [
    // Claude
    "invalid_request_error", "authentication_error", "permission_error", "not_found_error",
    "request_too_large", "rate_limit_error", "api_error", "overloaded_error", "billing_error",
    "timeout_error",
    // OpenAI・ChatGPT
    "invalid_api_key", "insufficient_quota", "rate_limit_exceeded", "model_not_found",
    "context_length_exceeded", "server_error", "invalid_prompt", "invalid_value",
    "content_filter", "unsupported_country_region_territory", "billing_hard_limit_reached",
    "account_deactivated", "usage_limit_reached", "token_expired", "server_is_overloaded",
    // ChatGPT のサインイン（OAuth のトークンエンドポイント）
    "invalid_grant", "invalid_client", "invalid_refresh_token", "refresh_token_expired",
    "refresh_token_invalidated", "refresh_token_reused",
  ]
}
