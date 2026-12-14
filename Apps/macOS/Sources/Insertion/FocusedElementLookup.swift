import Foundation

/// フォーカス中の入力欄を探す順番（INS-01）。AX の問い合わせを差し替えてテストできるよう、要素の型を問わない。
///
/// 1. システム全体の要素の `AXFocusedUIElement`
/// 2. システム全体の要素の `AXFocusedApplication` の `AXFocusedUIElement`
/// 3. 最前面のアプリ（NSWorkspace）の要素の `AXFocusedUIElement`
/// （1〜3 で取れず 4 に進むとき、そのアプリで初めてなら、AX ツリーの公開を促して短く待ち、1 から探し直す。`resolveRequestingTree`, #471）
/// 4. 入力欄が取れず、キー入力の向かうアプリ（2 で取れたアプリ、取れなければ最前面のアプリ）が Electron 製で、
///    そのアプリ自身への `AXFocusedUIElement` がすべて `kAXErrorNoValue`（-25212）を返したなら、そのアプリの要素そのもの
///    （`isApplicationLevelAllowed`）。-25212 はアプリが応答したうえで入力欄を公開していない印のため、
///    アプリ自身への問い合わせが1回でも -25212 以外（-25204 など）で失敗した（応答しない）ときは使わない。
///    フォーカス中のアプリと最前面のアプリが同じなら（`isSameApplication`）、2 と 3 の両方がそのアプリ自身への問い合わせになる。
///    システム全体の要素への問い合わせ（1・2）の失敗は、アプリが応答しているかと関係しないため問わない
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
  /// 2つのアプリの要素が同じアプリを指すか
  var isSameApplication: (Element, Element) -> Bool = { _, _ in false }
  /// 入力欄を取れないアプリに、AX ツリーの公開を促す（#471）。属性は読むだけで書き換えない。
  /// 待つ価値がある（このアプリで初めて促した）なら `true`。`false` なら待たない
  var requestTree: (Element) -> Bool = { _ in false }
  /// 促した後の探し直しの間に1回待つ
  var pause: () -> Void = {}

  /// 促した後に探し直す回数（`pause` の回数）。メインスレッドで待つため、合計を短くする（0.1 秒 × 3）
  static var treeRetryLimit: Int { 3 }

  /// `resolve(failureCodes:)` と同じ順で探す。入力欄を取れない（アプリの要素そのものしか取れない）ときは、
  /// 最前面のアプリに AX ツリーの公開を促して（`requestTree`）、取れるまで `treeRetryLimit` 回まで探し直す（#471）。
  ///
  /// Chromium（Brave・Chrome などのブラウザ、Electron 製のアプリ）は、支援技術から求められるまで AX ツリーを公開せず
  /// -25212 を返すが、役割（`AXRole`）の問い合わせを受けると公開し始める。公開を求める属性（`AXEnhancedUserInterface`・
  /// `AXManualAccessibility`）は書き換えない。促す相手は、アプリの要素そのものを使うときと同じキー入力の向かうアプリ
  /// （フォーカス中のアプリ、取れなければ最前面のアプリ）で、そのアプリ自身への問い合わせが -25212 以外で失敗した（応答しない）ときは促さない。
  /// 探し直しても取れなければ、最後に探し直した結果（Electron 製ならアプリの要素そのもの）を返す。
  /// 待つ間に入力先のアプリが替わっても、待つ前の古い結果は返さない。促し済みで待たないときも、問い合わせの間に入力先が
  /// 替わりうるため、待たずに1回だけ探し直した結果を返す
  func resolveRequestingTree(failureCodes codes: inout [Int32]) -> Result? {
    let (first, unexposed) = resolveDetailed(failureCodes: &codes)
    if let first, first.route != .applicationLevel { return first }
    // キー入力の向かうアプリ自身への問い合わせがすべて -25212 のときだけ、公開していないとみなして促す
    guard let unexposed else { return first }
    guard requestTree(unexposed) else {
      var retryCodes: [Int32] = []
      let latest = resolve(failureCodes: &retryCodes)
      codes = retryCodes
      return latest
    }
    var latest = first
    for _ in 0..<Self.treeRetryLimit {
      pause()
      var retryCodes: [Int32] = []
      latest = resolve(failureCodes: &retryCodes)
      codes = retryCodes
      if let latest, latest.route != .applicationLevel { return latest }
    }
    return latest
  }

  func resolve() -> Result? {
    var codes: [Int32] = []
    return resolve(failureCodes: &codes)
  }

  /// `resolve()` と同じ順で探し、失敗した問い合わせのエラーコードを `failureCodes` に足す（すべて失敗したときのログ用）。
  /// 最前面のアプリが取れなかったときは `-1` を足す
  func resolve(failureCodes codes: inout [Int32]) -> Result? {
    resolveDetailed(failureCodes: &codes).result
  }

  /// `resolve(failureCodes:)` の本体。入力欄を取れなかったとき、キー入力の向かうアプリが応答したうえで入力欄を公開していない
  /// （そのアプリ自身への問い合わせがすべて -25212）なら、そのアプリも返す（`unexposed`。AX ツリーの公開を促す相手）
  private func resolveDetailed(failureCodes codes: inout [Int32]) -> (
    result: Result?, unexposed: Element?
  ) {
    var focusedApp: Element?
    /// フォーカス中のアプリ自身への問い合わせのエラーコード
    var focusedAppCode: Int32?
    switch systemFocusedElement() {
    case .found(let element):
      return (Result(element: element, route: .systemWide, failureCodes: codes), nil)
    case .failed(let code):
      codes.append(code)
    }
    switch systemFocusedApplication() {
    case .found(let app):
      focusedApp = app
      switch focusedElement(app) {
      case .found(let element):
        return (
          Result(element: element, route: .systemWideFocusedApplication, failureCodes: codes), nil
        )
      case .failed(let code):
        codes.append(code)
        focusedAppCode = code
      }
    case .failed(let code):
      codes.append(code)
    }
    guard let app = frontmostApplication() else {
      codes.append(-1)
      // 最前面のアプリが取れなくても、フォーカス中のアプリが公開していなければ促す
      return (nil, focusedAppCode == Self.noValue ? focusedApp : nil)
    }
    let frontmostCode: Int32
    switch focusedElement(app) {
    case .found(let element):
      return (Result(element: element, route: .frontmostApplication, failureCodes: codes), nil)
    case .failed(let code):
      codes.append(code)
      frontmostCode = code
    }
    // キー入力はシステムが返したフォーカス中のアプリへ向かう。最前面にならないパネルのアプリと食い違うことがあるため、そちらを優先する
    let candidate = focusedApp ?? app
    // 候補のアプリ自身への問い合わせのコードだけを見る（別のアプリやシステム全体への失敗では拒否しない）
    var candidateCodes: [Int32?] = [frontmostCode]
    if let focusedApp {
      candidateCodes = [focusedAppCode]
      if isSameApplication(focusedApp, app) {
        candidateCodes.append(frontmostCode)
      }
    }
    guard candidateCodes.allSatisfy({ $0 == Self.noValue }) else { return (nil, nil) }
    guard isApplicationLevelAllowed(candidate) else { return (nil, candidate) }
    return (Result(element: candidate, route: .applicationLevel, failureCodes: codes), candidate)
  }
}
