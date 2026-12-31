import UtterCore
import UtterSpeech
import UtterText

/// Realtime Direct を始められなかった理由（AC-15）。呼び出し側は Realtime Preview（停止後に一括挿入）で処理する。
enum RealtimeDirectStartFailure: Hashable, Sendable {
  /// 使える条件（利用者の選択・除外リスト・ターミナル系・入力欄の状態）を満たさない
  case unavailable(Set<RealtimeDirectUnavailableReason>)
  /// パスワード欄・セキュア入力・機密アプリ・除外アプリ、または判定できない（7章, AC-12）
  case sensitiveInput(Set<SensitiveInputReason>)
}

/// 取り消しの結果（AC-15）。
enum RealtimeDirectUndoOutcome: Hashable, Sendable {
  /// 書き込んだテキストを取り除いた
  case reverted
  /// 何も書き込んでいない
  case nothingToRevert
  /// 範囲を確かめられない、または機密入力に変わったため、入力欄に触れなかった
  case unavailable(RealtimeDirectStopReason)
  /// 貼り付けで書き込んだため、続けて取り除く（終わるのを待たずに返す）
  case reverting
  /// 取り除く書き込みに失敗した。入力欄の状態は確かめられない
  case writeFailed
  /// 取り消せるセッションがない（始めていない・取り消し済み）
  case noSession
}

/// 認識を終えた Realtime Direct のセッションの結果（AC-15）。セッションの調停が、停止後に一括で挿入するかを決めるのに使う。
enum RealtimeDirectCompletion: Hashable, Sendable {
  /// 全体の確定テキストを書き込み、反映されたことを確かめた
  case finished
  /// 書き込みの途中でやめた。それまでの書き込みは入力欄に残し、確定テキスト全体をプレビューに出した
  case stoppedAfterWriting(RealtimeDirectStopReason)
  /// 入力欄へ何も送らないうちにやめた。入力欄に触れておらず、プレビューにも出していない（呼び出し側が一括で挿入する）
  case stoppedBeforeWriting(RealtimeDirectStopReason)
}

/// 認識したテキスト全体を、書き込むテキストに変える処理（辞書の置換・英字・記号・製品名・フィラー・言い直し）。端末の中だけで行う
typealias RealtimeDirectConversion = @Sendable (String) -> String

/// 認識イベントの列を受けて、認識の途中経過を入力欄へ逐次書き込む（2.2節 Realtime Direct, AC-15）。
///
/// 範囲の追跡・差分・照合は UtterText の `RealtimeDirectSession` が決め、この型は AX での読み書きと
/// 認識イベントの受け付け（`RecognitionEventFilter` / `TranscriptPreview`）をつなぐ。
///
/// - 録音中は、確定済みテキストと暫定の認識結果をつなげた全体を、認識結果が届くたびに書き込む（SpeechAnalyzer は約2秒
///   黙るまで確定しないため、確定を待つと話している間は何も入らない）。`completed` では全体の確定テキストを渡す。
///   どれも差分だけを置き換え、後の結果で変わった部分は直す
/// - 書き込む前に、毎回テキスト全体へ `RealtimeDirectConversion` をかける（TXT-03, TXT-05, TXT-06）。前の語の扱いが後の語で
///   決まる変換があるため、変わった部分は差分で直る。暫定の末尾のカタカナは語の途中かもしれないため、続きが出るまで変えない
/// - 書き込む直前ごとに、フォーカス中の入力対象・値全体・カーソル位置を読み、記録と合わなければ（範囲外の編集・
///   フォーカスの移動など）入力欄に触れずに直接の書き込みをやめる。機密入力（7章）に変わった場合も同じ
/// - やめた後も認識は続け、入力欄へ書き込みを送っていたら、終わったときに確定テキスト全体をコピー可能なプレビューに出す
///   （AC-09）。それまでの書き込みは入力欄に残す（範囲を確かめられないため取り除かない）。何も送らないうちにやめた場合は
///   プレビューに出さず、呼び出し側が `completion` を見て一括で挿入する（Instant と同じ, AC-15）
/// - AX の書き込みが成功を返しても反映されないアプリ（Safari・Chrome など。docs/挿入互換性表.md）では、反映を待って
///   入力欄が始める前のままなら、以後は貼り付け（`RealtimeDirectPaster`）に切り替える。反映されないと分かっているアプリ（`RealtimeDirectPasteApps`）では
///   始めから貼り付け、待たない。貼り付けは反映を待つ間に
///   次の確定が届きうるため、`queue` で1つずつ行い、待つ間に届いた分は最新の全体だけを書き込む。`settle()` でその終わりを待つ
/// - 貼り付けを使えない（イベントの送信が未許可）ときは、何も書き込んでいない扱いにし、呼び出し側が一括で挿入する。
///   貼り付けを送っても反映を確かめられなければ、二重に入れないようやめて全体をプレビューに出す（INS-03）
/// - 完了時は書き込んだ直後にもう一度照合し、成功を返して反映しなかった場合もプレビューに出す。完了の確定テキストが
///   空なら、確定済みのチャンクを消さない
/// - 認識の失敗では、それまでに書き込んだ途中経過を残す（見えていた文字を失わせない）
/// - セッションのキャンセルでは、書き込んだテキストを照合のうえ取り除く。照合に失敗したら入力欄に触れない
///
/// AX の読み取りと置き換えは `@MainActor` の同期処理の中で続けて行い、間に利用者の入力を挟まない。
/// 入力欄の値・認識テキストはメモリ上の照合にだけ使い、ログ・`description` に出さない。
@MainActor
final class RealtimeDirectWriter {
  private let inspector: any InsertionTargetInspector
  private let field: any RealtimeDirectFieldAccess
  private let preview: any InsertionPreviewPresenting
  private let paster: RealtimeDirectPaster?
  private let exclusions: RealtimeDirectExclusions
  /// 書き込みを続けて確かめられなかったアプリの記録。なければ覚えない
  private let reliability: RealtimeDirectReliabilityStore?
  /// このセッションの結果を `reliability` に記録したか
  private var recordedReliability = false
  /// 前面のブラウザで表示中のサイト。サイト単位の識別が許可されていない・読めないときは `nil`
  private let readSite: @MainActor (String) -> SiteHost?
  /// `reliability` の記録先のサイト。このアプリの記録があれば始めたときに、なければ確かめられずにやめたときに読む
  private var site: SiteHost?
  /// このセッションで `site` を読んだか。読めなかった（`nil`）ときも、終わるまで同じ記録先（アプリごと）を使う
  private var hasReadSite = false
  /// 書き込みを確かめられずにやめたとき、入力対象が変わっていなかったか。変わっていたら利用者の操作とみなし、失敗に数えない
  private var isFailureCounted = false
  private let policy: InsertionPolicy
  private let clock: any InsertionClock
  private let timing: InsertionTiming
  /// 機密入力の判定。利用者の除外アプリを反映するため、セッションの開始ごとに呼んで `sensitivePolicy` にする（7章, AC-12）
  private let makeSensitivePolicy: @MainActor () -> SensitiveInputPolicy
  /// このセッションの機密入力の判定
  private var sensitivePolicy = SensitiveInputPolicy()

