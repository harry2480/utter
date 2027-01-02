import Foundation
import UtterCore

/// 待機セッションの録音中の様子（iOS-04）。本体アプリが書き、キーボードが録音中のカードに波形と途中の文字として出す。
///
/// 持つのは、チャンクごとの音量（0〜1）を新しいものから決まった数と、音声認識の途中の文字（末尾の決まった文字数）だけ。
/// 音声のサンプルは持たない（App Group に生音声を置かない）。途中の文字は表示だけに使い、録音を止めた・捨てたら
/// 本体アプリが消す。どのセッションのものかと、書いた時刻を添える。
public struct StandbyLiveCapture: Hashable, Sendable, Codable {
  /// 持つ音量の数の上限（100ms のチャンクで約 5 秒分）
  public static let levelCapacity = 48
  /// 持つ途中の文字の数の上限。これより長ければ末尾だけを持つ
  public static let transcriptCapacity = 200
  /// これより古いものは出さない（本体アプリが書かなくなった・録音が止まった）
  public static let freshness: Duration = .seconds(1)

  public let sessionID: SessionID
  /// 音量（0〜1）。古い順
  public let levels: [Float]
  /// 音声認識の途中の文字（確定した部分と聞き取り中の部分をつなげたもの）
  public let transcript: String
  /// 話しながら入れる録音で、入力欄に入れてよい文字の全体（iOS-13）。後ろに足すだけで、前に書いた部分は変えない。
  /// キーボードはまだ入れていない後ろの部分だけを入れるため、途中を読み落としても失わない。ほかの録音では `nil`
  public let streamedText: String?
  /// 話しながら入れる録音で、`streamedText` の後ろに続く、まだ変わりうる部分（iOS-13）。届くたびに全体が変わりうる。
  /// キーボードは未確定の文字として出し、確定として入れない
  public let provisionalText: String?
  /// 本体アプリが書いた時刻
  public let updatedAt: Date

  /// 範囲外の音量は 0〜1 に収め、非有限の値は 0 にする。上限を超えた音量・文字は古いもの（先頭）から捨てる
  public init(
    sessionID: SessionID, levels: [Float], transcript: String = "", streamedText: String? = nil,
    provisionalText: String? = nil, updatedAt: Date
  ) {
    self.sessionID = sessionID
    self.levels = levels.suffix(Self.levelCapacity).map { $0.isFinite ? min(max($0, 0), 1) : 0 }
    self.transcript = String(transcript.suffix(Self.transcriptCapacity))
    self.streamedText = streamedText
    self.provisionalText = provisionalText
    self.updatedAt = updatedAt
  }

  private enum CodingKeys: String, CodingKey {
    case sessionID, levels, transcript, streamedText, provisionalText, updatedAt
  }

  /// 読んだ値も書くときと同じように収める（壊れた・別の版のファイルで描画を崩さない）
  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    self.init(
      sessionID: try container.decode(SessionID.self, forKey: .sessionID),
      levels: try container.decode([Float].self, forKey: .levels),
      transcript: try container.decodeIfPresent(String.self, forKey: .transcript) ?? "",
      streamedText: try container.decodeIfPresent(String.self, forKey: .streamedText),
      provisionalText: try container.decodeIfPresent(String.self, forKey: .provisionalText),
      updatedAt: try container.decode(Date.self, forKey: .updatedAt))
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(sessionID, forKey: .sessionID)
    try container.encode(levels, forKey: .levels)
    try container.encode(transcript, forKey: .transcript)
    try container.encodeIfPresent(streamedText, forKey: .streamedText)
    try container.encodeIfPresent(provisionalText, forKey: .provisionalText)
    try container.encode(updatedAt, forKey: .updatedAt)
  }

  /// `sessionID` の録音のもので、新しければ `true`。別のセッション・古いものは出さない
  public func isCurrent(for sessionID: SessionID, at now: Date) -> Bool {
    self.sessionID == sessionID
      && abs(now.timeIntervalSince(updatedAt)) <= Self.freshness.timeInterval
  }
}

// 途中の文字をログに出さないよう、文字列表現とリフレクションには数だけを出す。
extension StandbyLiveCapture: CustomStringConvertible, CustomReflectable {
  public var description: String {
    "StandbyLiveCapture(levels: \(levels.count), transcriptLength: \(transcript.count), "
      + "streamedLength: \(streamedText?.count ?? 0), provisionalLength: \(provisionalText?.count ?? 0))"
  }

  public var customMirror: Mirror {
    Mirror(self, children: ["description": description])
  }
}
