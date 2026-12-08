import Foundation
import Observation
import UtterPersistence

/// 本体アプリの「キーボード」の設定画面（iOS-IME-04・07, iAC-15, #283）。
///
/// 入力方式の既定・ライブ変換・学習・「学習を消す」を、App Group のファイル（`KeyboardInputSettingsStore`）に書く。
/// キーボードは表示のたびに読む。App Group を設定していないビルドでは保存先がなく、変えられない
@MainActor
@Observable
public final class KeyboardInputSettingsModel {
  /// 画面に出している設定（保存できた値）
  public private(set) var settings: KeyboardInputSettings
  /// App Group を設定していて、キーボードと共有できるか
  public let isAvailable: Bool
  /// 直前の保存に失敗したか
  public private(set) var saveFailed = false
  /// 保存済みの設定を読めなかったか（壊れている・読む権限がない）。画面は既定の値を出し、変えるとその値で上書きする
  public private(set) var loadFailed = false
  /// この画面を開いている間に「学習を消す」の指示を保存したか。画面を開き直すと（`reload()`）戻す。
  /// キーボードが実行したかはわからないため、指示を保存したことだけを出す
  public private(set) var learningResetRequested = false

  @ObservationIgnored private let store: KeyboardInputSettingsStore?
  @ObservationIgnored private let makeResetID: @Sendable () -> UUID
  @ObservationIgnored private let makeInputStyleChangeID: @Sendable () -> UUID
  @ObservationIgnored private let now: @Sendable () -> Date

  /// - Parameters:
  ///   - store: App Group のファイル。App Group を設定していなければ `nil`
  ///   - makeResetID: 「学習を消す」の識別子を作る（テストで差し替える）
  ///   - makeInputStyleChangeID: 入力方式を選んだときの識別子を作る（テストで差し替える）
  ///   - now: 入力方式を選んだ時刻を返す（テストで差し替える）
  public init(
    store: KeyboardInputSettingsStore?, makeResetID: @escaping @Sendable () -> UUID = { UUID() },
    makeInputStyleChangeID: @escaping @Sendable () -> UUID = { UUID() },
    now: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.store = store
    self.makeResetID = makeResetID
    self.makeInputStyleChangeID = makeInputStyleChangeID
    self.now = now
    isAvailable = store != nil
    settings = .default
    reload()
  }

  /// 保存済みの値を読み直す（画面を開いたとき）。読めなければ画面の値を残し、読めなかったことを出す
  public func reload() {
    learningResetRequested = false
    guard let store else { return }
    do {
      settings = try store.load() ?? .default
      loadFailed = false
      saveFailed = false
    } catch {
      loadFailed = true
    }
  }

  /// 入力方式の既定を選ぶ。今の値を選び直したときも新しい識別子を書き、キーボード上で選んだ方式よりこの値を使わせる
  public func setInputStyle(_ style: KeyboardInputStyle) {
    let changeID = makeInputStyleChangeID()
    let changedAt = now()
    update {
      $0.inputStyle = style
      $0.inputStyleChangeID = changeID
      $0.inputStyleChangedAt = changedAt
    }
  }

  /// ライブ変換を切り替える
  public func setLiveConversion(_ enabled: Bool) {
    update { $0.liveConversion = enabled }
  }

  /// 学習を切り替える。オフにしても学習のデータは消さない（消すときは「学習を消す」）
  public func setLearningEnabled(_ enabled: Bool) {
    update { $0.learningEnabled = enabled }
  }

  /// 学習を消す。キーボードが次に表示したとき（設定を読めたとき）に消す
  public func resetLearning() {
    let resetID = makeResetID()
    if update({ $0.learningResetID = resetID }) {
      learningResetRequested = true
    }
  }

  /// 設定を変えて保存する。保存できなければ画面の値を変えない
  @discardableResult
  private func update(_ change: (inout KeyboardInputSettings) -> Void) -> Bool {
    guard let store else { return false }
    var next = settings
    change(&next)
    do {
      try store.save(next)
    } catch {
      saveFailed = true
      return false
    }
    settings = next
    saveFailed = false
    loadFailed = false
    return true
  }
}
