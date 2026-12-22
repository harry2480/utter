import Testing
import UtterPersistence

/// 翻訳パネルの Esc の扱い（#442）。パネルは Esc を SwiftUI より先に受けるため、状況を打っている間はモデルで入力をやめる
@MainActor
struct TranslationPanelModelTests {
  @Test("TRN-06, #442: 状況を打っている間の Esc は入力をやめるだけで、パネルを閉じない。打っていなければ閉じる")
  func escapeCancelsSituationEditing() {
    let model = TranslationPanelModel()
    #expect(!model.cancelSituationEditing())

    model.isEditingSituation = true
    #expect(model.cancelSituationEditing())
    #expect(!model.isEditingSituation)
    #expect(!model.cancelSituationEditing())
  }

  @Test("TRN-14: 原文を直している間の Esc は直すのをやめるだけで、ウィンドウを閉じない")
  func escapeCancelsSourceEditing() {
    let model = TranslationPanelModel()
    model.isEditingSource = true
    #expect(model.cancelSituationEditing())
    #expect(!model.isEditingSource)
    #expect(!model.cancelSituationEditing())
  }

  @Test("TRN-16: 設定画面へ移る前に預けた打ちかけの文は、ウィンドウを閉じても残り、次に開いたときに一度だけ受け取れる")
  func keepsDraftAcrossSettingsTrip() {
    let model = TranslationPanelModel()
    model.keepDraftForSettings("打ちかけ")
    model.reset()
    #expect(model.takeKeptDraft() == "打ちかけ")
    #expect(model.takeKeptDraft() == nil)

    model.keepDraftForSettings(" \n")
    #expect(model.takeKeptDraft() == nil)

    // 続きの質問を打っている間は預けない（開き直すと訳す欄に戻るため）
    model.composeMode = .question
    model.keepDraftForSettings("この語の使い方は？")
    #expect(model.takeKeptDraft() == nil)
  }

  @Test("TRN-13・16: 入力欄が空なら、訳している途中・予算で断られた打った原文を預ける。訳し終えた文・選んだ文は預けない")
  func keepsUnfinishedTypedSourceForSettings() {
    let model = TranslationPanelModel()
    var content = TranslationPanelContent(source: "原文", sourceLanguage: .japanese, target: .english)
    content.sourceKind = .typed
    content.phase = .problem(.budgetExceeded)
    model.content = content
    model.keepDraftForSettings("")
    #expect(model.takeKeptDraft() == "原文")

    // 入力欄に打ちかけの文があれば、そちらを預ける
    model.keepDraftForSettings("打ちかけ")
    #expect(model.takeKeptDraft() == "打ちかけ")

    content.phase = .translating
    model.content = content
    model.keepDraftForSettings("")
    #expect(model.takeKeptDraft() == "原文")

    content.phase = .finished
    model.content = content
    model.keepDraftForSettings("")
    #expect(model.takeKeptDraft() == nil)

    content.phase = .problem(.budgetExceeded)
    content.sourceKind = .selection
    model.content = content
    model.keepDraftForSettings("")
    #expect(model.takeKeptDraft() == nil)
  }

  @Test("TRN-14: 打ちかけの文はモデルに持ち（画面を移しても残る）、閉じて空にすると消す")
  func keepsDraftsInModel() {
    let model = TranslationPanelModel()
    model.composeDraft = "打ちかけ"
    model.situationDraft = "取引先へのメール"
    model.sourceDraft = "直しかけ"

    model.reset()

    #expect(model.composeDraft.isEmpty)
    #expect(model.situationDraft.isEmpty)
    #expect(model.sourceDraft.isEmpty)
  }

  @Test("コピーしたら「コピーしました」を出し、しばらくすると消す")
  func announcesCopied() async throws {
    let model = TranslationPanelModel()
    #expect(!model.showsCopied)
    model.announceCopied()
    #expect(model.showsCopied)
    try await Task.sleep(for: TranslationPanelModel.copiedDuration)
    #expect(await eventually { !model.showsCopied })
  }

