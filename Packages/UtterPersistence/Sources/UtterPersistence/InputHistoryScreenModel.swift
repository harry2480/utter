import Foundation
import Observation
import UtterCore

/// 入力履歴の画面の状態（7章, AC-12, iOS-HIST-01・03）。有効化・無効化・一覧・検索・個別削除・全削除・保存期間を扱う。
///
/// 検索（`search(_:)`）は整形後の文と認識したままの文の部分一致で、検索語は画面を閉じたら手放す。
/// 保存期間は `retentionKey` の設定（iOS は `historyRetention`、macOS は `macHistoryRetention`）を使い、
/// 読み込み・期間の変更のたびに期間を過ぎた履歴を消す。
///
/// 履歴は初期無効のオプトインで、画面で `enable()` を呼んだときだけ有効になる。無効にすると保存済みの履歴をすべて削除する
/// （`InputHistoryStore` の順序どおり、設定を先に無効にしてから削除する）。無効のまま画面を開いたときも、
/// 無効化の際に削除できず残った履歴があれば削除する。
///
/// 設定（`AppSettingsStore`）は `Sendable` でないため、この型はメインアクターに隔離する。データベースの読み書きは
/// メインスレッドを避けて行う。画面を開いたら `open()`、閉じたら `close()` を呼び、一覧の本文を手放す。
/// 閉じた後に終わった操作の結果も、閉じた後に始まった操作（`load()` を含む）の結果も画面に戻さない（開くのは `open()` だけ）。
/// 操作は受け付けた順に1つずつ行い、閉じても途中の操作（削除・設定の保存）は最後まで行う。開き直した後の操作はその完了を待つため、
/// 閉じる前の削除が開き直した後に有効にして記録した履歴を消すことはない。そのためアプリ全体で1つを使い回す。
/// 履歴への記録（セッション完了時の `InputHistoryStore.record`）はこの型の責務ではない。
@MainActor
@Observable
public final class InputHistoryScreenModel {
  /// 画面の状態
  public enum Phase: Hashable, Sendable {
    /// 開いていない、または読み込み中
    case closed
    /// 履歴は無効（既定）
    case disabled
    /// 履歴は有効
    case enabled
  }

  public private(set) var phase: Phase = .closed
  /// 新しい順の履歴。有効のときだけ持つ
  public private(set) var entries: [InputHistoryEntry] = []
  /// 直近の操作の失敗。次の操作を始めると消す
  public private(set) var failure: InputHistoryScreenFailure?
  /// 操作の途中か、操作が待っているか。画面を閉じても、閉じる前の操作が終わるまでは `true`
  public private(set) var isBusy = false
  /// 一覧の検索語。空ならすべてを出す。画面を閉じたら空にする（検索語にも本文が含まれうるため）
  public private(set) var query = ""
  /// 保存期間。読み込んだ後に持つ
  public private(set) var retention: InputHistoryRetention?
  /// 「キーボードに履歴を出す」（iOS-HIST-04）。`managesKeyboardHistory` を指定したときだけ、読み込んだ後に持つ
  public private(set) var keyboardHistoryEnabled: Bool?

  private let settingsStore: AppSettingsStore
  private let historyStore: InputHistoryStore
  private let managesKeyboardHistory: Bool
  private let retentionKey: WritableKeyPath<AppSettings, InputHistoryRetention>
  private let now: @Sendable () -> Date
  private let onHistoryChanged: (@MainActor () -> Void)?
  /// `close()` のたびに進める。閉じる前に受け付けた操作の結果を画面に反映しないために使う
  private var generation = 0
  /// `open()` から `close()` までの間か。閉じている間に行った操作の結果は画面に反映しない
  private var isOpen = false
  /// 受け付けて終わっていない操作の数
  private var pendingOperations = 0
  /// 最後に受け付けた操作。次の操作はこの完了を待つ
  private var lastOperation: Task<InputHistoryScreenFailure?, Never>?

  /// - Parameters:
  ///   - retentionKey: 保存期間の設定（iOS-HIST-03）。既定は iOS の `historyRetention`。macOS は `macHistoryRetention` を渡す
  ///   - managesKeyboardHistory: 「キーボードに履歴を出す」を扱うか（iOS-HIST-04）。既定は扱わない（macOS）
  ///   - now: 保存期間の境目を決める現在時刻
  ///   - onHistoryChanged: 履歴・履歴の設定を変えうる操作（検索以外）を終えるたびに呼ぶ。
  ///     iOS はキーボードに出す最近の履歴を書き直す（iOS-HIST-04）
  public init(
    settingsStore: AppSettingsStore, historyStore: InputHistoryStore,
    retentionKey: WritableKeyPath<AppSettings, InputHistoryRetention> = \.historyRetention,
    managesKeyboardHistory: Bool = false,
    now: @escaping @Sendable () -> Date = { Date() },
    onHistoryChanged: (@MainActor () -> Void)? = nil
  ) {
    self.settingsStore = settingsStore
    self.historyStore = historyStore
    self.retentionKey = retentionKey
    self.managesKeyboardHistory = managesKeyboardHistory
    self.now = now
    self.onHistoryChanged = onHistoryChanged
  }

