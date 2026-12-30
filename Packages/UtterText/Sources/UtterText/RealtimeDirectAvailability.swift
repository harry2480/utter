import UtterCore

/// Realtime Direct を使えない理由（AC-15）。
public enum RealtimeDirectUnavailableReason: Hashable, Sendable, CaseIterable {
  /// 利用者が Realtime Direct を選んでいない
  case disabledByUser
  /// 前面アプリが、問題が出たため除外しているアプリ、または特定できない
  case excludedApp
  /// ターミナル系のアプリ。逐次の書き込みが入力中のコマンドを書き換えるため使わない（INS-03, AC-08）
  case terminal
  /// 開始時に入力対象を特定できない
  case targetUnknown
  /// 開始時に入力欄の値や選択範囲を読み取れない、または選択範囲が値の範囲外や書記素クラスター（絵文字・結合文字など）の途中を指す
  case fieldUnreadable
  /// 開始時にテキストが選択されている。選択したテキストの置き換えは取り消しの対象にしないため、カーソル位置からだけ始める
  case selectionNotEmpty
}

/// Realtime Direct を使えるかを決める条件（AC-15）。
///
/// アプリごとの事前の確認は求めない。入力欄を安全に追跡できるかは、`RealtimeDirectSession` が開始時の読み取りと
/// 書き込む直前ごとの照合で判定する。使えない場合、呼び出し側は Realtime Preview（停止後に一括挿入）で処理する。
public struct RealtimeDirectRequirements: Hashable, Sendable {
  /// 利用者が Realtime Direct を選んだ
  public var isEnabled: Bool
  /// 問題が出たため除外しているアプリ（特定できないアプリを含む）。呼び出し側が除外リストから決める
  public var isExcludedApp: Bool
  /// ターミナル系のアプリ。挿入の判定とずれないよう、`AppInsertionProfile` か `InsertionPlan` から受け取る入口を使う
  public var isTerminal: Bool

  public init(isEnabled: Bool, isExcludedApp: Bool, isTerminal: Bool) {
    self.isEnabled = isEnabled
    self.isExcludedApp = isExcludedApp
    self.isTerminal = isTerminal
  }

  /// 挿入の設定（互換性表の1行）からターミナル系かどうかを受け取る。挿入と Realtime Direct で判定をそろえる。
  public init(isEnabled: Bool, isExcludedApp: Bool, profile: AppInsertionProfile) {
    self.init(isEnabled: isEnabled, isExcludedApp: isExcludedApp, isTerminal: profile.isTerminal)
  }

  /// 挿入の計画からターミナル系かどうかを受け取る。
  public init(isEnabled: Bool, isExcludedApp: Bool, plan: InsertionPlan) {
    self.init(isEnabled: isEnabled, isExcludedApp: isExcludedApp, isTerminal: plan.isTerminal)
  }

  /// 使えない理由をすべて返す。空なら使える。
  public var unavailableReasons: Set<RealtimeDirectUnavailableReason> {
    var reasons: Set<RealtimeDirectUnavailableReason> = []
    if !isEnabled {
      reasons.insert(.disabledByUser)
    }
    if isExcludedApp {
      reasons.insert(.excludedApp)
    }
    if isTerminal {
      reasons.insert(.terminal)
    }
    return reasons
  }
}
