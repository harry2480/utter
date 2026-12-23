import Foundation
import Synchronization
import UtterCore
import UtterPersistence

/// 録音セッションが、確保した結果を入力履歴へ渡す口（iOS-HIST-02）。本番は `MainAppInputHistory`
@MainActor
public protocol InputHistoryRecording: AnyObject {
  /// 挿入か「入っていた」を待ってから保存する録音（「閉じても録音を続ける」でキーボードが離れた録音, iAC-21）を、
  /// 結果を保存する前に知らせる。キーボードが控えを書けるよう、待っている印を App Group に書く
  func prepareToWaitForInsertion(_ sessionID: SessionID)
  /// 結果を確保した時点で呼ぶ（共有結果に保存した・整形できず認識したままの文を画面に残した）。
  /// 取り消した・捨てた録音では呼ばない。
  /// - Parameter waitsForInsertion: 挿入か「入っていた」を待ってから保存するか
  func resultSecured(_ candidate: InputHistoryCandidate, waitsForInsertion: Bool)
  /// 挿入を待っている結果を、声で直す・手で直すで新しいセッションの結果に置き換えた。
  /// 新しいセッションの控えが届いたら、元の発話の内容を保存する（直した結果は新しい履歴にしない）
  func resultReplaced(_ original: SessionID, by replacement: SessionID)
  /// `prepareToWaitForInsertion` を知らせた録音が終わった（保存した・失敗した・取り消した）。
  /// 挿入を待つ結果にならなかったなら、待っている印を消す
  func stopWaitingForInsertion(_ sessionID: SessionID)
  /// 保存を待っている履歴を、キーボードが書いた控えに従って保存するか捨てる。起動時・前面に戻ったとき・待機中に定期的に呼ぶ
  func settle() async
}

/// 履歴に渡す結果（iOS-HIST-02）。音声は持たない。
public struct InputHistoryCandidate: Hashable, Sendable {
  public let sessionID: SessionID
  /// 整形できたなら整形後の文、できなかったなら認識したままの文
  public let text: String
  /// 整形できたときの、認識したままの文
  public let rawText: String?
  public let refinementOutcome: InputHistoryRefinementOutcome
  /// 結果を確保した時刻。履歴の日時にする
  public let securedAt: Date

  public init(
    sessionID: SessionID, text: String, rawText: String?,
    refinementOutcome: InputHistoryRefinementOutcome, securedAt: Date
  ) {
    self.sessionID = sessionID
    self.text = text
    self.rawText = refinementOutcome == .refined ? rawText : nil
    self.refinementOutcome = refinementOutcome
    self.securedAt = securedAt
  }
}

// 本文をログに出さないよう、文字列表現とリフレクションには区分と文字数だけを出す。
extension InputHistoryCandidate: CustomStringConvertible, CustomReflectable {
  public var description: String {
    "InputHistoryCandidate(outcome: \(refinementOutcome.rawValue), length: \(text.count))"
  }

  public var customMirror: Mirror {
    Mirror(
      self,
      children: [
        "outcome": refinementOutcome, "length": text.count, "rawLength": rawText?.count as Any,
      ])
  }
}

