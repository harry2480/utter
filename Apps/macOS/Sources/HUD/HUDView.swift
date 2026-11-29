import SwiftUI
import UtterCore

/// HUD の中身（REC-03, REC-05, AC-16）。文言は `HUDPresentation` のものをそのまま出す。
///
/// 録音中は、動く波形と経過時間だけのカプセル（#310）を出し、その下に通知・認識テキスト・チップ・停止とキャンセルのキーを
/// 小さな枠にまとめて出す。カプセルは幅を固定し、波形の本数も固定する（`HUDWaveform`）ため、波形の更新でパネルの大きさは変わらない。
/// 「動きを減らす」の設定のときは波形を動かさず、同じ場所にレベルメーターを出す。
///
/// 録音中以外は、1行目に状態（クラウドへ送る間は送信先）を出し、その下に通知・処理の4段階・
/// Realtime Preview の認識テキスト・停止とキャンセルのキーを順に出す（#327 で作り直すまで今の見た目）。
/// Realtime Preview（2.2節, AC-03）の認識テキストは、確定済みは通常の色、暫定は淡い色と点線の下線
/// （かな漢字変換の未確定文字と同じ見せ方）で区別する。長くなったら新しい側を残して先頭を省く。
/// 要素のラベルは `accessibilityLabel` だけで、認識テキストを VoiceOver に読ませない（録音中の読み上げがマイクに入るため）。
struct HUDView: View {
  /// 認識テキストの最大行数（仮置き。HUD の幅 320pt〈録音中は下の枠の 300pt〉で、入力先の画面を大きく覆わない程度）
  private static let transcriptLineLimit = 3
  /// レベルメーターの各バーの高さ（仮置き。左から右へ波形のように並べる）
  private static let levelBarHeights: [CGFloat] = [6, 14, 10, 16, 8]
  /// 録音中のカプセルと、その下の枠の幅（仮置き）
  private static let compactWidth: CGFloat = 300
  /// 波形の大きさ（仮置き。バー 40 本 × 2pt と間隔 1.5pt が収まる幅）
  private static let waveformSize = CGSize(width: 140, height: 20)
  private static let waveformBarWidth: CGFloat = 2

