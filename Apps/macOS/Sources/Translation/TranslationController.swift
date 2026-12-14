import Observation

/// 翻訳をショートカット・メニュー・本体ウィンドウから始める・閉じる（TRN-01・14, #441）。
///
/// 始める前に `PanelFeatureArbiter` で録音のセッション・Edit Mode・気軽に聞くと調停し、始められなければ通知だけ出す。
/// パネルを閉じたら（始められなかったときを含む）調停を終える。開いている間にもう一度押すと閉じる。
@MainActor
@Observable
final class TranslationController {
  @ObservationIgnored let coordinator: TranslationCoordinator
  @ObservationIgnored private let arbiter: PanelFeatureArbiter
  @ObservationIgnored private let presenter: any TranslationPresenting
  /// パネルを開いているか（メニューの表示に使う）
  private(set) var isOpen = false
  /// 元に戻せる置き換えがあるか（メニューの表示に使う）
  private(set) var canUndo = false

  init(
    coordinator: TranslationCoordinator, arbiter: PanelFeatureArbiter,
    presenter: any TranslationPresenting
  ) {
    self.coordinator = coordinator
    self.arbiter = arbiter
    self.presenter = presenter
    coordinator.onFinish = { [weak self] in self?.finish() }
  }

  /// ショートカット・メニューで押したとき。開いていれば閉じ（外を押して後ろへ下がっていれば最前面に戻すだけ）、閉じていれば始める
  func toggle() {
    if coordinator.isOpen {
      if presenter.bringPanelToFront() { return }
      coordinator.close()
    } else {
      begin()
    }
  }

  /// 翻訳を始める。録音・Edit Mode・気軽に聞くの間は始めずに通知する
  /// - Parameter handoff: 気軽に聞くで添えた選択（ASK-09, #447）。聞くパネルを閉じてから渡す
  func begin(handoff: TranslationHandoff? = nil) {
    guard !coordinator.isOpen else { return }
    switch arbiter.begin(.translation) {
    case nil:
      break
    case .sessionBusy?:
      presenter.showNotice(.sessionInProgress)
      return
    case .featureActive?:
      presenter.showNotice(.otherPanelOpen)
      return
    }
    isOpen = true
    coordinator.begin(handoff: handoff)
    refresh()
  }

  /// 本体ウィンドウの「翻訳」から、翻訳のない空のウィンドウを開く（TRN-14）。選択は読まない。
  /// 開いていれば最前面に戻すだけ。録音・Edit Mode・気軽に聞くの間は開かずに通知する
  func openWindow() {
    if coordinator.isOpen {
      _ = presenter.bringPanelToFront()
      return
    }
    switch arbiter.begin(.translation) {
    case nil:
      break
    case .sessionBusy?:
      presenter.showNotice(.sessionInProgress)
      return
    case .featureActive?:
      presenter.showNotice(.otherPanelOpen)
      return
    }
    coordinator.openWindow()
    refresh()
  }

  /// 直前の置き換えを元に戻す（メニュー・パネル）
  /// 二重の書き換えは `TranslationCoordinator` が防ぐ
  func undo() async {
    await coordinator.undo()
    refresh()
  }

  /// 置き換える（パネルの Enter）
  func replace() async {
    await coordinator.replace()
    refresh()
  }

  private func finish() {
    arbiter.end(.translation)
    refresh()
  }

  private func refresh() {
    isOpen = coordinator.isOpen
    canUndo = coordinator.canUndo
  }
}
