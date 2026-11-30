import SwiftUI
import UtterPersistence

/// 辞書の編集画面（TXT-03, AC-07）。
struct DictionaryEditorScene: Scene {
  static let windowID = "dictionary"

  let model: DictionaryEditorModel

  /// - Parameter model: 辞書の編集の状態。本体ウィンドウの辞書画面（#314）と同じものを渡す
  init(model: DictionaryEditorModel) {
    self.model = model
  }

  var body: some Scene {
    Window("辞書", id: Self.windowID) {
      DictionaryEditorView(model: model)
    }
  }
}

extension DictionaryEditorModel {
  /// アプリで使う辞書の編集の状態。旧辞書ウィンドウと本体ウィンドウの辞書画面（#314）で1つを共有し、
  /// 片方で保存した内容をもう片方の古い内容で上書きしないようにする
  /// - Parameter database: アプリで1つだけ開くデータベース（入力履歴・推定費用の累計と共有する）
  static func standard(database: AppDatabaseProvider) -> DictionaryEditorModel {
    DictionaryEditorModel {
      DictionaryStore(database: try await database.database())
    }
  }
}

/// メニューの「辞書を編集…」
struct DictionaryEditorMenuItem: View {
  @Environment(\.openWindow) private var openWindow

  var body: some View {
    Button("辞書を編集…") {
      openWindow(id: DictionaryEditorScene.windowID)
      bringToFront()
    }
  }
}
