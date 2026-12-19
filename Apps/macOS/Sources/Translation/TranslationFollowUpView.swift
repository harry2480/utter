import SwiftUI
import UtterAI

/// 続きの質問の候補の一覧（TRN-17）。キーフレーズの下（なければ訳案の下）に、点線の先から出す。
///
/// - 見出し「別のトーンで訳す」は、訳案がほかのトーンにもあるときだけ出し、押すと次のトーンの訳案に切り替える（Tab と同じ。送らない）。
///   全トーンを最初の翻訳で求めているため、ここで新たに訳し直さない
/// - 候補（「もう少し詳しく解説して」と、キーフレーズの先頭の語の使い方）を押すと、その文を質問としてすぐ送る
/// - 「追加で質問する」を押すと、下の入力欄を質問を打つ欄にする
/// - 送っている間・往復数の上限のときは押せない（質問1回につき送信1回, TRN-07）
struct TranslationFollowUpSuggestionList: View {
  let content: TranslationPanelContent
  let selectNextTone: () -> Void
  let ask: (TranslationFollowUpSuggestion) -> Void
  let startAsking: () -> Void

  /// いま出している訳案のほかのトーン
  private var otherTones: [TranslationTone] {
    let shown = content.selectedTone ?? content.completedCandidates.first?.tone
    return content.completedCandidates.map(\.tone).filter { $0 != shown }
  }

  var body: some View {
    VStack(spacing: 0) {
      connector
      VStack(alignment: .leading, spacing: 6) {
        if !otherTones.isEmpty {
          header
        }
        ForEach(content.followUpSuggestions, id: \.self) { suggestion in
          suggestionRow(suggestion)
        }
        askRow
      }
      .padding(8)
      .frame(maxWidth: 520)
      .background(UtterTheme.translationCard, in: RoundedRectangle(cornerRadius: 22))
      .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(UtterTheme.translationStroke))
    }
    .frame(maxWidth: .infinity)
    .accessibilityElement(children: .contain)
    .accessibilityLabel("続きの操作")
  }

  /// 点線の縦線と、折り返しの矢印
  private var connector: some View {
    ZStack(alignment: .bottomLeading) {
      Rectangle()
        .fill(.clear)
        .frame(width: 2, height: 36)
        .overlay(
          Path { path in
            path.move(to: CGPoint(x: 1, y: 0))
            path.addLine(to: CGPoint(x: 1, y: 36))
          }
          .stroke(UtterTheme.translationStroke, style: StrokeStyle(lineWidth: 2, dash: [2, 3]))
        )
      Image(systemName: "arrow.turn.down.right")
        .font(.caption)
        .foregroundStyle(UtterTheme.translationSecondaryText)
        .offset(x: 8, y: 2)
    }
    .accessibilityHidden(true)
  }

  private var header: some View {
    Button(action: selectNextTone) {
      VStack(alignment: .leading, spacing: 2) {
        Text("別のトーンで訳す")
          .font(.callout.weight(.semibold))
        Text(TranslationMessage.otherTonesNote(otherTones))
          .font(.caption)
          .foregroundStyle(UtterTheme.translationSecondaryText)
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 10)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(UtterTheme.translationRow, in: RoundedRectangle(cornerRadius: 16))
      .overlay(
        RoundedRectangle(cornerRadius: 16).strokeBorder(
          UtterTheme.translationAccent, lineWidth: 1.5)
      )
      .contentShape(RoundedRectangle(cornerRadius: 16))
    }
    .buttonStyle(.plain)
    .help("ほかのトーンの訳案に切り替える（送信しません）")
  }

  private func suggestionRow(_ suggestion: TranslationFollowUpSuggestion) -> some View {
    Button {
      ask(suggestion)
    } label: {
      HStack {
        Text(suggestion.question)
          .font(.callout)
          .lineLimit(2)
          .multilineTextAlignment(.leading)
        Spacer(minLength: 8)
        Image(systemName: "plus")
          .font(.caption.weight(.semibold))
          .foregroundStyle(UtterTheme.translationSecondaryText)
          .frame(width: 18, height: 18)
          .background(UtterTheme.translationSelectedRow, in: Circle())
          .accessibilityHidden(true)
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 10)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(UtterTheme.translationRow, in: RoundedRectangle(cornerRadius: 14))
      .contentShape(RoundedRectangle(cornerRadius: 14))
    }
    .buttonStyle(.plain)
    .disabled(!content.canAskFollowUp)
    .opacity(content.canAskFollowUp ? 1 : 0.5)
    .accessibilityHint("この文を質問として送ります（費用がかかります）")
    .help("この文を質問として Claude へ送る")
  }

  private var askRow: some View {
    Button(action: startAsking) {
      HStack(spacing: 8) {
        Image(systemName: "pencil")
          .accessibilityHidden(true)
        Text("追加で質問する")
      }
      .font(.callout)
      .foregroundStyle(UtterTheme.translationSecondaryText)
      .padding(.horizontal, 14)
      .padding(.vertical, 10)
      .frame(maxWidth: .infinity, alignment: .leading)
      .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(UtterTheme.translationStroke))
      .contentShape(RoundedRectangle(cornerRadius: 14))
    }
    .buttonStyle(.plain)
    .disabled(!content.canAskFollowUp)
    .opacity(content.canAskFollowUp ? 1 : 0.5)
    .help("下の入力欄で、この翻訳について質問を打つ")
  }
}

