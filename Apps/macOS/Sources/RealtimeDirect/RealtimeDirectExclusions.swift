import Foundation

/// Realtime Direct を使わないアプリの除外リスト（2.2節, AC-15）。
///
/// 使えるかどうかは、始めるときの入力欄の読み取りと、書き込む直前ごとの照合で自動で判定する。
/// それでも問題が出ると実機でわかったアプリ（書き込みが反映されない・範囲がずれるなど）だけをここに入れ、
/// 経緯を docs/挿入互換性表.md に記録する。ターミナル系・機密入力は別の判定で除くため、ここには入れない。
struct RealtimeDirectExclusions: Hashable, Sendable {
  /// 除外するアプリの bundle ID（小文字）
  private let apps: Set<String>

  init(apps: Set<String> = []) {
    self.apps = Set(apps.map { $0.lowercased() })
  }

  /// 実機で問題が出たアプリ。VS Code のエディタは、文が入っても読み取れる値が変わらず、書き込みを確かめられない
  static let known = RealtimeDirectExclusions(apps: ["com.microsoft.VSCode"])

  /// 前面アプリを除外するか。特定できないアプリは、リストと照らせないため除外する
  func excludes(_ app: String?) -> Bool {
    app.map { apps.contains($0.lowercased()) } ?? true
  }
}