  private var filter = RecognitionEventFilter()
  private var transcript = TranscriptPreview()
  /// 変換を用意する処理。設定と辞書を反映するため、セッションの開始ごとに呼ぶ
  private let makeConversion: @MainActor () async -> RealtimeDirectConversion?
  /// このセッションの変換。用意できるまで（最初の認識結果より十分に早い）と、変換しない設定では `nil`
  private var conversion: RealtimeDirectConversion?
  /// 受け取った最新の認識テキスト全体（変換する前）
  private var recognizedText = ""
  /// 録音中に書き込みを頼んだ最新のテキスト全体（変換した後）
  private var submittedText = ""
  /// 書き込み中・書き込み後のセッション。始められなかった・取り消した後は `nil`
  private(set) var session: RealtimeDirectSession?
  /// このセッションで入力欄へ送った書き込みがあるか（送信後の失敗を含む）。プレビューの文言に使う
  private var sentWrite = false
  /// 送った書き込みがまだ一度も入力欄に反映されていない間、最初に送った時点（INS-05）。反映を確かめたら `nil`
  private var unlandedSince: Duration?
  /// 反映を確かめるまでプレビューに出すのを待っている確定テキスト（`settle()` で決める）
  private var unsettledText: String?
  /// AX の書き込みが反映されず、貼り付けに切り替えたか
  private var usesPaste = false
  /// 始めから貼り付けるアプリ。反映されないと分かったアプリを、起動している間だけ覚えて足す
  private var pasteApps = RealtimeDirectPasteApps.known
  /// このセッションの入力対象のアプリ
  private var app: String?
  /// 順に書き込む処理。反映を確かめる間と、貼り付けの間だけある
  private var queue: Task<Void, Never>?
  /// `queue` が認識の途中経過・確定を書き込んでいるか（取り消しの処理なら `false`）
  private var isDraining = false
  /// 始めたセッション。認識が終わった後も、残っている貼り付けをキャンセルできるように持つ
  private var sessionID: SessionID?
  /// 送った AX の書き込みが反映されないまま、貼り付けに切り替えたか。後から反映されたら二重に入れないようにする（INS-03）
  private var hasAbandonedWrite = false
  /// 次に書き込む確定テキスト全体。待つ間に新しい確定が届いたら置き換える
  private var queuedText: String?
  /// 認識が終わったときの確定テキスト全体。`queue` が書き終えたら締める
  private var endingText: String?
  /// 貼り付けの途中でキャンセルされた。貼り付けを終えてから取り除く
  private var isCancelled = false
  /// 確かめる間に、キャンセルや次のセッションの開始があったかを見分ける
  private var generation = 0

