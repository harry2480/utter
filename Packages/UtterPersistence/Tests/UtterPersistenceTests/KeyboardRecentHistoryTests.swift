import Foundation
import Synchronization
import Testing
import UtterCore

@testable import UtterPersistence

/// キーボードに出す最近の履歴（iOS-HIST-04, iAC-20, #294）
struct KeyboardRecentHistoryTests {
  private let now = Date(timeIntervalSince1970: 1_800_000_000)
  private let day: TimeInterval = 24 * 60 * 60

  private func entry(
    _ text: String, ago: TimeInterval, outcome: InputHistoryRefinementOutcome? = .refined
  ) -> InputHistoryEntry {
    InputHistoryEntry(
      sessionID: SessionID(), text: text, createdAt: now.addingTimeInterval(-ago),
      rawText: outcome == .refined ? "raw-" + text : nil, refinementOutcome: outcome)
  }

  @Test("整形できた履歴だけを、新しい順に最新20件まで書く。認識したままの文は書かない")
  func buildsFromRefinedEntries() {
    var history = (0..<25).map { entry("文\($0)", ago: TimeInterval($0) * 60) }
    history.insert(entry("整形できなかった", ago: 1, outcome: .notRefined), at: 0)
    history.insert(entry("Raw", ago: 2, outcome: .raw), at: 0)
    let entries = KeyboardRecentHistory.entries(
      from: history, retention: .thirtyDays, now: now)
    #expect(entries.count == KeyboardRecentHistory.maximumCount)
    #expect(entries.first?.text == "文0")
    #expect(entries.allSatisfy { !$0.text.hasPrefix("raw-") && $0.text.hasPrefix("文") })
  }

  @Test("期限は本体で消す境目と同じ数え方")
  func expiryMatchesCutoff() {
    let created = now.addingTimeInterval(-3 * day)
    for retention in InputHistoryRetention.allCases {
      guard let expiry = retention.expiry(of: created), let cutoff = retention.cutoff(at: expiry)
      else {
        #expect(retention == .unlimited)
        continue
      }
      #expect(cutoff == created)
    }
  }

  @Test("期限は保存期間から決め、すでに過ぎた件は書かない。無期限なら期限なし")
  func expiry() {
    let history = [entry("新しい", ago: day), entry("古い", ago: 8 * day)]
    let week = KeyboardRecentHistory.entries(from: history, retention: .sevenDays, now: now)
    #expect(week.map(\.text) == ["新しい"])
    #expect(week.first?.expiresAt == now.addingTimeInterval(6 * day))
    let unlimited = KeyboardRecentHistory.entries(
      from: history, retention: .unlimited, now: now)
    #expect(unlimited.count == 2)
    #expect(unlimited.allSatisfy { $0.expiresAt == nil })
  }

  @Test("読むときは期限を過ぎていない件だけを新しい順に出す")
  func availableEntries() {
    let old = KeyboardRecentHistory.Entry(
      sessionID: SessionID(), createdAt: now.addingTimeInterval(-100), expiresAt: now,
      text: "期限切れ")
    let fresh = KeyboardRecentHistory.Entry(
      sessionID: SessionID(), createdAt: now.addingTimeInterval(-10), expiresAt: nil, text: "新")
    let history = KeyboardRecentHistory(revision: 1, entries: [old, fresh])
    #expect(history.availableEntries(at: now).map(\.text) == ["新"])
  }

  @Test("文字列表現に本文を出さない")
  func descriptionHidesText() {
    let history = KeyboardRecentHistory(
      revision: 1,
      entries: [.init(sessionID: SessionID(), createdAt: now, expiresAt: nil, text: "秘密の本文")])
    #expect(!String(describing: history).contains("秘密"))
    #expect(!String(describing: history.entries[0]).contains("秘密"))
    #expect(!String(reflecting: history.entries[0]).contains("秘密"))
  }
}

