import Foundation
import UtterCore

/// 待機セッション（iOS-04, #247）の合図・本体アプリの状態・録音中の様子（音量と途中の文字）・キーボードの生存の印を App Group に置く。
///
/// それぞれ1つのファイルを丸ごと書き換えるだけで、書くプロセスは値ごとに1つ（合図と生存の印はキーボード、
/// 状態と録音中の様子は本体アプリ）に決まっているため、比較交換はせず、書き込みはアトミックに行う。
/// 読む側は、ファイルを正とし、プロセス間の通知を読み直しのきっかけにだけ使う。
public actor StandbySessionStore {
  private let directory: URL
  private let fileProtection: SharedResultFileProtection

  private static let commandFileName = "command.json"
  private static let hostStateFileName = "host.json"
  private static let heartbeatFileName = "keyboard-heartbeat.json"
  private static let startRequestFileName = "start-request.json"
  private static let liveCaptureFileName = "live-capture.json"
  private static let editedInsertRequestFileName = "edited-insert-request.json"
  private static let streamProgressFileName = "stream-progress.json"

  /// App Group 経由のディレクトリを使用して初期化する。コンテナを取得できなければ `nil`
  public init?(
    groupIdentifier: String,
    fileProtection: SharedResultFileProtection = .completeUntilFirstUserAuthentication
  ) {
    guard
      let url = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: groupIdentifier)
    else {
      return nil
    }
    self.init(
      directory: url.appendingPathComponent("StandbySession"), fileProtection: fileProtection)
  }

  /// 保存先のディレクトリを指定して初期化する（テストでは一時ディレクトリを渡す）
  public init(
    directory: URL,
    fileProtection: SharedResultFileProtection = .completeUntilFirstUserAuthentication
  ) {
    self.directory = directory
    self.fileProtection = fileProtection
  }

  // MARK: 合図（キーボードが書き、本体アプリが読む）

  /// 前の合図の次の番号で合図を書き、書いた合図を返す
  /// - Throws: 読み書きできなければ `SharedResultStoreError.fileAccessDenied`
  @discardableResult
  public func issueCommand(
    _ action: StandbyCommand.Action, sessionID: SessionID, at now: Date,
    purpose: StandbyPurpose = .dictation
  ) throws -> StandbyCommand {
    // 前の合図が壊れていても、新しい合図は時刻を元にした番号で書ける
    let previous = try? loadCommand()
    let command = StandbyCommand.next(
      after: previous, action: action, sessionID: sessionID, at: now, purpose: purpose)
    try write(command, to: Self.commandFileName)
    return command
  }

  /// 最後に書かれた合図。なければ `nil`
  public func loadCommand() throws -> StandbyCommand? {
    try read(StandbyCommand.self, from: Self.commandFileName)
  }

  // MARK: 本体アプリの状態（本体アプリが書き、キーボードが読む）

  public func saveHostState(_ state: StandbyHostState) throws {
    try write(state, to: Self.hostStateFileName)
  }

  public func loadHostState() throws -> StandbyHostState? {
    try read(StandbyHostState.self, from: Self.hostStateFileName)
  }

  // MARK: 生存の印（キーボードが書き、本体アプリが読む）

  public func saveHeartbeat(_ heartbeat: KeyboardHeartbeat) throws {
    try write(heartbeat, to: Self.heartbeatFileName)
  }

  public func loadHeartbeat() throws -> KeyboardHeartbeat? {
    try read(KeyboardHeartbeat.self, from: Self.heartbeatFileName)
  }

  // MARK: 録音中の様子（本体アプリが書き、キーボードが波形と途中の文字を出す）

  public func saveLiveCapture(_ live: StandbyLiveCapture) throws {
    try write(live, to: Self.liveCaptureFileName)
  }

  public func loadLiveCapture() throws -> StandbyLiveCapture? {
    try read(StandbyLiveCapture.self, from: Self.liveCaptureFileName)
  }

  /// 録音を止めた・捨てたら消す（途中の文字を App Group に残さない）。なければ何もしない
  public func clearLiveCapture() throws {
    do {
      try FileManager.default.removeItem(
        at: directory.appendingPathComponent(Self.liveCaptureFileName))
    } catch let error as CocoaError where error.code == .fileNoSuchFile {
      return
    } catch let error as CocoaError where error.code == .fileWriteNoPermission {
      throw SharedResultStoreError.fileAccessDenied
    }
  }

  // MARK: 話しながら入れ終えた量（キーボードが書いて読む, iOS-13）

  public func saveStreamProgress(_ progress: KeyboardStreamProgress) throws {
    try write(progress, to: Self.streamProgressFileName)
  }

  /// `sessionID` の録音で入れ終えた量を読んで消す。なければ `nil`。
  ///
  /// 読むのと消すのを分けない。結果の読み直しが重なっても、1回だけ結果から除くため（二重に除くと文字を失う）
  /// - Throws: 消せなければ投げる（呼ぶ側は、結果から除かない）
  public func takeStreamProgress(for sessionID: SessionID) throws -> KeyboardStreamProgress? {
    let progress = try? read(KeyboardStreamProgress.self, from: Self.streamProgressFileName)
    guard let progress, progress.sessionID == sessionID else { return nil }
    try FileManager.default.removeItem(
      at: directory.appendingPathComponent(Self.streamProgressFileName))
    return progress
  }

  // MARK: 待機の開始の要求（キーボードが書き、本体アプリが1回だけ消費する, #267）

  public func saveStartRequest(_ request: StandbyStartRequest) throws {
    try write(request, to: Self.startRequestFileName)
  }

  /// `requestID` の開始の要求が有効なら消費して `true` を返す。ない・ID が違う・期限切れ・壊れていれば `false`。
  /// 有効かどうかにかかわらず、読んだ要求は消す（同じ要求で2回始めない）。消せなければ、残った要求を
  /// もう一度使えてしまうため `false` を返す
  public func consumeStartRequest(_ requestID: UUID, at now: Date) -> Bool {
    let request = try? read(StandbyStartRequest.self, from: Self.startRequestFileName)
    do {
      try FileManager.default.removeItem(
        at: directory.appendingPathComponent(Self.startRequestFileName))
    } catch {
      return false
    }
    return request?.accepts(requestID, at: now) ?? false
  }

  // MARK: 本体アプリで直した結果の自動挿入（本体アプリが書き、キーボードが1回だけ消費する, iOS-05）

  public func saveEditedInsertRequest(_ request: EditedResultInsertRequest) throws {
    try write(request, to: Self.editedInsertRequestFileName)
  }

  /// 有効な自動挿入の要求があれば消費して、挿入する結果のセッションを返す。ない・期限切れ・壊れていれば `nil`。
  /// 有効かどうかにかかわらず、読んだ要求は消す（同じ要求で2回入れない）。
  ///
  /// 本体アプリは別のプロセスで要求を書くため、読んでから消すまでの間に書かれた要求まで消さないよう、
  /// 先に要求を消費用の別名へ移してから（名前の変更は1回で済む）、移した要求だけを読んで消す。
  /// 移した後に書かれた要求は元の名前に残り、次の消費で使う。移せなければ `nil` を返す
  public func consumeEditedInsertRequest(at now: Date) -> SessionID? {
    let source = directory.appendingPathComponent(Self.editedInsertRequestFileName)
    let claimedName = Self.editedInsertRequestFileName + ".consuming-" + UUID().uuidString
    let claimed = directory.appendingPathComponent(claimedName)
    do {
      try FileManager.default.moveItem(at: source, to: claimed)
    } catch {
      return nil
    }
    defer { try? FileManager.default.removeItem(at: claimed) }
    guard let request = try? read(EditedResultInsertRequest.self, from: claimedName) else {
      return nil
    }
    return request.isValid(at: now) ? request.sessionID : nil
  }

  // MARK: ファイル

  private func write(_ value: some Encodable, to fileName: String) throws {
    do {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      let data = try JSONEncoder().encode(value)
      try data.write(
        to: directory.appendingPathComponent(fileName),
        options: [.atomic, fileProtection.writingOption])
    } catch let error as CocoaError
      where error.code == .fileWriteNoPermission || error.code == .fileReadNoPermission
    {
      throw SharedResultStoreError.fileAccessDenied
    }
  }

  /// - Throws: 読めなければ `SharedResultStoreError.fileAccessDenied`、復号できなければ
  ///   `SharedResultStoreError.corruptedResult`
  private func read<Value: Decodable>(_ type: Value.Type, from fileName: String) throws -> Value? {
    let data: Data
    do {
      data = try Data(contentsOf: directory.appendingPathComponent(fileName))
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
      return nil
    } catch let error as CocoaError where error.code == .fileReadNoPermission {
      throw SharedResultStoreError.fileAccessDenied
    }
    guard let value = try? JSONDecoder().decode(type, from: data) else {
      throw SharedResultStoreError.corruptedResult
    }
    return value
  }
}
