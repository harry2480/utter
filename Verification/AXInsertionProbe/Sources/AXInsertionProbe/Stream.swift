import AppKit
import ApplicationServices
import UtterCore

/// 逐次貼り付け（Realtime Direct を Pasteboard で行う案, AC-15）の計測の設定
struct StreamOptions {
  /// 対象のアプリ。これ以外が前面なら貼り付けない
  var pid: pid_t = 0
  /// 対象のウインドウのタイトルに含まれるはずの文字列。違えば貼り付けない
  var title = ""
  var label = ""
  var runs = 5
  /// 確定した分が届く間隔の代わり
  var interval = 0.4
  var outputDirectory = "results"
  /// 始める前に ⌘F を送り、検索欄を対象にする
  var opensFind = false
  /// 対象のアプリが自動保存する検証用のファイル。読み戻しと食い違うときに、実際に入ったかを確かめる
  var file: String?
  /// 逐次貼り付けの代わりに、本体と同じ経路の順で1文だけ入れ、ファイルに何回入ったかを数える（二重挿入の再現）
  var usesPlan = false
  /// 本体の Realtime Direct と同じ順（AX の書き込み → 反映されなければ貼り付け → 選択して Delete）を試す
  var usesDirect = false
}

/// 1回分（3つに分けた貼り付け → 途中の語の訂正 → ⌘Z での取り消し）の記録。入力欄の中身は残さない
struct StreamRecord: Codable {
  var label = ""
  var bundleID = ""
  var appVersion = ""
  var role = ""
  var run = 0
  /// 始められなかった・途中でやめた理由。なければ空
  var stopped = ""
  /// 分ごとに、⌘V を送ってから期待どおりの値になるまでの時間。ならなければ -1
  var chunkMs: [Double] = []
  /// 訂正する語を AX で選べたか
  var selectedRange = false
  /// 訂正の貼り付けが期待どおりの値になるまでの時間。ならなければ -1、試していなければ nil
  var correctionMs: Double?
  /// 訂正の後、カーソルを末尾へ戻せたか
  var caretRestored = false
  /// 全体が最後に期待どおりになったか
  var finalMatches = false
  var restores: [String] = []
  /// 元の値に戻るまでの ⌘Z の回数。戻らなければ -1
  var undoCount: Int?
  /// 貼り付けを読み戻しで確かめられなかったときの値の変わり方（unchanged / differs / unreadable）
  var mismatch: String?
  /// そのとき、検証用のファイルには貼り付けた文が入っていたか（`file` を渡したときだけ）
  var landedInFile: Bool?
  /// `usesPlan` のとき、試した経路ごとの読み戻しと、その時点でファイルに入っていた回数
  var planSteps: [String]?
}

@MainActor
enum Stream {
  /// 音声認識の確定の届き方をまねたダミー文。最後に「いい」を「良い」へ直す
  static let chunks = ["# utter検証 こんにちは。", "今日はいい", "天気です。"]
  static let wrong = "いい"
  static let fixed = "良い"
  static let marker = "# utter検証"
  static let timeout = 1.5

  static func run(_ options: StreamOptions) -> Int32 {
    guard Permissions.isAccessibilityTrusted(prompt: false),
      Permissions.canPostEvents(request: false)
    else {
      print(Permissions.guidance)
      return 1
    }
    var failed = 0
    for run in 1...options.runs {
      var record = StreamRecord()
      record.label = options.label
      record.run = run
      trial(&record, options)
      if !record.finalMatches { failed += 1 }
      do {
        try append(record, to: options.outputDirectory)
      } catch {
        print("記録の書き込みに失敗しました: \(error.localizedDescription)")
        return 1
      }
      print(
        "[\(options.label) \(run)/\(options.runs)] 全体=\(record.finalMatches ? "一致" : "不一致") "
          + "分ごと(ms)=\(record.chunkMs.map { Int($0) }) "
          + "訂正(ms)=\(record.correctionMs.map { "\(Int($0))" } ?? "未") "
          + "取り消し=\(record.undoCount.map { "\($0)回" } ?? "未") "
          + "復元=\(Set(record.restores).sorted()) \(record.stopped) "
          + "\(record.planSteps?.joined(separator: " → ") ?? "")\(record.mismatch ?? "") \(record.landedInFile.map { "ファイルに入った=\($0)" } ?? "")"
      )
      Thread.sleep(forTimeInterval: 0.3)
    }
    return failed == 0 ? 0 : 3
  }