/// App Group のファイル（#294）
struct KeyboardRecentHistoryStoreTests {
  private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
    "KeyboardRecentHistoryStoreTests-\(UUID().uuidString)")

  private func entry(_ text: String) -> KeyboardRecentHistory.Entry {
    .init(sessionID: SessionID(), createdAt: Date(), expiresAt: nil, text: text)
  }

  @Test("書き直すたびに revision を進め、読めば同じ内容になる。消せば読めない")
  func roundTrip() async throws {
    let store = KeyboardRecentHistoryStore(directory: directory)
    #expect(try await store.load() == nil)
    let first = try await store.replace([entry("一")])
    #expect(first.revision == 1)
    let second = try await store.replace([entry("二")])
    #expect(second.revision == 2)
    #expect(try await store.load()?.entries.map(\.text) == ["二"])
    try await store.delete()
    #expect(try await store.load() == nil)
    try await store.delete()
  }

  @Test("書いたディレクトリは端末のバックアップから除外する")
  func excludedFromBackup() async throws {
    let store = KeyboardRecentHistoryStore(directory: directory)
    try await store.replace([entry("一")])
    let values = try directory.resourceValues(forKeys: [.isExcludedFromBackupKey])
    #expect(values.isExcludedFromBackup == true)
  }

  @Test("比較交換: 読んだときの revision が違えば書かない")
  func compareAndSwap() async throws {
    let store = KeyboardRecentHistoryStore(directory: directory)
    try await store.replace([entry("一")], expectedRevision: nil)
    await #expect(throws: SharedResultStoreError.revisionConflict) {
      try await store.replace([entry("二")], expectedRevision: nil)
    }
    #expect(try await store.load()?.entries.map(\.text) == ["一"])
    try await store.replace([entry("二")], expectedRevision: 1)
    #expect(try await store.load()?.revision == 2)
  }

  @Test("一度も書いていなければ、消すときにディレクトリもロックのファイルも作らない")
  func deleteWithoutFileCreatesNothing() async throws {
    let store = KeyboardRecentHistoryStore(directory: directory)
    try await store.delete()
    #expect(!FileManager.default.fileExists(atPath: directory.path))
  }

  @Test("壊れたファイルは読めない（キーボードは入口を出さない）")
  func corrupted() async throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try Data("{".utf8).write(to: directory.appendingPathComponent("history.json"))
    let store = KeyboardRecentHistoryStore(directory: directory)
    await #expect(throws: SharedResultStoreError.corruptedResult) { try await store.load() }
    // 壊れていても本体アプリは書き直せる
    try await store.replace([entry("一")])
    #expect(try await store.load()?.entries.count == 1)
  }
}

/// キーボードの「履歴」の入口と挿入（#294）
@MainActor
struct KeyboardRecentHistoryPickerTests {
  private let now = Date(timeIntervalSince1970: 1_800_000_000)

  /// 入れた本文を数え、決めた確認結果を返す。入れている途中で止められる
  final class CountingInserter: SharedResultTextInserter {
    private let inserted = Mutex<[String]>([])
    let confirmation: SharedResultInsertionConfirmation
    let gate: (@Sendable () async -> Void)?

    init(
      confirmation: SharedResultInsertionConfirmation = .confirmed,
      gate: (@Sendable () async -> Void)? = nil
    ) {
      self.confirmation = confirmation
      self.gate = gate
    }

    var insertedTexts: [String] { inserted.withLock { $0 } }

    func insert(
      _ text: String, isStillTarget: @escaping SharedResultInsertionTargetCheck
    ) async -> SharedResultInsertionConfirmation {
      guard await isStillTarget() else { return .unknown }
      inserted.withLock { $0.append(text) }
      await gate?()
      return confirmation
    }
  }

  private func history(_ entries: [KeyboardRecentHistory.Entry]) -> KeyboardRecentHistory {
    KeyboardRecentHistory(revision: 1, entries: entries)
  }

  private func entry(_ text: String, expiresAt: Date? = nil) -> KeyboardRecentHistory.Entry {
    .init(sessionID: SessionID(), createdAt: now, expiresAt: expiresAt, text: text)
  }

  @Test("入口はフルアクセスがあり、制限のない入力欄で、期限内の件があるときだけ出す")
  func showsEntry() {
    let available = history([entry("一")])
    #expect(
      KeyboardRecentHistoryPicker.showsEntry(
        history: available, hasFullAccess: true, restrictions: [], at: now))
    #expect(
      !KeyboardRecentHistoryPicker.showsEntry(
        history: available, hasFullAccess: false, restrictions: [], at: now))
    #expect(
      !KeyboardRecentHistoryPicker.showsEntry(
        history: available, hasFullAccess: true, restrictions: [.secureTextEntry], at: now))
    #expect(
      !KeyboardRecentHistoryPicker.showsEntry(
        history: nil, hasFullAccess: true, restrictions: [], at: now))
    #expect(
      !KeyboardRecentHistoryPicker.showsEntry(
        history: history([entry("切れ", expiresAt: now)]), hasFullAccess: true, restrictions: [],
        at: now))
    #expect(
      KeyboardRecentHistoryPicker.entries(
        history: available, hasFullAccess: true, restrictions: [.secureTextEntry], at: now
      ).isEmpty)
  }

  @Test("受け付けた件を入れ終えるまでは、次の選択を同期的に断る（挿入が中断しなくても二重に入れない）")
  func acceptsOnce() async {
    let inserter = CountingInserter()
    let picker = KeyboardRecentHistoryPicker(inserter: inserter)
    let target = entry("一")
    #expect(picker.accept(target, at: now) == nil)
    #expect(picker.isInserting)
    // 続けて押された（最初の挿入がまだ始まっていない）
    #expect(picker.accept(target, at: now) == .busy)
    #expect(await picker.insert(target) { true } == .inserted)
    #expect(inserter.insertedTexts == ["一"])
    #expect(!picker.isInserting)
    #expect(picker.accept(target, at: now) == nil)
  }

  @Test("入ったかを確かめられなければ、確かめられないと返し、やり直さない")
  func unconfirmed() async {
    let inserter = CountingInserter(confirmation: .unknown)
    let picker = KeyboardRecentHistoryPicker(inserter: inserter)
    let target = entry("一")
    #expect(picker.accept(target, at: now) == nil)
    #expect(await picker.insert(target) { true } == .unconfirmed)
    #expect(inserter.insertedTexts == ["一"])
  }

  @Test("選んだ時点で期限を過ぎていれば受け付けない。表示が変わっていれば入れない")
  func skipsExpiredOrStale() async {
    let inserter = CountingInserter()
    let picker = KeyboardRecentHistoryPicker(inserter: inserter)
    #expect(picker.accept(entry("切れ", expiresAt: now), at: now) == .expired)
    #expect(!picker.isInserting)
    let target = entry("一")
    #expect(picker.accept(target, at: now) == nil)
    #expect(await picker.insert(target) { false } == .unconfirmed)
    #expect(inserter.insertedTexts.isEmpty)
    #expect(!picker.isInserting)
  }
}

