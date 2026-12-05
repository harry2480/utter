import Foundation

/// フォーカス中の入力欄を探す順番（INS-01）。AX の問い合わせを差し替えてテストできるよう、要素の型を問わない。
///
/// 1. システム全体の要素の `AXFocusedUIElement`
/// 2. システム全体の要素の `AXFocusedApplication` の `AXFocusedUIElement`
/// 3. 最前面のアプリ（NSWorkspace）の要素の `AXFocusedUIElement`
/// 4. 1〜3 がどれも `kAXErrorNoValue`（-25212）で取れず、キー入力の向かうアプリ（2 で取れたアプリ、取れなければ最前面のアプリ）が
///    Electron 製なら、そのアプリの要素そのもの（`isApplicationLevelAllowed`）。応答しない（-25204 など）アプリには使わない
///
/// Electron（Chromium）製のアプリは、支援技術から公開を求められない限り AX ツリーを公開せず、1〜3 が
/// `kAXErrorNoValue`（-25212）になる。公開を求める属性（`AXManualAccessibility`）は他アプリの状態を変え、メモリと CPU を
/// 余分に使わせるため設定しない。代わりにアプリの要素を入力対象とし、パスワード欄かはシステムのセキュア入力で判定する
/// （Chromium はパスワード欄にフォーカスがある間セキュア入力を有効にする。7章, docs/アーキテクチャ.md）。
///
/// macOS 27.0.1 では、1・2 の問い合わせが `kAXErrorCannotComplete`（-25204）を返し、アプリの要素への問い合わせは
/// 通ることがある（#239, docs/Phase0検証-Accessibility挿入成功率.md）。3 はそのための代わりの経路。
/// どの経路で取った要素も、記録と挿入直前の再検証（`TargetIdentityRegistry`）では同じに扱う。
struct FocusedElementLookup<Element> {
  /// `kAXErrorNoValue`。Electron 製のアプリが AX ツリーを公開していないときに返る
  static var noValue: Int32 { -25212 }
  /// 問い合わせの結果。失敗したときは AX のエラーコードだけを持つ（値の中身は持たない）
  enum Query {
    case found(Element)
    case failed(code: Int32)
  }

  /// どの経路で取れたか
  enum Route: Hashable, Sendable {
    case systemWide
    case systemWideFocusedApplication
    case frontmostApplication
    /// 入力欄が取れない Electron 製のアプリの、アプリの要素そのもの
    case applicationLevel
  }

  struct Result {
    let element: Element
    let route: Route
    /// 代わりの経路に進む前に失敗した問い合わせのエラーコード（ログ用）
    let failureCodes: [Int32]
  }

  var systemFocusedElement: () -> Query
  var systemFocusedApplication: () -> Query
  /// 最前面のアプリの要素。取れなければ `nil`
  var frontmostApplication: () -> Element?
  /// アプリの要素の `AXFocusedUIElement`
  var focusedElement: (Element) -> Query
  /// 入力欄が取れないときに、アプリの要素そのものを入力対象にしてよいか（Electron 製のアプリか）
  var isApplicationLevelAllowed: (Element) -> Bool = { _ in false }

  func resolve() -> Result? {
    var codes: [Int32] = []
    return resolve(failureCodes: &codes)
  }

  /// `resolve()` と同じ順で探し、失敗した問い合わせのエラーコードを `failureCodes` に足す（すべて失敗したときのログ用）。
  /// 最前面のアプリが取れなかったときは `-1` を足す
  func resolve(failureCodes codes: inout [Int32]) -> Result? {
    var focusedApp: Element?
    switch systemFocusedElement() {
    case .found(let element):
      return Result(element: element, route: .systemWide, failureCodes: codes)
    case .failed(let code):
      codes.append(code)
    }
    switch systemFocusedApplication() {
    case .found(let app):
      focusedApp = app
      switch focusedElement(app) {
      case .found(let element):
        return Result(element: element, route: .systemWideFocusedApplication, failureCodes: codes)
      case .failed(let code):
        codes.append(code)
      }
    case .failed(let code):
      codes.append(code)
    }
    guard let app = frontmostApplication() else {
      codes.append(-1)
      return nil
    }
    switch focusedElement(app) {
    case .found(let element):
      return Result(element: element, route: .frontmostApplication, failureCodes: codes)
    case .failed(let code):
      codes.append(code)
    }
    // キー入力はシステムが返したフォーカス中のアプリへ向かう。最前面にならないパネルのアプリと食い違うことがあるため、そちらを優先する
    let candidate = focusedApp ?? app
    guard codes.allSatisfy({ $0 == Self.noValue }), isApplicationLevelAllowed(candidate) else {
      return nil
    }
    return Result(element: candidate, route: .applicationLevel, failureCodes: codes)
  }
}