  /// 画面を開いたときに呼ぶ。設定と履歴を読み込む
  public func open() async {
    isOpen = true
    await load()
  }

  /// 設定と履歴を読み込み直す（更新の操作）。開いていない（`open()` の前・`close()` の後）なら画面を変えない
  public func load() async {
    await perform { (generation: Int) async throws(InputHistoryScreenFailure) in
      let settings = self.settingsStore.load()
      if self.isCurrent(generation) {
        self.retention = settings[keyPath: self.retentionKey]
        if self.managesKeyboardHistory {
          self.keyboardHistoryEnabled = settings.keyboardHistoryEnabled
        }
      }
      if settings.historyEnabled {
        // 読み込みに失敗しても、有効の画面（再読み込みの操作）を出す
        self.show(.enabled, generation: generation)
        await self.removeExpiredEntries(settings[keyPath: self.retentionKey])
        try await self.reloadEntries(generation: generation, failure: .historyNotLoaded)
      } else {
        self.show(.disabled, generation: generation)
        // 無効化の際に削除できず残った履歴を削除する
        try await self.removeAllEntries()
      }
    }
  }

  /// 履歴を有効にする。利用者が説明を読んで明示的に選んだときだけ呼ぶ
  public func enable() async {
    await perform { (generation: Int) async throws(InputHistoryScreenFailure) in
      try self.saveHistoryEnabled(true)
      self.show(.enabled, generation: generation)
      self.reflectKeyboardHistory(generation: generation)
      try await self.reloadEntries(generation: generation, failure: .historyNotLoaded)
    }
  }

  /// 履歴を無効にし、保存済みの履歴をすべて削除する
  public func disable() async {
    await perform { (generation: Int) async throws(InputHistoryScreenFailure) in
      try self.saveHistoryEnabled(false)
      self.show(.disabled, generation: generation)
      self.reflectKeyboardHistory(generation: generation)
      try await self.removeAllEntries()
    }
  }

  /// 一覧を `query` で絞り込む（整形後の文と認識したままの文の部分一致, iOS-HIST-03）。空ならすべてを出す。
  /// 履歴が無効のときは検索語だけを覚える
  public func search(_ query: String) async {
    guard isOpen else { return }
    self.query = query
    await perform(changesHistory: false) {
      (generation: Int) async throws(InputHistoryScreenFailure) in
      guard self.phase == .enabled else { return }
      try await self.reloadEntries(generation: generation, failure: .historyNotLoaded)
    }
  }

  /// 保存期間を変え、期間を過ぎた履歴を消す（iOS-HIST-03）
  public func setRetention(_ retention: InputHistoryRetention) async {
    await perform { (generation: Int) async throws(InputHistoryScreenFailure) in
      var settings = self.settingsStore.load()
      settings[keyPath: self.retentionKey] = retention
      do {
        try self.settingsStore.save(settings)
      } catch {
        throw .settingsNotSaved
      }
      if self.isCurrent(generation) { self.retention = retention }
      guard settings.historyEnabled else { return }
      await self.removeExpiredEntries(retention)
      try await self.reloadEntries(generation: generation, failure: .historyNotLoaded)
    }
  }

  /// 「キーボードに履歴を出す」を変える（iOS-HIST-04）。履歴が無効なら有効にできない。`managesKeyboardHistory` を指定していなければ何もしない
  public func setKeyboardHistoryEnabled(_ enabled: Bool) async {
    guard managesKeyboardHistory else { return }
    await perform { (generation: Int) async throws(InputHistoryScreenFailure) in
      var settings = self.settingsStore.load()
      settings.keyboardHistoryEnabled = enabled
      do {
        try self.settingsStore.save(settings)
      } catch {
        throw .settingsNotSaved
      }
      self.reflectKeyboardHistory(generation: generation)
    }
  }

  /// セッションの履歴を削除し、削除できたかを返す。
  /// 画面を開いていなくても削除する（macOS のホームの最近の入力）。そのときは失敗を `failure` に出さないため、戻り値で確かめる
  @discardableResult
  public func remove(session: SessionID) async -> Bool {
    let failure = await perform { (generation: Int) async throws(InputHistoryScreenFailure) in
      try await Self.run(self.historyStore, failure: .historyNotRemoved) {
        try $0.remove(session: session)
      }
      try await self.reloadEntries(generation: generation, failure: .historyNotLoaded)
    }
    // 削除した後の読み直しだけに失敗したときは、削除できている
    return failure != .historyNotRemoved
  }

  /// 履歴をすべて削除する。履歴は有効のまま
  public func removeAll() async {
    await perform { (generation: Int) async throws(InputHistoryScreenFailure) in
      try await self.removeAllEntries()
      try await self.reloadEntries(generation: generation, failure: .historyNotLoaded)
    }
  }

  /// 画面を閉じたときに呼ぶ。一覧の本文を手放し、途中の操作の結果を捨てる（削除・設定の保存は取り消さない）
  public func close() {
    isOpen = false
    generation += 1
    phase = .closed
    entries = []
    failure = nil
    query = ""
    retention = nil
    keyboardHistoryEnabled = nil
  }