/// 続きの質問のやり取り（TRN-17）。質問と、届いた順に埋まる回答を出す。回答はコピーだけ使え、置き換えには使わない
struct TranslationFollowUpConversation: View {
  let turns: [TranslationFollowUpTurn]
  let stop: () -> Void
  let copy: (UUID) -> Void
  let openSettings: (PanelSettingsDestination) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      ForEach(turns) { turn in
        turnView(turn)
          .id(turn.id)
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel("続きの質問")
  }

  private func turnView(_ turn: TranslationFollowUpTurn) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      // 質問（右寄せの吹き出し）
      HStack {
        Spacer(minLength: 80)
        Text(turn.question)
          .font(.callout)
          .textSelection(.enabled)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.horizontal, 14)
          .padding(.vertical, 9)
          .background(UtterTheme.translationSelectedRow, in: RoundedRectangle(cornerRadius: 16))
          .accessibilityLabel("質問")
          .accessibilityValue(turn.question)
      }
      // 回答
      VStack(alignment: .leading, spacing: 8) {
        if !turn.answer.isEmpty {
          Text(turn.answer)
            .font(.callout)
            .lineSpacing(3)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel("回答")
            .accessibilityValue(turn.answer)
        }
        status(turn)
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 12)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(UtterTheme.translationRow, in: RoundedRectangle(cornerRadius: 18))
    }
    .padding(.trailing, 32)
  }

  @ViewBuilder
  private func status(_ turn: TranslationFollowUpTurn) -> some View {
    switch turn.state {
    case .answering:
      HStack(spacing: 8) {
        ProgressView().controlSize(.small)
        Text(turn.answer.isEmpty ? "答えています…" : "続きを受け取っています…")
          .font(.caption)
          .foregroundStyle(UtterTheme.translationSecondaryText)
        Spacer()
        Button(action: stop) {
          Label("止める", systemImage: "stop.fill")
            .font(.caption)
        }
        .buttonStyle(.borderless)
        .help("回答を止める（Esc）。届いた分は残します")
      }
    case .finished:
      copyButton(turn)
    case .stopped:
      HStack(spacing: 8) {
        Text("止めました。届いた分を残しています。")
          .font(.caption)
          .foregroundStyle(UtterTheme.translationSecondaryText)
        Spacer()
        copyButton(turn)
      }
    case .failed(let problem):
      VStack(alignment: .leading, spacing: 6) {
        Text(TranslationMessage.followUpFailure(problem))
          .font(.caption)
          .fixedSize(horizontal: false, vertical: true)
        HStack {
          if let destination = problem.settingsDestination {
            Button(TranslationMessage.buttonTitle(for: destination)) { openSettings(destination) }
              .controlSize(.small)
          }
          Spacer()
          copyButton(turn)
        }
      }
    }
  }

  @ViewBuilder
  private func copyButton(_ turn: TranslationFollowUpTurn) -> some View {
    if turn.canCopy {
      HStack {
        Spacer()
        Button {
          copy(turn.id)
        } label: {
          Label("回答をコピー", systemImage: "doc.on.doc")
            .font(.caption)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(UtterTheme.translationSecondaryText)
        .help("回答をコピー（置き換えには使いません）")
      }
    }
  }
}