  init(
    inspector: any InsertionTargetInspector,
    field: any RealtimeDirectFieldAccess,
    preview: any InsertionPreviewPresenting,
    paster: RealtimeDirectPaster? = nil,
    exclusions: RealtimeDirectExclusions,
    reliability: RealtimeDirectReliabilityStore? = nil,
    site: @escaping @MainActor (String) -> SiteHost? = { _ in nil },
    policy: InsertionPolicy = InsertionPolicy(),
    clock: any InsertionClock = ContinuousInsertionClock(),
    timing: InsertionTiming = InsertionTiming(),
    sensitivePolicy: @escaping @MainActor () -> SensitiveInputPolicy = { SensitiveInputPolicy() },
    conversion: @escaping @MainActor () async -> RealtimeDirectConversion? = { nil }
  ) {
    self.inspector = inspector
    self.field = field
    self.preview = preview
    self.paster = paster
    self.exclusions = exclusions
    self.reliability = reliability
    readSite = site
    self.policy = policy
    self.clock = clock
    self.timing = timing
    makeSensitivePolicy = sensitivePolicy
    makeConversion = conversion
  }

  /// 全体を書き込んで終えたときの、変換した後のテキスト（入力欄に入っているもの）
  var finishedText: String? { completion == .finished ? submittedText : nil }

  /// セッションの結果。始めていない・書き込みの途中・取り消した後は `nil`。途中でやめたら、認識の途中でも停止の結果を返す
  var completion: RealtimeDirectCompletion? {
    guard let session else { return nil }
    switch session.state {
    case .finished: return .finished
    case .stopped(let reason):
      return sentWrite ? .stoppedAfterWriting(reason) : .stoppedBeforeWriting(reason)
    case .writing, .undone: return nil
    }
  }

  /// 認識セッションの開始時に呼び、Realtime Direct を使えるか確かめて始める（AC-15）。
  ///
  /// 前のセッションは破棄する（その書き込みは取り消せなくなる）。前の貼り付け・取り消しの途中なら、重ねずに使えない扱いにする。使えなければ以後のイベントを書き込まず、
  /// 失敗の理由を返す。呼び出し側は Realtime Preview で処理する。
  ///
  /// - Parameters:
  ///   - sessionID: 認識イベントのセッション
  ///   - recordedTarget: 録音開始時に `InsertionTargetInspector.recordTarget()` で記録した入力対象
  ///   - isEnabled: 利用者が Realtime Direct を選んだか
  func begin(sessionID: SessionID, recordedTarget: InsertionTargetID?, isEnabled: Bool)
    -> RealtimeDirectStartFailure?
  {
    guard queue == nil || !usesPaste else { return .unavailable([.fieldUnreadable]) }
    session = nil
    sentWrite = false
    usesPaste = false
    hasAbandonedWrite = false
    self.sessionID = nil
    app = nil
    isCancelled = false
    recordedReliability = false
    site = nil
    hasReadSite = false
    isFailureCounted = false
    resetLanding()
    transcript = TranscriptPreview()
    recognizedText = ""
    submittedText = ""
    conversion = nil
    filter = RecognitionEventFilter()
    sensitivePolicy = makeSensitivePolicy()

    let focused = inspector.focusedTarget()
    // 書き込みを続けて確かめられなかったアプリでは、途中で切れるのを繰り返さないよう停止後にまとめて入力する
    // サイトは、このアプリの記録があるときだけ読む（記録がなければ、始めるたびに読む手間をかけない）
    if isEnabled, let app = focused?.app, reliability?.hasRecords(for: app) == true {
      site = readSite(app)
      hasReadSite = true
    }
    let isUnreliable =
      focused?.app.map { reliability?.isUnreliable($0, site: site) ?? false } ?? false
    if isUnreliable, isEnabled {
      AppLog.session.notice("Realtime Direct: 書き込みを続けて確かめられなかったアプリのため、使いません")
    }
    let requirements = RealtimeDirectRequirements(
      isEnabled: isEnabled, isExcludedApp: exclusions.excludes(focused?.app) || isUnreliable,
      profile: policy.profile(for: focused?.app))
    // 使えないアプリ・無効のときは、入力欄の値を読まずに終える
    let reasons = requirements.unavailableReasons
    guard reasons.isEmpty else { return .unavailable(reasons) }
    // 録音開始時と違う入力対象なら、開始時の入力対象を特定できない扱いにする（INS-01）
    let target = focused?.id == recordedTarget ? focused?.id : nil
    // パスワード欄などは、値を読む前に除く（7章）
    let sensitive = sensitiveReasons(focused, on: target)
    guard sensitive.isEmpty else { return .sensitiveInput(sensitive) }
    do {
      session = try RealtimeDirectSession(
        requirements: requirements, observation: observe(target))
    } catch {
      switch error {
      case .unavailable(let reasons): return .unavailable(reasons)
      case .invalidTransition: return .unavailable([.fieldUnreadable])
      }
    }
    app = focused?.app
    usesPaste = canPaste && pasteApps.contains(app)
    filter.begin(sessionID)
    self.sessionID = sessionID
    let current = generation
    Task {
      let conversion = await makeConversion()
      if generation == current { self.conversion = conversion }
    }
    return nil
  }

