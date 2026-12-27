import AppKit
import Observation
import SwiftUI
import UtterAI
import UtterPersistence
import UtterText

/// 翻訳ウィンドウの操作。押したボタン・キーから `TranslationController` を呼ぶ
@MainActor
struct TranslationPanelActions {
  /// 下の入力欄に打った文を訳す（TRN-13）。空白だけなら訳さずに `false`
  var translateText: (String) -> Bool
  /// 原文のカードで直した文を訳し直す（TRN-14）。元が選んだ文なら、元の入力欄とアプリで判定し直してから送る
  var translateEditedSource: (String) -> Bool
  /// 入力画面で「@」の文脈を添えて訳す（TRN-14・#442）。送らなかったら `false`
  var translateTypedText: (String, TranslationTypedOptions) -> Bool = { _, _ in false }
  /// 文体を調整（TRN-14）の状態を保存する
  var updateWritingStyles: (TranslationWritingStyleSettings) -> Void = { _ in }
  /// 会話を翻訳（TRN-14）。打った・貼り付けた会話を話し手ごとに訳す。送らなかったら `false`
  var translateConversation: (String, TranslationTypedOptions) -> Bool = { _, _ in false }
  /// 会話の訳の下で書いた返信を、会話の相手の言語に訳す（TRN-14）。送らなかったら `false`
  var replyToConversation: (String) -> Bool = { _ in false }
  /// 会話の返信の訳をコピーする
  var copyConversationReply: () -> Void = {}
  /// 打った文を訳さずに添削する（入力画面の「添削する」, TRN-14）。2つめは「@」の文脈。送らなかったら `false`
  var proofreadText: (String, String?) -> Bool = { _, _ in false }
  /// 「あたらしく翻訳」。空の状態にする（TRN-14）
  var startNew: () -> Void
  /// 履歴を開き直す（TRN-12）
  var openHistory: (UUID) -> Void
  /// 履歴を1件消す（TRN-12）
  var deleteHistory: (UUID) -> Void = { _ in }
  /// 直前に消した履歴を戻す（TRN-12）
  var undoDeleteHistory: () -> Void = {}
  /// URL 翻訳の続きを訳す（TRN-19）
  var continuePage: () -> Void = {}
  /// 訳している途中で中断する（Esc ×2, TRN-14）
  var cancelTranslation: () -> Void = {}
  var select: (TranslationTone) -> Void
  var selectNext: () -> Void
  var copy: () -> Void
  /// 原文をコピーする
  var copySource: () -> Void
  var replace: () -> Void
  var undo: () -> Void
  var retry: () -> Void
  /// URL 翻訳（TRN-19）の初めての確認で「読みに行く」を選んだ
  var confirmPageReading: () -> Void = {}
  var chooseTarget: (TextLanguage) -> Void
  /// 訳案を読み上げる・読み上げを止める（#443）
  var speak: (TranslationTone) -> Void
  /// チップで言い直す（#442）
  var adjust: (TranslationAdjustment) -> Void
  /// 訳案の戻し訳を出す・隠す（#442）
  var backTranslate: (TranslationTone) -> Void
  /// 訳案のカードのタブ（翻訳・わかりやすく）を切り替える（TRN-18）
  var selectResultTab: (TranslationResultTab) -> Void
  /// 「@」で状況を決めて訳し直す。上限を超えて送らなかったら `false`（#442）
  var applySituation: (String) -> Bool
  /// 状況を外して訳し直す（#442）
  var clearSituation: () -> Void
  /// 候補に出す直近の状況を読み直す（状況の入力欄を開くとき, #442）
  var refreshSituations: () -> Void
  /// キーフレーズのカードを開く・閉じる（TRN-15）
  var toggleKeyPhrases: () -> Void
  /// 調整パネルで値を選んだ（TRN-16）。保存して次の翻訳から使う。いまの訳案は言い直さない
  var setAdjustOptions: (TranslationAdjustOptions) -> Void
  /// 調整パネルに出す値を、保存済みの値から読み直す（パネルを開くとき）
  var refreshAdjustOptions: () -> Void
  /// 下の入力欄に打った続きの質問を送る（TRN-17）。送らなかったら `false`（入力欄に文を残す）
  var askFollowUp: (String) -> Bool
  /// 続きの質問の候補を押した（TRN-17）。その文を質問として送る
  var askSuggestion: (TranslationFollowUpSuggestion) -> Void
  /// 続きの質問の回答を止める（届いた分を残す, TRN-17）
  var stopFollowUp: () -> Void
  /// 続きの質問の回答をコピーする（TRN-17）
  var copyFollowUp: (UUID) -> Void
  var openSettings: (PanelSettingsDestination) -> Void
  /// 翻訳を閉じて、本体ウィンドウのホームに戻る（翻訳ウィンドウの「アプリに戻る」, TRN-14）
  var returnToApp: () -> Void = {}
  var close: () -> Void
}

