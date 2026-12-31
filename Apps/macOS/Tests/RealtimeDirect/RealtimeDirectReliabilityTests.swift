import Foundation
import Testing
import UtterCore

@MainActor
struct RealtimeDirectReliabilityTests {
  private static let app = "com.example.Editor"
  private let defaults: UserDefaults
  private var date = Date(timeIntervalSince1970: 1_000_000)

  init() throws {
    let name = "RealtimeDirectReliabilityTests-\(UUID().uuidString)"
    defaults = try #require(UserDefaults(suiteName: name))
    defaults.removePersistentDomain(forName: name)
  }

  private func store(after interval: TimeInterval = 0) -> RealtimeDirectReliabilityStore {
    let date = date.addingTimeInterval(interval)
    return RealtimeDirectReliabilityStore(defaults: defaults, now: { date })
  }

  @Test("AC-15: 途中でやめた回が続いたアプリだけ、Realtime Direct を使わない（大文字小文字は区別しない）")
  func excludesAfterConsecutiveFailures() {
    let store = store()
    store.recordFailure(Self.app)
    #expect(!store.isUnreliable(Self.app))
    store.recordFailure(Self.app)
    #expect(store.isUnreliable("COM.example.editor"))
    #expect(!store.isUnreliable("com.example.other"))
    // 起動し直しても覚えている
    #expect(self.store().isUnreliable(Self.app))
  }

  @Test("AC-15: サイトを読めたときはサイトごとに覚え、同じアプリのほかのサイトと、サイトを読めない回には当てない")
  func remembersPerSite() throws {
    let store = store()
    let site = try #require(SiteHost(host: "editor.example.com"))
    let other = try #require(SiteHost(host: "chat.example.com"))
    #expect(!store.hasRecords(for: Self.app))
    store.recordFailure(Self.app, site: site)
    store.recordFailure(Self.app, site: site)

    #expect(store.hasRecords(for: Self.app))
    #expect(store.isUnreliable(Self.app, site: site))
    #expect(!store.isUnreliable(Self.app, site: other))
    #expect(!store.isUnreliable(Self.app))
    // ホスト名そのものは保存しない
    let saved = defaults.dictionaryRepresentation().values.compactMap { $0 as? Data }
    #expect(!saved.contains { String(decoding: $0, as: UTF8.self).contains("example.com") })
    store.recordSuccess(Self.app, site: site)
    #expect(!store.isUnreliable(Self.app, site: site))
  }

  @Test("AC-15: 最後まで書き込めたら、それまでの回数を数え直す")
  func successClearsFailures() {
    let store = store()
    store.recordFailure(Self.app)
    store.recordSuccess(Self.app)
    store.recordFailure(Self.app)
    #expect(!store.isUnreliable(Self.app))
  }

  @Test("AC-15: 最後にやめてから期間が過ぎたらもう一度試し、またやめたらすぐに使わない")
  func retriesAfterRetention() {
    store().recordFailure(Self.app)
    store().recordFailure(Self.app)
    let later = store(after: RealtimeDirectReliabilityStore.retention + 1)
    #expect(!later.isUnreliable(Self.app))
    later.recordFailure(Self.app)
    #expect(later.isUnreliable(Self.app))
  }
}