  /// 認識イベントを受け取る。別のセッション・順序の古いイベント・始められなかったセッションのイベントは無視する。
  func handle(_ event: RecognitionEvent) {
    guard session != nil, filter.accept(event) == nil else { return }
    noteLateLanding()
    let confirmedBefore = transcript.confirmedText
    transcript.apply(event.kind)
    switch event.kind {
    case .partial, .confirmed:
      let text = transcript.confirmedText + transcript.provisionalText
      // 後ろが欠けただけなら、書き込んだ文字を消さない（確定の直後に残りの暫定が届き直す。消すべきかは完了の確定テキストで決まる）
      // 同じ本文でも、暫定から確定に変わったら、残しておいた末尾のカタカナを変換する
      let isProvisional = !transcript.provisionalText.isEmpty
      guard !recognizedText.hasPrefix(text) || (text == recognizedText && !isProvisional) else {
        logEvent("後ろが欠けたため見送り", length: text.utf16.count)
        return
      }
      recognizedText = text
      let converted = convert(text, isProvisional: isProvisional)
      guard converted != submittedText else {
        logEvent("変換後が同じため見送り", length: converted.utf16.count)
        return
      }
      submittedText = converted
      logEvent("書き込みへ", length: converted.utf16.count)
      submit(converted)
    case .completed(let text):
      // 確定済みのチャンクがあるのに完了の確定テキストが空なら、確定した文字を消さない
      let final = convert(text.isEmpty ? confirmedBefore : text, isProvisional: false)
      submittedText = final
      submit(final)
      if queue != nil {
        endingText = final
        return
      }
      // 完了後は次の照合の機会がないため、書き込みが反映されたかをここで確かめる（成功を返して反映しないアプリ, INS-05）
      write(final)
      finish(previewText: final, settlesLater: true)
    case .failed:
      if queue != nil {
        endingText = submittedText
        return
      }
      // 失敗した後も次の照合の機会がない。送った分と同じテキストを渡し、新しく書き込まずに反映だけを確かめる（AC-09）
      if sentWrite { write(submittedText) }
      finish(previewText: submittedText)
    }
  }

  /// セッションをキャンセルし、書き込んだテキストを取り除く。別のセッションなら何もせず `nil` を返す。
  @discardableResult
  func cancel(_ sessionID: SessionID) -> RealtimeDirectUndoOutcome? {
    // 認識が終わっていても、書き込みが残っている間は受け付ける
    let isPending = isDraining && self.sessionID == sessionID
    guard filter.cancel(sessionID) || isPending else { return nil }
    if usesPaste, queue != nil {
      // 送った貼り付けとクリップボードの復元を終えてから取り除く
      queuedText = nil
      endingText = nil
      isCancelled = true
      return .reverting
    }
    resetLanding()
    return undo()
  }

  /// 書き込んだテキストを取り除き、開始前の入力欄に戻す（AC-15）。認識の終了後か、キャンセルのときに呼ぶ。一度だけ行える。
  @discardableResult
  func undo() -> RealtimeDirectUndoOutcome {
    guard queue == nil, var session, session.state.kind != .undone else { return .noSession }
    defer { self.session = session }
    let focused = inspector.focusedTarget()
    // 機密入力に変わった入力欄には触れない（7章）。書き込み中なら直接の書き込みもやめる
    guard sensitiveReasons(focused, on: session.target).isEmpty else {
      session.stop(.interrupted)
      return .unavailable(.interrupted)
    }
    // 完了後にフォーカスが一時的に別の入力欄にあるだけなら、記録を進めずに後で取り消せるようにする
    if case .finished = session.state, focused?.id != session.target {
      return .unavailable(focused == nil ? .targetMissing : .targetChanged)
    }
    let observation = observe(focused?.id)
    let undo: RealtimeDirectUndo
    do {
      undo = try session.undo(observation: observation)
    } catch {
      return .noSession
    }
    switch undo {
    case .nothingToRevert:
      return .nothingToRevert
    case .unavailable(let reason):
      return .unavailable(reason)
    case .revert(let edit):
      if usesPaste, let paster {
        var reverted = session
        queue = Task {
          // 照合してからここまでに利用者が編集していたら、古い範囲を消さないよう入力欄に触れない
          let current = observe(inspector.focusedTarget()?.id)
          if current.target == observation.target, current.value == observation.value {
            _ = await apply(edit, of: &reverted, with: paster)
          }
          queue = nil
        }
        return .reverting
      }
      let response = field.replaceVisible(
        edit.range, with: edit.replacement, caretLocation: edit.caretLocation,
        in: session.target)
      return response == .succeeded ? .reverted : .writeFailed
    }
  }

