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
}
