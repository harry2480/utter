import Observation

/// 気軽に聞くをショートカットから開く・閉じる（ASK-01, #446）。メニューからは開かない（`AskMenuItems`）。
///
/// ショートカットで開くと、前面のアプリに選択テキストがあれば添える（ASK-11。機密入力・除外アプリなら読まない）。
/// 開く前に `PanelFeatureArbiter` で録音のセッション・Edit Mode・翻訳と調停し、開けなければ通知だけ出す。
/// パネルを閉じたら（前面が機密入力で開かなかったときを含む）調停を終える。開いている間にもう一度押すと閉じる。
@MainActor
@Observable
final class AskController {
  @ObservationIgnored let coordinator: AskCoordinator
  @ObservationIgnored private let arbiter: PanelFeatureArbiter
  @ObservationIgnored private let presenter: any AskPresenting
  /// パネルを開いているか（メニューの表示に使う）
  private(set) var isOpen = false

  init(coordinator: AskCoordinator, arbiter: PanelFeatureArbiter, presenter: any AskPresenting) {
    self.coordinator = coordinator
    self.arbiter = arbiter
    self.presenter = presenter
    coordinator.onFinish = { [weak self] in self?.finish() }
  }

  /// ショートカットを押したとき。開いていれば閉じ（外を押して後ろへ下がっていれば最前面に戻すだけ）、閉じていれば開く
  func toggle() {
    if coordinator.isOpen {
      if presenter.bringPanelToFront() { return }
      coordinator.close()
    } else {
      begin()
    }
  }

  /// パネルを開き、選択テキストがあれば添える（ASK-11）。録音・Edit Mode・翻訳の間は開かずに通知する
  func begin() {
    guard !coordinator.isOpen else { return }
    switch arbiter.begin(.ask) {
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
    // 前面が機密入力なら、開かずに通知し `onFinish` で調停を終える
    // ショートカットで開くため、選択テキストがあれば添える（ASK-11）
    coordinator.begin(attachingSelection: true)
    isOpen = coordinator.isOpen
  }

  private func finish() {
    arbiter.end(.ask)
    isOpen = coordinator.isOpen
  }
}