/// iOS の本体アプリの入力履歴（iOS-HIST-01〜03・05, iAC-19・21）。
///
/// - 履歴は専用のデータベースのファイル（`InputHistoryDatabaseOpener`）に置き、App Group には置かない。
///   ファイルは1つの接続だけで開き、記録と画面で同じ接続・同じ全削除の世代（`removalGate`）を使う
/// - 結果を確保した時点（`resultSecured`）に、設定で履歴が有効なときだけ保存する。保存の直前と書き込みの中で設定を読み直し、
///   オフにした後・全削除の後に書き込まない（macOS の `InputHistoryRecorder` と同じ）。保存の前に期間を過ぎた履歴を消す
/// - 「閉じても録音を続ける」でキーボードが離れた録音の結果は、移った先が制限のある入力欄だった可能性があるため、
///   キーボードが挿入を確かめたか「入っていた」を選んだ控え（`SharedResultInsertionReceiptStore`）が届くまで、
///   このプロセスのメモリにだけ持って保存を待つ。キーボードが控えを書くのは、ここが待っている印を書いたセッションだけ。
///   声で直す・手で直すで置き換えた結果は、新しいセッションの控えを元の発話の控えとして受け付ける。
///   共有結果が期限切れ・削除（控えなし）になったら捨てる。アプリが終了したら待っていた結果は保存しない（保存しないほうに倒す）
/// - 保存に失敗しても録音には影響させず、本文はログに出さない
@MainActor
public final class MainAppInputHistory: InputHistoryRecording {
  /// 挿入を待っている結果
  private struct Pending {
    let candidate: InputHistoryCandidate
    /// 結果を確保した時点の全削除の世代
    let generation: InputHistoryRemovalGate.Generation
    /// いま挿入を待っている共有結果のセッション。直したら置き換えた先になる
    var current: SessionID
    /// 共有結果が見つからなくなった時刻（控えが遅れて届く間は待つ）
    var missingSince: Date?
  }

  /// 全削除の世代。記録と画面で共有する
  public let removalGate = InputHistoryRemovalGate()

  private let settingsStore: AppSettingsStore
  private let loadSettings: @Sendable () -> AppSettings
  private let database: @Sendable () throws -> UtterDatabase
  private let sharedResults: SharedResultStore?
  private let receipts: SharedResultInsertionReceiptStore?
  private let now: @Sendable () -> Date
  private let missingGracePeriod: TimeInterval
  /// キーボードに出す最近の履歴の書き出し（iOS-HIST-04）。App Group を使えないときは `nil`
  private let keyboardHistory: KeyboardRecentHistoryPublisher?
  /// 挿入を待っている結果。キーは元の発話のセッション
  private var pending: [SessionID: Pending] = [:]
  /// 待っている印を書いたが、まだ結果を確保していない録音
  private var preparing: Set<SessionID> = []
  /// 保存を受け付けた順に1つずつ書く
  private var lastWrite: Task<Void, Never>?
  /// 印・控えの書き込みと削除を受け付けた順に1つずつ行う
  private var lastReceiptOperation: Task<Void, Never>?
  private var model: InputHistoryScreenModel?

  /// - Parameters:
  ///   - settingsStore: 画面で履歴の有効・無効と保存期間を読み書きする保存先
  ///   - loadSettings: メインスレッドの外（書き込みの中）で最新の設定を読む。`settingsStore` と同じ保存先を読む
  ///   - database: 履歴のデータベース。最初に使うときにメインスレッドの外で呼ぶ（`InputHistoryDatabaseOpener`）
  ///   - sharedResults: 共有結果（挿入を待っている結果が残っているかを見る）。`nil` なら挿入を待つ結果を保存しない
  ///   - receipts: 待っている印と、キーボードが書く入れた結果の控え（App Group）。`nil` なら挿入を待つ結果を保存しない
  ///   - missingGracePeriod: 共有結果が見つからなくなってから、控えが届くのを待つ時間（秒）
  ///   - keyboardHistory: キーボードに出す最近の履歴の書き出し。履歴の保存・起動時の整理・画面の操作のたびに書き直す
  public init(
    settingsStore: AppSettingsStore,
    loadSettings: @escaping @Sendable () -> AppSettings,
    database: @escaping @Sendable () throws -> UtterDatabase,
    sharedResults: SharedResultStore?,
    receipts: SharedResultInsertionReceiptStore?,
    now: @escaping @Sendable () -> Date = { Date() },
    missingGracePeriod: TimeInterval = 30,
    keyboardHistory: KeyboardRecentHistoryPublisher? = nil
  ) {
    self.settingsStore = settingsStore
    self.loadSettings = loadSettings
    self.database = database
    self.sharedResults = sharedResults
    self.receipts = receipts
    self.now = now
    self.missingGracePeriod = missingGracePeriod
    self.keyboardHistory = keyboardHistory
  }

