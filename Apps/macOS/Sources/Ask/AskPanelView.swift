import SwiftUI
import UtterAI
import UtterPersistence

/// 聞くパネルの中身（2.9節, ASK-01・03〜08, #446）。
///
/// 上に前面のアプリの名前（表示だけで送らない, CTX-03）と履歴・閉じるボタン、真ん中にやり取り、下に添える文と質問の入力欄を出す。
/// 添えた文があるときは、その下によく使う質問のボタン（ASK-12）と「翻訳する →」（選択テキストのときだけ, ASK-09）を並べる。
/// Enter で送り、⌘Enter で改行、⌘↑ で履歴を開く。Esc はパネルが受け、履歴を閉じる・回答を止める・閉じるを順に選ぶ。
/// 回答は届いた順に出し、届き終わった（止めて届いた分がある）回答はコピー・入力欄へ挿入できる。挿入は開いたときの入力欄が残っているときだけ出す。
/// 色は翻訳パネルと同じ `UtterTheme` の面と文字の色（外観に合わせてライト・ダークを切り替え、文字は 4.5:1 以上）を使う
struct AskPanelView: View {
  let model: AskPanelModel
  let actions: AskPanelActions
  @State private var question = ""

  /// やり取りの領域の高さの上限。パネル全体が小さい画面にも収まる高さにする
  static let maxBodyHeight: CGFloat = 380
  static let width: CGFloat = 520

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      if let content = model.content {
        header(content)
        if let history = content.history {
          HistoryBrowserView(history: history, actions: actions)
        } else {
          if !content.turns.isEmpty {
            turns(content)
          }
          composer(content)
        }
      }
    }
    .padding(16)
    .frame(width: Self.width, alignment: .leading)
    .foregroundStyle(UtterTheme.translationText)
    .background(UtterTheme.translationSurface)
  }

  private func header(_ content: AskPanelContent) -> some View {
    HStack(spacing: 8) {
      Image(systemName: "bubble.left.and.text.bubble.right")
        .accessibilityHidden(true)
      Text("気軽に聞く").font(.headline)
      if let appName = content.appName {
        Text(appName)
          .font(.callout)
          .foregroundStyle(UtterTheme.translationSecondaryText)
          .padding(.horizontal, 6)
          .padding(.vertical, 2)
          .background(UtterTheme.translationRow, in: Capsule())
          .accessibilityLabel("前面のアプリ")
          .accessibilityValue(appName)
          .help("前面のアプリの名前は表示だけで、送りません")
      }
      Spacer()
      if content.historyEnabled, content.history == nil {
        Button {
          actions.openHistory()
        } label: {
          Image(systemName: "clock.arrow.circlepath")
        }
        .buttonStyle(.borderless)
        .disabled(content.isAnswering)
        .accessibilityLabel("履歴を探す")
        .help("履歴を探す（⌘↑）")
      }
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

  private func turns(_ content: AskPanelContent) -> some View {
    ScrollViewReader { proxy in
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          ForEach(Array(content.turns.enumerated()), id: \.offset) { index, turn in
            TurnView(
              turn: turn, index: index, canInsert: content.canInsert,
              isLast: index == content.turns.count - 1, actions: actions
            )
            .id(index)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .frame(maxHeight: Self.maxBodyHeight)
      .fixedSize(horizontal: false, vertical: true)
      .onChange(of: content.turns.last?.answer) {
        proxy.scrollTo(content.turns.count - 1, anchor: .bottom)
      }
    }
  }

  @ViewBuilder
  private func composer(_ content: AskPanelContent) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      attachments(content)
      AskQuestionFieldView(
        text: $question,
        placeholder: content.canAsk || content.isAnswering
          ? "質問を入力（Enter で送る・⌘Enter で改行）" : "この会話ではもう質問できません",
        isEnabled: content.canAsk || content.isAnswering,
        // ⌘Enter は改行のまま、翻訳ウィンドウと同じく ⌃Enter でも送る
        extraSubmitModifiers: [.control],
        onSubmit: submit,
        onHistory: { if content.historyEnabled { actions.openHistory() } }
      )
      .frame(height: 64)
      .background(UtterTheme.translationRow, in: RoundedRectangle(cornerRadius: 6))
      HStack {
        if !content.canAsk, !content.isAnswering {
          Text(AskMessage.text(for: AskRequestIssue.tooManyTurns))
            .font(.callout)
            .foregroundStyle(UtterTheme.translationSecondaryText)
            .fixedSize(horizontal: false, vertical: true)
        }
        Spacer()
        if content.isAnswering {
          Button("止める") { actions.stop() }
            .help("止める（Esc）。届いた分は残します")
        } else {
          Button("送る", action: submit)
            .disabled(!content.canAsk || question.allSatisfy(\.isWhitespace))
            .help("送る（Enter）")
        }
      }
    }
  }

  private func submit() {
    guard model.content?.isAnswering != true else { return }
    if actions.ask(question) { question = "" }
  }

  /// 添えた選択テキストで翻訳を始める（ASK-09, #447）。渡せなければ理由を出す。
  /// パネルを開いたまま設定で翻訳をオンにした・同意したときに押せるよう、ボタンは押せるままにし、押したときに読み直す
  private var translateButton: some View {
    Button("翻訳する →") { actions.translateSelection() }
      .help("聞くパネルを閉じ、添えた選択テキストで翻訳を始めます（選択が変わっていれば始めません）")
  }

  /// よく使う質問のボタン（ASK-12）と「翻訳する →」（ASK-09）を1列に並べる。添えた文があるときだけ出す。
  /// 押すとその質問を添えた文と一緒にすぐ送り、入力欄に打った文はそのまま残す。送れない間（送信中・往復数の上限）は押せない
  @ViewBuilder
  private func quickQuestions(_ content: AskPanelContent) -> some View {
    HStack(spacing: 6) {
      ForEach(AskQuickQuestion.allCases, id: \.self) { quick in
        Button(quick.question) { actions.askQuick(quick) }
          .disabled(!content.canAsk)
          .help("「\(quick.question)」と添えた文を送ります")
      }
      if content.translation != nil {
        translateButton
      }
    }
    .buttonStyle(.bordered)
    .controlSize(.small)
    .accessibilityElement(children: .contain)
    .accessibilityLabel("よく使う質問")
  }

  @ViewBuilder
  private func attachments(_ content: AskPanelContent) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      ForEach(content.attachments, id: \.kind) { attachment in
        AttachmentChip(attachment: attachment) { actions.removeAttachment(attachment.kind) }
      }
      if content.showsQuickQuestions {
        quickQuestions(content)
      }
      if let translation = content.translation, let reason = AskMessage.text(for: translation) {
        Text(reason)
          .font(.callout)
          .foregroundStyle(UtterTheme.translationSecondaryText)
          .fixedSize(horizontal: false, vertical: true)
      }
      HStack(spacing: 8) {
        Button {
          actions.attachSelection()
        } label: {
          Label(
            content.hasSelectionAttachment ? "選択テキストを読み直す" : "選択テキストを添える",
            systemImage: "text.cursor")
        }
        Button {
          actions.attachClipboard()
        } label: {
          Label(
            content.attachments.contains { $0.kind == .clipboard }
              ? "クリップボードを読み直す" : "クリップボードを添える",
            systemImage: "doc.on.clipboard")
        }
      }
      .controlSize(.small)
      .disabled(content.isAnswering || !content.canAsk)
      if let problem = content.attachmentProblem {
        Text(AskMessage.text(for: problem))
          .font(.callout)
          .foregroundStyle(UtterTheme.translationSecondaryText)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
  }
}

