import UtterCore

/// HUD の表示・非表示を、複数の表示先へ同じ順で伝える（HUD のパネルと画面の隅のペット, #321）
@MainActor
final class HUDPresenterGroup: HUDPresenting {
  private let presenters: [any HUDPresenting]

  init(_ presenters: [any HUDPresenting]) {
    self.presenters = presenters
  }

  func show(_ presentation: HUDPresentation) {
    for presenter in presenters {
      presenter.show(presentation)
    }
  }

  func hide() {
    for presenter in presenters {
      presenter.hide()
    }
  }
}