/// 翻訳ウィンドウ・通知・退避の表示（`TranslationPresenting`, #441, TRN-14）。
///
/// ウィンドウは前面のアプリを切り替えずにキー入力を受ける `InteractivePanel` で、マウスのある画面の中央に
/// 決まった大きさ（`windowSize`）で出す。左に履歴の一覧、右に原文と訳案、下に別の文を打つ入力欄を置く（`TranslationWindowView`）。
/// 置き換えの先は、翻訳を始めたときのアプリの入力欄のまま（ウィンドウはアプリを前面にしないため）。
/// 通知はフォーカスを奪わない小さなパネルに数秒出す。置き換え・元に戻すをしなかった文字列は、挿入と同じ退避のパネルに出す。
/// 閉じたら中身を外す（訳案・履歴の見出しをウィンドウに残さない）。原文・訳案はログに出さない（TRN-11）。
@MainActor
final class TranslationWindow: TranslationPresenting {
  /// ウィンドウの操作。組み立てで `TranslationController` につなぐ
  var actions: TranslationPanelActions?
  /// ウィンドウを Esc で閉じたときに呼ぶ
  var onClose: (() -> Void)?

  /// ウィンドウの大きさ（画面の案の 960×680）。画面が小さければ収まるまで縮める
  static let windowSize = CGSize(width: 960, height: 680)

  private let fallback: InsertionPreviewPanel
  private let pasteboard: NSPasteboard
  private let model = TranslationPanelModel()
  private var panel: InteractivePanel?
  private var noticePanel: NSPanel?
  /// 本体ウィンドウの中に出している間の、閉じたときにホームへ戻す操作（TRN-14）。`nil` なら翻訳ウィンドウに出す
  private var mainWindowLeave: (@MainActor () -> Void)?
  /// 本体ウィンドウが前面で操作を受けているか（本体ウィンドウの中に出している間だけ使う）
  private var isMainWindowActive = false
  private var noticeDismissal: Task<Void, Never>?

  static let noticeDuration: Duration = .seconds(4)

  init(
    fallback: InsertionPreviewPanel, pasteboard: NSPasteboard = .general
  ) {
    self.fallback = fallback
    self.pasteboard = pasteboard
  }

  func showPanel(_ content: TranslationPanelContent) {
    // 新しく送り始めたら（言い直し・続きを訳すなども）、前の送信の中断の確認を持ち越さない。
    // 確認の間に同じ送信が訳し終えたときは、2秒たつまで確認を残す（中断のつもりの2回目で閉じない）
    if content.phase == .translating, model.content?.phase != .translating { model.disarmCancel() }
    // 「文体を管理」は入力画面に付いているため、訳を出すときは閉じる（入力画面に戻ったときに勝手に開き直さない）
    model.isManagingWritingStyles = false
    model.content = content
    // 入力画面の「@」の候補は、翻訳を出したら閉じる（見えない候補が Esc を取らないように）
    model.isPickingEmptySituation = false
    // 新しい翻訳を始めたら（訳している途中・失敗）、または続きの質問を送れない URL 翻訳の訳を開いたら、
    // 下の入力欄を別の文を訳す欄に戻す（TRN-17・19）
    if content.phase != .finished || content.isPage { model.composeMode = .translate }
    presentIfNeeded()
  }

  func endEditing() {
    model.isEditingSource = false
    model.isEditingSituation = false
  }

  func showEmpty(target: TextLanguage, keepsSituation: Bool) {
    model.content = nil
    // 入力画面のまま訳す先だけを選び直したときは、選んだ文脈や訳し方を残す（打ちかけの本文と同じく）
    if !keepsSituation {
      model.emptySituation = nil
      model.isPickingEmptySituation = false
      model.cancelImageRead()
      // この翻訳だけの独自の指示は、次の翻訳に持ち越さない
      model.customInstruction = ""
      model.isCustomInstructionOpen = false
      model.isConversationComposing = false
      model.conversationReplyDraft = ""
    }
    model.isEditingSituation = false
    model.isEditingSource = false
    model.composeMode = .translate
    model.emptyTarget = target
    model.composeFocusRequest += 1
    presentIfNeeded()
  }

