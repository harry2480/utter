import Observation
import SwiftUI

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
  /// 本体ウィンドウの「翻訳」の画面に出す中身（TRN-14）。組み立てで翻訳ウィンドウにつなぐ
  @ObservationIgnored var mainWindowContent: (@MainActor () -> AnyView)?

  init(
    coordinator: TranslationCoordinator, arbiter: PanelFeatureArbiter,
    presenter: any TranslationPresenting
  ) {
    self.coordinator = coordinator
    self.arbiter = arbiter
    self.presenter = presenter
    coordinator.onFinish = { [weak self] in self?.finish() }
  }

  /// ショートカット・メニューで押したとき。開いていれば閉じ、閉じていれば始める。
  /// 外を押して後ろへ下がっているときは、前面のアプリで文を選んでいればそのウィンドウで訳し、最前面に戻す（TRN-14）。
  /// 選んでいない・入力欄がなければ最前面に戻すだけにし、読めない・読まない入力先なら理由も出す
  func toggle() {
    if coordinator.isOpen {
      if presenter.isPanelLowered {
        // 選択は前面のアプリから読むため、ウィンドウを前に出す前に読む
        let failure = coordinator.beginInOpenWindow()
        _ = presenter.bringPanelToFront()
        if let failure, Self.noticesInOpenWindow(failure) {
          presenter.showNotice(.couldNotStart(failure))
        }
        refresh()
        return
      }
      coordinator.close()
    } else {
      begin()
    }
  }

  /// 開いたウィンドウで選択を読めなかったときに理由を出すか。選んでいない・入力欄がないのは、ウィンドウを前に出したいだけとみなす
  static func noticesInOpenWindow(_ failure: SelectionCaptureFailure) -> Bool {
    switch failure {
    case .noSelection, .targetMissing: false
    case .accessibilityNotTrusted, .sensitiveInput, .selectionUnreadable: true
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

  /// 本体ウィンドウで「翻訳」の画面を出したとき（TRN-14）。翻訳を本体ウィンドウの中に出す。
  /// 翻訳ウィンドウで開いていれば中身ごと移し、開いていなければ空の状態で開く。
  /// 録音・Edit Mode・気軽に聞くの間は開かずに通知して `false`（本体ウィンドウはホームへ戻す）
  /// - Parameter leave: 本体ウィンドウの中で閉じたとき（Esc・設定へ移るなど）にホームへ戻す
  func showInMainWindow(leave: @escaping @MainActor () -> Void) -> Bool {
    presenter.attachToMainWindow(leave: leave)
    if !coordinator.isOpen { openWindow() }
    guard coordinator.isOpen else {
      _ = presenter.detachFromMainWindow()
      return false
    }
    return true
  }

  /// 本体ウィンドウの「翻訳」の画面から離れたとき（アプリに戻る・ほかの画面・ウィンドウを閉じる, TRN-14）。
  /// 本体ウィンドウの中に出していたら閉じる（翻訳ウィンドウへ移したあとなら何もしない）
  func leaveMainWindow() {
    guard presenter.detachFromMainWindow() else { return }
    coordinator.close()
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
