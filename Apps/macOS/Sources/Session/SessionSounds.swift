import AppKit

/// 録音のセッションで鳴らす効果音の種類（REC-03）。
///
/// コンパクト HUD の波形が出る・消えるのに合わせて鳴らす。失敗・挿入完了では鳴らさない（HUD で知らせる）。
enum SessionSound: Hashable, Sendable, CaseIterable {
  /// 録音を始めた（待機 → 録音中）。マイクを開く前に鳴らす
  case start
  /// 録音を止めた（録音中 → 認識中）。録音を閉じてから鳴らす
  case stop
  /// 録音中・処理中のセッションをキャンセルした。録音を閉じてから鳴らす
  case cancel

  /// macOS のシステムサウンド（`/System/Library/Sounds`）の名前。アプリに音源を同梱しない
  var systemSoundName: String {
    switch self {
    case .start: "Morse"
    case .stop: "Bottle"
    case .cancel: "Frog"
    }
  }
}

/// 効果音の再生（REC-03）。本番は `SystemSessionSoundPlayer`、テストは Stub を渡す。
@MainActor
protocol SessionSoundPlaying: AnyObject {
  /// `sound` を鳴らす。鳴らせなくても（音源がない・出力装置がない）セッションには影響させない
  func play(_ sound: SessionSound)
}

/// macOS のシステムサウンドを `NSSound` で鳴らす。
///
/// 前の音が鳴っている間に同じ音を鳴らすときは、止めてから頭から鳴らす（連打で音が重ならないように）。
@MainActor
final class SystemSessionSoundPlayer: SessionSoundPlaying {
  /// 音量（0〜1）。入力先の作業を邪魔しないよう控えめにする（仮置き）
  static let volume: Float = 0.5

  private var sounds: [SessionSound: NSSound] = [:]

  func play(_ sound: SessionSound) {
    guard let player = player(for: sound) else { return }
    if player.isPlaying { player.stop() }
    player.play()
  }

  private func player(for sound: SessionSound) -> NSSound? {
    if let player = sounds[sound] { return player }
    guard let player = NSSound(named: NSSound.Name(sound.systemSoundName)) else { return nil }
    player.volume = Self.volume
    sounds[sound] = player
    return player
  }
}
