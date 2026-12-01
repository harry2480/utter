import SwiftUI
import UtterPersistence

/// `standard` は `AppDatabaseProvider` に依存するため、テストターゲットに入る `DictionaryEditorModel.swift` ではなくここに置く
extension DictionaryEditorModel {
  /// アプリで使う辞書の編集の状態。`UtterApp` が1つ持ち、本体ウィンドウの辞書画面（#314）に出す
  /// - Parameter database: アプリで1つだけ開くデータベース（入力履歴・推定費用の累計と共有する）
  static func standard(database: AppDatabaseProvider) -> DictionaryEditorModel {
    DictionaryEditorModel {
      DictionaryStore(database: try await database.database())
    }
  }
}

/// メニューの「辞書を編集…」（TXT-03, AC-07）。本体ウィンドウを開いて辞書画面に切り替える（#329）。
///
/// 本体ウィンドウを開く前に押しても、先に辞書画面を選んでから開くので、最初から辞書画面が出る
struct DictionaryEditorMenuItem: View {
  @Environment(MainWindowNavigation.self) private var navigation
  @Environment(\.openWindow) private var openWindow

  var body: some View {
    Button("辞書を編集…") {
      navigation.show(.dictionary)
      openWindow(id: MainWindowScene.windowID)
      bringToFront()
    }
  }
}
