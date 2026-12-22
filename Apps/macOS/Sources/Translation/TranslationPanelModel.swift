import AppKit
import Observation
import UtterAI
import UtterPersistence
import UtterText

/// 翻訳ウィンドウに出す内容。ウィンドウを開いたまま中身だけを差し替える
@MainActor
@Observable
final class TranslationPanelModel {
  /// 出している翻訳。`nil` は翻訳のない空の状態（下の入力欄に打てる状態, TRN-14）
  var content: TranslationPanelContent?
  /// 「@」の状況の入力欄を出しているか（#442）。出している間の Esc はウィンドウを閉じず、入力をやめる
  var isEditingSituation = false
  /// 入力画面を「会話を翻訳」にしているか（TRN-14）。打った・貼り付けた文を会話として訳す。空の状態にするたびに戻す
  var isConversationComposing = false
  /// 会話の訳の下で打っている返信（TRN-14）。本体ウィンドウへ移しても残し、ウィンドウを閉じると消す（保存しない）
  var conversationReplyDraft = ""

  /// 文体を調整（TRN-14）の保存済みの状態
  var writingStyles = TranslationWritingStyleSettings()
  /// 入力画面の「＋」で開く独自の指示の欄を開いているか
  var isCustomInstructionOpen = false
  /// 独自の指示（保存していない、この翻訳だけの文体）
  var customInstruction = ""
  /// 「文体を管理」を開いているか
  var isManagingWritingStyles = false

  /// 開いている独自の指示の欄の指示が、上限を超えているか（超えていれば訳さない）
  var isCustomInstructionTooLong: Bool {
    writingStyles.isEnabled && isCustomInstructionOpen
      && customInstruction.trimmingCharacters(in: .whitespacesAndNewlines).count
        > TranslationWritingStyle.maxInstructionCharacters
  }

  /// 入力画面から訳すときに添える文体。「文体を調整」がオフなら `nil`。独自の指示を書いていれば、選んだ文体より優先する
  var appliedWritingStyle: TranslationAppliedWritingStyle? {
    guard writingStyles.isEnabled else { return nil }
    let instruction = customInstruction.trimmingCharacters(in: .whitespacesAndNewlines)
    if isCustomInstructionOpen, !instruction.isEmpty,
      instruction.count <= TranslationWritingStyle.maxInstructionCharacters
    {
      return TranslationAppliedWritingStyle(name: "独自の指示", instruction: instruction)
    }
    return writingStyles.selectedStyle.map(TranslationAppliedWritingStyle.init)
  }

  /// 独自の指示を、また使えるように独自のスタイルとして保存する。名前は指示の先頭から付ける。保存した状態を返す（保存できなければ `nil`）
  func savingCustomInstruction() -> TranslationWritingStyleSettings? {
    let instruction = customInstruction.trimmingCharacters(in: .whitespacesAndNewlines)
    var settings = writingStyles
    let style = TranslationWritingStyle(
      name: Self.styleName(from: instruction), instruction: instruction, color: .green)
    guard settings.save(style) else { return nil }
    settings.selectedID = style.id
    return settings
  }

  /// 指示の先頭から、文体の名前を作る（1行目の先頭から、名前の上限まで）
  static func styleName(from instruction: String) -> String {
    let firstLine =
      instruction.split(whereSeparator: \.isNewline).first.map(String.init) ?? instruction
    let limit = TranslationWritingStyle.maxNameCharacters
    return firstLine.count > limit ? String(firstLine.prefix(limit - 1)) + "…" : firstLine
  }

  /// 画像を翻訳（TRN-14）で、画像から文字を読み取っている状態
  var imageReadState: TranslationImageReadState = .idle
  /// 画像の中の文字を読み取る（Mac の中だけで読み、画像は送らない）
  @ObservationIgnored var imageReader: any TranslationImageTextReading = VisionImageTextReader()
  /// 読み取りの番号。読み取っている間に別の画像を受けたら、前の結果は使わない
  @ObservationIgnored private var imageReadNumber = 0

  /// 画像の読み取りをやめる（閉じた・送った・空の状態にしたとき）。後から届いた文字は入力欄に足さず、案内も消す
  func cancelImageRead() {
    imageReadNumber += 1
    imageReadState = .idle
  }

  /// 画像の読み取りを始める。受けたときに番号を取り、読み取りの途中の案内を出す（閉じたあとに届いた結果を使わないため）
  func beginImageRead() -> Int {
    imageReadNumber += 1
    imageReadState = .reading
    return imageReadNumber
  }

  /// 画像から文字を読み取る（TRN-14）。読み取れたら、読む順に改行でつないだ文を返す。
  /// 読めなければ理由を出して `nil`。読み取った文字はログに出さない
  func readImage(_ input: TranslationImageInput) async -> String? {
    await readImage(input, number: beginImageRead())
  }