  private static func trial(_ record: inout StreamRecord, _ options: StreamOptions) {
    guard bringToFront(options) else {
      record.stopped = "not-front"
      return
    }
    if options.opensFind {
      sendKey(3, flags: .maskCommand)  // F
      Thread.sleep(forTimeInterval: 0.5)
    }
    guard let target = target(options) else {
      record.stopped = "no-focus"
      return
    }
    record.bundleID = target.bundleID
    record.appVersion = target.appVersion
    record.role = target.role
    guard !target.isSecureField, !Permissions.isSecureEventInputEnabled else {
      record.stopped = "secure"
      return
    }
    guard let original = AX.string(target.element, AXAttribute.value),
      let selection = AX.selectedRange(target.element)
    else {
      record.stopped = "unreadable"
      return
    }
    // 検証用の空の欄か、前の回の残りがある欄だけに書く。利用者の文がある欄には触れない
    guard original.allSatisfy(\.isWhitespace) || original.contains(marker) else {
      record.stopped = "not-test-field"
      return
    }
    let anchor = selection.location
    guard selection.length == 0, anchor >= 0, anchor <= original.utf16.count else {
      record.stopped = "bad-selection"
      return
    }

    if options.usesDirect {
      runDirect(&record, target, options, original, anchor)
      return
    }
    if options.usesPlan {
      runPlan(&record, target, options)
      return
    }

    var written = ""
    var hasSent = false
    for chunk in chunks {
      guard isSafe(target, options) else {
        record.stopped = "target-changed"
        return
      }
      written += chunk
      let (ms, sent) = paste(
        chunk, expecting: spliced(original, at: anchor, written), in: target, &record)
      hasSent = hasSent || sent
      record.chunkMs.append(ms)
      guard ms >= 0 else {
        record.stopped = "chunk-mismatch"
        let value = AX.string(target.element, AXAttribute.value)
        record.mismatch = value.map { same($0, original) ? "unchanged" : "differs" } ?? "unreadable"
        if let file = options.file {
          Thread.sleep(forTimeInterval: 1.0)
          let saved = try? String(contentsOfFile: file, encoding: .utf8)
          // 前の回の残りを今回の分と数えないよう、始める前の欄にあった回数より増えたかを見る
          record.landedInFile =
            saved.map { count(of: written, in: $0) > count(of: written, in: original) } ?? false
        }
        break
      }
      Thread.sleep(forTimeInterval: options.interval)
    }

    if record.stopped.isEmpty {
      correct(&record, target, options, original, anchor, written)
    }
    // ⌘V を一度も送っていなければ、⌘Z は検証前の編集を取り消してしまう
    if hasSent { undo(&record, target, options, original) }
  }

  /// 本体（InsertionExecutor）と同じ `InsertionPolicy` と判定で経路を順に試す
  private static func runPlan(
    _ record: inout StreamRecord, _ target: FocusedTarget, _ options: StreamOptions
  ) {
    guard let file = options.file else {
      record.stopped = "no-file"
      return
    }
    // 回ごとに違う文にして、前の回の残りを数えない
    let text = "\(marker) \(UUID().uuidString.prefix(8))。"
    let id = InsertionTargetID(rawValue: "probe")
    let plan = InsertionPolicy().plan(
      app: target.bundleID, verification: .compare(recorded: id),
      permittedRoutes: [.accessibility, .pasteboard, .keyEvents])
    var attempts: [InsertionResult] = []
    var steps: [String] = []
    while case .tryRoute(let route) = plan.nextStep(after: attempts, currentTarget: id) {
      guard isSafe(target, options) else {
        record.stopped = "target-changed"
        break
      }
      let before = ReadBack.snapshot(target.element)
      let response: InsertionResponse
      var pending: PendingRestore?
      switch route {
      case .accessibility: response = Inserter.axSelected(target.element, text: text)
      case .pasteboard:
        let insertion = Inserter.pasteboard(text: text, markers: .both)
        response = insertion.response
        pending = insertion.pending
      default: response = Inserter.cgEvent(text: text)
      }
      let (readBack, _) = ReadBack.poll(
        element: target.element, before: before, text: text, timeout: timeout)
      if let pending {
        Thread.sleep(forTimeInterval: 0.3)
        record.restores.append(
          PasteboardRestorer.restore(
            pending.snapshot, on: .general, policy: pending.policy
          ).rawValue)
      }
      Thread.sleep(forTimeInterval: 0.5)
      let saved = (try? String(contentsOfFile: file, encoding: .utf8)) ?? ""
      steps.append(
        "\(route):\(response)/\(readBack)/\(count(of: text, in: saved))回")
      attempts.append(.classify(route: route, response: response, readBack: readBack))
    }
    record.planSteps = steps
    record.finalMatches = steps.last?.hasSuffix("/1回") == true
  }

