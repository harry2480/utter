import Foundation
import Testing
import UtterAI
import UtterCore
import UtterPersistence
import UtterText

/// 翻訳ウィンドウの左の一覧から履歴を1件消す（TRN-12）。AX・ウィンドウ・クラウド AI・データベースは Stub に置き換え、ネットワークに出ない
@MainActor
struct TranslationHistoryDeleteTests {
  private static let target = InsertionTargetID(rawValue: "translated")
  private static let app = "com.example.chat"

  let log = InsertionLog()
  let field = FakeTextField(
    value: "Hello. Thanks.", selection: FieldSnapshot.Selection(location: 7, length: 7))
  let inspector = StubInspector(
    targets: [
      FocusedInsertionTarget(
        id: TranslationHistoryDeleteTests.target, app: TranslationHistoryDeleteTests.app,
        secureField: .off)
    ],
    recorded: TranslationHistoryDeleteTests.target)
  let presenter = StubTranslationPresenter()
  let sender = StubTranslationRequestSender()
  let history = StubTranslationHistory()

  private static let natural = TranslationCandidate(tone: .natural, text: "ありがとう。")

  init() {
    sender.events = { _ in
      [
        .finished(
          TranslationResult(
            candidates: [Self.natural], note: nil, backTranslation: nil, keyPhrases: [],
            usage: nil))
      ]
    }
  }

  private func coordinator(undoDelay: Duration = .zero) -> TranslationCoordinator {
    let coordinator = TranslationCoordinator(
      inspector: inspector, field: StubEditField(field: field, target: Self.target, log: log),
      permissions: StubPermissions(), clock: StubClock(log: log),
      detector: StubLanguageDetector(.language(.english)), presenter: presenter, sender: sender,
      speaker: StubTranslationSpeaker(), history: history,
      now: { Date(timeIntervalSince1970: 1_800_000_000) })
    coordinator.historyUndoDelay = undoDelay
    return coordinator
  }

  private static func entry(_ source: String, at seconds: TimeInterval = 1_700_000_000)
    -> TranslationHistoryEntry
  {
    TranslationHistoryEntry(
      createdAt: Date(timeIntervalSince1970: seconds), source: source,
      sourceLanguage: "en", target: "ja", candidates: [.init(tone: "natural", text: "訳")],
      note: nil)
  }

  private var lastList: TranslationHistoryList? {
    presenter.events.reversed().lazy.compactMap { event -> TranslationHistoryList? in
      if case .history(let list) = event { return list }
      return nil
    }.first
  }

  @Test("TRN-12: 一覧の件を消すと、すぐ一覧から外し、保存層からも消す。開いていない件なら画面はそのまま")
  func deletesListedEntry() async {
    let kept = Self.entry("Keep me.")
    let removed = Self.entry("Remove me.")
    history.seed(kept)
    history.seed(removed)
    let coordinator = coordinator()
    coordinator.openWindow()
    await coordinator.waitForHistory()
    coordinator.openHistory(kept.id)

    coordinator.deleteHistory(removed.id)
    #expect(lastList?.items.map(\.id) == [kept.id])
    await coordinator.waitForHistory()

    #expect(history.removedIDs == [removed.id])
    #expect(history.stored.map(\.id) == [kept.id])
    #expect(lastList?.items.map(\.id) == [kept.id])
    #expect(coordinator.content?.source == "Keep me.")
    #expect(sender.requests.isEmpty)
  }

  @Test("TRN-12: 保存層から消せなければ、一覧に戻してもう一度消せるようにする")
  func failedDeleteReturnsToList() async {
    let entry = Self.entry("Cannot remove.")
    history.seed(entry)
    history.removeSucceeds = false
    let coordinator = coordinator()
    coordinator.openWindow()
    await coordinator.waitForHistory()

    coordinator.deleteHistory(entry.id)
    #expect(lastList?.items.isEmpty == true)
    await coordinator.waitForHistory()

    #expect(history.removedIDs == [entry.id])
    #expect(lastList?.items.map(\.id) == [entry.id])

    history.removeSucceeds = true
    coordinator.deleteHistory(entry.id)
    await coordinator.waitForHistory()
    #expect(history.stored.isEmpty)
    #expect(lastList?.items.isEmpty == true)
  }

