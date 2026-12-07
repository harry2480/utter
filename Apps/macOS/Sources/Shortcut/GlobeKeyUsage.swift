import Foundation
import UtterCore

/// システム設定 › キーボードの「🌐キーを押して」の動作（REC-02）。
///
/// Fn（🌐）キー単独を録音に割り当てたとき、ここが「何もしない」以外だと、録音と一緒にシステムの動作
/// （入力ソースの切り替え・絵文字・音声入力）も起きると見込む（listenOnly のタップはイベントを止めないため。実機で未確認,
/// `docs/Phase0検証-修飾キー権限.md`）。utter はシステムの設定を変えず、設定画面と初回セットアップで知らせるだけにする。
///
/// 値は `com.apple.HIToolbox` の `AppleFnUsageType` を読む（読むだけ。書き込まない）。これは Apple が説明していない内部の設定で、
/// 値 0〜3 と動作の対応はシステム設定の選択肢の並びからの見込み（実機で未確認）。読めない・知らない値のときは注意を出す側に倒す
enum GlobeKeyUsage: Int, Hashable, Sendable {
  case doNothing = 0
  case changeInputSource = 1
  case showEmoji = 2
  case startDictation = 3

  /// システムの設定の場所
  static let defaultsDomain = "com.apple.HIToolbox"
  static let defaultsKey = "AppleFnUsageType"

  /// 保存値から決める。値がない・知らない値なら `nil`（分からない）
  init?(storedValue: Any?) {
    guard let number = storedValue as? Int, let usage = GlobeKeyUsage(rawValue: number) else {
      return nil
    }
    self = usage
  }

  /// 今の設定。分からなければ `nil`
  static func current() -> GlobeKeyUsage? {
    GlobeKeyUsage(storedValue: UserDefaults(suiteName: defaultsDomain)?.object(forKey: defaultsKey))
  }

  /// 録音ショートカットに出す注意。Fn 単独を割り当てていて、🌐キーの動作が「何もしない」でない（分からないときを含む）ときだけ返す。
  /// 設定画面と初回セットアップで共有する（`GlobeKeyUsageNotice`）
  static func warning(for usage: GlobeKeyUsage?, recordingShortcut: KeyCombination?) -> String? {
    guard recordingShortcut == ModifierOnlyKey.function.combination else { return nil }
    return warning(for: usage)
  }

  /// Fn 単独を録音に割り当てたときに出す注意。注意が要らなければ `nil`
  static func warning(for usage: GlobeKeyUsage?) -> String? {
    let otherApps = "ほかの音声入力アプリ（Fn で動くもの）を使っているときは、そちらの Fn の割り当ても外してください。"
    let action: String
    switch usage {
    case .doNothing: return nil
    case .changeInputSource: action = "入力ソースを変更"
    case .showEmoji: action = "絵文字と記号を表示"
    case .startDictation: action = "音声入力を開始"
    case nil:
      return "システム設定 › キーボードの「🌐キーを押して」を確かめ、「何もしない」にしてください。ほかの動作になっていると、録音と一緒に起きる可能性があります。"
        + otherApps
    }
    return "システム設定 › キーボードの「🌐キーを押して」が「\(action)」になっています。録音と一緒に起きる可能性があるため、「何もしない」にしてください。"
      + otherApps
  }
}
