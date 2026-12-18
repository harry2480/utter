import Testing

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

  @Test("TRN-16: 設定画面へ移る前に預けた打ちかけの文は、ウィンドウを閉じても残り、次に開いたときに一度だけ受け取れる")
  func keepsDraftAcrossSettingsTrip() {
    let model = TranslationPanelModel()
    model.keepDraftForSettings("打ちかけ")
    model.reset()
    #expect(model.takeKeptDraft() == "打ちかけ")
    #expect(model.takeKeptDraft() == nil)

    model.keepDraftForSettings(" \n")
    #expect(model.takeKeptDraft() == nil)
  }
}
