import AppKit

/// 本体ウィンドウを開いている間だけ、アプリを Dock と ⌘Tab に出す（#326）。
///
/// アプリは常駐型で、普段は Dock に出さない（Info.plist の `LSUIElement`）。本体ウィンドウは普通のアプリの
/// ウィンドウのように行き来したいので、開いている間だけ `.regular` にし、閉じたら `.accessory` に戻す。
/// `setActivationPolicy` はここでだけ呼ぶ。
///
/// 決め方は「本体ウィンドウが開いているか」だけ。初回設定・入力履歴などほかのウィンドウは、
/// 開いていても Dock に出さない（#326 より前と同じ動き）。そのため、ほかのウィンドウは開閉を知らせていない
@MainActor
final class MainWindowActivation {
  /// 本体ウィンドウの ID（`MainWindowScene.windowID`）
  nonisolated static let mainWindowID = "main"

  /// 開いているウィンドウの ID
  private(set) var openWindowIDs: Set<String> = []
  /// Dock と ⌘Tab への出し方を OS に伝える。テストでは差し替える
  private let apply: @MainActor (NSApplication.ActivationPolicy) -> Void

  init(
    apply: @escaping @MainActor (NSApplication.ActivationPolicy) -> Void = MainWindowActivation
      .applyToApp
  ) {
    self.apply = apply
  }

  /// 開いているウィンドウの組み合わせから、Dock と ⌘Tab への出し方を決める。
  /// 本体ウィンドウが開いていれば `.regular`、なければ（ほかのウィンドウだけが開いていても）`.accessory`
  nonisolated static func policy(openWindowIDs: Set<String>) -> NSApplication.ActivationPolicy {
    openWindowIDs.contains(mainWindowID) ? .regular : .accessory
  }

  /// ウィンドウを開いたときに呼ぶ
  func windowOpened(_ id: String) {
    update { $0.insert(id) }
  }

  /// ウィンドウを閉じたときに呼ぶ
  func windowClosed(_ id: String) {
    update { $0.remove(id) }
  }

  /// 開いているウィンドウを変え、出し方が変わるときだけ OS に伝える
  private func update(_ change: (inout Set<String>) -> Void) {
    let before = Self.policy(openWindowIDs: openWindowIDs)
    change(&openWindowIDs)
    let after = Self.policy(openWindowIDs: openWindowIDs)
    if before != after { apply(after) }
  }

  /// アプリに出し方を設定する。
  ///
  /// Dock に出したときは、開いた本体ウィンドウが前面に来るようアプリを前面にする。
  /// 前面のまま `.accessory` に戻すとアプリが前面でなくなるので、初回設定などのウィンドウが残っていれば
  /// 前面に戻し、ほかのアプリの後ろに回らないようにする（HUD などのパネルは数えない）
  private static func applyToApp(_ policy: NSApplication.ActivationPolicy) {
    let app = NSApplication.shared
    let wasActive = app.isActive
    app.setActivationPolicy(policy)
    switch policy {
    case .regular:
      app.activate()
    default:
      let hasOtherWindow = app.windows.contains { $0.isVisible && !($0 is NSPanel) }
      if wasActive && hasOtherWindow { app.activate() }
    }
  }
}