  let presentation: HUDPresentation
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    Group {
      if let waveform = presentation.waveform {
        compactRecording(waveform: waveform)
      } else {
        standard
      }
    }
    .foregroundStyle(UtterTheme.hudText)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(presentation.accessibilityLabel)
  }

  /// 録音中のカプセルと、その下の通知・認識テキスト・チップ・キーの案内（#310）
  private func compactRecording(waveform: HUDWaveform) -> some View {
    VStack(spacing: 6) {
      HStack(spacing: 10) {
        Image(systemName: "mic.fill")
          .foregroundStyle(UtterTheme.hudAccent)
          .symbolEffect(.pulse, isActive: !reduceMotion)
          .frame(width: 18)
        Group {
          if reduceMotion {
            levelMeter(bars: presentation.inputLevelBars ?? 0)
          } else {
            waveformBars(waveform)
          }
        }
        .frame(width: Self.waveformSize.width, height: Self.waveformSize.height)
        Spacer(minLength: 0)
        if let time = presentation.recordingTimeText {
          Text(time)
            .font(.callout.monospacedDigit())
            .foregroundStyle(UtterTheme.hudSecondary)
            .lineLimit(1)
            // 最大録音時間が長い（`59:59 / 60:00`）ときも省かず、縮めるのは Spacer の側にする
            .fixedSize()
        }
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 10)
      .frame(width: Self.compactWidth)
      .background(UtterTheme.hudSurface, in: Capsule())
      if hasCompactDetails {
        compactDetails
          .padding(.horizontal, 14)
          .padding(.vertical, 10)
          .frame(width: Self.compactWidth, alignment: .leading)
          .background(
            UtterTheme.hudSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
      }
    }
  }

  private var hasCompactDetails: Bool {
    !presentation.messages.isEmpty || presentation.transcript != nil || !presentation.chips.isEmpty
      || !presentation.keyHints.isEmpty
  }

  /// カプセルの下に出す通知・認識テキスト・チップ・キーの案内
  private var compactDetails: some View {
    VStack(alignment: .leading, spacing: 6) {
      ForEach(Array(presentation.messages.enumerated()), id: \.offset) { _, message in
        Text(message)
          .font(.subheadline)
          .foregroundStyle(UtterTheme.hudBody)
          .fixedSize(horizontal: false, vertical: true)
      }
      if let transcript = presentation.transcript {
        transcriptText(transcript)
          .font(.body)
          .lineLimit(Self.transcriptLineLimit)
          .truncationMode(.head)
          .fixedSize(horizontal: false, vertical: true)
      }
      if !presentation.chips.isEmpty {
        chipRow
      }
      if !presentation.keyHints.isEmpty {
        keyHintRow
      }
    }
  }

  /// 波形。左が古く、新しい音量ほど右。高さは `HUDWaveform` の割合をそのまま使い、中央から上下に伸ばす
  private func waveformBars(_ waveform: HUDWaveform) -> some View {
    HStack(alignment: .center, spacing: 1.5) {
      ForEach(Array(waveform.heights.enumerated()), id: \.offset) { _, height in
        Capsule()
          .fill(UtterTheme.hudAccent)
          .frame(width: Self.waveformBarWidth, height: Self.waveformSize.height * height)
      }
    }
  }

  /// 録音中以外の表示
  private var standard: some View {
    VStack(alignment: .leading, spacing: 8) {
      header
      if !presentation.messages.isEmpty {
        // 録音停止（または失敗の理由）と整形の退避の通知が重なると複数行になる（REC-05, AC-16）
        VStack(alignment: .leading, spacing: 2) {
          ForEach(Array(presentation.messages.enumerated()), id: \.offset) { _, message in
            Text(message)
              .font(.subheadline)
              .foregroundStyle(UtterTheme.hudBody)
              .fixedSize(horizontal: false, vertical: true)
          }
        }
      }
      if let stage = presentation.stage {
        stageProgress(current: stage)
      }
      if let transcript = presentation.transcript {
        transcriptText(transcript)
          .font(.body)
          .lineLimit(Self.transcriptLineLimit)
          .truncationMode(.head)
          .fixedSize(horizontal: false, vertical: true)
      }
      if !presentation.chips.isEmpty {
        chipRow
      }
      if !presentation.keyHints.isEmpty {
        keyHintRow
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 12)
    .frame(width: 320, alignment: .leading)
    .background(UtterTheme.hudSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
  }

  /// 状態の行。アイコン・状態・経過時間・送信先・レベルメーター
  private var header: some View {
    HStack(alignment: .center, spacing: 8) {
      indicator
        .frame(width: 18)
        .accessibilityHidden(true)
      Text(presentation.title)
        .font(.headline)
        .fixedSize(horizontal: false, vertical: true)
      if let time = presentation.recordingTimeText {
        Text(time)
          .font(.caption.monospacedDigit())
          .foregroundStyle(UtterTheme.hudSecondary)
      }
      if let destination = presentation.destination {
        Text(destination)
          .font(.caption)
          .foregroundStyle(UtterTheme.hudWarning)
          .padding(.horizontal, 8)
          .padding(.vertical, 2)
          .background(UtterTheme.hudWarningFill, in: Capsule())
      }
      Spacer(minLength: 0)
      if let bars = presentation.inputLevelBars {
        levelMeter(bars: bars)
      }
    }
  }

  /// 処理の4段階（録音 → 認識 → 整形 → 挿入）。終えた段階・今の段階・これからの段階を色で分ける
  private func stageProgress(current: HUDProcessingStage) -> some View {
    let stages = HUDProcessingStage.allCases
    let currentIndex = stages.firstIndex(of: current) ?? 0
    return HStack(spacing: 6) {
      ForEach(Array(stages.enumerated()), id: \.offset) { index, stage in
        VStack(alignment: .leading, spacing: 4) {
          Capsule()
            .fill(stageColor(index: index, currentIndex: currentIndex))
            .frame(height: 3)
          Text(stage.label)
            .font(.caption2)
            .fontWeight(index == currentIndex ? Font.Weight.bold : .regular)
            .foregroundStyle(index == currentIndex ? UtterTheme.hudText : UtterTheme.hudSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
  }

  private func stageColor(index: Int, currentIndex: Int) -> Color {
    if index < currentIndex { return UtterTheme.hudAccent }
    if index == currentIndex { return UtterTheme.hudText }
    return UtterTheme.hudTrack
  }

  /// 録音中のチップ（整形モード・アプリ別スタイル・音声認識の種別）
  private var chipRow: some View {
    HStack(spacing: 6) {
      ForEach(Array(presentation.chips.enumerated()), id: \.offset) { _, chip in
        Text(chip)
          .font(.caption2)
          .lineLimit(1)
          .padding(.horizontal, 8)
          .padding(.vertical, 2)
          .foregroundStyle(UtterTheme.hudBody)
          .background(UtterTheme.hudRaised, in: Capsule())
      }
    }
  }

  /// 停止とキャンセルのキー
  private var keyHintRow: some View {
    HStack(spacing: 12) {
      ForEach(Array(presentation.keyHints.enumerated()), id: \.offset) { _, hint in
        HStack(spacing: 4) {
          Text(hint.key)
            .font(.caption2.monospaced())
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .overlay {
              RoundedRectangle(cornerRadius: 4, style: .continuous)
                .stroke(UtterTheme.hudStroke, lineWidth: 1)
            }
          Text(hint.action)
            .font(.caption2)
        }
        .foregroundStyle(UtterTheme.hudSecondary)
      }
    }
  }

  /// レベルメーター。点灯する本数だけを強調する
  private func levelMeter(bars: Int) -> some View {
    HStack(alignment: .bottom, spacing: 2) {
      ForEach(Array(Self.levelBarHeights.enumerated()), id: \.offset) { index, height in
        RoundedRectangle(cornerRadius: 1.5)
          .fill(index < bars ? UtterTheme.hudAccent : UtterTheme.hudTrack)
          .frame(width: 3, height: height)
      }
    }
    .frame(height: 16, alignment: .bottom)
  }

  /// 確定済みと暫定を1つの文として続けて描画する。`Text(String)` は文字列をそのまま出す（ローカライズの対象にしない）
  private func transcriptText(_ transcript: HUDTranscript) -> Text {
    let confirmed = Text(transcript.confirmedText)
    let provisional = Text(transcript.provisionalText)
      .foregroundStyle(UtterTheme.hudSecondary)
      .underline(pattern: .dot)
    return Text("\(confirmed)\(provisional)")
  }

  @ViewBuilder
  private var indicator: some View {
    switch presentation.indicator {
    case .recording:
      Image(systemName: "mic.fill")
        .foregroundStyle(UtterTheme.hudAccent)
        .symbolEffect(.pulse)
    case .processing:
      ProgressView()
        .controlSize(.small)
        .tint(UtterTheme.hudText)
    case .failure:
      Image(systemName: "exclamationmark.triangle.fill")
        .foregroundStyle(UtterTheme.hudWarning)
    case .notice:
      Image(systemName: "info.circle.fill")
        .foregroundStyle(UtterTheme.hudAccent)
    case .completed:
      Image(systemName: "checkmark.circle.fill")
        .foregroundStyle(UtterTheme.hudAccent)
    }
  }
}
