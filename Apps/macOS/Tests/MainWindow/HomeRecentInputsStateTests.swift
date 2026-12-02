import Foundation
import Testing
import UtterCore
import UtterPersistence

/// ホームの最近の入力と録音ショートカットの案内（#328）
@MainActor
struct HomeRecentInputsStateTests {
  private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Tokyo") ?? .gmt
    return calendar
  }()

  private static let allowed = SensitiveInputPolicy().decide(
    SensitiveInputContext(secureField: .off, secureEventInput: .off, app: "com.example.editor"))

  private func date(day: Int, hour: Int, minute: Int) throws -> Date {
    try #require(
      calendar.date(
        from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute)))
  }

  private func entry(_ text: String, day: Int = 2, hour: Int = 9, minute: Int = 5) throws
    -> InputHistoryEntry
  {
    InputHistoryEntry(
      sessionID: SessionID(), text: text, createdAt: try date(day: day, hour: hour, minute: minute))
  }

  // MARK: - 録音ショートカットの案内

  @Test("割り当てていないときは「未設定」と出し、ボタンは「設定する」")
  func shortcutUnassigned() {
    let guide = HomeShortcutGuide(status: .unassigned)
    #expect(guide.shortcutText == "未設定")
    #expect(!guide.isAvailable)
    #expect(guide.actionTitle == "設定する")
  }

  @Test("登録できているときは表記と使い方を出し、ボタンは「変更する」")
  func shortcutActive() throws {
    let combination = try #require(ShortcutNotation.parse("ctrl+option+k"))
    let toggle = HomeShortcutGuide(
      status: .active(GlobalShortcutSetting(combination: combination, mode: .toggle)))
    #expect(toggle.shortcutText == "⌃⌥K")
    #expect(toggle.isAvailable)
    #expect(toggle.actionTitle == "変更する")
    #expect(toggle.detail == "押すと録音を始め、もう一度押すと止めます")

    let pushToTalk = HomeShortcutGuide(
      status: .active(GlobalShortcutSetting(modifierKey: .rightOption, mode: .pushToTalk)))
    #expect(pushToTalk.shortcutText == "右⌥")
    #expect(pushToTalk.detail == "押している間だけ録音します")
  }

  @Test("使えないときは表記と、メニューと同じ理由を出す")
  func shortcutUnavailable() throws {
    let combination = try #require(ShortcutNotation.parse("ctrl+option+k"))
    let reason = GlobalShortcutUnavailableReason.registrationFailed(.alreadyRegistered)
    let guide = HomeShortcutGuide(
      status: .unavailable(
        GlobalShortcutSetting(combination: combination, mode: .toggle), reason))
    #expect(guide.shortcutText == "⌃⌥K")
    #expect(!guide.isAvailable)
    #expect(guide.actionTitle == "変更する")
    #expect(guide.detail == "使えません：\(GlobalShortcutStatusText.reasonText(reason))")
  }

  // MARK: - 最近の入力

  @Test("入力履歴が無効なときは、履歴を出さない状態になる")
  func historyDisabled() {
    #expect(
      HomeRecentInputsState(status: .historyDisabled, calendar: calendar) == .historyDisabled)
  }

  @Test("新しい順のまま、5件までにする")
  func limitsToFive() throws {
    let entries = try (0..<7).map { try entry("入力\($0)", minute: 59 - $0) }
    let state = HomeRecentInputsState(status: .recent(entries), calendar: calendar)
    guard case .recent(let inputs) = state else {
      Issue.record("履歴ありの状態にならない: \(state)")
      return
    }
    #expect(inputs.count == HomeRecentInputsState.limit)
    #expect(inputs.map(\.text) == ["入力0", "入力1", "入力2", "入力3", "入力4"])
    #expect(inputs.map(\.id) == entries.prefix(5).map(\.sessionID))
  }

  @Test("日時は「月日 時:分」で、分は2桁にする。VoiceOver では日時と本文を続けて読む")
  func timeText() throws {
    let input = HomeRecentInput(
      entry: try entry("こんにちは", day: 2, hour: 9, minute: 5), calendar: calendar)
    #expect(input.timeText == "12月2日 9:05")
    #expect(input.accessibilityLabel == "12月2日 9:05、こんにちは")
  }

  @Test("有効で履歴がまだないときは空の一覧になる")
  func emptyHistory() {
    #expect(HomeRecentInputsState(status: .recent([]), calendar: calendar) == .recent([]))
  }

  @Test("文字列表現には本文を出さない")
  func descriptionHidesText() throws {
    let input = HomeRecentInput(entry: try entry("秘密の本文"), calendar: calendar)
    #expect(!String(describing: input).contains("秘密の本文"))
    #expect(!String(reflecting: input).contains("秘密の本文"))
  }

  @Test("読み込みの結果を状態にする。読めなければ失敗の状態")
  func modelReload() async throws {
    let first = try entry("一件目")
    let results = Results([.success(.recent([first])), .failure(CancellationError())])
    let model = HomeRecentInputsModel(calendar: calendar) { try results.next() }
    #expect(model.state == .loading)

    await model.reload()
    #expect(model.state == .recent([HomeRecentInput(entry: first, calendar: calendar)]))

    await model.reload()
    #expect(model.state == .failed)
  }

  @Test("画面を離れたら本文を手放し、離れる前に始めた読み込みの結果も出さない")
  func closeDropsTexts() async throws {
    let gate = Gate()
    let results = Results([.success(.recent([try entry("一件目")]))])
    let model = HomeRecentInputsModel(calendar: calendar) {
      let result = try results.next()
      await gate.wait()
      return result
    }
    let loading = Task { await model.reload() }
    await gate.waitUntilWaiting()
    model.close()
    gate.open()
    await loading.value
    #expect(model.state == .loading)
  }

  @Test("入力履歴に保存した本文を新しい順に読む。履歴を無効にした後は出さない")
  func readsFromStore() async throws {
    let database = try UtterDatabase.inMemory()
    let store = InputHistoryStore(database: database)
    let allowed = Self.allowed
    try store.record(
      "古い入力", session: SessionID(), at: try date(day: 1, hour: 8, minute: 0),
      historyEnabled: { true }, sensitivity: { allowed })
    try store.record(
      "新しい入力", session: SessionID(), at: try date(day: 2, hour: 21, minute: 30),
      historyEnabled: { true }, sensitivity: { allowed })

    let enabled = Flag(true)
    let model = HomeRecentInputsModel(calendar: calendar) {
      guard enabled.value else { return .historyDisabled }
      return .recent(try store.entries(limit: HomeRecentInputsState.limit))
    }
    await model.reload()
    guard case .recent(let inputs) = model.state else {
      Issue.record("履歴ありの状態にならない: \(model.state)")
      return
    }
    #expect(inputs.map(\.text) == ["新しい入力", "古い入力"])
    #expect(inputs.map(\.timeText) == ["12月2日 21:30", "12月1日 8:00"])

    enabled.value = false
    await model.reload()
    #expect(model.state == .historyDisabled)
  }
}

/// 読み込みのたびに順に返す結果
@MainActor
private final class Results {
  private var results: [Result<HomeRecentInputsStatus, any Error>]

  init(_ results: [Result<HomeRecentInputsStatus, any Error>]) {
    self.results = results
  }

  func next() throws -> HomeRecentInputsStatus {
    try results.removeFirst().get()
  }
}

@MainActor
private final class Flag {
  var value: Bool

  init(_ value: Bool) {
    self.value = value
  }
}

/// 読み込みを止めておく
@MainActor
private final class Gate {
  private var waiter: CheckedContinuation<Void, Never>?
  private var waitingObservers: [CheckedContinuation<Void, Never>] = []

  func wait() async {
    await withCheckedContinuation { continuation in
      waiter = continuation
      for observer in waitingObservers { observer.resume() }
      waitingObservers = []
    }
  }

  func waitUntilWaiting() async {
    if waiter != nil { return }
    await withCheckedContinuation { waitingObservers.append($0) }
  }

  func open() {
    waiter?.resume()
    waiter = nil
  }
}