  /// `beginImageRead()` で取った番号の読み取りを進める。ファイルの読み込み・画像の変換は UI の外で行う
  func readImage(_ input: TranslationImageInput, number: Int) async -> String? {
    guard number == imageReadNumber else { return nil }
    let loaded = await Task.detached { input.loaded() }.value
    guard number == imageReadNumber else { return nil }
    let data: Data
    switch loaded {
    case .image(let image):
      data = image
    case .tooLarge:
      imageReadState = .problem(.tooLarge)
      return nil
    case .unreadable, .file, .tiff:
      imageReadState = .problem(.unreadable)
      return nil
    }
    let lines: [String]
    do {
      lines = try await imageReader.readLines(in: data)
    } catch {
      guard number == imageReadNumber else { return nil }
      AppLog.translation.notice(
        "画像を読み込めませんでした: \(AppLog.label(String(describing: type(of: error))), privacy: .public)")
      imageReadState = .problem(.unreadable)
      return nil
    }
    guard number == imageReadNumber else { return nil }
    let text = lines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
      .joined(separator: "\n")
    guard !text.isEmpty else {
      imageReadState = .problem(.noText)
      return nil
    }
    AppLog.translation.notice(
      "画像から文字を読み取りました: \(lines.count, privacy: .public)行 \(text.count, privacy: .public)文字")
    imageReadState = .idle
    return text
  }

  /// 入力画面の「@」で選んだ文脈や訳し方（TRN-14・#442）。次に訳す文に添える。空の状態にするたびに外す
  var emptySituation: String?
  /// 入力画面の「@」の候補を開いているか。開いている間の Esc はウィンドウを閉じず、候補を閉じる
  var isPickingEmptySituation = false
  /// 入力画面の「@」の候補を、本文の最後に打った「@」で開いたか（選んだら、その「@」を本文から外す）
  var pickerOpenedByTypedMark = false
  /// 入力画面の「@」の候補（画面の案の並び）
  static let emptySituationPresets = [
    "主語は「私」", "主語は「私たち」", "友達とのチャットで", "職場のチャットで", "仕事のメールで",
    "ソフトウェア開発で", "顧客対応で", "先生との会話で", "問い合わせフォームで",
  ]

  /// 原文のカードで原文を直しているか。直している間の Esc はウィンドウを閉じず、直すのをやめる
  var isEditingSource = false
  /// 下の入力欄にフォーカスがあるか（TRN-13）。打っている間は Tab・Enter・⌘C を訳案の操作に使わない
  var isComposing = false
  /// 左の履歴の一覧（TRN-12）
  var history = TranslationHistoryList()
  /// 下の入力欄に打っている文・「@」で入力中の状況・原文のカードで直している文。画面（翻訳ウィンドウと本体ウィンドウ）を
  /// 移しても打ちかけの文が消えないよう、画面ではなくここに持つ（TRN-14）
  var composeDraft = ""
  var situationDraft = ""
  var sourceDraft = ""
  /// 今月の推定費用。出せなければ `nil`（出さない）
  var usageText: String?
  /// 空の状態で、次に打った文を訳す先
  var emptyTarget: TextLanguage = .japanese
  /// 下の入力欄にフォーカスを移す依頼の番号。空の状態にするたびに増やす
  var composeFocusRequest = 0
  /// 調整パネル（TRN-16）の値。下の入力欄の Enter の動きにも使う
  var adjustOptions = TranslationAdjustOptions()
  /// 調整パネルを開いているか
  var isAdjustPanelOpen = false
  /// 設定画面へ移るためにウィンドウを閉じたときの、下の入力欄の打ちかけの文。次に開いたときに入力欄へ戻す。
  /// メモリにだけ置き、保存しない（閉じても中身を外さない唯一のもの）
  private(set) var draftKeptForSettings: String?
  /// 預けた文に添える、入力画面の「@」の文脈や訳し方（TRN-14）
  private(set) var situationKeptForSettings: String?
  /// 設定画面へ移る前に開いていた、この翻訳だけの独自の指示（TRN-14）。開き直したら欄ごと戻す
  @ObservationIgnored private var customInstructionKeptForSettings: String?
  /// 設定画面へ移る前に預けた文が、会話を翻訳（TRN-14）の会話だったか。開き直したら会話の入力に戻す
  @ObservationIgnored private var conversationKeptForSettings = false
  /// 下の入力欄を、別の文を訳す欄にするか、続きの質問を打つ欄にするか（TRN-17）
  var composeMode: TranslationComposeMode = .translate
  /// 訳している途中に Esc を1回押して、中断の確認をしているか（TRN-14）。`cancelConfirmDuration` の間に
  /// もう一度押すと中断する
  private(set) var isCancelArmed = false
  private var cancelDisarm: Task<Void, Never>?
  static let cancelConfirmDuration: Duration = .seconds(2)