/// 添えた文の表示。中身は数行だけ出し、外すボタンを付ける
private struct AttachmentChip: View {
  let attachment: AskAttachment
  let remove: () -> Void

  var body: some View {
    HStack(alignment: .top, spacing: 6) {
      VStack(alignment: .leading, spacing: 2) {
        Text("\(AskMessage.name(of: attachment.kind))を添える（\(attachment.text.count.formatted()) 文字）")
          .font(.caption)
          .foregroundStyle(UtterTheme.translationSecondaryText)
        Text(attachment.text)
          .font(.callout)
          .lineLimit(2)
          .truncationMode(.tail)
      }
      Spacer(minLength: 0)
      Button(action: remove) {
        Image(systemName: "xmark.circle.fill")
      }
      .buttonStyle(.borderless)
      .accessibilityLabel("\(AskMessage.name(of: attachment.kind))を外す")
      .help("外す")
    }
    .padding(8)
    .background(UtterTheme.translationRow, in: RoundedRectangle(cornerRadius: 6))
  }
}

/// 1往復のやり取り
private struct TurnView: View {
  let turn: AskTurn
  let index: Int
  let canInsert: Bool
  let isLast: Bool
  let actions: AskPanelActions

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(alignment: .top, spacing: 6) {
        Image(systemName: "person.fill")
          .foregroundStyle(UtterTheme.translationSecondaryText)
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 2) {
          Text(turn.question)
            .fontWeight(.semibold)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
          if !turn.attachments.isEmpty {
            Text(
              turn.attachments.map { AskMessage.name(of: $0.kind) }.joined(separator: "・")
                + "を添えました"
            )
            .font(.caption)
            .foregroundStyle(UtterTheme.translationSecondaryText)
          }
        }
      }
      .accessibilityElement(children: .combine)
      answer
    }
    .padding(10)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(UtterTheme.translationRow, in: RoundedRectangle(cornerRadius: 8))
  }

  @ViewBuilder
  private var answer: some View {
    if !turn.answer.isEmpty {
      Text(turn.answer)
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityLabel("回答")
        .accessibilityValue(turn.answer)
    }
    switch turn.phase {
    case .answering:
      HStack(spacing: 6) {
        ProgressView().controlSize(.small)
        Text(turn.answer.isEmpty ? "考えています…" : "回答が届いています…")
          .foregroundStyle(UtterTheme.translationSecondaryText)
      }
    case .finished, .stopped:
      if turn.phase == .stopped {
        Text(turn.hasUsableAnswer ? "止めました。届いた分だけ出しています。" : "止めました。")
          .font(.caption)
          .foregroundStyle(UtterTheme.translationSecondaryText)
      }
      if turn.hasUsableAnswer {
        HStack(spacing: 8) {
          Button("コピー") { actions.copy(index) }
          if canInsert {
            Button("入力欄へ挿入") { actions.insert(index) }
              .help("パネルを閉じて、開いたときの入力欄へ入れます")
          }
        }
        .controlSize(.small)
      }
    case .failed(let problem):
      VStack(alignment: .leading, spacing: 6) {
        Text(AskMessage.text(for: problem))
          .font(.callout)
          .fixedSize(horizontal: false, vertical: true)
        HStack {
          if let destination = problem.settingsDestination {
            Button(AskMessage.buttonTitle(for: destination)) { actions.openSettings(destination) }
          }
          if problem.canRetry, isLast {
            Button("もう一度送る") { actions.retry() }
          }
        }
        .controlSize(.small)
      }
    }
  }
}