  /// キーボードに出す最近の履歴を書き直す。前面に戻ったときに呼ぶ（前の書き出しに失敗していても、ここで直す）
  public func refreshKeyboardHistory() {
    keyboardHistory?.refresh()
  }

  /// キーボードに最近の履歴を出せるビルド（App Group を使える）か
  public var offersKeyboardHistory: Bool { keyboardHistory != nil }

  /// 挿入を待っている結果の数（本文は出さない）
  public var pendingCount: Int { pending.count }

  /// 控えを読めない（App Group を使えない）なら、挿入を確かめられないため挿入を待つ結果は保存しない
  private var canWaitForInsertion: Bool { sharedResults != nil && receipts != nil }

  public func prepareToWaitForInsertion(_ sessionID: SessionID) {
    guard canWaitForInsertion, loadSettings().historyEnabled else { return }
    preparing.insert(sessionID)
    enqueueReceiptOperation { try? await $0.expect(sessionID) }
  }

  public func resultSecured(_ candidate: InputHistoryCandidate, waitsForInsertion: Bool) {
    let wasPreparing = preparing.remove(candidate.sessionID) != nil
    guard loadSettings().historyEnabled else { return }
    let generation = removalGate.current
    guard waitsForInsertion else {
      enqueueSave(candidate, generation: generation)
      return
    }
    guard canWaitForInsertion else { return }
    let sessionID = candidate.sessionID
    pending[sessionID] = Pending(
      candidate: candidate, generation: generation, current: sessionID)
    if !wasPreparing {
      enqueueReceiptOperation { try? await $0.expect(sessionID) }
    }
  }

  public func resultReplaced(_ original: SessionID, by replacement: SessionID) {
    guard let key = pending.first(where: { $0.value.current == original })?.key else { return }
    pending[key]?.current = replacement
    pending[key]?.missingSince = nil
    // 置き換えた先を待ち、元の印は消す
    enqueueReceiptOperation { receipts in
      try? await receipts.expect(replacement)
      try? await receipts.remove([original])
    }
  }

  public func stopWaitingForInsertion(_ sessionID: SessionID) {
    guard preparing.remove(sessionID) != nil else { return }
    guard !pending.values.contains(where: { $0.current == sessionID }) else { return }
    enqueueReceiptOperation { try? await $0.remove([sessionID]) }
  }

  public func settle() async {
    await lastReceiptOperation?.value
    let receiptIDs = (try? await receipts?.sessionIDs()) ?? []
    // 履歴をオフにしていたら、待っている結果を持ち続けない
    if !loadSettings().historyEnabled {
      pending.removeAll()
      preparing.removeAll()
    }
    for sessionID in receiptIDs {
      guard let key = pending.first(where: { $0.value.current == sessionID })?.key,
        let entry = pending.removeValue(forKey: key)
      else { continue }
      enqueueSave(entry.candidate, generation: entry.generation)
    }
    await dropAbandonedPending()
    // 控えを読むのは本体アプリだけのため、読んだ控えは（待っていない結果のものも）消す。
    // 待っていない（捨てた・前の起動の）印も消す
    let expected = (try? await receipts?.expectedSessionIDs()) ?? []
    // 読んだ後に待ち始めた録音の印を消さないよう、待っているものは読み終えてから決める
    let waiting = preparing.union(pending.values.map(\.current))
    let stale = receiptIDs.union(expected).subtracting(waiting)
    if !stale.isEmpty {
      enqueueReceiptOperation { try? await $0.remove(stale) }
      await lastReceiptOperation?.value
    }
  }