  /// 訳している途中に Esc を押した。1回目は確認にして `false`、確認の間に2回目を押したら `true`（中断する）
  func pressEscapeToCancel() -> Bool {
    if isCancelArmed {
      disarmCancel()
      return true
    }
    isCancelArmed = true
    cancelDisarm?.cancel()
    cancelDisarm = Task { [weak self] in
      try? await Task.sleep(for: Self.cancelConfirmDuration)
      guard !Task.isCancelled else { return }
      self?.isCancelArmed = false
    }
    return false
  }

  /// 中断の確認をやめる
  func disarmCancel() {
    cancelDisarm?.cancel()
    cancelDisarm = nil
    isCancelArmed = false
  }

  /// 「コピーしました」を出しているか。コピーしてから `copiedDuration` の間だけ出す
  private(set) var showsCopied = false
  /// コピーできた回数。出している間に続けてコピーしても、そのたびに読み上げるきっかけにする
  private(set) var copiedCount = 0
  private var copiedDismissal: Task<Void, Never>?
  static let copiedDuration: Duration = .milliseconds(1600)

  /// コピーできたことを、ウィンドウの下にしばらく出す。続けてコピーしたら、出す時間を延ばす
  func announceCopied() {
    showsCopied = true
    copiedCount += 1
    copiedDismissal?.cancel()
    copiedDismissal = Task { [weak self] in
      try? await Task.sleep(for: Self.copiedDuration)
      guard !Task.isCancelled else { return }
      self?.showsCopied = false
    }
  }

  /// 下の入力欄で、送る・改行するときの修飾キー（TRN-16）
  var composeKeys: TranslationComposeKeys {
    TranslationComposeKeys(sendsOnEnter: adjustOptions.sendsOnEnter)
  }

  /// Esc を押したとき。調整パネルを開いていれば閉じ、状況を打っている間は入力をやめ、
  /// 下の入力欄を質問を打つ欄にしていれば訳す欄に戻して `true`、そうでなければ `false`（ウィンドウを閉じる）
  func cancelSituationEditing() -> Bool {
    if isAdjustPanelOpen {
      isAdjustPanelOpen = false
      return true
    }
    if isEditingSituation {
      isEditingSituation = false
      return true
    }
    if isPickingEmptySituation, content == nil {
      isPickingEmptySituation = false
      return true
    }
    if isEditingSource {
      isEditingSource = false
      return true
    }
    guard composeMode == .question else { return false }
    composeMode = .translate
    return true
  }

  /// 設定画面へ移る前に、下の入力欄の打ちかけの文を預ける。入力欄が空なら、訳し終わっていない打った原文を預ける
  /// （訳している途中・予算などで断られたまま設定を直しに行っても、原文を打ち直さずに済むように）。
  /// 続きの質問を打っている間の文は預けない（開き直すと訳す欄に戻るため、質問を訳す文として出さない）
  /// 入力画面の「@」で選んだ文脈も一緒に預ける（打ちかけの文なら入力画面の文脈、断られた原文ならその原文に添えた文脈）
  func keepDraftForSettings(_ draft: String) {
    if composeMode == .translate && !draft.allSatisfy(\.isWhitespace) {
      draftKeptForSettings = draft
      // 断られて入力欄に戻した原文のままなら、その原文に添えた文脈を預ける
      situationKeptForSettings =
        content == nil
        ? emptySituation : (content?.draftToRestore(over: "") == draft ? content?.situation : nil)
    } else {
      draftKeptForSettings = content?.sourceToKeepForSettings
      situationKeptForSettings = draftKeptForSettings == nil ? nil : content?.situation
    }
    // 独自の指示も預ける（開き直したときの「あたらしく翻訳」と同じ片づけで消さない）
    customInstructionKeptForSettings =
      draftKeptForSettings != nil && isCustomInstructionOpen
        && !customInstruction.allSatisfy(\.isWhitespace)
      ? customInstruction : nil
    // 会話として訳す文だったかも預ける（戻ったあとに普通の翻訳として送らない）
    conversationKeptForSettings =
      draftKeptForSettings != nil
      && (content == nil ? isConversationComposing : content?.isConversation == true)
  }