  // MARK: - 変換

  /// 暫定のテキストの末尾のカタカナは、語の途中（「スラック」→「スラックチャンネル」）で何度も書き換わらないよう変えずに残す
  private func convert(_ text: String, isProvisional: Bool) -> String {
    guard let conversion else { return text }
    guard isProvisional else { return conversion(text) }
    let tail = text.reversed().prefix(while: Self.isKatakana).count
    return conversion(String(text.dropLast(tail))) + text.suffix(tail)
  }

  /// カタカナ（長音記号を含む）か
  private static func isKatakana(_ character: Character) -> Bool {
    character.unicodeScalars.allSatisfy { (0x30A1...0x30FE).contains($0.value) }
  }

  // MARK: - 書き込み

  private var canPaste: Bool { paster?.isAvailable == true }

  /// 確定済みテキスト全体を書き込む。順に書き込む処理の途中・貼り付けのときは、その処理に任せる
  private func submit(_ text: String) {
    if queue == nil, !usesPaste {
      write(text)
      // 反映されたことを確かめられなければ、確かめるまで次の書き込みを待たせる
      guard unlandedSince != nil, canPaste, let session, case .writing = session.state
      else { return }
    }
    queuedText = text
    if queue == nil {
      let current = generation
      isDraining = true
      queue = Task { await drain(current) }
    }
  }

  /// 反映を確かめてから、`queuedText` を1つずつ書き込む。認識が終わっていれば締める
  private func drain(_ current: Int) async {
    if !usesPaste {
      await decideRoute(current)
      guard generation == current else { return }
    }
    while queuedText != nil {
      // 途中経過は1文字ずつ続けて届くため、少し待って1回の貼り付けにまとめる
      if usesPaste, endingText == nil {
        await clock.sleep(for: timing.readBackInterval)
      }
      guard let text = queuedText else { break }
      queuedText = nil
      if usesPaste {
        await paste(text)
      } else {
        write(text)
      }
    }
    // 切り替える前の書き込みが遅れて反映されていないかを、締める前に確かめる
    if usesPaste {
      noteLateLanding()
    }
    queue = nil
    isDraining = false
    if isCancelled {
      isCancelled = false
      undo()
    } else if let text = endingText {
      endingText = nil
      if !usesPaste {
        write(text)
      }
      finish(previewText: text)
    }
  }

  /// 最初の AX の書き込みが反映されるのを待つ。挿入の読み戻しと同じ時間が過ぎても入力欄が始める前のままなら、貼り付けに切り替える。
  /// 途中で変わった・確かめられないなら AX のまま続け、次の照合に任せる
  private func decideRoute(_ current: Int) async {
    guard let since = unlandedSince, let session, let paster else { return }
    while isUntouched(session) {
      guard clock.elapsed() < since + timing.readBackTimeout else {
        usesPaste = true
        pasteApps.insert(app)
        AppLog.session.notice("Realtime Direct: 書き込みが反映されないため、貼り付けに切り替えます")
        hasAbandonedWrite = sentWrite
        sentWrite = false
        unlandedSince = nil
        self.session?.discardWrites()
        // 反映しない書き込みでもカーソルだけは動かすアプリがあるため、書き込みを始めた位置に戻す
        _ = await paster.select(
          FieldSnapshot.Selection(location: session.anchor, length: 0), in: session.target)
        return
      }
      await clock.sleep(for: timing.readBackInterval)
      guard generation == current else { return }
    }
    unlandedSince = nil
  }

  /// 認識の途中経過をどう扱ったかを残す（途切れの調査用。本文は出さず、文字数だけ）
  private func logEvent(_ handling: StaticString, length: Int) {
    AppLog.session.notice(
      """
      Realtime Direct: 認識=\(handling.description, privacy: .public) 文字数=\(length, privacy: .public) \
      書き込み待ち=\(self.queue != nil, privacy: .public)
      """)
  }

