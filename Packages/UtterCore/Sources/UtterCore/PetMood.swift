/// ペットの表情・動きを決める状態（PET-01, #317）。
///
/// HUD と同じ状態に合わせるため、`HUDPresentation` の表示の種類（`HUDIndicator`）と処理の段階（`HUDProcessingStage`）
/// だけから決める。発話本文・通知の文言は使わない。描画（表情・動き）はアプリ側（#318）が持つ。
public enum PetMood: String, Hashable, Sendable, CaseIterable {
  /// 何もしていない（HUD を出していない、または通知だけを残している）
  case idle
  /// 録音中
  case recording
  /// 認識中
  case recognizing
  /// 整形中（挿入中も含む）
  case refining
  /// 入力を終え、挿入先を残している。挿入先が分からない挿入・プレビューへの退避では HUD に挿入先が出ないため、
  /// この表情を経ずに待機へ戻る
  case done
  /// 失敗の表示中
  case failed

  /// HUD の表示の種類と処理の段階から決める。HUD を出していないとき（`indicator` が `nil`）は `idle`。
  ///
  /// - 処理中は段階で分ける。挿入は短く、利用者からは整形の続きに見えるため整形中にまとめる。
  ///   段階が分からないとき（処理中なのに `stage` が `nil` か録音）は、処理の最初の段階の認識中とする
  /// - 通知だけを残しているとき（機密入力で録音を始めなかったなど）は、入力を終えていないため `idle` とする。
  ///   通知の区分は見ないため、失敗に近い通知でも失敗の表情にはしない
  public init(indicator: HUDIndicator?, stage: HUDProcessingStage?) {
    switch indicator {
    case nil, .notice: self = .idle
    case .recording: self = .recording
    case .completed: self = .done
    case .failure: self = .failed
    case .processing:
      switch stage {
      case .refinement, .insertion: self = .refining
      case .recognition, .recording, nil: self = .recognizing
      }
    }
  }

  /// HUD の表示内容から決める。HUD を出していないとき（`nil`）は `idle`
  public init(_ presentation: HUDPresentation?) {
    self.init(indicator: presentation?.indicator, stage: presentation?.stage)
  }

  /// 録音から入力完了・失敗の表示までの間（`petOnlyWhileActive` で出す間, #321）か。待機中だけ `false`
  public var isActive: Bool {
    self != .idle
  }
}

/// ペットの大きさ（PET-03, #317）。既定は中
public enum PetSize: String, Codable, Hashable, Sendable, CaseIterable {
  case small
  case medium
  case large
}

/// ペットを置く場所（PET-03, #317）。既定は HUD の横
public enum PetPlacement: String, Codable, Hashable, Sendable, CaseIterable {
  /// 録音の HUD の左（#320）
  case besideHUD
  /// 画面の隅（#321）
  case screenCorner
}

/// 画面の隅のペットを利用者が動かした位置（PET-03, #331）。
///
/// 画面全体の座標（主画面の左下が原点、上向きが正の macOS の座標）で、ペットの足元の中央を持つ。
/// 大きさを変えても足元の位置は変わらない。どの画面にあるかは持たず、出すときに今ある画面の中へ収める
public struct PetPosition: Codable, Hashable, Sendable {
  public var x: Double
  public var y: Double

  public init(x: Double, y: Double) {
    self.x = x
    self.y = y
  }

  /// 有限の値だけを持つか。保存値が壊れていたら使わない
  public var isFinite: Bool {
    x.isFinite && y.isFinite
  }
}