  @Test("TRN-12: 消すのも読み直すのも失敗したときも、消せなかった件を一覧に戻し、読めるようになれば開け、もう一度消せる")
  func failedDeleteAndLoadReturnsToList() async {
    let entry = Self.entry("Cannot remove or load.")
    history.seed(entry)
    let coordinator = coordinator()
    coordinator.openWindow()
    await coordinator.waitForHistory()

    history.removeSucceeds = false
    history.entriesSucceed = false
    coordinator.deleteHistory(entry.id)
    await coordinator.waitForHistory()
    #expect(lastList?.items.map(\.id) == [entry.id])

    // 読めるようになれば、押した件を読み直して開ける
    history.entriesSucceed = true
    coordinator.openHistory(entry.id)
    await coordinator.waitForHistory()
    #expect(coordinator.content?.source == "Cannot remove or load.")

    history.removeSucceeds = true
    coordinator.deleteHistory(entry.id)
    await coordinator.waitForHistory()
    #expect(history.stored.isEmpty)
    #expect(lastList?.items.isEmpty == true)
  }

  @Test("TRN-12: 消せなかった件も、読み直せた一覧（期限切れで保存層から消えた後）にないなら戻さない")
  func failedDeleteFollowsLoadedList() async {
    let entry = Self.entry("Expired.")
    history.seed(entry)
    let coordinator = coordinator()
    coordinator.openWindow()
    await coordinator.waitForHistory()

    history.removeSucceeds = false
    history.expire(entry.id)
    coordinator.deleteHistory(entry.id)
    await coordinator.waitForHistory()
    #expect(lastList?.items.isEmpty == true)
  }

  @Test("TRN-12: 消している間に全部消したら、消せなかった件も一覧に戻さない（読み直しに失敗しても）")
  func failedDeleteAfterRemoveAllStaysRemoved() async throws {
    let entry = Self.entry("Removed all.")
    history.seed(entry)
    let coordinator = coordinator()
    coordinator.openWindow()
    await coordinator.waitForHistory()

    history.removeSucceeds = false
    history.entriesSucceed = false
    coordinator.deleteHistory(entry.id)
    try history.removeAll()
    await coordinator.waitForHistory()
    #expect(lastList?.items.isEmpty == true)
  }

  @Test("TRN-12: 開いている件を消すと空の状態に戻し、後から保存し直さない")
  func deletingOpenEntryClearsWindow() async {
    let coordinator = coordinator()
    #expect(coordinator.begin() == nil)
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()
    let id = history.stored.first?.id ?? UUID()

    coordinator.deleteHistory(id)
    #expect(coordinator.content == nil)
    await coordinator.waitForHistory()

    #expect(history.stored.isEmpty)
    #expect(lastList?.items.isEmpty == true)
  }

  @Test("TRN-12: 消す前に積んでいた同じ件の保存は、消した後に書き込まない（消した件を生き返らせない）")
  func queuedWriteDoesNotResurrect() async {
    history.pausesWrites = true
    let coordinator = coordinator()
    #expect(coordinator.begin() == nil)
    await coordinator.waitForTranslation()
    // 書き込みを待たせている間に、一覧に出る前の件を消す
    let id = coordinator.activeHistoryIDForTesting ?? UUID()
    coordinator.deleteHistory(id)
    history.resumeWrites()
    await coordinator.waitForHistory()

    #expect(history.stored.isEmpty)
    #expect(history.removedIDs == [id])
  }

  @Test("TRN-12: 続けて消した件がどれも消せず読み直せなくても、更新の新しい順に戻す")
  func failedDeletesKeepOrder() async {
    let oldest = Self.entry("C", at: 1_700_000_000)
    let middle = Self.entry("B", at: 1_700_000_100)
    let newest = Self.entry("A", at: 1_700_000_200)
    history.seed(oldest)
    history.seed(middle)
    history.seed(newest)
    let coordinator = coordinator()
    coordinator.openWindow()
    await coordinator.waitForHistory()

    history.removeSucceeds = false
    history.entriesSucceed = false
    coordinator.deleteHistory(newest.id)
    coordinator.deleteHistory(middle.id)
    await coordinator.waitForHistory()
    #expect(lastList?.items.map(\.id) == [newest.id, middle.id, oldest.id])
  }