  @Test("出している間に続けてコピーしても、そのたびに読み上げのきっかけを増やす")
  func countsEachCopy() {
    let model = TranslationPanelModel()
    model.announceCopied()
    model.announceCopied()
    #expect(model.showsCopied)
    #expect(model.copiedCount == 2)
  }

  @Test("閉じて開き直したら、前のコピーの知らせを残さない")
  func resetClearsCopied() {
    let model = TranslationPanelModel()
    model.announceCopied()
    model.reset()
    #expect(!model.showsCopied)
  }

  @Test("TRN-14: 訳している途中の Esc は、1回目で確認、確認の間の2回目で中断する。間をあけると確認からやり直す")
  func escapeTwiceCancels() async throws {
    let model = TranslationPanelModel()
    #expect(!model.pressEscapeToCancel())
    #expect(model.isCancelArmed)
    #expect(model.pressEscapeToCancel())
    #expect(!model.isCancelArmed)

    #expect(!model.pressEscapeToCancel())
    try await Task.sleep(for: TranslationPanelModel.cancelConfirmDuration + .milliseconds(400))
    #expect(!model.isCancelArmed)
    #expect(!model.pressEscapeToCancel())
  }

  @Test("TRN-14: 閉じたら中断の確認をやめ、次の翻訳に持ち越さない")
  func resetDisarmsCancel() {
    let model = TranslationPanelModel()
    #expect(!model.pressEscapeToCancel())
    #expect(model.isCancelArmed)
    model.reset()
    #expect(!model.isCancelArmed)
  }

  @Test("TRN-14: 入力画面の「@」の候補を開いている間の Esc は、候補を閉じるだけでウィンドウを閉じない")
  func escapeClosesEmptySituationPicker() {
    let model = TranslationPanelModel()
    model.isPickingEmptySituation = true
    #expect(model.cancelSituationEditing())
    #expect(!model.isPickingEmptySituation)
    #expect(!model.cancelSituationEditing())
  }

  @Test("TRN-14: 翻訳を出している間は、残った「@」の候補の印で Esc を取らない")
  func pickerFlagDoesNotTakeEscapeOverTranslation() {
    let model = TranslationPanelModel()
    model.isPickingEmptySituation = true
    model.content = TranslationPanelContent(
      source: "Hello", sourceLanguage: .english, target: .japanese)
    #expect(!model.cancelSituationEditing())
  }

  @Test("TRN-14: 設定画面へ移るときは、入力画面の「@」の文脈も本文と一緒に預けて戻す")
  func keepsSituationWithDraftForSettings() {
    let model = TranslationPanelModel()
    var content = TranslationPanelContent(source: "原文", sourceLanguage: .japanese, target: .english)
    content.sourceKind = .typed
    content.situation = "仕事のメールで"
    content.phase = .problem(.budgetExceeded)
    model.content = content
    model.keepDraftForSettings("")
    model.reset()
    #expect(model.takeKeptDraft() == "原文")
    #expect(model.emptySituation == "仕事のメールで")

    // API キーがないなどで断られて入力欄に戻した原文も、添えた文脈と一緒に預ける
    content.phase = .problem(.apiKeyNotSet)
    model.content = content
    model.keepDraftForSettings("原文")
    model.reset()
    #expect(model.takeKeptDraft() == "原文")
    #expect(model.emptySituation == "仕事のメールで")

    // 入力画面で打ちかけの文は、入力画面で選んだ文脈と一緒に預ける
    model.emptySituation = "やわらかく"
    model.keepDraftForSettings("打ちかけ")
    model.reset()
    #expect(model.takeKeptDraft() == "打ちかけ")
    #expect(model.emptySituation == "やわらかく")
  }