  /// 反映されない AX の書き込みの後のカーソル、貼り付け直後のカーソル、選択した文の Delete での削除を確かめる
  private static func runDirect(
    _ record: inout StreamRecord, _ target: FocusedTarget, _ options: StreamOptions,
    _ original: String, _ anchor: Int
  ) {
    let text = "\(marker) こんにちは。"
    let end = anchor + text.utf16.count
    func isSelected(_ location: Int, _ length: Int) -> Bool {
      let current = AX.selectedRange(target.element)
      return current?.location == location && current?.length == length
    }
    func value() -> String? { AX.string(target.element, AXAttribute.value) }
    var steps: [String] = []
    let response = Inserter.axSelected(target.element, text: text)
    let caretError = AX.setSelectedRange(target.element, CFRange(location: end, length: 0))
    Thread.sleep(forTimeInterval: 1.5)
    let ignored = same(value(), original)
    steps.append("AX=\(response) カーソル設定=\(caretError) 元のまま=\(ignored)")
    steps.append("カーソルが動いた=\(!isSelected(anchor, 0))")
    if ignored, isSafe(target, options) {
      _ = AX.setSelectedRange(target.element, CFRange(location: anchor, length: 0))
      steps.append("戻せた=\(poll { isSelected(anchor, 0) })")
      let (ms, _) = paste(
        text, expecting: spliced(original, at: anchor, text), in: target, &record)
      steps.append("貼り付け=\(Int(ms))ms 直後のカーソル=\(poll { isSelected(end, 0) })")
    }
    guard isSafe(target, options) else {
      record.stopped = "target-changed"
      record.planSteps = steps
      return
    }
    // 今回の文が入っていなければ、選択して消すと元からある文を壊す
    guard same(value(), spliced(original, at: anchor, text)) else {
      record.stopped = "not-inserted"
      record.planSteps = steps
      return
    }
    _ = AX.setSelectedRange(target.element, CFRange(location: anchor, length: text.utf16.count))
    let selected = poll { isSelected(anchor, text.utf16.count) }
    if selected { sendKey(51, flags: []) }  // Delete
    let removed = selected && poll { same(value(), original) }
    steps.append("選択=\(selected) 削除=\(removed) 最後のカーソル=\(poll { isSelected(anchor, 0) })")
    record.planSteps = steps
    record.finalMatches = removed
  }

  private static func correct(
    _ record: inout StreamRecord, _ target: FocusedTarget, _ options: StreamOptions,
    _ original: String, _ anchor: Int, _ written: String
  ) {
    guard isSafe(target, options) else {
      record.stopped = "target-changed"
      return
    }
    let offset = (written as NSString).range(of: wrong)
    let range = CFRange(location: anchor + offset.location, length: offset.length)
    _ = AX.setSelectedRange(target.element, range)
    record.selectedRange = poll {
      let current = AX.selectedRange(target.element)
      return current?.location == range.location && current?.length == range.length
    }
    guard record.selectedRange else {
      record.stopped = "range-not-selected"
      return
    }
    let final = (written as NSString).replacingCharacters(in: offset, with: fixed)
    let (ms, _) = paste(fixed, expecting: spliced(original, at: anchor, final), in: target, &record)
    record.correctionMs = ms
    guard ms >= 0 else {
      record.stopped = "correction-mismatch"
      return
    }
    record.finalMatches = true
    let caret = anchor + final.utf16.count
    _ = AX.setSelectedRange(target.element, CFRange(location: caret, length: 0))
    record.caretRestored = poll {
      let current = AX.selectedRange(target.element)
      return current?.location == caret && current?.length == 0
    }
  }

  private static func undo(
    _ record: inout StreamRecord, _ target: FocusedTarget, _ options: StreamOptions,
    _ original: String
  ) {
    for count in 1...10 {
      guard isSafe(target, options) else { return }
      sendKey(6, flags: .maskCommand)  // Z
      Thread.sleep(forTimeInterval: 0.2)
      if same(AX.string(target.element, AXAttribute.value), original) {
        record.undoCount = count
        return
      }
    }
    record.undoCount = -1
  }