/// 履歴を探す画面（ASK-08）。質問・回答に含む言葉で探し、開き直す・1件消す
private struct HistoryBrowserView: View {
  let history: AskHistoryBrowser
  let actions: AskPanelActions
  @State private var query = ""

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        TextField("質問・回答に含む言葉で探す", text: $query)
          .textFieldStyle(.roundedBorder)
          .onSubmit { actions.searchHistory(query) }
          .onChange(of: query) { actions.searchHistory(query) }
        Button("戻る") { actions.closeHistory() }
          .help("履歴を閉じる（Esc）")
      }
      if history.results.isEmpty {
        Text(history.query.isEmpty ? "履歴はまだありません。" : "見つかりませんでした。")
          .foregroundStyle(UtterTheme.translationSecondaryText)
      } else {
        ScrollView {
          VStack(alignment: .leading, spacing: 6) {
            ForEach(history.results, id: \.id) { conversation in
              row(conversation)
            }
          }
        }
        .frame(maxHeight: AskPanelView.maxBodyHeight)
        .fixedSize(horizontal: false, vertical: true)
      }
    }
    .onAppear { query = history.query }
  }

  private func row(_ conversation: AskConversation) -> some View {
    HStack(alignment: .top, spacing: 8) {
      Button {
        actions.reopen(conversation.id)
      } label: {
        VStack(alignment: .leading, spacing: 2) {
          Text(conversation.turns.first?.question ?? "")
            .lineLimit(1)
            .truncationMode(.tail)
          Text(
            "\(conversation.updatedAt.formatted(date: .abbreviated, time: .shortened))・\(conversation.turns.count) 往復"
          )
          .font(.caption)
          .foregroundStyle(UtterTheme.translationSecondaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .help("この会話を開き直す")
      Button {
        actions.removeHistory(conversation.id)
      } label: {
        Image(systemName: "trash")
      }
      .buttonStyle(.borderless)
      .accessibilityLabel("この会話を消す")
      .help("この会話を履歴から消す")
    }
    .padding(8)
    .background(UtterTheme.translationRow, in: RoundedRectangle(cornerRadius: 6))
  }
}
