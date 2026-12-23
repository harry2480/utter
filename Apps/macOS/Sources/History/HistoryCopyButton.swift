import AppKit
import SwiftUI

/// 履歴の本文をコピーするボタン（7章, AC-12）。入力履歴のウインドウとホームの最近の入力で使う。
///
/// 押したらしばらく「コピーしました」と出し、VoiceOver でも読み上げる。
/// 本文を選択して ⌘C でコピーすると機密の印が付かないため、履歴の本文は選択させず、このボタンだけでコピーする
struct HistoryCopyButton: View {
  let text: String

  @State private var result: Result?
  /// 押した回数。続けて押したとき、前の知らせの時間切れで後の知らせを消さないために使う
  @State private var pressCount = 0

  private enum Result {
    case copied
    case failed

    var label: String {
      switch self {
      case .copied: "コピーしました"
      case .failed: "コピーできませんでした"
      }
    }
  }

  var body: some View {
    Button(result?.label ?? "コピー") {
      let result: Result = HistoryPasteboard.copy(text) ? .copied : .failed
      self.result = result
      pressCount += 1
      AccessibilityNotification.Announcement(result.label).post()
    }
    .task(id: pressCount) {
      guard result != nil else { return }
      try? await Task.sleep(for: .seconds(2))
      guard !Task.isCancelled else { return }
      result = nil
    }
  }
}

/// 履歴の本文をクリップボードへコピーする
enum HistoryPasteboard {
  /// 書き込めたかを返す。履歴の本文は利用者の入力そのものなので、クリップボード管理アプリに機密として扱わせる印を付け、
  /// 管理アプリの履歴に残りにくくする
  @MainActor static func copy(_ text: String, to pasteboard: NSPasteboard = .general) -> Bool {
    let item = NSPasteboardItem()
    item.setString(text, forType: .string)
    item.setData(Data(), forType: NSPasteboard.PasteboardType(ClipboardMarker.concealed))
    pasteboard.clearContents()
    return pasteboard.writeObjects([item])
  }
}
