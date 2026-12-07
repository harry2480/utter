import AzooKeyKeyboard
import AzooKeyUtils
import KeyboardExtensionUtils
import KeyboardViews
import SwiftUI
import UIKit

/// キーボードの文字の面（iOS-IME-01〜03, iAC-13）。azooKey の画面（AzooKeyCore の `KeyboardView`）と、
/// かな漢字変換（Vendor/azooKey の `KeyboardActionManager`・`InputManager`）を置く。
///
/// - 入力方式の既定・ライブ変換・学習は本体アプリの設定を表示のたびに写す（`AzooKeyInputSettings`, #283）。
///   フルアクセスがなく読めないときは既定（フリック・ライブ変換オン・学習オフ）
/// - 標準辞書はキーボードを表示した後に読み込み、読み込みが終わるまでは変換せずにかなのまま入れる（iOS-PERF-01）
/// - 入力欄の文脈（`documentContextBeforeInput` など）は変換に渡すだけで、保存・記録・送信しない（iOS-IME-02）
/// - 候補バーの入力していないときの場所にマイクを置く。押すと音声入力の面に移って録音を始める（iOS-IME-01）
@MainActor
final class AzooKeyTextPane {
  /// 変換の状態と画面の状態。キーボードのビューコントローラーが作り直されても辞書を読み直さないよう、拡張の中で1つだけ持つ（上流と同じ）
  private static let action = KeyboardActionManager()
  private static let variableStates = VariableStates(
    clipboardHistoryManagerConfig: ClipboardHistoryManagerConfig(),
    tabManagerConfig: TabManagerConfig(),
    userDefaults: UserDefaults.standard,
    sharedUserDefaults: SharedStore.userDefaults
  )

  /// キーボード拡張に同梱した azooKey の標準辞書（`Apps/iOS/project.yml` のビルドの段階で写す）
  static let dictionaryURL = Bundle.main.bundleURL.appendingPathComponent(
    "AzooKeyDictionary", isDirectory: true)

  /// 文字の面のビュー。音声入力の面と同じ場所に重ねる
  var view: UIView { host.view }
  /// 候補バーのマイクを出すか・押したときの操作
  private let mic: AzooKeyMicAccessory
  private let host: UIHostingController<AzooKeyKeyboardRoot>
  /// 最後に反映した領域の大きさ。変わったときだけ azooKey に伝える
  private var appliedSize: CGSize = .zero
  /// 最後に azooKey に伝えた入力欄のキーボードの種類。`setKeyboardType` は面（タブ）を選び直すため、変わったときだけ伝える
  private var appliedKeyboardType: UIKeyboardType?
  /// 表示した後に、キーボードの種類を伝えたか（伝える前の `textDidChange` では伝えない）
  private var hasAppliedKeyboardType = false

  init(onMic: @escaping @MainActor () -> Void) {
    Self.discardStandardOutputUnlessRequested()
    mic = AzooKeyMicAccessory(onTap: onMic)
    host = UIHostingController(
      rootView: AzooKeyKeyboardRoot(
        theme: AzooKeySpecificTheme.default, mic: mic, action: Self.action,
        variableStates: Self.variableStates))
    host.view.backgroundColor = .clear
    // 背景はキーボードの面に任せ、azooKey の画面の大きさに合わせて広げない
    host.sizingOptions = []
  }

  /// ビューコントローラーに子として加え、`container` の中に広げる
  func attach(to controller: UIInputViewController, in container: UIView) {
    controller.addChild(host)
    host.view.translatesAutoresizingMaskIntoConstraints = false
    container.addSubview(host.view)
    NSLayoutConstraint.activate([
      host.view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
      host.view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
      host.view.topAnchor.constraint(equalTo: container.topAnchor),
      host.view.bottomAnchor.constraint(equalTo: container.bottomAnchor),
    ])
    host.didMove(toParent: controller)
  }

  /// キーボードを表示する直前。入力欄の種類・改行キーの種類と、親のビューコントローラーを渡す
  /// - Parameters:
  ///   - userWords: 本体アプリの辞書の、読み（ひらがな）のある語。変換の候補に足す（iOS-IME-05）
  ///   - customTheme: 本体アプリで選んだ着せ替え。`nil` なら既定の見た目（iOS-IME-06）
  func willAppear(
    controller: UIInputViewController & KeyboardHostViewController, hasFullAccess: Bool,
    userWords: [(reading: String, word: String)], customTheme: AzooKeyTheme?
  ) {
    Self.customTheme = customTheme
    SemiStaticStates.shared.setup()
    // 本体アプリで変えたライブ変換などを読み直させる（`AzooKeyInputSettings.apply` で写した後）
    Self.action.reloadSettings()
    Self.action.importUserWords(userWords)
    Self.variableStates.initialize()
    host.rootView.theme = Self.currentTheme(for: controller.traitCollection)
    Self.action.setDelegateViewController(controller)
    Self.action.setResultViewUpdateCallback(Self.variableStates)
    SemiStaticStates.shared.setNeedsInputModeSwitchKey(controller.needsInputModeSwitchKey)
    SemiStaticStates.shared.setHapticsAvailable()
    SemiStaticStates.shared.setHasFullAccess(hasFullAccess)
    useInputField(controller.textDocumentProxy)
    updateInputField(controller.textDocumentProxy)
    // 表示し直したときも、前回の領域の大きさを azooKey に伝え直す（大きさが変わらないと配置し直されないため）
    let size = appliedSize
    appliedSize = .zero
    layout(in: size)
  }