  /// 預けた打ちかけの文を受け取る（ウィンドウを開いたとき）。受け取ったら手放す。
  /// 一緒に預けた「@」の文脈は、入力画面の「@」の行に戻す
  func takeKeptDraft() -> String? {
    defer {
      draftKeptForSettings = nil
      situationKeptForSettings = nil
      customInstructionKeptForSettings = nil
      conversationKeptForSettings = false
    }
    if draftKeptForSettings != nil, content == nil, conversationKeptForSettings {
      isConversationComposing = true
    }
    if draftKeptForSettings != nil, content == nil, let situation = situationKeptForSettings {
      emptySituation = situation
    }
    if draftKeptForSettings != nil, content == nil,
      let instruction = customInstructionKeptForSettings
    {
      customInstruction = instruction
      isCustomInstructionOpen = true
    }
    return draftKeptForSettings
  }

  /// 「追加で質問する」を押した（TRN-17）。下の入力欄を質問を打つ欄にして、フォーカスを移す
  func startAskingFollowUp() {
    guard content?.canAskFollowUp == true else { return }
    isAdjustPanelOpen = false
    isEditingSituation = false
    // 訳す欄で受けた画像の文字を、質問の欄に足さない
    cancelImageRead()
    composeMode = .question
    composeFocusRequest += 1
  }

  /// ウィンドウを閉じたとき。中身を外す（訳案・履歴の見出しをウィンドウに残さない）
  func reset() {
    content = nil
    disarmCancel()
    isEditingSituation = false
    isEditingSource = false
    emptySituation = nil
    isPickingEmptySituation = false
    // 読み取りの途中で閉じたら、後から届いた文字を入力欄に足さない
    cancelImageRead()
    isConversationComposing = false
    conversationReplyDraft = ""
    isComposing = false
    isAdjustPanelOpen = false
    // 閉じたら「文体を管理」も閉じる（開き直したときに出たままにしない）
    isManagingWritingStyles = false
    composeMode = .translate
    history = TranslationHistoryList()
    usageText = nil
    composeDraft = ""
    situationDraft = ""
    sourceDraft = ""
    // 閉じる前のコピーの知らせを、開き直したときに残さない
    copiedDismissal?.cancel()
    copiedDismissal = nil
    showsCopied = false
  }
}

/// 翻訳ウィンドウの下の入力欄の使い方（TRN-13・17）
enum TranslationComposeMode: Hashable, Sendable {
  /// 別の文を打って訳す（TRN-13）
  case translate
  /// いま出している翻訳について続きの質問を打つ（TRN-17）。「追加で質問する」で切り替え、Esc・新しい翻訳で戻す
  case question

  /// 入力欄の案内文
  var placeholder: String {
    switch self {
    case .translate: "別のテキストを翻訳"
    case .question: "この翻訳について質問（例：この語のニュアンスは？）"
    }
  }

  /// 送るボタンの名前
  var submitTitle: String {
    switch self {
    case .translate: "訳す"
    case .question: "質問する"
    }
  }

  /// 打てる文字数の上限
  var maxCharacters: Int {
    switch self {
    case .translate: TranslationLimits.maxSourceCharacters
    case .question: TranslationFollowUpLimits.maxQuestionCharacters
    }
  }
}

/// 翻訳ウィンドウの下の入力欄の Enter の動き（TRN-13・16）。
/// 「Enter キーで送信」がオンなら Enter で送り Shift+Enter で改行、オフなら Enter・Shift+Enter で改行し Ctrl+Enter で送る。
/// どちらでも ⌘Enter・⌃Enter で送る
struct TranslationComposeKeys: Hashable, Sendable {
  /// 送る修飾キー（空なら Enter だけ）
  let submit: NSEvent.ModifierFlags
  /// 改行する修飾キー
  let newline: NSEvent.ModifierFlags
  /// 設定によらず送る修飾キー（⌘Enter・⌃Enter）
  let extraSubmit: [NSEvent.ModifierFlags] = [.command, .control]
  /// `newline` のほかに改行する修飾キー（オフのときの Shift+Enter）
  let extraNewline: [NSEvent.ModifierFlags]

  init(sendsOnEnter: Bool) {
    submit = sendsOnEnter ? [] : .control
    newline = sendsOnEnter ? .shift : []
    extraNewline = sendsOnEnter ? [] : [.shift]
  }

  /// 送るキーの表記（ボタンのヘルプ・案内に使う）
  var submitLabel: String { submit.isEmpty ? "Enter" : "Ctrl+Enter" }
  /// 改行するキーの表記
  var newlineLabel: String { newline.isEmpty ? "Enter" : "Shift+Enter" }
  /// 送るキーをすべて並べた表記（ボタンのヘルプに使う）
  var submitKeysLabel: String { submit.isEmpty ? "Enter・Ctrl+Enter・⌘Enter" : "Ctrl+Enter・⌘Enter" }

  func hash(into hasher: inout Hasher) {
    hasher.combine(submit.rawValue)
    hasher.combine(newline.rawValue)
  }
}
