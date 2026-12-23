import SwiftUI
import UtterCore

/// HUD の中身（REC-03, REC-05, AC-16）。文言は `HUDPresentation` のものをそのまま出し、形と記号は `HUDLayout` に従う。
///
/// - 録音中: 動く波形と経過時間だけのカプセル（#310）。波形の本数は固定（`HUDWaveform`）で、波形の更新でパネルの大きさは変わらない。
///   「動きを減らす」の設定のときは波形を動かさず、同じ場所にレベルメーターを出す
/// - 認識中・整形中・挿入中: スピナーと文言のカプセル。クラウドへ送る間だけ、文言の下に送信先を出す（#327）。
///   認識中・整形中は右端に「キャンセル（入れません）」のボタンを出す
///   「動きを減らす」の設定のときはスピナーの代わりに動かない記号を出す
/// - 入力完了: チェックと文言のカプセル（#327）
/// - 失敗・通知だけを残している間、または処理中・入力完了に通知が重なったとき: 理由を出す広がったカード（#327）
///
/// カプセルの下には、設定で「話した言葉を表示する」を選んだときの認識テキスト（録音中は通知も）を小さな枠に出す。
/// カプセル・枠・カードの幅はどれも同じ（`width`。設定の大きさで 240pt か 300pt）で、状態が変わってもパネルの幅は変わらない。
/// Realtime Preview（2.2節, AC-03）の認識テキストは、確定済みは通常の色、暫定は淡い色と点線の下線
/// （かな漢字変換の未確定文字と同じ見せ方）で区別する。長くなったら新しい側を残して先頭を省く。
/// 要素のラベルは `accessibilityLabel` だけで、認識テキストを VoiceOver に読ませない（録音中の読み上げがマイクに入るため）。
/// パネルはクリックを受けない。キャンセルのボタンは絵だけを描き、クリックは `HUDCancelPanel` が受ける。
struct HUDView: View {
  /// 認識テキストの最大行数（仮置き。幅 240〜300pt で、入力先の画面を大きく覆わない程度）
  private static let transcriptLineLimit = 3
  /// レベルメーターの各バーの高さ（仮置き。左から右へ波形のように並べる）
  private static let levelBarHeights: [CGFloat] = [6, 14, 10, 16, 8]
  /// 標準の大きさのカプセル・その下の枠・カードの幅（仮置き）
  private static let standardWidth: CGFloat = 300
  /// 小さめのカプセル・その下の枠・カードの幅（仮置き。既定）
  private static let smallWidth: CGFloat = 240
  /// 波形の大きさ（仮置き。バー 40 本 × 2pt と間隔 1.5pt が収まる幅）
  private static let waveformSize = CGSize(width: 140, height: 20)
  private static let waveformBarWidth: CGFloat = 2
  /// 小さめのときの波形の幅（バー 40 本 × 1.25pt と間隔 0.75pt が収まる幅。経過時間「00:00 / 00:00」を省かずに並べる）
  private static let smallWaveformWidth: CGFloat = 80

  /// キャンセルのボタンの一辺
  private static let cancelButtonSide: CGFloat = 22

  let presentation: HUDPresentation
  /// カプセル・枠・カードの幅
  var size: HUDSize = .small
  /// キャンセルのボタンの枠（パネルの中身の座標）が決まった・変わったときに呼ぶ
  var onCancelFrameChange: (CGRect) -> Void = { _ in }
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let layout = presentation.layout
    Group {
      switch layout.shape {
      case .capsule:
        VStack(spacing: 6) {
          capsule(layout: layout)
          if hasDetails {
            details
              .padding(.horizontal, 14)
              .padding(.vertical, 10)
              .frame(width: width, alignment: .leading)
              .background(
                UtterTheme.hudSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
          }
        }
      case .card:
        card(layout: layout)
      }
    }
    .foregroundStyle(UtterTheme.hudText)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(presentation.accessibilityLabel)
  }

  /// カプセル・その下の枠・カードの幅
  private var width: CGFloat { size == .small ? Self.smallWidth : Self.standardWidth }

