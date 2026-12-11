import SwiftUI
import UtterAI
import UtterText

/// 翻訳パネルの中身（2.8節, TRN-02〜05, #441）。
///
/// 原文の言語・訳す先・トーンごとの訳案を出す。Tab で次の訳案、Enter で置き換え、⌘C でコピー、Esc で閉じる（Esc はパネルが受ける）。
/// 置き換えた後にパネルを閉じない設定では、元に戻すを出す。送れない理由は、設定を開くボタンと一緒に出す。
struct TranslationPanelView: View {
  let model: TranslationPanelModel
  let actions: TranslationPanelActions
  @FocusState private var focused: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      if let content = model.content {
        header(content)
        source(content)
        Divider()
        // 長い文を複数のトーンで訳しても画面に収まるよう、訳案の領域は高さを抑えてスクロールさせる
        ScrollView {
          main(for: content)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: Self.maxBodyHeight)
        footer(content)
      }
    }
    .padding(16)
    .frame(width: 440, alignment: .leading)
    .focusable()
    .focusEffectDisabled()
    .focused($focused)
    .onAppear { focused = true }
    .onKeyPress(.tab) {
      actions.selectNext()
      return .handled
    }
    .onKeyPress(.return) {
      actions.replace()
      return .handled
    }
    .onKeyPress(characters: ["c"], phases: .down) { press in
      guard press.modifiers == .command else { return .ignored }
      actions.copy()
      return .handled
    }
  }

  /// 訳案の領域の高さの上限。パネル全体が小さい画面にも収まる高さにする
  static let maxBodyHeight: CGFloat = 360

  /// 取得した原文（TRN-03）。訳案が届く前から確かめられるよう先に出す。長い原文は数行で切る
  private func source(_ content: TranslationPanelContent) -> some View {
    Text(content.source)
      .lineLimit(4)
      .truncationMode(.tail)
      .font(.callout)
      .foregroundStyle(.secondary)
      .textSelection(.enabled)
      .frame(maxWidth: .infinity, alignment: .leading)
      .accessibilityLabel("原文")
      .accessibilityValue(content.source)
  }

  private func header(_ content: TranslationPanelContent) -> some View {
    HStack(spacing: 8) {
      Text(TranslationMessage.sourceLanguageName(content.sourceLanguage))
        .foregroundStyle(.secondary)
      Image(systemName: "arrow.right")
        .foregroundStyle(.secondary)
        .accessibilityLabel("から")
      Picker(
        "訳す先",
        selection: Binding(get: { content.target }, set: { actions.chooseTarget($0) })
      ) {
        ForEach(Self.targetChoices(including: content.target), id: \.self) {
          Text(TranslationMessage.name(of: $0)).tag($0)
        }
      }
      .labelsHidden()
      .fixedSize()
      Spacer()
      Button {
        actions.close()
      } label: {
        Image(systemName: "xmark")
      }
      .buttonStyle(.borderless)
      .accessibilityLabel("閉じる")
      .help("閉じる（Esc）")
    }
  }

  @ViewBuilder
  private func main(for content: TranslationPanelContent) -> some View {
    switch content.phase {
    case .alreadyInTarget:
      Text("選択したテキストはすでに\(TranslationMessage.name(of: content.target))です。別の言語を選ぶと訳します。")
        .fixedSize(horizontal: false, vertical: true)
    case .problem(let problem):
      VStack(alignment: .leading, spacing: 8) {
        Text(TranslationMessage.text(for: problem))
          .fixedSize(horizontal: false, vertical: true)
        HStack {
          if let destination = problem.settingsDestination {
            Button(TranslationMessage.buttonTitle(for: destination)) {
              actions.openSettings(destination)
            }
          }
          if problem.canRetry {
            Button("もう一度試す") { actions.retry() }
          }
        }
      }
    case .translating, .finished:
      candidates(content)
    }
  }

  private func candidates(_ content: TranslationPanelContent) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      ForEach(content.candidates, id: \.tone) { candidate in
        CandidateRow(
          candidate: candidate,
          isSelected: candidate.tone == content.selectedTone,
          isInProgress: candidate.tone == content.inProgress,
          isReplaced: candidate.tone == content.replacedTone,
          select: { actions.select(candidate.tone) })
      }
      if content.phase == .translating, content.inProgress == nil {
        HStack(spacing: 6) {
          ProgressView().controlSize(.small)
          Text("訳しています…").foregroundStyle(.secondary)
        }
      }
      if let note = content.note {
        Text(note)
          .font(.callout)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
  }

  private func footer(_ content: TranslationPanelContent) -> some View {
    HStack {
      Text("Tab: 次の訳案　Enter: 置き換え　⌘C: コピー")
        .font(.caption)
        .foregroundStyle(.secondary)
      Spacer()
      if content.replacedTone != nil {
        Button("元に戻す") { actions.undo() }
      }
      // 置き換え・コピーは、全体が届いて検証を通った訳案だけ（途中の訳案は表示だけ）
      Button("コピー") { actions.copy() }
        .disabled(content.applicableCandidate == nil)
      // Enter は上の onKeyPress で受ける（既定のボタンにもすると、1回の Enter で2回置き換えるおそれがある）
      Button("置き換え") { actions.replace() }
        .disabled(
          content.applicableCandidate == nil
            || content.applicableCandidate?.tone == content.replacedTone)
    }
  }

  /// 訳す先の選択肢。一覧にない言語を選んでいるときは先頭に足す
  private static func targetChoices(including target: TextLanguage) -> [TextLanguage] {
    let choices = TranslationMessage.languageChoices
    return choices.contains(target) ? choices : [target] + choices
  }
}

/// 訳案の1行。選んでいる行を強調し、届いている途中の行は進行中と分かるようにする
private struct CandidateRow: View {
  let candidate: TranslationCandidate
  let isSelected: Bool
  let isInProgress: Bool
  let isReplaced: Bool
  let select: () -> Void

  var body: some View {
    Button(action: select) {
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 6) {
          Text(TranslationMessage.name(of: candidate.tone))
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
          if isInProgress {
            ProgressView().controlSize(.mini)
          }
          if isReplaced {
            Text("置き換え済み")
              .font(.caption)
              .foregroundStyle(.secondary)
          }
        }
        Text(candidate.text)
          .textSelection(.enabled)
          .frame(maxWidth: .infinity, alignment: .leading)
          .fixedSize(horizontal: false, vertical: true)
      }
      .padding(8)
      .background(
        isSelected ? AnyShapeStyle(.selection.opacity(0.35)) : AnyShapeStyle(.quaternary),
        in: RoundedRectangle(cornerRadius: 6)
      )
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }
}
