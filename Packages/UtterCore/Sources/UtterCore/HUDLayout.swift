/// コンパクトな HUD の、状態ごとの形と記号（#310, #327）。画面（Apps/macOS）はこの値に従って部品を選ぶ。
///
/// - 録音中: カプセル（マイクと波形と経過時間, #310）。通知はカプセルの下の枠に出す
/// - 認識中・整形中・挿入中: 通知がなければカプセル（スピナーと文言、クラウドへ送る間は文言の下に送信先）
/// - 入力完了: 通知がなければカプセル（チェックと文言）
/// - 失敗・通知だけを残している間、または処理中・入力完了に通知（整形の退避など）が重なったとき: 理由を出す広がったカード
///
/// 文言は `HUDPresentation` のものをそのまま使い、ここでは作らない。
public struct HUDLayout: Hashable, Sendable {
  /// 外形
  public enum Shape: Hashable, Sendable {
    /// 1行のカプセル
    case capsule
    /// 通知の理由を出す、広がったカード
    case card
  }

  /// 1行目の先頭に出す記号
  public enum Symbol: Hashable, Sendable {
    /// マイク（録音中。カプセルでは波形が続く）
    case microphone
    /// スピナー（認識中・整形中・挿入中。「動きを減らす」のときは動かない記号に替える）
    case spinner
    /// チェック（入力完了）
    case checkmark
    /// 警告（失敗）
    case warning
    /// 情報（通知だけを残している）
    case info
  }

  public let shape: Shape
  public let symbol: Symbol
  /// 文言の下に送信先を出すか（クラウドへ送る間だけ）
  public let showsDestination: Bool

  public init(_ presentation: HUDPresentation) {
    switch presentation.indicator {
    case .recording:
      shape = .capsule
      symbol = .microphone
    case .processing:
      shape = presentation.messages.isEmpty ? .capsule : .card
      symbol = .spinner
    case .completed:
      shape = presentation.messages.isEmpty ? .capsule : .card
      symbol = .checkmark
    case .failure:
      shape = .card
      symbol = .warning
    case .notice:
      shape = .card
      symbol = .info
    }
    showsDestination = presentation.destination != nil
  }
}

extension HUDPresentation {
  /// コンパクトな HUD の形と記号
  public var layout: HUDLayout {
    HUDLayout(self)
  }
}
