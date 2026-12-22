import Foundation
import UtterCore

/// キーボードが本体アプリを開くときの URL が求めること（iOS-03・iOS-04）。
///
/// 本体アプリが登録した自アプリの URL スキームだけを読む。`<scheme>://standby/start?request=<ID>` は、キーボードのマイクの操作で
/// 待機を始めることを求める。`<scheme>://result/edit?session=<ID>` は、挿入前の結果を本体アプリで手で直すことを求める
/// （本文は URL に載せない。本体アプリが自分の保存した結果を読む）。それ以外（`<scheme>://` を含む）は、本体アプリを開くだけで何もしない。
/// URL は他のアプリからも開けるため、URL だけでは待機を始めない。キーボードが App Group に書いた同じ ID の
/// 開始の要求（`StandbyStartRequest`）を本体アプリが消費できたときだけ始める（`StandbySessionStore.consumeStartRequest`）。
public enum HostAppLaunchRequest: Equatable, Sendable {
  /// 待機を始める。`requestID` はキーボードが App Group に書いた開始の要求の ID
  case startStandby(requestID: UUID)
  /// 挿入前の結果（`sessionID`）を本体アプリで手で直す（iOS-05）
  case editResult(sessionID: SessionID)
  /// 共有から翻訳（iTRN-15）。`handoffID` は共有拡張が App Group に置いた受け渡しの ID（URL に本文は入れない）
  case translateShared(handoffID: UUID)

  static let standbyHost = "standby"
  static let startPath = "/start"
  static let requestQueryName = "request"
  static let resultHost = "result"
  static let editPath = "/edit"
  static let sessionQueryName = "session"
  static let translateHost = "translate"
  static let sharedPath = "/shared"
  static let handoffQueryName = "handoff"

  /// - Parameters:
  ///   - url: 開かれた URL
  ///   - scheme: 本体アプリが登録した URL スキーム。未設定（空）なら何も読まない
  public init?(url: URL, scheme: String?) {
    guard let scheme = scheme?.trimmingCharacters(in: .whitespaces), !scheme.isEmpty,
      url.scheme?.lowercased() == scheme.lowercased(),
      let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
    else {
      return nil
    }
    func uuid(_ name: String) -> UUID? {
      items.first(where: { $0.name == name })?.value.flatMap(UUID.init(uuidString:))
    }
    switch (url.host()?.lowercased(), url.path()) {
    case (Self.standbyHost, Self.startPath):
      guard let requestID = uuid(Self.requestQueryName) else { return nil }
      self = .startStandby(requestID: requestID)
    case (Self.resultHost, Self.editPath):
      guard let id = uuid(Self.sessionQueryName) else { return nil }
      self = .editResult(sessionID: SessionID(rawValue: id))
    case (Self.translateHost, Self.sharedPath):
      guard let id = uuid(Self.handoffQueryName) else { return nil }
      self = .translateShared(handoffID: id)
    default:
      return nil
    }
  }

  /// キーボードが開く、挿入前の結果を手で直す URL。スキームが空・URL にできなければ `nil`
  public static func editResultURL(scheme: String, sessionID: SessionID) -> URL? {
    let scheme = scheme.trimmingCharacters(in: .whitespaces)
    guard !scheme.isEmpty else { return nil }
    var components = URLComponents()
    components.scheme = scheme
    components.host = resultHost
    components.path = editPath
    components.queryItems = [
      URLQueryItem(name: sessionQueryName, value: sessionID.rawValue.uuidString)
    ]
    return components.url
  }

  /// 共有拡張が開く、共有から翻訳の URL（iTRN-15）。受け渡しの ID だけを入れる。スキームが空・URL にできなければ `nil`
  public static func translateSharedURL(scheme: String, handoffID: UUID) -> URL? {
    let scheme = scheme.trimmingCharacters(in: .whitespaces)
    guard !scheme.isEmpty else { return nil }
    var components = URLComponents()
    components.scheme = scheme
    components.host = translateHost
    components.path = sharedPath
    components.queryItems = [URLQueryItem(name: handoffQueryName, value: handoffID.uuidString)]
    return components.url
  }

  /// キーボードが開く、待機を始める URL。スキームが空・URL にできなければ `nil`
  public static func startStandbyURL(scheme: String, requestID: UUID) -> URL? {
    let scheme = scheme.trimmingCharacters(in: .whitespaces)
    guard !scheme.isEmpty else { return nil }
    var components = URLComponents()
    components.scheme = scheme
    components.host = standbyHost
    components.path = startPath
    components.queryItems = [URLQueryItem(name: requestQueryName, value: requestID.uuidString)]
    return components.url
  }
}

/// キーボードのマイクの操作で、本体アプリに待機を始めてもらう要求（iOS-04, #267）。
///
/// キーボードが App Group に書いてから本体アプリを開き、本体アプリが URL の ID と照らして1回だけ消費する。
/// 他のアプリは App Group を読み書きできないため、URL を開かれても要求がなければ待機は始まらない。
public struct StandbyStartRequest: Hashable, Sendable, Codable {
  public let id: UUID
  public let at: Date

  /// 書いてから本体アプリが受け取るまでに待つ長さ。開く操作とアプリの起動に足りる長さにとどめる
  public static let validity: TimeInterval = 30
  /// 端末の時計のずれを許す長さ（書いた時刻が少し先でも受け付ける）
  static let clockSkewTolerance: TimeInterval = 5

  public init(id: UUID = UUID(), at: Date) {
    self.id = id
    self.at = at
  }

  /// `now` の時点で、`requestID` の要求として有効か
  func accepts(_ requestID: UUID, at now: Date) -> Bool {
    let elapsed = now.timeIntervalSince(at)
    return id == requestID && elapsed >= -Self.clockSkewTolerance && elapsed <= Self.validity
  }
}

/// 本体アプリで手で直した結果を、元のアプリに戻ってキーボードが表示されたときに自動で入れる要求（iOS-05）。
///
/// 利用者が本体アプリで「保存」したときに書き、キーボードが次に表示されたときに1回だけ消費する。
/// 別の入力欄に入れてしまわないよう、書いてから短い間だけ有効にする。本文は持たず、結果はセッションIDで指す。
public struct EditedResultInsertRequest: Hashable, Sendable, Codable {
  public let sessionID: SessionID
  public let at: Date

  /// 書いてから元のアプリに戻ってキーボードが表示されるまでに待つ長さ
  public static let validity: TimeInterval = 120
  /// 端末の時計のずれを許す長さ
  static let clockSkewTolerance: TimeInterval = 5

  public init(sessionID: SessionID, at: Date) {
    self.sessionID = sessionID
    self.at = at
  }

  /// `now` の時点で有効か
  func isValid(at now: Date) -> Bool {
    let elapsed = now.timeIntervalSince(at)
    return elapsed >= -Self.clockSkewTolerance && elapsed <= Self.validity
  }
}
