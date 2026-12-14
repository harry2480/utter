/// 本体ウィンドウの「翻訳」の画面に出す内容（TRN-14）。翻訳はここでは訳さず、翻訳ウィンドウ（別のウィンドウ）を開く入口にする
struct TranslationEntryState: Hashable, Sendable {
  /// 翻訳を使う設定か（TRN-01）。オフの間はウィンドウを開くボタンを出さず、設定への案内を出す
  let isEnabled: Bool

  /// 案内の文（画面の案の文言）
  var message: String {
    isEnabled
      ? "翻訳は別のウィンドウで開きます。他のアプリで文を選んで、ショートカットでも開けます。"
      : "翻訳はオフになっています。設定の「翻訳」で「翻訳を使う」をオンにすると使えます。"
  }

  /// 翻訳ウィンドウを開くボタンを出すか
  var canOpenWindow: Bool { isEnabled }
}