  /// 1行のカプセル。録音中はマイク・波形・経過時間、それ以外は記号・文言・送信先
  private func capsule(layout: HUDLayout) -> some View {
    HStack(spacing: 10) {
      symbol(layout.symbol)
        .frame(width: 18)
      if layout.symbol == .microphone, let waveform = presentation.waveform {
        Group {
          if reduceMotion {
            levelMeter(bars: presentation.inputLevelBars ?? 0)
          } else {
            if size == .small {
              waveformBars(waveform, barWidth: 1.25, spacing: 0.75)
            } else {
              waveformBars(waveform)
            }
          }
        }
        .frame(
          width: size == .small ? Self.smallWaveformWidth : Self.waveformSize.width,
          height: Self.waveformSize.height)
        Spacer(minLength: 0)
        if let time = presentation.recordingTimeText {
          Text(time)
            .font(.callout.monospacedDigit())
            .foregroundStyle(UtterTheme.hudSecondary)
            .lineLimit(1)
            // 最大録音時間が長い（`59:59 / 60:00`）ときも省かず、縮めるのは Spacer の側にする
            .fixedSize()
        }
      } else {
        titleBlock(layout)
        Spacer(minLength: 0)
        cancelButton
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 10)
    .frame(width: width)
    .background(UtterTheme.hudSurface, in: Capsule())
  }

  /// 理由を出す広がったカード。1行目に記号・文言・送信先、その下に通知（理由）・認識テキスト
  private func card(layout: HUDLayout) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      // 1行目が折り返しても、記号は最初の行にそろえる
      HStack(alignment: .firstTextBaseline, spacing: 10) {
        symbol(layout.symbol)
          .frame(width: 18)
        titleBlock(layout)
        Spacer(minLength: 0)
        cancelButton
          .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
      }
      // 録音停止（または失敗の理由）と整形の退避の通知が重なると複数行になる（REC-05, AC-16）。
      // 文言は HUDPresentation の決まった文で、通知の数も限られるため、行数で切らずに全文を出す
      ForEach(Array(presentation.messages.enumerated()), id: \.offset) { _, message in
        Text(message)
          .font(.subheadline)
          .foregroundStyle(UtterTheme.hudBody)
          .fixedSize(horizontal: false, vertical: true)
      }
      if let transcript = presentation.transcript {
        transcriptView(transcript)
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 12)
    .frame(width: width, alignment: .leading)
    .background(UtterTheme.hudSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
  }

  private var hasDetails: Bool {
    !presentation.messages.isEmpty || presentation.transcript != nil
  }

  /// カプセルの下に出す通知（録音中だけ）・認識テキスト
  private var details: some View {
    VStack(alignment: .leading, spacing: 6) {
      ForEach(Array(presentation.messages.enumerated()), id: \.offset) { _, message in
        Text(message)
          .font(.subheadline)
          .foregroundStyle(UtterTheme.hudBody)
          .fixedSize(horizontal: false, vertical: true)
      }
      if let transcript = presentation.transcript {
        transcriptView(transcript)
      }
    }
  }

  /// 1行目の文言と、クラウドへ送る間だけその下に出す送信先。
  /// 入力完了の「〇〇 に入れました（反映を確認できません）」の但し書きを省かないよう、折り返して全文を出す
  private func titleBlock(_ layout: HUDLayout) -> some View {
    VStack(alignment: .leading, spacing: 1) {
      Text(presentation.title)
        .font(.headline)
        .fixedSize(horizontal: false, vertical: true)
      if layout.showsDestination, let destination = presentation.destination {
        Text(destination)
          .font(.system(size: 11))
          .lineLimit(1)
          .foregroundStyle(UtterTheme.hudWarning)
      }
    }
  }

  /// 「キャンセル（入れません）」のボタンの絵（認識中・整形中だけ）。クリックは、同じ枠に重ねた `HUDCancelPanel` が受ける
  @ViewBuilder
  private var cancelButton: some View {
    if presentation.canCancel {
      Image(systemName: "xmark")
        .font(.system(size: 9, weight: .bold))
        .foregroundStyle(UtterTheme.hudBody)
        .frame(width: Self.cancelButtonSide, height: Self.cancelButtonSide)
        .background(UtterTheme.hudRaised, in: Circle())
        .onGeometryChange(for: CGRect.self) {
          $0.frame(in: .global)
        } action: {
          onCancelFrameChange($0)
        }
    }
  }

  /// 波形。左が古く、新しい音量ほど右。高さは `HUDWaveform` の割合をそのまま使い、中央から上下に伸ばす
  private func waveformBars(
    _ waveform: HUDWaveform, barWidth: CGFloat = HUDView.waveformBarWidth, spacing: CGFloat = 1.5,
    height: CGFloat = HUDView.waveformSize.height
  ) -> some View {
    HStack(alignment: .center, spacing: spacing) {
      ForEach(Array(waveform.heights.enumerated()), id: \.offset) { _, ratio in
        Capsule()
          .fill(UtterTheme.hudAccent)
          .frame(width: barWidth, height: height * ratio)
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

  private func transcriptView(_ transcript: HUDTranscript) -> some View {
    transcriptText(transcript)
      .font(.body)
      .lineLimit(Self.transcriptLineLimit)
      .truncationMode(.head)
      .fixedSize(horizontal: false, vertical: true)
  }

  /// 確定済みと暫定を1つの文として続けて描画する。`Text(String)` は文字列をそのまま出す（ローカライズの対象にしない）
  private func transcriptText(_ transcript: HUDTranscript) -> Text {
    let confirmed = Text(transcript.confirmedText)
    let provisional = Text(transcript.provisionalText)
      .foregroundStyle(UtterTheme.hudSecondary)
      .underline(pattern: .dot)
    return Text("\(confirmed)\(provisional)")
  }

  /// 1行目の先頭の記号。VoiceOver には読ませない（ラベルは全体の `accessibilityLabel` だけ）
  @ViewBuilder
  private func symbol(_ symbol: HUDLayout.Symbol) -> some View {
    switch symbol {
    case .microphone:
      Image(systemName: "mic.fill")
        .foregroundStyle(UtterTheme.hudAccent)
        .symbolEffect(.pulse, isActive: !reduceMotion)
    case .spinner:
      if reduceMotion {
        // 「動きを減らす」のときは回らない記号にする
        Image(systemName: "ellipsis.circle")
          .foregroundStyle(UtterTheme.hudText)
      } else {
        ProgressView()
          .controlSize(.small)
          .tint(UtterTheme.hudText)
      }
    case .checkmark:
      Image(systemName: "checkmark.circle.fill")
        .foregroundStyle(UtterTheme.hudAccent)
    case .warning:
      Image(systemName: "exclamationmark.triangle.fill")
        .foregroundStyle(UtterTheme.hudWarning)
    case .info:
      Image(systemName: "info.circle.fill")
        .foregroundStyle(UtterTheme.hudAccent)
    }
  }
}