  /// 確定済みテキスト全体を受け取り、差分を貼り付ける。照合に失敗した・反映を確かめられなければやめる
  private func paste(_ text: String) async {
    guard let paster, var next = session, case .writing = next.state else { return }
    let focused = inspector.focusedTarget()
    guard sensitiveReasons(focused, on: next.target).isEmpty else {
      session?.stop(.interrupted)
      return
    }
    guard let step = try? next.update(to: text, observation: observe(focused?.id)),
      case .write(let edit) = step
    else {
      logMismatch(of: next)
      session = next
      return
    }
    // 組み込みのターミナルと見分けられないアプリへは、改行を送らない（INS-03）
    guard focused?.isElectronApp != true || !edit.replacement.contains(where: \.isNewline) else {
      AppLog.session.notice("Realtime Direct: 改行を含むため、貼り付けをやめます")
      session?.stop(.interrupted)
      return
    }
    let startedAt = clock.elapsed()
    let outcome = await apply(edit, of: &next, with: paster)
    AppLog.session.notice(
      """
      Realtime Direct: 貼り付け=\(AppLog.label(outcome), privacy: .public) \
      置き換え=\(edit.range.length, privacy: .public)を\(edit.replacement.utf16.count, privacy: .public)に \
      所要ms=\(Self.milliseconds(self.clock.elapsed() - startedAt), privacy: .public)
      """)
    if outcome != .landed {
      logUnlanded("貼り付け=\(AppLog.label(outcome))", edit, of: next)
      next.stop(.writeFailed)
      noteFailure(of: next)
    } else if let rebase = next.rebase, rebase != session?.rebase {
      AppLog.session.notice(
        "Realtime Direct: 読み戻した値を基準に取り直しました: 位置のずれ=\(rebase.shift, privacy: .public) 長さの増減=\(rebase.lengthChange, privacy: .public)"
      )
    }
    if outcome != .notSent {
      if !sentWrite {
        AppLog.session.notice("Realtime Direct: 最初の貼り付けを終えました")
      }
      sentWrite = true
    }
    session = next
  }

  static func milliseconds(_ duration: Duration) -> Int {
    Int(duration.components.seconds) * 1000
      + Int(duration.components.attoseconds / 1_000_000_000_000_000)
  }

  /// `session` の記録を進めた置き換えを貼り付け、記録どおりの値になるまで待つ。最初の貼り付けが、値と選択範囲の数え方の
  /// 違いで記録と違う位置に入っていたら、`session` の記録をその位置に合わせる
  private func apply(
    _ edit: RealtimeDirectEdit, of session: inout RealtimeDirectSession,
    with paster: RealtimeDirectPaster
  ) async -> RealtimeDirectPasteOutcome {
    let target = session.target
    var confirmed = session
    let outcome = await paster.apply(
      edit, in: target,
      isStillTargeting: {
        let focused = inspector.focusedTarget()
        return focused?.id == target && sensitiveReasons(focused, on: target).isEmpty
      },
      isWritten: { confirmed.confirmWritten($0) })
    session = confirmed
    return outcome
  }

  /// 確定済みテキスト全体を受け取り、差分を書き込む。照合に失敗したら直接の書き込みをやめる。
  private func write(_ text: String) {
    guard var session, case .writing = session.state else { return }
    defer { self.session = session }
    let focused = inspector.focusedTarget()
    // 録音開始時と同じ入力欄でも、セキュア入力などに変わったら書き込まない（7章）
    guard sensitiveReasons(focused, on: session.target).isEmpty else {
      session.stop(.interrupted)
      return
    }
    let step: RealtimeDirectStep
    do {
      step = try session.update(to: text, observation: observe(focused?.id))
    } catch {
      return
    }
    guard case .write(let edit) = step else {
      logMismatch(of: session)
      return
    }
    let response = field.replaceVisible(
      edit.range, with: edit.replacement, caretLocation: edit.caretLocation, in: session.target)
    if response == .rejectedBeforeSend, !sentWrite, canPaste {
      // AX で書き込めない入力欄。何も送っていないため、待たずに貼り付けに切り替える
      unlandedSince = clock.elapsed() - timing.readBackTimeout
      return
    }
    if response != .rejectedBeforeSend {
      if !sentWrite {
        unlandedSince = clock.elapsed()
      }
      sentWrite = true
      // 送った直後に反映されたかを見る。後で利用者が送信・取り消しをして元の値に戻っても、反映されなかったと取り違えない
      if unlandedSince != nil, !isUntouched(session) {
        unlandedSince = nil
      }
    }
    // 失敗を返しても入力欄が元のままなら、反映しないアプリと同じく貼り付けに切り替えられる
    if response != .succeeded, unlandedSince == nil || !canPaste {
      logUnlanded("AX=\(AppLog.label(response))", edit, of: session)
      session.stop(.writeFailed)
      noteFailure(of: session)
    }
  }

  /// 照合に失敗してやめたとき、入力欄の状態と記録の食い違いを残す
  private func logMismatch(of session: RealtimeDirectSession) {
    guard case .stopped(let reason) = session.state else { return }
    logUnlanded("照合=\(AppLog.label(reason))", nil, of: session)
    noteFailure(of: session)
  }