  /// キーボードを表示した後。入力欄のキーボードの種類を伝え、標準辞書を読み込み始める（読み込み中はかなのまま入れる, iOS-PERF-01）
  func didAppear(_ proxy: any UITextDocumentProxy) {
    useInputField(proxy)
    applyKeyboardType(proxy.keyboardType)
    Self.action.loadDictionary(at: Self.dictionaryURL)
  }

  /// キーボードを閉じるとき。入力中の文字を確定し、変換の状態を片付ける
  func willDisappear() {
    Self.action.closeKeyboard()
    Self.variableStates.closeKeyboard()
    appliedKeyboardType = nil
    hasAppliedKeyboardType = false
  }

  /// 入力中の文字を、今表示しているまま確定する（文字の面から離れるとき）。入力していないときは何もしない
  func commitComposition() {
    Self.action.commitComposition(variableStates: Self.variableStates)
  }

  /// 文字の面の領域の大きさ。azooKey の画面（候補バーとキー）が収まるよう、幅と高さの倍率を決める
  func layout(in size: CGSize) {
    guard size.width > 0, size.height > 0, size != appliedSize else { return }
    appliedSize = size
    applySize(component: Self.variableStates.upsideComponent)
  }

  /// 上に出す部品（候補の一覧など）が変わる直前。部品の分も含めて領域に収める
  func updateHeight(for component: UpsideComponent?) {
    applySize(component: component)
  }

  /// 上に出す部品が変わった後
  func refreshHeight() {
    applySize(component: Self.variableStates.upsideComponent)
  }

  /// 入力欄の文字の変更の前。文脈は変換に使うだけで、保存・記録しない
  func textWillChange(_ proxy: any UITextDocumentProxy) {
    useInputField(proxy, resetsInputTarget: false)
    Self.action.notifySomethingWillChange(
      left: proxy.documentContextBeforeInput ?? "", center: proxy.selectedText ?? "",
      right: proxy.documentContextAfterInput ?? "")
  }

  /// 入力欄の文字の変更の後（カーソルの移動・ほかのキーボードやアプリによる変更を含む）
  func textDidChange(_ proxy: any UITextDocumentProxy) {
    Self.action.notifySomethingDidChange(
      a_left: proxy.documentContextBeforeInput ?? "", a_center: proxy.selectedText ?? "",
      a_right: proxy.documentContextAfterInput ?? "", variableStates: Self.variableStates)
    useInputField(proxy)
    updateInputField(proxy)
    // 入力欄のキーボードの種類が変わったとき（別の入力欄に移ったとき）だけ、面を選び直させる
    if hasAppliedKeyboardType, proxy.keyboardType != appliedKeyboardType {
      applyKeyboardType(proxy.keyboardType)
    }
  }

  /// 文字を書き込む入力欄を、今の入力欄にする。
  ///
  /// 変換の状態は拡張の中で1つを使い回すため、表示する前に渡した入力欄の参照が、後で書き込み先として効かなくなることがある
  /// （実機の iOS 27 で、候補は出るのに入力欄に文字が入らなかった）。表示した後・入力欄の変更の前後・文字の面に移るときに渡し直す。
  ///
  /// 入力欄の参照の更新と、入力先の優先順位（ホストの入力欄か、キーボードの中の検索欄か）の変更は分けて扱う。
  /// - Parameter resetsInputTarget: 入力先をホストの入力欄に戻すか。キーボードの中の検索欄に入力している間に
  ///   描き直すだけのとき（文字の大きさの変更）や、変更の前の知らせでは `false` にし、検索欄への入力を横取りしない
  func useInputField(_ proxy: any UITextDocumentProxy, resetsInputTarget: Bool = true) {
    Self.action.setTextDocumentProxy(.mainProxy(proxy))
    if resetsInputTarget {
      Self.action.setTextDocumentProxy(.preference(.main))
    }
  }

  /// 候補バーにマイクを出すか（制限のある入力欄では出さない, iOS-09）
  func setMicVisible(_ visible: Bool) {
    if mic.isVisible != visible { mic.isVisible = visible }
  }

  /// 文字の面を出したときに、ダークモードなどに合わせてテーマを選び直す
  func updateTheme(for traitCollection: UITraitCollection) {
    host.rootView.theme = Self.currentTheme(for: traitCollection)
  }