  func showHistory(_ history: TranslationHistoryList) {
    model.history = history
  }

  func showUsage(_ text: String?) {
    model.usageText = text
  }

  func showAdjustOptions(_ options: TranslationAdjustOptions) {
    model.adjustOptions = options
  }

  func showWritingStyles(_ settings: TranslationWritingStyleSettings) {
    model.writingStyles = settings
  }

  /// 本体ウィンドウの中に出しているか
  private var isInMainWindow: Bool { mainWindowLeave != nil }

  func attachToMainWindow(leave: @escaping @MainActor () -> Void) {
    mainWindowLeave = leave
    // 翻訳ウィンドウで開いていれば、中身を外さずに本体ウィンドウへ移す
    guard let panel else { return }
    panel.onClose = nil
    self.panel = nil
    panel.close()
  }

  func detachFromMainWindow() -> Bool {
    defer { mainWindowLeave = nil }
    return mainWindowLeave != nil
  }

  /// 本体ウィンドウの「翻訳」の画面に出す中身（TRN-14）。翻訳ウィンドウと同じ状態を出し、
  /// 透明なタイトルバーの余白は取らない（本体ウィンドウのツールバーに「アプリに戻る」を置く）
  func mainWindowView() -> AnyView {
    AnyView(
      TranslationWindowView(
        model: model, actions: actions ?? Self.inactiveActions, reservesTitleBar: false
      )
      .modifier(
        MainWindowActivity { [weak self] in self?.isMainWindowActive = $0 }
      )
      .onExitCommand { [weak self] in
        self?.escape(close: { self?.actions?.close() })
      })
  }

  /// Esc を押したとき。続きの質問の回答の途中なら止めるだけ、調整パネルを開いている間は閉じるだけ、
  /// 状況を打っている間は入力をやめるだけ、質問を打つ欄にしていれば訳す欄に戻すだけにする。
  /// 訳している途中なら、1回目は中断の確認、続けて2回目で中断する（TRN-14）。どれでもなければ閉じる
  private func escape(close: () -> Void) {
    if model.content?.isAnsweringFollowUp == true {
      actions?.stopFollowUp()
      return
    }
    if model.cancelSituationEditing() { return }
    if model.content?.canCancelTranslation == true {
      // 押し続けたときのキーリピートでは中断まで進めない（2回押して確かめる）
      if NSApp.currentEvent?.isARepeat == true { return }
      if model.pressEscapeToCancel() { actions?.cancelTranslation() }
      return
    }
    // 中断の確認の間に訳し終えた・止まったときは、中断のつもりの2回目で閉じない
    if model.isCancelArmed {
      model.disarmCancel()
      return
    }
    close()
  }

  /// - Parameter resetsEditing: 状況の入力・調整パネルを閉じてから開くか。本体ウィンドウから中身を移すときは、
  ///   打ちかけの状況を続けられるよう閉じない（TRN-14）
  private func presentIfNeeded(resetsEditing: Bool = true) {
    // 本体ウィンドウの中に出している間は、翻訳ウィンドウを開かない
    if isInMainWindow { return }
    if let panel, panel.isVisible { return }
    let panel = InteractivePanel(title: "utter — 翻訳")
    panel.onClose = { [weak self] in
      self?.model.reset()
      self?.panel = nil
      self?.onClose?()
    }
    // ウィンドウは Esc を SwiftUI より先に受けるため、続きの質問の回答の途中なら止めるだけ、調整パネルを開いている間は閉じるだけ、
    // 状況を打っている間は入力をやめるだけ、質問を打つ欄にしていれば訳す欄に戻すだけにする（日本語入力の変換中の Esc はパネルが渡す）
    panel.onEscape = { [weak self, weak panel] in
      self?.escape(close: { panel?.close() })
    }
    if resetsEditing {
      model.isEditingSituation = false
      model.isAdjustPanelOpen = false
    }
    self.panel = panel
    panel.present(
      TranslationWindowView(model: model, actions: actions ?? Self.inactiveActions),
      size: Self.windowSize)
  }

