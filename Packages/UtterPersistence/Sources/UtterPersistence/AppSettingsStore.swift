import Foundation
import UtterCore

/// アプリケーション設定を `UserDefaults` に保存・復元する（2.1節, 2.3節, 5章, 7章）。
///
/// 保存先の `UserDefaults` は注入する（テストは専用の suite を渡す）。`UserDefaults` は `Sendable` でないため、
/// この型も `Sendable` にしない。アプリ側で1つの隔離領域（`@MainActor` など）から使う。
/// 未知の版（新しいアプリが保存した設定など）を読むと既定値を返すため、その後に `save` すると新しい版の設定を
/// 上書きする。古いアプリへ戻したときに設定が既定値になることは許容している。
/// 秘密情報は扱わない（Keychain の責務）。App Group の共有領域を渡す場合も、ここに秘密情報は入らない。
///
/// 読み込み・保存・初期化のたびに、同意状態を `consentMirror` に写す（#303）。値をコピーしても同じ写しを共有するため、
/// 同意の画面と送信側に同じ保存先を渡せば、隔離領域の外のクロージャからも最新の同意状態を読める。
/// 別に作った `AppSettingsStore`（同じ `UserDefaults` でも）での保存は写しに届かないため、送信側と同意の画面には同じものを渡す。
public struct AppSettingsStore {
  /// 設定を保存するキー
  public static let key = "utter.appSettings"

  private let defaults: UserDefaults
  /// 最後に読み込んだ・保存した同意状態の写し。隔離領域の外から読む（`Sendable`）
  public let consentMirror = ConsentStateMirror()

  public init(defaults: UserDefaults) {
    self.defaults = defaults
  }

  /// 保存済みの設定。未保存・壊れた値・未知の版なら既定値（同意はすべて未同意）を返す。読んだ同意状態を写しに書く
  public func load() -> AppSettings {
    guard let data = defaults.data(forKey: Self.key),
      let settings = try? JSONDecoder().decode(AppSettings.self, from: data)
    else {
      consentMirror.update(ConsentState())
      return AppSettings()
    }
    consentMirror.update(settings.consentState)
    return settings
  }

  /// 設定を保存し、保存した同意状態を写しに書く。保存に失敗したら写しは変えない
  public func save(_ settings: AppSettings) throws {
    defaults.set(try JSONEncoder().encode(settings), forKey: Self.key)
    consentMirror.update(settings.consentState)
  }

  /// 保存済みの設定を消し、次の `load()` で既定値に戻す。写しはすべて未同意にする
  public func reset() {
    defaults.removeObject(forKey: Self.key)
    consentMirror.update(ConsentState())
  }
}