/// 「キーボードに履歴を出す」の設定と、履歴の画面からの変更（#294）
@MainActor
struct KeyboardHistorySettingTests {
  private final class Suite {
    let name = "utter.tests.KeyboardHistorySetting.\(UUID().uuidString)"
    let defaults: UserDefaults
    init() throws {
      defaults = try #require(UserDefaults(suiteName: name))
    }
    deinit { defaults.removePersistentDomain(forName: name) }
  }

  @Test("既定はオフ。履歴がオフなら選べず、履歴をオフにすると一緒にオフになる")
  func linkedToHistory() {
    var settings = AppSettings()
    #expect(!settings.keyboardHistoryEnabled)
    settings.keyboardHistoryEnabled = true
    #expect(!settings.keyboardHistoryEnabled)
    settings.historyEnabled = true
    settings.keyboardHistoryEnabled = true
    #expect(settings.keyboardHistoryEnabled)
    settings.historyEnabled = false
    #expect(!settings.keyboardHistoryEnabled)
    settings.historyEnabled = true
    #expect(!settings.keyboardHistoryEnabled)
  }

  @Test("保存値が履歴オフ・キーボードオンでも、読むとオフ。保存値がなければオフ")
  func decodesConsistently() throws {
    let base = try JSONEncoder().encode(AppSettings())
    var object = try #require(JSONSerialization.jsonObject(with: base) as? [String: Any])
    object["historyEnabled"] = false
    object["keyboardHistoryEnabled"] = true
    var decoded = try JSONDecoder().decode(
      AppSettings.self, from: JSONSerialization.data(withJSONObject: object))
    #expect(!decoded.keyboardHistoryEnabled)
    object["historyEnabled"] = true
    object.removeValue(forKey: "keyboardHistoryEnabled")
    decoded = try JSONDecoder().decode(
      AppSettings.self, from: JSONSerialization.data(withJSONObject: object))
    #expect(decoded.historyEnabled)
    #expect(!decoded.keyboardHistoryEnabled)
    object["keyboardHistoryEnabled"] = true
    decoded = try JSONDecoder().decode(
      AppSettings.self, from: JSONSerialization.data(withJSONObject: object))
    #expect(decoded.keyboardHistoryEnabled)
  }

  @Test("保存して読み直しても同じ。保存値がなければオフ")
  func persists() throws {
    let suite = try Suite()
    let store = AppSettingsStore(defaults: suite.defaults)
    #expect(!store.load().keyboardHistoryEnabled)
    var settings = store.load()
    settings.historyEnabled = true
    settings.keyboardHistoryEnabled = true
    try store.save(settings)
    #expect(store.load().keyboardHistoryEnabled)
  }

  @Test("画面で変えると保存し、変更を知らせる。履歴を無効にすると画面でもオフになる。検索では知らせない")
  func screenModel() async throws {
    let suite = try Suite()
    let store = AppSettingsStore(defaults: suite.defaults)
    var changes = 0
    let model = InputHistoryScreenModel(
      settingsStore: store, historyStore: InputHistoryStore(database: try UtterDatabase.inMemory()),
      managesKeyboardHistory: true, onHistoryChanged: { changes += 1 })
    await model.open()
    #expect(model.keyboardHistoryEnabled == false)
    await model.enable()
    await model.setKeyboardHistoryEnabled(true)
    #expect(model.keyboardHistoryEnabled == true)
    #expect(store.load().keyboardHistoryEnabled)
    let beforeSearch = changes
    await model.search("あ")
    #expect(changes == beforeSearch)
    await model.disable()
    #expect(model.keyboardHistoryEnabled == false)
    #expect(!store.load().keyboardHistoryEnabled)
    #expect(changes == beforeSearch + 1)
  }

  @Test("「キーボードに履歴を出す」を扱わない画面（macOS）では変えない")
  func macOSIgnores() async throws {
    let suite = try Suite()
    let store = AppSettingsStore(defaults: suite.defaults)
    let model = InputHistoryScreenModel(
      settingsStore: store, historyStore: InputHistoryStore(database: try UtterDatabase.inMemory()))
    await model.open()
    await model.enable()
    await model.setKeyboardHistoryEnabled(true)
    #expect(!store.load().keyboardHistoryEnabled)
    #expect(model.keyboardHistoryEnabled == nil)
  }
}
