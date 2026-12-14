import SwiftUI
import UtterAI
import UtterText

/// 翻訳パネルの中身（2.8節, TRN-02〜05, #441）。
///
/// 原文の言語・訳す先・トーンごとの訳案を出す。Tab で次の訳案、Enter で置き換え、⌘C でコピー、Esc で閉じる（Esc はパネルが受ける）。
/// 置き換えた後にパネルを閉じない設定では、元に戻すを出す。送れない理由は、設定を開くボタンと一緒に出す。
/// 訳す先の言語の声が端末にあれば、訳案ごとに読み上げのボタンを出す（#443）。
/// 訳案が届き終わったら、チップで言い直す・訳案ごとに戻し訳を出す（#442）。言い直している間も前の訳案から置き換えられる。
/// 「@」を打つか「@ 状況を足す」を押すと、状況（相手・場面など）の入力欄を出す。決めると同じ原文で訳し直す（#442）。
/// 入力欄では日本語入力の確定の Enter で決めず、確定した後の Enter で決める。Esc で入力をやめる（パネルが受けて `TranslationPanelModel` に渡す）。
/// 色は `TranslationPanelPalette`（外観に合わせてライト・ダークを切り替え、文字は 4.5:1 以上）で、後ろが透けない面を敷く。
struct TranslationPanelView: View {
  let model: TranslationPanelModel
  let actions: TranslationPanelActions
  @FocusState private var focused: Bool
  /// 入力中の状況
  @State private var situationDraft = ""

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
        // 中身の高さ（上限まで）だけ場所を取らせる。付けないとスクロールの領域は縦に縮められ、訳案が届く前の大きさで
        // 出したパネルが伸びず、訳案が見えない（#472。聞くパネルの `AskPanelView.turns` と同じ）
        .fixedSize(horizontal: false, vertical: true)
        if content.phase == .finished {
          chips(content)
        }
        situation(content)
        footer(content)
      }
    }
    .padding(16)
    .frame(width: 440, alignment: .leading)
    .foregroundStyle(UtterTheme.translationText)
    .background(UtterTheme.translationSurface)
    .focusable()
    .focusEffectDisabled()
    .focused($focused)
    .onAppear { focused = true }
    // 状況の入力欄で打っている間は、訳案の操作に使わない（Enter は状況を決める、⌘C は入力欄の文をコピーする）
    .onChange(of: model.isEditingSituation) { _, isEditing in
      // Esc（パネルが受ける）で入力をやめたときも、打ちかけの状況を捨てて訳案の操作に戻す
      guard !isEditing else { return }
      situationDraft = ""
      focused = true
    }
    .onKeyPress(.tab) {
      guard !isEditingSituation else { return .ignored }
      actions.selectNext()
      return .handled
    }
    .onKeyPress(.return) {
      guard !isEditingSituation else { return .ignored }
      // 置き換えられない場所で選んだ文は、Enter でコピーする
      if model.content?.canReplace == false { actions.copy() } else { actions.replace() }
      return .handled
    }
    .onKeyPress(characters: ["c"], phases: .down) { press in
      guard press.modifiers == .command, !isEditingSituation else { return .ignored }
      actions.copy()
      return .handled
    }
    .onKeyPress(characters: ["@", "＠"], phases: .down) { press in
      let modifiers = press.modifiers.subtracting(.capsLock)
      guard modifiers.isEmpty || modifiers == .shift, !isEditingSituation else {
        return .ignored
      }
      startEditingSituation(nil)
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
      .foregroundStyle(UtterTheme.translationSecondaryText)
      .textSelection(.enabled)
      .frame(maxWidth: .infinity, alignment: .leading)
      .accessibilityLabel("原文")
      .accessibilityValue(content.source)
  }

  private func header(_ content: TranslationPanelContent) -> some View {
    HStack(spacing: 8) {
      Text(TranslationMessage.sourceLanguageName(content.sourceLanguage))
        .foregroundStyle(UtterTheme.translationSecondaryText)
      Image(systemName: "arrow.right")
        .foregroundStyle(UtterTheme.translationSecondaryText)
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
          // 声のない言語・届いている途中の訳案では読み上げのボタンを出さない
          speech: content.canSpeak && candidate.tone != content.inProgress
            ? CandidateRow.Speech(
              isSpeaking: candidate.tone == content.speakingTone,
              toggle: { actions.speak(candidate.tone) })
            : nil,
          // 戻し訳は届き終わった訳案だけ。出している行では、隠すボタンにする
          backTranslation: content.phase == .finished
            ? CandidateRow.BackTranslation(
              openSettings: actions.openSettings,
              state: content.backTranslation?.tone == candidate.tone
                ? content.backTranslation : nil,
              isEnabled: content.canFollowUp
                || content.backTranslation?.tone == candidate.tone,
              toggle: { actions.backTranslate(candidate.tone) })
            : nil,
          select: { actions.select(candidate.tone) })
      }
      if content.phase == .translating, content.inProgress == nil {
        HStack(spacing: 6) {
          ProgressView().controlSize(.small)
          Text("訳しています…").foregroundStyle(UtterTheme.translationSecondaryText)
        }
      }
      if let note = content.note {
        Text(note)
          .font(.callout)
          .foregroundStyle(UtterTheme.translationSecondaryText)
          .fixedSize(horizontal: false, vertical: true)
      }
      if let adjustment = content.adjustment {
        adjusting(adjustment)
      }
    }
  }

  /// 言い直している訳案（表示だけ）と、言い直せなかった理由。前の訳案は上に残す
  @ViewBuilder
  private func adjusting(_ adjustment: TranslationAdjustmentState) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      if let problem = adjustment.problem {
        Text(TranslationMessage.adjustmentFailure(problem))
          .font(.callout)
          .fixedSize(horizontal: false, vertical: true)
        settingsButton(for: problem)
      } else {
        HStack(spacing: 6) {
          ProgressView().controlSize(.small)
          Text("「\(TranslationMessage.name(of: adjustment.adjustment))」で言い直しています…")
            .foregroundStyle(UtterTheme.translationSecondaryText)
        }
        ForEach(adjustment.candidates, id: \.tone) { candidate in
          Text(candidate.text)
            .font(.callout)
            .foregroundStyle(UtterTheme.translationSecondaryText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
    }
  }

  /// 直せる設定を開くボタン（TRN-08）。言い直し・戻し訳の失敗でも、最初の翻訳の失敗と同じく出す
  @ViewBuilder
  private func settingsButton(for problem: TranslationProblem) -> some View {
    if let destination = problem.settingsDestination {
      Button(TranslationMessage.buttonTitle(for: destination)) {
        actions.openSettings(destination)
      }
      .controlSize(.small)
    }
  }

  /// 言い直しのチップ（TRN-06）。送っている間は押せない（操作1回につき送信1回, TRN-07）
  private func chips(_ content: TranslationPanelContent) -> some View {
    HStack(spacing: 6) {
      ForEach(TranslationAdjustment.allCases, id: \.self) { adjustment in
        Button(TranslationMessage.name(of: adjustment)) { actions.adjust(adjustment) }
          .controlSize(.small)
      }
    }
    .disabled(!content.canFollowUp)
  }

  /// 「@」の状況（TRN-06）。決めた状況はチップのように出し、押すと変えられる。外すと状況なしで訳し直す
  @ViewBuilder
  private func situation(_ content: TranslationPanelContent) -> some View {
    if isEditingSituation {
      situationEditor(content)
    } else if let situation = content.situation {
      HStack(spacing: 4) {
        Button {
          startEditingSituation(situation)
        } label: {
          Text("@ \(situation)")
            .lineLimit(1)
            .truncationMode(.tail)
        }
        .controlSize(.small)
        .help("状況を変える")
        .accessibilityLabel("状況")
        .accessibilityValue(situation)
        .accessibilityHint("押すと状況を変えられます")
        Button {
          actions.clearSituation()
        } label: {
          Image(systemName: "xmark.circle.fill")
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("状況を外して訳し直す")
        .help("状況を外して訳し直す")
      }
    } else {
      Button("@ 状況を足す") { startEditingSituation(nil) }
        .controlSize(.small)
        .help("相手・場面などを足して訳し直す（@）")
    }
  }

  /// 状況の入力欄と候補のメニュー。候補を選ぶとすぐ決める
  private func situationEditor(_ content: TranslationPanelContent) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 6) {
        Text("@")
          .foregroundStyle(UtterTheme.translationSecondaryText)
          .accessibilityHidden(true)
        // 日本語入力の変換の確定の Enter で決めないよう、聞くパネルと同じ入力欄（未確定の文字がある間の Enter は確定に使う）を使う
        AskQuestionFieldView(
          text: $situationDraft, placeholder: "相手・場面（例：取引先へのメール）", isEnabled: true,
          accessibilityLabel: "状況", allowsNewline: false,
          onSubmit: { submitSituation(situationDraft) }
        )
        .frame(height: 28)
        .background(UtterTheme.translationRow, in: RoundedRectangle(cornerRadius: 6))
        Menu {
          if !content.recentSituations.isEmpty {
            Section("最近使った状況") {
              ForEach(content.recentSituations, id: \.self) { candidate in
                Button(candidate) { submitSituation(candidate) }
              }
            }
          }
          Section("候補") {
            ForEach(TranslationMessage.situationPresets, id: \.self) { candidate in
              Button(candidate) { submitSituation(candidate) }
            }
          }
        } label: {
          Image(systemName: "list.bullet")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityLabel("状況の候補")
        .help("状況の候補")
        Button("訳し直す") { submitSituation(situationDraft) }
          .controlSize(.small)
        Button("やめる") { finishEditingSituation() }
          .controlSize(.small)
      }
      // 決めるときと同じく、前後の空白を除いて数える
      let characters = situationDraft.trimmingCharacters(in: .whitespacesAndNewlines).count
      if characters > TranslationLimits.maxSituationCharacters {
        Text(TranslationMessage.situationTooLong(characters: characters))
          .font(.callout)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
  }

  private var isEditingSituation: Bool { model.isEditingSituation }

  private func startEditingSituation(_ current: String?) {
    // パネルを開いたまま設定で消した直近の状況を、候補に残さない
    actions.refreshSituations()
    situationDraft = current ?? ""
    model.isEditingSituation = true
  }

  /// 状況を決めて訳し直す。上限を超えていれば送らず、入力欄を残して理由を出す
  private func submitSituation(_ text: String) {
    if actions.applySituation(text) {
      finishEditingSituation()
    } else {
      situationDraft = text
    }
  }

  /// 入力欄を閉じる。打ちかけの状況は `onChange` で捨てる
  private func finishEditingSituation() {
    model.isEditingSituation = false
  }

  private func footer(_ content: TranslationPanelContent) -> some View {
    HStack {
      Text(
        content.canReplace
          ? "Tab: 次の訳案　Enter: 置き換え　⌘C: コピー"
          : "置き換えられない場所のため、コピーして使ってください　Tab: 次の訳案　Enter・⌘C: コピー"
      )
      .font(.caption)
      .foregroundStyle(UtterTheme.translationSecondaryText)
      Spacer()
      if content.canUndo {
        Button("元に戻す") { actions.undo() }
      }
      // 置き換え・コピーは、全体が届いて検証を通った訳案だけ（途中の訳案は表示だけ）
      Button("コピー") { actions.copy() }
        .disabled(content.applicableCandidate == nil)
      // Enter は上の onKeyPress で受ける（既定のボタンにもすると、1回の Enter で2回置き換えるおそれがある）
      if content.canReplace {
        Button("置き換え") { actions.replace() }
          .disabled(
            content.applicableCandidate == nil
              || content.applicableCandidate?.tone == content.replacedTone)
      }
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
  /// 読み上げのボタン。出さないときは `nil`
  let speech: Speech?
  /// 戻し訳のボタンと表示。出さないときは `nil`
  let backTranslation: BackTranslation?
  let select: () -> Void

  struct Speech {
    let isSpeaking: Bool
    let toggle: () -> Void
  }

  struct BackTranslation {
    let openSettings: (PanelSettingsDestination) -> Void
    /// この行の戻し訳。出していなければ `nil`
    let state: TranslationBackTranslationState?
    let isEnabled: Bool
    let toggle: () -> Void
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(alignment: .top, spacing: 4) {
        row
        // 行のボタンの中に入れると押せないことがあるため、行の横に置く
        VStack(spacing: 2) {
          if let speech {
            Button(action: speech.toggle) {
              Image(systemName: speech.isSpeaking ? "stop.fill" : "speaker.wave.2")
                .frame(width: 20, height: 20)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(speech.isSpeaking ? "読み上げを止める" : "読み上げる")
            .help(speech.isSpeaking ? "読み上げを止める" : "読み上げる")
          }
          if let backTranslation {
            let title = backTranslation.state == nil ? "戻し訳を出す" : "戻し訳を隠す"
            Button(action: backTranslation.toggle) {
              Image(systemName: "arrow.uturn.backward")
                .frame(width: 20, height: 20)
            }
            .buttonStyle(.borderless)
            .disabled(!backTranslation.isEnabled)
            .accessibilityLabel(title)
            .help(title)
          }
        }
        .padding(.top, 6)
      }
      if let backTranslation, let state = backTranslation.state {
        BackTranslationView(state: state, openSettings: backTranslation.openSettings)
      }
    }
  }

  private var row: some View {
    Button(action: select) {
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 6) {
          Text(TranslationMessage.name(of: candidate.tone))
            .font(.caption.weight(.semibold))
            .foregroundStyle(UtterTheme.translationSecondaryText)
          if isInProgress {
            ProgressView().controlSize(.mini)
          }
          if isReplaced {
            Text("置き換え済み")
              .font(.caption)
              .foregroundStyle(UtterTheme.translationSecondaryText)
          }
        }
        Text(candidate.text)
          .textSelection(.enabled)
          .frame(maxWidth: .infinity, alignment: .leading)
          .fixedSize(horizontal: false, vertical: true)
      }
      .padding(8)
      .background(
        isSelected ? UtterTheme.translationSelectedRow : UtterTheme.translationRow,
        in: RoundedRectangle(cornerRadius: 6)
      )
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }
}

/// 戻し訳（訳案を原文の言語へ戻したもの）の表示
private struct BackTranslationView: View {
  let state: TranslationBackTranslationState
  let openSettings: (PanelSettingsDestination) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      content
      // 直せる設定を開くボタン（TRN-08）
      if let destination = state.problem?.settingsDestination {
        Button(TranslationMessage.buttonTitle(for: destination)) { openSettings(destination) }
          .controlSize(.small)
          .padding(.horizontal, 8)
      }
    }
  }

  private var content: some View {
    HStack(alignment: .top, spacing: 6) {
      Image(systemName: "arrow.uturn.backward")
        .accessibilityHidden(true)
      if let problem = state.problem {
        Text(TranslationMessage.backTranslationFailure(problem))
          .fixedSize(horizontal: false, vertical: true)
      } else if let text = state.text {
        Text(text)
          .textSelection(.enabled)
          .frame(maxWidth: .infinity, alignment: .leading)
          .fixedSize(horizontal: false, vertical: true)
      } else {
        ProgressView().controlSize(.mini)
        Text("戻し訳を作っています…")
      }
    }
    .font(.callout)
    .foregroundStyle(UtterTheme.translationSecondaryText)
    .padding(.horizontal, 8)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("戻し訳")
    .accessibilityValue(accessibilityValue)
  }

  private var accessibilityValue: String {
    if let problem = state.problem { return TranslationMessage.backTranslationFailure(problem) }
    return state.text ?? "作っています"
  }
}
