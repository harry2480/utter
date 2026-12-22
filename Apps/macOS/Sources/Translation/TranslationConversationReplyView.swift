import SwiftUI
import UtterAI
import UtterText

/// 会話を翻訳（TRN-14）の、会話の訳の下に出す返信の欄。好きな言語で返信を書くと、会話を参考に会話の相手の言語に訳す。
/// 訳はコピーして使う（会話の入力欄は分からないため、置き換えない）
struct TranslationConversationReplyCard: View {
  let content: TranslationPanelContent
  /// 打っている返信。本体ウィンドウへ移しても残すよう、翻訳ウィンドウのモデルに持つ
  @Binding var draft: String
  let keys: TranslationComposeKeys
  let actions: TranslationPanelActions
  /// 打っている間は、Tab・Enter・⌘C・@ を訳案の操作に使わない（ほかの入力欄と同じ）
  let onFocusChange: (Bool) -> Void

  private var target: TextLanguage? { content.conversationReply?.target ?? content.sourceLanguage }
  private var targetName: String {
    target.map { TranslationMessage.name(of: $0) } ?? "相手の言語"
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Label("返信を書く", systemImage: "arrowshape.turn.up.left")
        .font(.body.weight(.bold))
      AskQuestionFieldView(
        text: $draft, placeholder: "返事を好きな言語で書く（\(targetName)に訳します）", isEnabled: true,
        accessibilityLabel: "返信", allowsNewline: true, newlineModifier: keys.newline,
        submitModifier: keys.submit, extraSubmitModifiers: keys.extraSubmit,
        focusesOnAppear: false, fontSize: 15, onSubmit: submit, onFocusChange: onFocusChange
      )
      .frame(height: 80)
      .padding(8)
      .background(UtterTheme.translationRow, in: RoundedRectangle(cornerRadius: 14))
      HStack {
        let characters = draft.trimmingCharacters(in: .whitespacesAndNewlines).count
        if characters > TranslationLimits.maxSourceCharacters {
          Text("返信は\(TranslationLimits.maxSourceCharacters)文字までです（いま\(characters)文字）。")
            .font(.caption)
            .foregroundStyle(UtterTheme.translationSecondaryText)
        } else {
          Text("会話は言い回しの参考として一緒に送ります")
            .font(.caption)
            .foregroundStyle(UtterTheme.translationSecondaryText)
        }
        Spacer()
        Button(action: submit) {
          Label("\(targetName)に訳す", systemImage: "arrow.up")
            .font(.callout.weight(.bold))
            .padding(.horizontal, 14)
            .frame(height: 34)
            .foregroundStyle(
              canSubmit ? UtterTheme.translationOnAccent : UtterTheme.translationSecondaryText
            )
            .background(
              canSubmit ? UtterTheme.translationAccent : UtterTheme.translationCard, in: Capsule()
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!canSubmit)
        .help("返信を\(targetName)に訳す（\(keys.submitKeysLabel)・\(keys.newlineLabel) で改行）")
      }
      if let reply = content.conversationReply {
        replyResult(reply)
      }
    }
    .padding(16)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(UtterTheme.translationCard, in: RoundedRectangle(cornerRadius: 22))
    .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(UtterTheme.translationStroke))
  }

  private var canSubmit: Bool {
    let characters = draft.trimmingCharacters(in: .whitespacesAndNewlines).count
    return characters > 0 && characters <= TranslationLimits.maxSourceCharacters
      && content.canReplyToConversation
  }

  private func submit() {
    guard canSubmit else { return }
    _ = actions.replyToConversation(draft)
  }

  @ViewBuilder
  private func replyResult(_ reply: TranslationConversationReplyState) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Divider()
      HStack {
        Text("返信の訳（\(TranslationMessage.name(of: reply.target))）")
          .font(.callout.weight(.semibold))
          .foregroundStyle(UtterTheme.translationSecondaryText)
        Spacer()
        if reply.isFinished {
          Button {
            actions.copyConversationReply()
          } label: {
            Label("コピー", systemImage: "doc.on.doc")
          }
          .buttonStyle(.borderless)
          .help("返信の訳をコピー")
        }
      }
      if let problem = reply.problem {
        Label(TranslationMessage.text(for: problem), systemImage: "exclamationmark.circle")
          .font(.callout)
          .foregroundStyle(UtterTheme.translationSecondaryText)
      } else if let text = reply.text, !text.isEmpty {
        Text(text)
          .font(.body)
          .lineSpacing(3)
          .textSelection(.enabled)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityLabel("返信の訳")
          .accessibilityValue(text)
      }
      if reply.isRunning {
        HStack(spacing: 8) {
          ProgressView().controlSize(.small)
          Text("返信を訳しています…")
        }
        .font(.callout)
        .foregroundStyle(UtterTheme.translationSecondaryText)
      }
    }
  }
}