  /// 書き込みを確かめられずにやめた時点で、失敗に数えるかと記録先のサイトを決める。認識が終わるころには別のサイトや
  /// 入力欄に移っていることがあるため、後からは決めない。やめる前に入力対象が変わった・機密入力になった回は数えない
  private func noteFailure(of session: RealtimeDirectSession) {
    guard let app, reliability != nil, case .stopped(let reason) = session.state else { return }
    switch reason {
    case .writeFailed, .fieldChanged, .rangeUnverifiable: break
    default: return
    }
    let focused = inspector.focusedTarget()
    guard focused?.id == session.target, sensitiveReasons(focused, on: session.target).isEmpty
    else { return }
    if !hasReadSite {
      site = readSite(app)
      hasReadSite = true
    }
    isFailureCounted = true
  }

  /// 書き込みを確かめられずにやめるとき、入力欄の状態と記録の食い違いを残す。本文は出さず、長さと位置だけを出す。
  /// 機密入力に変わった入力欄は読まない（7章）
  private func logUnlanded(
    _ result: String, _ edit: RealtimeDirectEdit?, of session: RealtimeDirectSession
  ) {
    let focused = inspector.focusedTarget()
    guard sensitiveReasons(focused, on: session.target).isEmpty else {
      AppLog.session.notice(
        "Realtime Direct: 書き込みを確かめられませんでした: \(result, privacy: .public) 機密入力のため読みません")
      return
    }
    let found = session.diagnose(observe(focused?.id))
    func number(_ value: Int?) -> String { value.map(String.init) ?? "なし" }
    AppLog.session.notice(
      """
      Realtime Direct: 書き込みを確かめられませんでした: \(result, privacy: .public) \
      置き換え=\(number(edit?.range.location), privacy: .public)から\
      \(number(edit?.range.length), privacy: .public)を\
      \(number(edit?.replacement.utf16.count), privacy: .public)に \
      貼り付けに切り替え済み=\(self.usesPaste, privacy: .public) \
      入力対象が同じ=\(found.isSameTarget, privacy: .public) \
      開始位置=\(found.anchor, privacy: .public) 値の開始位置=\(found.valueAnchor, privacy: .public) \
      書き込んだ文字の出現=\(number(found.writtenOccurrences), privacy: .public) 開始時=\(found.initialLength, privacy: .public) \
      期待=\(found.expectedLength, privacy: .public) \
      実際=\(number(found.actualLength), privacy: .public) \
      先頭の一致=\(number(found.matchingPrefixLength), privacy: .public) \
      末尾の一致=\(number(found.matchingSuffixLength), privacy: .public) \
      今は記録どおり=\(found.isWritten, privacy: .public) \
      開始時のまま=\(found.isUntouched, privacy: .public) \
      期待するカーソル=\(found.expectedCaretLocation, privacy: .public) \
      選択=\(number(found.selection?.location), privacy: .public)から\
      \(number(found.selection?.length), privacy: .public)
      """)
  }

  /// 認識を終え、書き込みを送った後に直接の書き込みをやめていたら確定テキスト全体をプレビューに出す（AC-09）。
  /// 何も送らないうちにやめていたら、呼び出し側が一括で挿入するためプレビューに出さない。
  /// 書き込みが一度も反映されていなければ、`settlesLater` のときはプレビューに出すかを `settle()` で決める
  private func finish(previewText: String, settlesLater: Bool = false) {
    guard var session else { return }
    try? session.finish()
    self.session = session
    guard case .stopped(let reason) = session.state, sentWrite, !previewText.isEmpty else { return }
    if settlesLater, unlandedSince != nil {
      unsettledText = previewText
    } else {
      showStopped(previewText, reason)
    }
  }

  private func showStopped(_ text: String, _ reason: RealtimeDirectStopReason) {
    preview.showPreview(text: text, cause: .realtimeDirectStopped(reason, wroteText: sentWrite))
  }

  // MARK: - 反映の確認

  /// 認識の完了後、`completion` を読む前に呼ぶ。順に書き込む処理が残っていれば終わるのを待つ。
  /// 貼り付けを使えず、書き込みが一度も反映されていなければ、反映を待って確かめる（INS-05）。
  ///
  /// 送ってから挿入の読み戻しと同じ時間（`InsertionTiming.readBackTimeout`）が過ぎても入力欄が始める前のままなら、
  /// 何も書き込んでいない扱い（`stoppedBeforeWriting`）にする。途中で変わった・確かめられないなら、二重に入れないよう
  /// 書き込んだ扱いのまま全体をプレビューに出す。待つ間にキャンセルされたら何もしない
  func settle() async {
    await settleLanding()
    recordReliability()
  }

  /// 最後まで書き込めたか、書き込みを確かめられずに途中でやめたかを、アプリごとに覚える。利用者の操作でやめた回
  /// （フォーカスの移動・カーソルの移動・機密入力）は数えない（`noteFailure(of:)`）
  private func recordReliability() {
    guard !recordedReliability, let app, let reliability, sentWrite else { return }
    switch completion {
    case .finished:
      // 始めたときにサイトを読んでいなければ、このアプリの記録はなく、消すものもない
      guard hasReadSite else { break }
      reliability.recordSuccess(app, site: site)
    case .stoppedAfterWriting where isFailureCounted:
      reliability.recordFailure(app, site: site)
    default:
      return
    }
    recordedReliability = true
  }