  /// 貼り付けて、期待どおりの値になるまでの時間（ms。ならなければ -1）と、⌘V を送ったかを返す
  private static func paste(
    _ text: String, expecting expected: String, in target: FocusedTarget,
    _ record: inout StreamRecord
  ) -> (ms: Double, sent: Bool) {
    let insertion = Inserter.pasteboard(text: text, markers: .both)
    let clock = ContinuousClock()
    let start = insertion.sentAt ?? clock.now
    let landed =
      insertion.response == .succeeded
      && poll { same(AX.string(target.element, AXAttribute.value), expected) }
    let elapsed = (clock.now - start) / .milliseconds(1)
    if let pending = insertion.pending {
      Thread.sleep(forTimeInterval: 0.3)
      record.restores.append(
        PasteboardRestorer.restore(
          pending.snapshot, on: .general, policy: pending.policy
        ).rawValue)
    }
    return (landed ? elapsed : -1, insertion.sentAt != nil)
  }

  // MARK: - 対象の確認

  private static func bringToFront(_ options: StreamOptions) -> Bool {
    let app = AXUIElementCreateApplication(options.pid)
    _ = AX.set(app, "AXFrontmost", kCFBooleanTrue)
    return poll { AX.frontmostApplicationPID() == options.pid && titleMatches(options) }
  }

  private static func titleMatches(_ options: StreamOptions) -> Bool {
    let app = AXUIElementCreateApplication(options.pid)
    AXUIElementSetMessagingTimeout(app, AX.messagingTimeout)
    guard let window = AX.element(AX.copy(app, "AXFocusedWindow")) else { return false }
    return AX.string(window, "AXTitle")?.contains(options.title) == true
  }

  /// フォーカス中の入力欄。Chromium 系は公開が遅れるため、役割を読んで促しながら最大3秒探す
  private static func target(_ options: StreamOptions) -> FocusedTarget? {
    let app = AXUIElementCreateApplication(options.pid)
    for _ in 0..<15 {
      if let target = FocusedTarget.current(), target.pid == options.pid,
        AX.selectedRange(target.element) != nil
      {
        return target
      }
      _ = AX.string(app, AXAttribute.role)
      if let window = AX.element(AX.copy(app, "AXFocusedWindow")) {
        _ = AX.string(window, AXAttribute.role)
      }
      Thread.sleep(forTimeInterval: 0.2)
    }
    return nil
  }

  private static func isSafe(_ target: FocusedTarget, _ options: StreamOptions) -> Bool {
    guard !Permissions.isSecureEventInputEnabled, titleMatches(options),
      let current = FocusedTarget.current()
    else { return false }
    return current.isSameElement(as: target)
  }

  // MARK: - 部品

  private static func spliced(_ value: String, at location: Int, _ text: String) -> String {
    (value as NSString).replacingCharacters(
      in: NSRange(location: location, length: 0), with: text)
  }

  private static func count(of text: String, in value: String) -> Int {
    value.components(separatedBy: text).count - 1
  }

  /// contenteditable は末尾に改行を足すことがあるため、末尾の改行だけは無視して比べる
  private static func same(_ value: String?, _ expected: String) -> Bool {
    func trimmed(_ text: String) -> String {
      var text = text
      while text.hasSuffix("\n") { text.removeLast() }
      return text
    }
    return value.map(trimmed) == trimmed(expected)
  }

  private static func poll(_ condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while true {
      if condition() { return true }
      guard Date() < deadline else { return false }
      Thread.sleep(forTimeInterval: 0.01)
    }
  }

  private static func sendKey(_ key: CGKeyCode, flags: CGEventFlags) {
    guard let source = CGEventSource(stateID: .hidSystemState) else { return }
    for down in [true, false] {
      let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down)
      event?.flags = flags
      event?.post(tap: .cghidEventTap)
    }
  }

  private static func append(_ record: StreamRecord, to directory: String) throws {
    let folder = URL(filePath: directory, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appending(path: "stream.jsonl")
    if !FileManager.default.fileExists(atPath: file.path) {
      FileManager.default.createFile(atPath: file.path, contents: nil)
    }
    let handle = try FileHandle(forWritingTo: file)
    defer { try? handle.close() }
    try handle.seekToEnd()
    try handle.write(contentsOf: JSONEncoder().encode(record) + Data("\n".utf8))
  }
}