  /// 共有結果が期限切れになった・控えのないまま消えた（「消す」・期限切れ）結果を捨てる
  private func dropAbandonedPending() async {
    guard let sharedResults else {
      pending.removeAll()
      return
    }
    for key in Array(pending.keys) {
      guard let sessionID = pending[key]?.current else { continue }
      let loaded: SharedResult?
      do {
        loaded = try await sharedResults.load(sessionID: sessionID)
      } catch {
        // 端末のロック中などで読めなければ、次の機会に確かめる
        continue
      }
      let now = now()
      // 読む間に保存した・置き換えたなら、次の機会に確かめる
      guard pending[key]?.current == sessionID else { continue }
      if let loaded, loaded.expiresAt <= now {
        pending[key] = nil
      } else if let loaded, loaded.consumedAt == nil {
        pending[key]?.missingSince = nil
      } else if let since = pending[key]?.missingSince {
        // 挿入済み（すぐ消える）か消えた。挿入なら控えが届くため、少し待ってから捨てる
        if now.timeIntervalSince(since) >= missingGracePeriod {
          pending[key] = nil
        }
      } else {
        pending[key]?.missingSince = now
      }
    }
  }

  /// 印・控えの操作を受け付けた順に行う
  private func enqueueReceiptOperation(
    _ operation: @escaping @Sendable (SharedResultInsertionReceiptStore) async -> Void
  ) {
    guard let receipts else { return }
    let previous = lastReceiptOperation
    lastReceiptOperation = Task {
      await previous?.value
      await operation(receipts)
    }
  }

  /// 起動時に、保存期間を過ぎた履歴を消す（iOS-HIST-03）。履歴が無効なら何もしない（データベースを開かない）
  public func removeExpired() async {
    let loadSettings = loadSettings
    let database = database
    let removalGate = removalGate
    let now = now
    guard loadSettings().historyEnabled else {
      // オフでも、残ったファイル（オフにした後に消せなかったもの）を消すため書き直す
      keyboardHistory?.refresh()
      return
    }
    await Task.detached {
      let settings = loadSettings()
      guard settings.historyEnabled, let cutoff = settings.historyRetention.cutoff(at: now()),
        let database = try? database()
      else { return }
      _ = try? InputHistoryStore(database: database, removalGate: removalGate)
        .removeEntries(createdBefore: cutoff)
    }.value
    keyboardHistory?.refresh()
  }

  /// ホームに出す直近の履歴（`recentEntries(limit:)` の結果）
  public enum RecentEntries: Hashable, Sendable {
    /// 履歴がオフ（データベースを開いていない）
    case disabled
    /// 読めた履歴。新しい順。保存期間を過ぎた件は含まない
    case loaded([InputHistoryEntry])
    /// データベースを開けない・読めない（空の一覧とは区別する）
    case failed
  }

  /// ホームに出す直近の履歴（#298）。履歴がオフなら `.disabled`（データベースを開かない）。保存期間を過ぎた件は出さない。
  ///
  /// 入力履歴の画面のモデル（`screenModel()`）は開閉で一覧を手放すため、ホームはそれを共有せず、ここで読むだけにする。
  /// 受け付けた保存を書き終えてから読む。読めなければ `.failed`
  public func recentEntries(limit: Int) async -> RecentEntries {
    let settings = loadSettings()
    guard settings.historyEnabled else { return .disabled }
    await waitForWrites()
    let database = database
    let cutoff = settings.historyRetention.cutoff(at: now())
    return await Task.detached {
      guard let opened = try? database(),
        let entries = try? InputHistoryStore(database: opened).entries(limit: limit)
      else { return .failed }
      return .loaded(cutoff.map { cutoff in entries.filter { $0.createdAt >= cutoff } } ?? entries)
    }.value
  }

  /// 履歴の画面の状態。アプリ全体で1つだけ作って使い回す（閉じる前の操作の完了を、開き直した後の操作が待つため）
  public func screenModel() async throws -> InputHistoryScreenModel {
    if let model { return model }
    let database = database
    let opened = try await Task.detached { try database() }.value
    // データベースを開くのを待つ間に、ほかの呼び出しが作っていればそれを使う
    if let model { return model }
    let now = now
    let keyboardHistory = keyboardHistory
    let model = InputHistoryScreenModel(
      settingsStore: settingsStore,
      historyStore: InputHistoryStore(database: opened, removalGate: removalGate),
      managesKeyboardHistory: true, now: { now() },
      onHistoryChanged: { keyboardHistory?.refresh() })
    self.model = model
    return model
  }

