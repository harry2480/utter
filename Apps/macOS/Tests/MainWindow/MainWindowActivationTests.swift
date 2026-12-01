import AppKit
import Testing

/// 本体ウィンドウを開いている間だけ Dock と ⌘Tab に出す（#326）
@MainActor
struct MainWindowActivationTests {
  private static let main = MainWindowActivation.mainWindowID
  /// ほかのウィンドウの ID の例（判定は本体ウィンドウの ID を含むかだけを見る）
  private static let firstRunSetup = "first-run-setup"
  private static let inputHistory = "input-history"

  /// 開いているウィンドウの組み合わせと、期待する出し方
  private static let policyCases: [(Set<String>, NSApplication.ActivationPolicy)] = [
    ([], .accessory),
    ([main], .regular),
    ([firstRunSetup], .accessory),
    ([inputHistory, firstRunSetup], .accessory),
    ([main, firstRunSetup], .regular),
    ([main, inputHistory, firstRunSetup], .regular),
  ]

  @Test("開いているウィンドウの組み合わせから出し方を決める")
  func policy() {
    for (openWindowIDs, expected) in Self.policyCases {
      #expect(
        MainWindowActivation.policy(openWindowIDs: openWindowIDs) == expected,
        "\(openWindowIDs.sorted())")
    }
  }

  @Test("本体ウィンドウを開くと Dock に出し、閉じると戻す")
  func opensAndCloses() {
    var applied: [NSApplication.ActivationPolicy] = []
    let activation = MainWindowActivation { applied.append($0) }

    activation.windowOpened(Self.main)
    activation.windowClosed(Self.main)

    #expect(applied == [.regular, .accessory])
    #expect(activation.openWindowIDs.isEmpty)
  }

  @Test("ほかのウィンドウの開閉では出し方を変えない")
  func otherWindowsDoNotChangePolicy() {
    var applied: [NSApplication.ActivationPolicy] = []
    let activation = MainWindowActivation { applied.append($0) }

    activation.windowOpened(Self.firstRunSetup)
    activation.windowOpened(Self.main)
    activation.windowClosed(Self.firstRunSetup)
    activation.windowOpened(Self.inputHistory)

    #expect(applied == [.regular])
  }

  @Test("本体ウィンドウを閉じたら、ほかのウィンドウが開いていても戻す")
  func closesMainWhileOtherWindowIsOpen() {
    var applied: [NSApplication.ActivationPolicy] = []
    let activation = MainWindowActivation { applied.append($0) }

    activation.windowOpened(Self.main)
    activation.windowOpened(Self.firstRunSetup)
    activation.windowClosed(Self.main)

    #expect(applied == [.regular, .accessory])
  }

  @Test("同じ知らせが重なっても、出し方が変わるときだけ OS に伝える")
  func ignoresRepeatedNotifications() {
    var applied: [NSApplication.ActivationPolicy] = []
    let activation = MainWindowActivation { applied.append($0) }

    activation.windowOpened(Self.main)
    activation.windowOpened(Self.main)
    activation.windowClosed(Self.main)
    activation.windowClosed(Self.main)

    #expect(applied == [.regular, .accessory])
  }

  @Test("開いた知らせより先に閉じた知らせが来ても、OS に伝えない")
  func ignoresCloseWithoutOpen() {
    var applied: [NSApplication.ActivationPolicy] = []
    let activation = MainWindowActivation { applied.append($0) }

    activation.windowClosed(Self.main)

    #expect(applied.isEmpty)
  }
}
