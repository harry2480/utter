import Foundation

/// 起動した utter.app が、起動した場所に今もあるか（#391）。
///
/// 起動中にアプリを移動・削除（ゴミ箱へ移す、置いていたビルドフォルダごと消す）すると、許可していても
/// `AXIsProcessTrusted` が false を返し、権限が「許可済み」にならないことがある（推定。
/// docs/ビルド・配布規約.md「権限が許可済みにならないとき」）。権限の画面で「権限がない」と区別して
/// 再起動・入れ直しを案内するため、起動したときのアプリと、同じパスにある今のアプリが同じものかを確かめる。
///
/// パスは比較にだけ使い、ログ・画面・エラーに出さない。
struct AppLaunchLocation: Sendable {
  /// ファイルの実体を区別する値（ボリュームとファイル番号）。同じパスに作り直されたアプリを別のものと見分ける
  struct FileIdentity: Hashable, Sendable {
    let volume: UInt64
    let file: UInt64
  }

  /// 起動したときのアプリのパス
  private let bundlePath: String
  /// 起動したときのアプリの実体。取れなかったときは `nil`（そのときは確かめない）
  private let launchIdentity: FileIdentity?
  private let identity: @Sendable (String) -> FileIdentity?

  /// - Parameters:
  ///   - bundlePath: 起動したアプリ（.app）のパス
  ///   - identity: パスにあるファイルの実体。なければ `nil`。ここで起動したときの値を取る
  init(bundlePath: String, identity: @escaping @Sendable (String) -> FileIdentity?) {
    self.bundlePath = bundlePath
    self.identity = identity
    launchIdentity = identity(bundlePath)
  }

  /// 起動したアプリが、その場所からなくなったか。
  ///
  /// - パスにもうない（移動・削除された）
  /// - 同じパスに別のアプリがある（ビルドフォルダを消して再ビルドした、など）
  /// - ゴミ箱の中から起動している
  var isMissing: Bool {
    if Self.isInTrash(bundlePath) { return true }
    guard let launchIdentity else { return false }
    return identity(bundlePath) != launchIdentity
  }

  /// 権限の画面に出す案内。パスは含めない
  static let missingGuidance =
    "utter を起動した場所から、アプリがなくなっています（移動・削除されたか、ゴミ箱の中にあります）。"
    + "このままでは、許可していても「許可済み」にならないことがあります。"
    + "utter を終了し、置き場所にあるアプリから起動し直してください。"
    + "直らないときは、システム設定の「プライバシーとセキュリティ」で、その権限の一覧から utter を削除（−）し、追加し直してください。"

  /// ゴミ箱の中か。起動ディスクは `~/.Trash`、ほかのボリュームは `.Trashes`
  private static func isInTrash(_ path: String) -> Bool {
    path.split(separator: "/").contains { $0 == ".Trash" || $0 == ".Trashes" }
  }
}

extension AppLaunchLocation {
  /// 実行中のアプリ（`Bundle.main`）で確かめる。アプリの起動時に作る
  static func current() -> AppLaunchLocation {
    AppLaunchLocation(bundlePath: Bundle.main.bundlePath) { fileIdentity(atPath: $0) }
  }

  /// パスにあるファイルの実体。シンボリックリンクはたどらない
  static func fileIdentity(atPath path: String) -> FileIdentity? {
    guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
      let volume = (attributes[.systemNumber] as? NSNumber)?.uint64Value,
      let file = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value
    else { return nil }
    return FileIdentity(volume: volume, file: file)
  }
}