  /// 受け付けた保存と印・控えの操作がすべて終わるまで待つ（テストと、画面を開く前の読み込みのため）
  public func waitForWrites() async {
    await lastReceiptOperation?.value
    await lastWrite?.value
    await keyboardHistory?.waitForWrites()
  }

  /// 保存を受け付けた順に書く。保存の直前と書き込みの中で設定を読み直す
  private func enqueueSave(
    _ candidate: InputHistoryCandidate, generation: InputHistoryRemovalGate.Generation
  ) {
    let previous = lastWrite
    let loadSettings = loadSettings
    let database = database
    let removalGate = removalGate
    let now = now
    lastWrite = Task {
      await previous?.value
      await Task.detached {
        // 保存の直前に読み直す。無効ならデータベースを開かない
        let settings = loadSettings()
        guard settings.historyEnabled, let database = try? database() else { return }
        let store = InputHistoryStore(database: database, removalGate: removalGate)
        if let cutoff = settings.historyRetention.cutoff(at: now()) {
          // 保存の前に期間を過ぎた履歴を消す。保存する結果がすでに期間を過ぎていれば保存しない
          _ = try? store.removeEntries(createdBefore: cutoff)
          guard candidate.securedAt >= cutoff else { return }
        }
        _ = try? store.record(
          candidate.text, rawText: candidate.rawText,
          refinementOutcome: candidate.refinementOutcome, session: candidate.sessionID,
          at: candidate.securedAt, generation: generation,
          historyEnabled: { loadSettings().historyEnabled })
      }.value
      self.keyboardHistory?.refresh()
    }
  }
}

/// 入力履歴の専用のデータベースのファイルを1つだけ開いて共有する（iOS-HIST-05）。
///
/// Application Support の専用のディレクトリに置き、推定費用・統計のデータベース（`SharedDatabaseOpener`）とは別のファイルにする。
/// ディレクトリとファイルを端末のバックアップから外し（`isExcludedFromBackup`）、iOS では最初のロック解除までの保護をかける
/// （ディレクトリにもかけ、SQLite が作る一時ファイルにも引き継がせる）。App Group には置かない。
/// 最初に求められたときに開き、開けなければ次に求められたときに開き直す。開く処理はディスクを読むため、メインスレッドの外で呼ぶ。
public final class InputHistoryDatabaseOpener: Sendable {
  /// 履歴のデータベースのファイル名
  public static let fileName = "InputHistory.sqlite"

  private let directory: URL
  private let opened = Mutex<UtterDatabase?>(nil)

  /// - Parameter directory: 履歴だけを置くディレクトリ（本番は Application Support の下）
  public init(directory: URL) {
    self.directory = directory
  }

  /// データベースのファイル
  public var fileURL: URL { directory.appending(path: Self.fileName) }

  /// 開いたデータベース。まだ開いていなければ、置き場所を整えてから開く
  public func database() throws -> UtterDatabase {
    try opened.withLock { current in
      if let current { return current }
      try Self.prepareDirectory(directory)
      let url = fileURL
      let database = try UtterDatabase.open(at: url)
      try Self.protect(url)
      current = database
      return database
    }
  }

  private static func prepareDirectory(_ directory: URL) throws {
    #if os(iOS)
      try FileManager.default.createDirectory(
        at: directory, withIntermediateDirectories: true,
        attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
    #else
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    #endif
    try excludeFromBackup(directory)
  }

  /// ファイルを端末のバックアップから外し、iOS では最初のロック解除までの保護をかける
  private static func protect(_ url: URL) throws {
    #if os(iOS)
      try FileManager.default.setAttributes(
        [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
        ofItemAtPath: url.path)
    #endif
    try excludeFromBackup(url)
  }

  private static func excludeFromBackup(_ url: URL) throws {
    var url = url
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try url.setResourceValues(values)
  }
}