  @Test("TRN-12: 消す前に積んでいた同じ件の保存は書き込み、消せなかったときはその版を残す")
  func queuedWriteSurvivesFailedDelete() async {
    history.pausesWrites = true
    let coordinator = coordinator()
    #expect(coordinator.begin() == nil)
    await coordinator.waitForTranslation()
    let id = coordinator.activeHistoryIDForTesting ?? UUID()
    history.removeSucceeds = false
    coordinator.deleteHistory(id)
    history.resumeWrites()
    await coordinator.waitForHistory()

    #expect(history.stored.map(\.id) == [id])
    #expect(lastList?.items.map(\.id) == [id])
  }

  @Test("TRN-12: 同じ更新時刻の件を続けて消し、どれも消せなかったときも、保存層の並びに戻す")
  func failedDeletesKeepTieOrder() async {
    let a = Self.entry("A")
    let b = Self.entry("B")
    let c = Self.entry("C")
    history.seed(c)
    history.seed(b)
    history.seed(a)
    let coordinator = coordinator()
    coordinator.openWindow()
    await coordinator.waitForHistory()

    history.removeSucceeds = false
    history.entriesSucceed = false
    coordinator.deleteHistory(b.id)
    coordinator.deleteHistory(a.id)
    await coordinator.waitForHistory()
    #expect(lastList?.items.map(\.id) == [a.id, b.id, c.id])
  }

  @Test("TRN-12: 消せずに戻した後で全部消したら、読み直しに失敗しても一覧を空にする")
  func removeAllAfterRestoreClearsListOnFailedLoad() async throws {
    let entry = Self.entry("Restored then removed all.")
    history.seed(entry)
    let coordinator = coordinator()
    coordinator.openWindow()
    await coordinator.waitForHistory()

    history.removeSucceeds = false
    history.entriesSucceed = false
    coordinator.deleteHistory(entry.id)
    await coordinator.waitForHistory()
    #expect(lastList?.items.map(\.id) == [entry.id])

    try history.removeAll()
    coordinator.reloadHistory()
    await coordinator.waitForHistory()
    #expect(lastList?.items.isEmpty == true)
  }

  @Test("TRN-12・17: 回答の途中で開いている件を消し、消せなかったときは、届いた回答を保存して残す")
  func failedDeleteKeepsDeliveredAnswer() async {
    let coordinator = coordinator()
    #expect(coordinator.begin() == nil)
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()
    let id = coordinator.activeHistoryIDForTesting ?? UUID()
    sender.keepsFollowUpOpen = true
    sender.followUpEvents = { _ in [.partial("途中まで")] }
    #expect(coordinator.askFollowUp("もう少し詳しく"))
    for _ in 0..<200 where coordinator.content?.followUps.last?.answer != "途中まで" {
      await Task.yield()
    }

    history.removeSucceeds = false
    coordinator.deleteHistory(id)
    sender.openFollowUpStream?.finish()
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()

    #expect(history.stored.first?.followUps == [.init(question: "もう少し詳しく", answer: "途中まで")])
    #expect(lastList?.items.map(\.id) == [id])
  }

  @Test("TRN-12: 消した件は保存層からすぐ消し、数秒の間は「元に戻す」で書き直して一覧に戻せる")
  func undoRestoresEntry() async {
    let kept = Self.entry("Keep me.")
    let removed = Self.entry("Remove me.")
    history.seed(kept)
    history.seed(removed)
    let coordinator = coordinator(undoDelay: .seconds(60))
    coordinator.openWindow()
    await coordinator.waitForHistory()

    coordinator.deleteHistory(removed.id)
    #expect(lastList?.items.map(\.id) == [kept.id])
    #expect(lastList?.canUndoDeletion == true)
    await coordinator.waitForHistory()
    // 消した直後にアプリを終了しても戻らないよう、保存層からはすぐ消す
    #expect(history.removedIDs == [removed.id])
    #expect(history.stored.map(\.id) == [kept.id])

    coordinator.undoDeleteHistory()
    #expect(lastList?.canUndoDeletion == false)
    await coordinator.waitForHistory()
    #expect(Set(history.stored.map(\.id)) == [kept.id, removed.id])
    #expect(Set(lastList?.items.map(\.id) ?? []) == [kept.id, removed.id])
  }