  private func applyKeyboardType(_ keyboardType: UIKeyboardType?) {
    hasAppliedKeyboardType = true
    appliedKeyboardType = keyboardType
    Self.variableStates.setKeyboardType(keyboardType)
  }

  private func updateInputField(_ proxy: any UITextDocumentProxy) {
    Self.variableStates.setTextContentType(proxy.textContentType)
    Self.variableStates.setUIReturnKeyType(type: proxy.returnKeyType ?? .default)
  }

  private func applySize(component: UpsideComponent?) {
    let size = appliedSize
    guard size.width > 0, size.height > 0 else { return }
    let states = Self.variableStates
    let orientation: KeyboardOrientation = size.width < 500 ? .vertical : .horizontal
    // 倍率を1に戻してから幅を伝え、azooKey の決める高さ（候補バーとキー）を知る
    states.heightScaleFromKeyboardHeightSetting = 1
    SemiStaticStates.shared.setScreenWidth(size.width)
    states.setContainerWidth(size.width, orientation: orientation)
    let componentHeight =
      component.map { Design.upsideComponentHeight($0, context: states.layoutContext) } ?? 0
    let natural = states.interfaceSize.height + componentHeight + Design.keyboardScreenBottomPadding
    guard natural > size.height else { return }
    // 領域より高ければ、キーの高さを縮めて収める（上に出す部品の高さは縮まないため、その分を除いて比べる）
    let available = size.height - componentHeight - Design.keyboardScreenBottomPadding
    let scale = max(0.5, available / max(states.interfaceSize.height, 1))
    states.heightScaleFromKeyboardHeightSetting = scale
    states.setContainerWidth(size.width, orientation: orientation)
  }

  /// キーボード拡張の標準出力・標準エラーを捨てる。
  /// SwiftPM で取り込む変換エンジンには、予測変換で入力の文字列を条件なしに `print` する箇所があり
  /// （Vendor/azooKey/UPSTREAM.md）、パッチを当てられないため、出力先ごと捨てる（iOS-IME-03）。
  /// Debug ビルドでも捨て、調べるときだけ環境変数 `UTTER_KEYBOARD_DEBUG_OUTPUT=1` で残す（Release ビルドでは環境変数を見ない）
  private static func discardStandardOutputUnlessRequested() {
    #if DEBUG
      if ProcessInfo.processInfo.environment["UTTER_KEYBOARD_DEBUG_OUTPUT"] == "1" { return }
    #endif
    _ = discardStandardOutput
  }

  private static let discardStandardOutput: Void = {
    let null = open("/dev/null", O_WRONLY)
    guard null >= 0 else { return }
    dup2(null, STDOUT_FILENO)
    dup2(null, STDERR_FILENO)
    close(null)
  }()

  /// 本体アプリで選んだ着せ替え（表示のたびに `willAppear` で入れ直す）
  private static var customTheme: AzooKeyTheme?

  private static func currentTheme(for traitCollection: UITraitCollection) -> AzooKeyTheme {
    if let customTheme { return customTheme }
    let indexManager = ThemeIndexManager.load()
    let index =
      traitCollection.userInterfaceStyle == .dark
      ? indexManager.selectedIndexInDarkMode : indexManager.selectedIndex
    return (try? indexManager.theme(at: index)) ?? AzooKeySpecificTheme.default
  }
}

/// 候補バーのマイクの状態
@MainActor
final class AzooKeyMicAccessory: ObservableObject {
  @Published var isVisible = false
  let onTap: @MainActor () -> Void

  init(onTap: @escaping @MainActor () -> Void) {
    self.onTap = onTap
  }
}

/// azooKey の画面に、テーマ・操作・状態と、候補バーのマイクを渡す
struct AzooKeyKeyboardRoot: View {
  var theme: AzooKeyTheme
  @ObservedObject var mic: AzooKeyMicAccessory
  let action: KeyboardActionManager
  let variableStates: VariableStates

  var body: some View {
    KeyboardView<AzooKeyKeyboardViewExtension>()
      .themeEnvironment(theme)
      .environment(\.userActionManager, action)
      .environmentObject(variableStates)
      .environment(
        \.keyboardBarIdleAccessory,
        mic.isVisible ? AnyView(AzooKeyMicButton(action: mic.onTap)) : nil)
  }
}

/// 候補バーのマイク。音声入力の面のマイクと同じ操作（待機セッションの録音を始める・本体アプリを開く）をする
private struct AzooKeyMicButton: View {
  let action: @MainActor () -> Void

  var body: some View {
    Button(action: action) {
      Image(systemName: "mic.fill")
        .font(.system(size: 17, weight: .semibold))
        .foregroundStyle(Color(uiColor: UtterPalette.accent))
        .frame(width: 44, height: 36)
        .contentShape(Rectangle())
    }
    .accessibilityLabel("話す")
    .padding(.trailing, 6)
  }
}