  // MARK: - 内部

  /// 操作を受け付けた順に1つずつ行い、失敗を画面に反映する。前の操作（閉じる前のものを含む）の完了を待ってから始める。
  /// 失敗を返す（閉じていて画面に反映しなかったものも含む）
  @discardableResult
  private func perform(
    changesHistory: Bool = true,
    _ operation: @escaping @MainActor (Int) async throws(InputHistoryScreenFailure) -> Void
  ) async -> InputHistoryScreenFailure? {
    let previous = lastOperation
    let generation = generation
    pendingOperations += 1
    isBusy = true
    let current = Task { @MainActor () -> InputHistoryScreenFailure? in
      _ = await previous?.value
      var failure: InputHistoryScreenFailure?
      if self.isCurrent(generation) { self.failure = nil }
      do throws(InputHistoryScreenFailure) {
        try await operation(generation)
      } catch {
        failure = error
        if self.isCurrent(generation) { self.failure = error }
      }
      // 失敗しても途中まで変えたかもしれないため、知らせる
      if changesHistory { self.onHistoryChanged?() }
      self.pendingOperations -= 1
      self.isBusy = self.pendingOperations > 0
      return failure
    }
    lastOperation = current
    return await current.value
  }

  /// 開いていて、閉じる前に受け付けた操作でもないか。画面に結果を反映してよいとき `true`
  private func isCurrent(_ generation: Int) -> Bool {
    isOpen && generation == self.generation
  }

  private func show(_ phase: Phase, generation: Int) {
    guard isCurrent(generation) else { return }
    self.phase = phase
    if phase != .enabled { entries = [] }
  }

  /// 保存した「キーボードに履歴を出す」を画面に反映する（履歴を無効にすると一緒に無効になる）
  private func reflectKeyboardHistory(generation: Int) {
    guard managesKeyboardHistory, isCurrent(generation) else { return }
    keyboardHistoryEnabled = settingsStore.load().keyboardHistoryEnabled
  }

  /// 最新の設定に履歴の有効・無効だけを書き込む（ほかの画面で変えた項目を上書きしない）
  private func saveHistoryEnabled(_ enabled: Bool) throws(InputHistoryScreenFailure) {
    var settings = settingsStore.load()
    settings.historyEnabled = enabled
    do {
      try settingsStore.save(settings)
    } catch {
      throw .settingsNotSaved
    }
  }

  /// 一覧を読み直す。期間を過ぎた履歴（消せずに残ったもの）を、どの読み直しでも一覧に出さない
  private func reloadEntries(
    generation: Int, failure: InputHistoryScreenFailure
  ) async throws(InputHistoryScreenFailure) {
    // ホームでの個別の削除は、無効にした後にも届く。無効なら有効の画面に戻さない
    guard settingsStore.load().historyEnabled else {
      show(.disabled, generation: generation)
      return
    }
    let entries: [InputHistoryEntry]
    let query = query
    let cutoff = settingsStore.load()[keyPath: retentionKey].cutoff(at: now())
    do {
      entries = try await Self.run(historyStore, failure: failure) {
        try $0.entries(matching: query)
      }
    } catch {
      // 削除した本文を古い一覧のまま表示・コピーさせない
      if isCurrent(generation) { self.entries = [] }
      throw error
    }
    guard isCurrent(generation) else { return }
    phase = .enabled
    self.entries = cutoff.map { cutoff in entries.filter { $0.createdAt >= cutoff } } ?? entries
  }

  /// 保存期間を過ぎた履歴を消す。無期限のときは何もしない。
  ///
  /// 消せなくても（端末のロック中など）投げない。一覧の読み込みは続け、期間を過ぎた履歴は一覧に出さない（次の機会に消す）
  private func removeExpiredEntries(_ retention: InputHistoryRetention) async {
    guard let cutoff = retention.cutoff(at: now()) else { return }
    _ = try? await Self.run(historyStore, failure: .historyNotRemoved) {
      try $0.removeEntries(createdBefore: cutoff)
    }
  }

  private func removeAllEntries() async throws(InputHistoryScreenFailure) {
    try await Self.run(historyStore, failure: .historyNotRemoved) { try $0.removeAll() }
  }

  /// データベースの読み書きをメインスレッド以外で行う。失敗の詳細（SQL など）は画面に出さず、種類だけを返す
  private static func run<T: Sendable>(
    _ store: InputHistoryStore, failure: InputHistoryScreenFailure,
    _ body: @escaping @Sendable (InputHistoryStore) throws -> T
  ) async throws(InputHistoryScreenFailure) -> T {
    do {
      return try await Task.detached { try body(store) }.value
    } catch {
      throw failure
    }
  }
}

/// 入力履歴の画面の操作の失敗。本文や内部のエラーの詳細は持たない
public enum InputHistoryScreenFailure: Error, Hashable, Sendable {
  /// 設定を保存できなかった（有効・無効は変わっていない）
  case settingsNotSaved
  /// 履歴を読み込めなかった
  case historyNotLoaded
  /// 履歴を削除できなかった
  case historyNotRemoved
}
