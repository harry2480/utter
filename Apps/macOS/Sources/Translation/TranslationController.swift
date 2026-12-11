import Observation

/// 翻訳をショートカット・メニューから始める・閉じる（TRN-01, #441）。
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
  /// 置き換え・元に戻すの途中か。読み戻しを待つ間に重ねて押されても、二重に書き換えない
  @ObservationIgnored private var isWriting = false

  init(
    coordinator: TranslationCoordinator, arbiter: PanelFeatureArbiter,
    presenter: any TranslationPresenting
  ) {
    self.coordinator = coordinator
    self.arbiter = arbiter
    self.presenter = presenter
    coordinator.onFinish = { [weak self] in self?.finish() }
  }

  /// ショートカット・メニューで押したとき。開いていれば閉じ、閉じていれば始める
  func toggle() {
    if coordinator.isOpen {
      coordinator.close()
    } else {
      begin()
    }
  }

  /// 翻訳を始める。録音・Edit Mode・気軽に聞くの間は始めずに通知する
  func begin() {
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
    coordinator.begin()
    refresh()
  }

  /// 直前の置き換えを元に戻す（メニュー・パネル）
  func undo() async {
    guard !isWriting else { return }
    isWriting = true
    defer { isWriting = false }
    await coordinator.undo()
    refresh()
  }

  /// 置き換える（パネルの Enter）
  func replace() async {
    guard !isWriting else { return }
    isWriting = true
    defer { isWriting = false }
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