  @Test("TRN-12・17: 回答の途中で開いている件を消して元に戻すと、届いた回答も含めて書き直す")
  func undoKeepsDeliveredAnswer() async {
    let coordinator = coordinator(undoDelay: .seconds(60))
    #expect(coordinator.begin() == nil)
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()
    let id = coordinator.activeHistoryIDForTesting ?? UUID()
    sender.keepsFollowUpOpen = true
    sender.followUpEvents = { _ in [.partial("途中まで")] }
    #expect(coordinator.askFollowUp("もう少し詳しく"))
    for _ in 0..<200 where coordinator.content?.followUps.last?.answer != "途中まで" {
      await Task.yield()
    }

    coordinator.deleteHistory(id)
    sender.openFollowUpStream?.finish()
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()
    coordinator.undoDeleteHistory()
    await coordinator.waitForHistory()

    #expect(history.stored.first?.followUps == [.init(question: "もう少し詳しく", answer: "途中まで")])
  }

  @Test("TRN-12: 全部消した後、一覧を読み直す前に古い行を消しても、元に戻せない。消した後に全部消したら「元に戻す」を消す")
  func undoRespectsRemoveAll() async throws {
    let stale = Self.entry("Stale.")
    history.seed(stale)
    let coordinator = coordinator(undoDelay: .seconds(60))
    coordinator.openWindow()
    await coordinator.waitForHistory()

    // 全部消した後に、読み直す前の一覧に残った行を消す
    try history.removeAll()
    coordinator.deleteHistory(stale.id)
    #expect(lastList?.canUndoDeletion == false)
    coordinator.undoDeleteHistory()
    await coordinator.waitForHistory()
    #expect(history.stored.isEmpty)

    // 消した後に全部消して読み直すと、「元に戻す」を消し、押しても一覧に戻さない
    let fresh = Self.entry("Fresh.")
    history.seed(fresh)
    coordinator.reloadHistory()
    await coordinator.waitForHistory()
    coordinator.deleteHistory(fresh.id)
    #expect(lastList?.canUndoDeletion == true)
    await coordinator.waitForHistory()
    try history.removeAll()
    coordinator.reloadHistory()
    await coordinator.waitForHistory()
    #expect(lastList?.canUndoDeletion == false)
    coordinator.undoDeleteHistory()
    #expect(lastList?.items.isEmpty == true)
    await coordinator.waitForHistory()
    #expect(history.stored.isEmpty)
  }

  @Test("TRN-12: 消せずに一覧へ戻した件には「元に戻す」を出さない")
  func failedDeleteHidesUndo() async {
    let entry = Self.entry("Cannot remove.")
    history.seed(entry)
    let coordinator = coordinator(undoDelay: .seconds(60))
    coordinator.openWindow()
    await coordinator.waitForHistory()

    history.removeSucceeds = false
    coordinator.deleteHistory(entry.id)
    #expect(lastList?.canUndoDeletion == true)
    await coordinator.waitForHistory()
    #expect(lastList?.items.map(\.id) == [entry.id])
    #expect(lastList?.canUndoDeletion == false)
  }

  @Test("TRN-12: 別の件を消す・閉じると、前に消した件は元に戻せなくなる。消した後に全部消していれば書き直さない")
  func undoExpires() async throws {
    let first = Self.entry("First.")
    let second = Self.entry("Second.")
    history.seed(first)
    history.seed(second)
    let coordinator = coordinator(undoDelay: .seconds(60))
    coordinator.openWindow()
    await coordinator.waitForHistory()

    // 1件目は2件目を消した時点で戻せなくなり、元に戻すと2件目だけが戻る（先頭に戻る）
    coordinator.deleteHistory(first.id)
    coordinator.deleteHistory(second.id)
    coordinator.undoDeleteHistory()
    await coordinator.waitForHistory()
    #expect(history.stored.map(\.id) == [second.id])
    #expect(lastList?.items.map(\.id) == [second.id])

    // 消した後に全部消していれば、書き直さない
    coordinator.deleteHistory(second.id)
    try history.removeAll()
    coordinator.undoDeleteHistory()
    await coordinator.waitForHistory()
    #expect(history.stored.isEmpty)

    let third = Self.entry("Third.")
    history.seed(third)
    coordinator.reloadHistory()
    await coordinator.waitForHistory()
    coordinator.deleteHistory(third.id)
    coordinator.close()
    coordinator.undoDeleteHistory()
    await coordinator.waitForHistory()
    #expect(history.stored.isEmpty)
  }
}