  func bringPanelToFront() -> Bool {
    if let leave = mainWindowLeave {
      // 本体ウィンドウの中に出している間に、ほかのアプリで選んだ文を訳した。置き換え先のアプリを前面のままにするため、
      // 本体ウィンドウ（アプリを前面にする）ではなく翻訳ウィンドウへ中身を移す。本体ウィンドウはホームへ戻す
      mainWindowLeave = nil
      leave()
      presentIfNeeded(resetsEditing: false)
      return true
    }
    return panel?.bringToFront() ?? false
  }

  var isPanelLowered: Bool {
    // 本体ウィンドウの中に出している間は、本体ウィンドウが前面にないときを「後ろへ下がっている」とみなす
    if isInMainWindow { return !isMainWindowActive }
    return panel.map { $0.isVisible && $0.isLowered } ?? false
  }

  func dismissPanel() {
    if let leave = mainWindowLeave {
      // 本体ウィンドウの中に出していた。中身を外してホームへ戻す
      mainWindowLeave = nil
      model.reset()
      leave()
      return
    }
    guard let panel else {
      // 本体ウィンドウの中に出すのをやめたあとに閉じたときも、中身を外す
      model.reset()
      return
    }
    // 閉じる操作から呼ばれたときに、もう一度 `onClose` を呼ばない
    panel.onClose = nil
    self.panel = nil
    panel.close()
    model.reset()
  }

  func showNotice(_ notice: TranslationNotice) {
    let panel = noticePanel ?? Self.makeNoticePanel()
    panel.contentView = NSHostingView(
      rootView: Text(TranslationMessage.text(for: notice))
        .fixedSize(horizontal: false, vertical: true)
        .padding(16)
        .frame(minWidth: 320, alignment: .leading))
    if noticePanel == nil {
      panel.center()
      noticePanel = panel
    }
    panel.orderFrontRegardless()
    noticeDismissal?.cancel()
    noticeDismissal = Task { [weak self] in
      try? await Task.sleep(for: Self.noticeDuration)
      guard !Task.isCancelled else { return }
      self?.noticePanel?.orderOut(nil)
    }
  }

  func showFallback(text: String, cause: SelectionReplacementFailure) {
    fallback.showPreview(text: text, message: TranslationMessage.text(for: cause))
  }

  func copy(_ text: String) -> Bool {
    // 挿入の退避と同じく、クリップボードの履歴アプリに残さない印を付ける
    let item = NSPasteboardItem()
    item.setString(text, forType: .string)
    for marker in ClipboardMarker.all {
      item.setData(Data(), forType: NSPasteboard.PasteboardType(marker))
    }
    pasteboard.clearContents()
    let copied = pasteboard.writeObjects([item])
    if copied { model.announceCopied() }
    return copied
  }

  private static let inactiveActions = TranslationPanelActions(
    translateText: { _ in false }, translateEditedSource: { _ in false }, startNew: {},
    openHistory: { _ in },
    select: { _ in }, selectNext: {}, copy: {}, copySource: {}, replace: {}, undo: {}, retry: {},
    chooseTarget: { _ in }, speak: { _ in }, adjust: { _ in }, backTranslate: { _ in },
    selectResultTab: { _ in },
    applySituation: { _ in false }, clearSituation: {}, refreshSituations: {},
    toggleKeyPhrases: {}, setAdjustOptions: { _ in }, refreshAdjustOptions: {},
    askFollowUp: { _ in false }, askSuggestion: { _ in }, stopFollowUp: {}, copyFollowUp: { _ in },
    openSettings: { _ in }, close: {})

  private static func makeNoticePanel() -> NSPanel {
    let panel = NSPanel(
      contentRect: NSRect(origin: .zero, size: NSSize(width: 360, height: 96)),
      styleMask: [.titled, .nonactivatingPanel, .utilityWindow],
      backing: .buffered, defer: true)
    panel.title = "utter — 翻訳"
    panel.hideStandardWindowButtons()
    panel.isFloatingPanel = true
    panel.level = .floating
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    panel.becomesKeyOnlyIfNeeded = true
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    return panel
  }
}

/// 本体ウィンドウが前面で操作を受けているかを知らせる（TRN-14）
private struct MainWindowActivity: ViewModifier {
  let changed: (Bool) -> Void
  @Environment(\.appearsActive) private var appearsActive

  func body(content: Content) -> some View {
    content.onChange(of: appearsActive, initial: true) { _, active in changed(active) }
  }
}
