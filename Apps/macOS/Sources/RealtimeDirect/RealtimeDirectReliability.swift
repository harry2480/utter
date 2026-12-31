import CryptoKit
import Foundation
import UtterCore

/// Realtime Direct の書き込みを続けて確かめられなかったアプリの記録（2.2節, AC-15）。
///
/// 入力欄の値の出し方はアプリごとに違い、照合に通らないアプリは実機で使うまで分からない。途中でやめた回が
/// `threshold` 回続いたアプリは、以後は Realtime Direct を使わず、停止後にまとめて入力する（途中で切れるのを繰り返さない）。
/// アプリの作りは変わるため、最後にやめてから `retention` が過ぎたらもう一度試す。最後まで書き込めたら記録を消す。
///
/// ブラウザでは、サイト単位の識別が許可されていて表示中のサイトを読めたときは、サイトごとに覚える（あるサイトでやめても、
/// 同じブラウザのほかのサイトでは使える）。読めなければアプリごとに覚え、その記録はサイトを読めない回にだけ当てる。
///
/// 覚えるのは bundle ID・サイトのホスト名のハッシュ・回数・日時だけで、端末の中（UserDefaults）にだけ置く。
/// ホスト名そのものは保存せず、ログにも外にも出さない（CTX-03）
@MainActor
final class RealtimeDirectReliabilityStore {
  /// 続けて何回やめたら使わないか
  static let threshold = 2
  /// 最後にやめてから、もう一度試すまでの時間
  static let retention: TimeInterval = 14 * 24 * 60 * 60
  private static let key = "realtimeDirectUnconfirmedTargets"
  /// サイトを読めなかった回の記録の名前
  private static let wholeApp = ""

  private struct Entry: Codable {
    var failures: Int
    var lastFailure: Date
  }

  private let defaults: UserDefaults
  private let now: () -> Date

  init(defaults: UserDefaults = .standard, now: @escaping () -> Date = { Date() }) {
    self.defaults = defaults
    self.now = now
  }

  /// このアプリの記録があるか。なければ、始めるときにサイトを読まずに済ませる
  func hasRecords(for app: String) -> Bool {
    load()[app.lowercased()]?.isEmpty == false
  }

  /// 続けて確かめられなかったため、Realtime Direct を使わない入力先か
  func isUnreliable(_ app: String, site: SiteHost? = nil) -> Bool {
    guard let entry = load()[app.lowercased()]?[Self.name(of: site)] else { return false }
    return entry.failures >= Self.threshold
      && now().timeIntervalSince(entry.lastFailure) < Self.retention
  }

  /// 書き込みを確かめられずに途中でやめた
  func recordFailure(_ app: String, site: SiteHost? = nil) {
    var records = load()
    let failures = (records[app.lowercased()]?[Self.name(of: site)]?.failures ?? 0) + 1
    records[app.lowercased(), default: [:]][Self.name(of: site)] = Entry(
      failures: failures, lastFailure: now())
    save(records)
  }

  /// 最後まで書き込めた
  func recordSuccess(_ app: String, site: SiteHost? = nil) {
    var records = load()
    guard records[app.lowercased()]?.removeValue(forKey: Self.name(of: site)) != nil else {
      return
    }
    save(records)
  }

  /// 記録の中でのサイトの名前。ホスト名は保存せず、ハッシュだけを使う
  private static func name(of site: SiteHost?) -> String {
    guard let site else { return wholeApp }
    return SHA256.hash(data: Data(site.rawValue.utf8)).map { String(format: "%02x", $0) }.joined()
  }

  private func load() -> [String: [String: Entry]] {
    guard let data = defaults.data(forKey: Self.key) else { return [:] }
    return (try? JSONDecoder().decode([String: [String: Entry]].self, from: data)) ?? [:]
  }

  private func save(_ records: [String: [String: Entry]]) {
    guard let data = try? JSONEncoder().encode(records) else { return }
    defaults.set(data, forKey: Self.key)
  }
}