  @Test("TRN-14: 文体はオンのときだけ添え、独自の指示を書いていれば選んだ文体より優先する")
  func appliedWritingStyle() {
    let model = TranslationPanelModel()
    model.writingStyles = TranslationWritingStyleSettings(
      isEnabled: false, selectedID: "builtin.polite")
    #expect(model.appliedWritingStyle == nil)
    model.writingStyles.isEnabled = true
    #expect(model.appliedWritingStyle?.name == "丁寧")
    model.isCustomInstructionOpen = true
    model.customInstruction = "  子ども向けに  "
    #expect(
      model.appliedWritingStyle
        == TranslationAppliedWritingStyle(name: "独自の指示", instruction: "子ども向けに"))
    model.isCustomInstructionOpen = false
    #expect(model.appliedWritingStyle?.name == "丁寧")

    // 上限を超えた独自の指示は、選んだ文体に替えずに訳さない
    model.isCustomInstructionOpen = true
    model.customInstruction = String(
      repeating: "あ", count: TranslationWritingStyle.maxInstructionCharacters + 1)
    #expect(model.isCustomInstructionTooLong)
    model.isCustomInstructionOpen = false
    #expect(!model.isCustomInstructionTooLong)
    // 名前・指示は文字列表現に出さない
    let style = TranslationAppliedWritingStyle(name: "関西弁", instruction: "関西弁で")
    #expect(!String(describing: style).contains("関西弁"))
    #expect(
      !String(describing: TranslationTypedOptions(situation: "上司へ", writingStyle: style)).contains(
        "上司"))
  }

  @Test("TRN-14: ウィンドウを閉じたら「文体を管理」も閉じる")
  func resetClosesWritingStyleManager() {
    let model = TranslationPanelModel()
    model.isManagingWritingStyles = true
    model.reset()
    #expect(!model.isManagingWritingStyles)
  }

  @Test("TRN-14: 設定画面へ移るときは、会話として訳す文だったことも預けて戻す")
  func keepsConversationModeForSettings() {
    let model = TranslationPanelModel()
    model.isConversationComposing = true
    model.keepDraftForSettings("Alice: Hi")
    model.reset()
    #expect(!model.isConversationComposing)
    #expect(model.takeKeptDraft() == "Alice: Hi")
    #expect(model.isConversationComposing)
  }

  @Test("TRN-14: 返信の下書きはモデルに持ち、ウィンドウを閉じると消す")
  func resetClearsConversationReplyDraft() {
    let model = TranslationPanelModel()
    model.conversationReplyDraft = "了解です"
    model.reset()
    #expect(model.conversationReplyDraft.isEmpty)
  }

  @Test("TRN-14: 設定画面へ移るときは、開いていた独自の指示も預けて戻す")
  func keepsCustomInstructionForSettings() {
    let model = TranslationPanelModel()
    model.isCustomInstructionOpen = true
    model.customInstruction = "子ども向けに"
    model.keepDraftForSettings("打ちかけ")
    model.reset()
    model.customInstruction = ""
    model.isCustomInstructionOpen = false
    #expect(model.takeKeptDraft() == "打ちかけ")
    #expect(model.customInstruction == "子ども向けに")
    #expect(model.isCustomInstructionOpen)
  }

  @Test("TRN-14: 独自の指示を「また使えるように保存」すると、指示の先頭から名前を付けて足し、選ぶ")
  func savesCustomInstruction() {
    let model = TranslationPanelModel()
    model.customInstruction = "子どもに話しかけるように簡単な言葉を使って訳してください\n2行目"
    let saved = model.savingCustomInstruction()
    #expect(saved?.customStyles.count == 1)
    #expect(saved?.customStyles.first?.name.count == TranslationWritingStyle.maxNameCharacters)
    #expect(saved?.customStyles.first?.name.hasSuffix("…") == true)
    #expect(saved?.selectedID == saved?.customStyles.first?.id)
    #expect(TranslationPanelModel.styleName(from: "短い") == "短い")

    model.customInstruction = "  "
    #expect(model.savingCustomInstruction() == nil)
  }
}