  private func settleLanding() async {
    await queue?.value
    guard let text = unsettledText, let since = unlandedSince, let session,
      case .stopped(let reason) = session.state
    else { return }
    unsettledText = nil
    let current = generation
    while isUntouched(session) {
      guard clock.elapsed() < since + timing.readBackTimeout else {
        sentWrite = false
        return
      }
      await clock.sleep(for: timing.readBackInterval)
      guard !Task.isCancelled, generation == current else { return }
    }
    showStopped(text, reason)
  }

  /// 遅れて反映されていたら記録する。書き込みをやめた後は次の照合がないため、認識イベントが届くたびに呼ぶ。
  /// 後で利用者が送信して元の値に戻っても、反映されなかったと取り違えない（INS-03）。
  /// フォーカスが外れているなどで読めないときは決めない
  private func noteLateLanding() {
    guard unlandedSince != nil || hasAbandonedWrite, let session,
      inspector.focusedTarget()?.id == session.target, !isUntouched(session)
    else { return }
    unlandedSince = nil
    if hasAbandonedWrite {
      hasAbandonedWrite = false
      sentWrite = true
    }
  }

  private func resetLanding() {
    unlandedSince = nil
    unsettledText = nil
    queue = nil
    isDraining = false
    queuedText = nil
    endingText = nil
    generation += 1
  }

  /// 入力欄が、書き込みを始める前のままか。機密入力に変わった入力欄は読まずに `false`（7章）
  private func isUntouched(_ session: RealtimeDirectSession) -> Bool {
    let focused = inspector.focusedTarget()
    guard sensitiveReasons(focused, on: session.target).isEmpty else { return false }
    return session.isUntouched(observe(focused?.id))
  }

  // MARK: - 判定

  /// 入力欄の状態を読む。フォーカス中の入力対象が記録した入力対象でなければ、値は読まない（照合で止まる）。
  private func observe(_ focused: InsertionTargetID?) -> RealtimeDirectFieldObservation {
    guard let focused, session.map({ $0.target == focused }) ?? true else {
      return RealtimeDirectFieldObservation(target: focused, value: nil, selectedRange: nil)
    }
    let snapshot = field.visibleSnapshot(of: focused)
    return RealtimeDirectFieldObservation(
      target: focused, value: snapshot.value,
      selectedRange: snapshot.selection.flatMap {
        UTF16TextRange(location: $0.location, length: $0.length)
      })
  }

  /// フォーカス中の入力対象が `recorded` のときの機密入力の理由。違う・特定できない入力対象は、
  /// 入力欄に触れないことが照合（入力対象の消失・変更）で決まるため、ここでは理由を返さない。
  private func sensitiveReasons(
    _ target: FocusedInsertionTarget?, on recorded: InsertionTargetID?
  ) -> Set<SensitiveInputReason> {
    guard let target, target.id == recorded else { return [] }
    let context = SensitiveInputContext(
      secureField: target.secureField,
      secureEventInput: inspector.secureEventInput(),
      app: target.app)
    return sensitivePolicy.decide(context).reasons
  }
}

extension RealtimeDirectWriter {
  /// 本番のアダプターで組み立てる。挿入と同じ `AccessibilityInsertionTarget` を渡し、録音開始時の入力対象の記録を共有する。
  ///
  /// 除外したアプリ（`RealtimeDirectExclusions.known`）とターミナル系のアプリ（`KnownTerminalApps`）では使わない。
  /// 機密入力の判定はセッションの開始ごとに `sensitivePolicy` を呼ぶ
  static func system(
    target: AccessibilityInsertionTarget,
    preview: any InsertionPreviewPresenting,
    exclusions: RealtimeDirectExclusions = .known,
    reliability: RealtimeDirectReliabilityStore? = RealtimeDirectReliabilityStore(),
    site: @escaping @MainActor (String) -> SiteHost? = { _ in nil },
    sensitivePolicy: @escaping @MainActor () -> SensitiveInputPolicy = { SensitiveInputPolicy() },
    conversion: @escaping @MainActor () async -> RealtimeDirectConversion? = { nil }
  ) -> RealtimeDirectWriter {
    RealtimeDirectWriter(
      inspector: target, field: target, preview: preview,
      paster: RealtimeDirectPaster(
        field: target, pasteboard: SystemInsertionPasteboard(),
        keyEvents: CGEventInsertionKeyEvents(), permissions: SystemInsertionPermissions(),
        clock: ContinuousInsertionClock()),
      exclusions: exclusions, reliability: reliability, site: site,
      policy: InsertionPolicy(profiles: KnownTerminalApps.profiles),
      sensitivePolicy: sensitivePolicy, conversion: conversion)
  }
}
