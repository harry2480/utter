import SwiftUI
import UtterAI
import UtterPersistence
import UtterText
import UtteriOSKit

/// 「翻訳」のタブ（iTRN-01〜10）。打った・貼り付けた文を「翻訳する」で Claude へ1回送り、訳案をコピーして使う。
///
/// 入力画面は大きな入力の箱で、箱の中に「@ 文脈や訳し方を追加」、下の段に調整・「添削する」・「翻訳する」を置く（iTRN-08）。
/// 訳す先は上の言語のボタンで選び直す（原文があれば訳し直す）。訳案はトーンのタブで切り替え、調整（言い直し）・戻して確認・コピーができる。
/// 下の欄から訳案について続けて質問できる。添削の結果は、元の文・添削後・直したところに分けて出す（iTRN-10）。
/// 箱の上に「文体を調整」（iTRN-12）を置く
struct TranslationTab: View {
  @Bindable var model: TranslationScreenModel
  @State private var isShowingAdjust = false
  @State private var isPickingSituation = false
  /// 「@」で候補を開いたときの文脈。何も選ばずに閉じたら、取り除いた「@」を戻す（貼り付けた @ を消さない）
  @State private var situationBeforeAtSign: String??
  @State private var isRestoringAtSign = false
  @State private var atSign: Character = "@"
  @State private var isManagingStyles = false
  @FocusState private var focus: Field?

  private enum Field { case input, question }

  /// 続きの質問の候補（モックのチップ）。押すとその文を質問として送る
  private static let suggestions: [(label: String, question: String)] = [
    ("別のトーンで訳す", "カジュアル・ていねい・直訳寄りの訳を並べてください。"),
    ("もう少し詳しく解説して", "この訳について、もう少し詳しく解説してください。"),
  ]

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          if model.phase == .input {
            writingStyleCard
            inputCard
          } else {
            resultContent
          }
          Text("原文と訳案は、送信に同意した場合だけ Anthropic（Claude API）へ送ります。選んだ文脈・文体の指示も添えます。履歴は残しません。")
            .font(.system(size: 12))
            .foregroundStyle(Color.utterSecondary)
            .padding(.horizontal, 4)
        }
        .padding(16)
      }
      .scrollDismissesKeyboard(.interactively)
      .background(Color.utterBackground)
      .navigationTitle("翻訳")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar { toolbar }
      .safeAreaInset(edge: .bottom) {
        if model.source != nil, model.phase != .input {
          VStack(spacing: 0) {
            if model.isSending {
              stopBar
            }
            if model.resultKind == .translation {
              questionBar
            }
          }
        }
      }
      .sheet(isPresented: $isShowingAdjust) {
        TranslationAdjustSheet(model: model)
          .presentationDetents([.medium, .large])
      }
      .sheet(isPresented: $isPickingSituation, onDismiss: restoreAtSignIfUnchosen) {
        TranslationSituationSheet(model: model)
          .presentationDetents([.medium, .large])
      }
      .sheet(isPresented: $isManagingStyles) {
        TranslationWritingStyleManageSheet(model: model)
      }
      // 本文の最後に「@」を打ったら、文脈の候補を開く（iTRN-09）
      // メールアドレス・貼り付け・消したときに開かないよう、行頭か空白のあとに @ を1文字打ち足したときだけにする
      .onChange(of: model.input) { old, new in
        guard !isRestoringAtSign else {
          isRestoringAtSign = false
          return
        }
        guard new.dropLast() == old, old.last?.isWhitespace ?? true else { return }
        let before = model.situation
        guard let last = new.last, model.consumeTrailingAtSign() else { return }
        situationBeforeAtSign = .some(before)
        atSign = last
        isPickingSituation = true
      }
    }
  }

  private func restoreAtSignIfUnchosen() {
    guard let before = situationBeforeAtSign else { return }
    situationBeforeAtSign = nil
    guard model.situation == before, model.phase == .input else { return }
    isRestoringAtSign = true
    model.input.append(atSign)
  }

  // MARK: - 上のバー

  @ToolbarContentBuilder
  private var toolbar: some ToolbarContent {
    ToolbarItem(placement: .principal) {
      Menu {
        Picker(
          "訳す先",
          selection: Binding(get: { model.target }, set: { model.chooseTarget($0) })
        ) {
          ForEach(TranslationScreenText.languageChoices, id: \.self) { language in
            Text(TranslationScreenText.name(of: language)).tag(language)
          }
        }
      } label: {
        HStack(spacing: 4) {
          Text("→ \(TranslationScreenText.name(of: model.target))")
          Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold))
        }
        .font(.system(size: 15, weight: .semibold))
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.utterCard, in: Capsule())
      }
      .disabled(model.isSending)
      .accessibilityLabel("訳す先の言語、\(TranslationScreenText.name(of: model.target))")
    }
    ToolbarItem(placement: .topBarTrailing) {
      Button {
        model.startNew()
        focus = .input
      } label: {
        Image(systemName: "square.and.pencil")
      }
      .accessibilityLabel("あたらしく翻訳")
    }
  }

  // MARK: - 入力

  /// 入力の箱（iTRN-08）。貼り付けは入力欄の編集メニューで行う
  private var inputCard: some View {
    VStack(alignment: .leading, spacing: 12) {
      ZStack(alignment: .topLeading) {
        if model.input.isEmpty {
          Text("好きな言語で入力…")
            .foregroundStyle(Color.utterSecondary)
            .padding(.top, 8)
            .padding(.leading, 5)
            .accessibilityHidden(true)
        }
        TextEditor(text: $model.input)
          .focused($focus, equals: .input)
          .scrollContentBackground(.hidden)
          .frame(minHeight: 160)
          .accessibilityLabel("翻訳したい文")
      }
      .font(.system(size: 17))
      situationRow
      HStack(spacing: 8) {
        Button {
          isShowingAdjust = true
        } label: {
          Image(systemName: "slider.horizontal.3")
            .frame(width: 44, height: 44)
        }
        .accessibilityLabel("調整")
        Spacer()
        Button("添削する") {
          focus = nil
          model.proofread()
        }
        .buttonStyle(UtterOutlineButtonStyle())
        .frame(maxWidth: 120)
        .disabled(!model.canProofread)
        .accessibilityHint(model.canTranslate && !model.canProofread ? "リンクは添削しません" : "")
        Button("翻訳する") {
          focus = nil
          model.translate()
        }
        .buttonStyle(UtterFilledButtonStyle(height: 44))
        .frame(maxWidth: 130)
        .disabled(!model.canTranslate)
      }
    }
    .utterCard()
  }

  /// 文体を調整（iTRN-12）。オンにすると文体をチップで並べる。「＋」でこの翻訳だけの独自の指示を書ける
  private var writingStyleCard: some View {
    VStack(alignment: .leading, spacing: 10) {
      Toggle(
        "文体を調整",
        isOn: Binding(
          get: { model.writingStyles.isEnabled }, set: { model.setWritingStylesEnabled($0) })
      )
      .font(.system(size: 15, weight: .semibold))
      if model.writingStyles.isEnabled {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 8) {
            ForEach(model.writingStyles.visibleStyles) { style in
              // 独自の指示が空なら選んだ文体を送るため、そのときは選んだ表示のままにする
              let selected =
                model.writingStyles.selectedID == style.id
                && (!model.isCustomInstructionOpen
                  || model.customInstruction.allSatisfy(\.isWhitespace))
              Button(style.name) { model.selectWritingStyle(style.id) }
                .buttonStyle(.bordered)
                .tint(selected ? Color.accentColor : Color.utterText)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            Button {
              model.isCustomInstructionOpen.toggle()
            } label: {
              Image(systemName: "plus")
            }
            .buttonStyle(.bordered)
            .tint(model.isCustomInstructionOpen ? Color.accentColor : Color.utterText)
            .accessibilityLabel("独自の指示を書く")
            .accessibilityValue(model.isCustomInstructionOpen ? "開いています" : "閉じています")
          }
          .buttonBorderShape(.capsule)
          .font(.system(size: 14))
        }
        if model.isCustomInstructionOpen {
          TextField("この翻訳だけの訳し方（例：絵文字を使わない）", text: $model.customInstruction, axis: .vertical)
            .lineLimit(1...4)
            .padding(10)
            .background(Color.utterBackground, in: RoundedRectangle(cornerRadius: 10))
          HStack {
            let count = model.customInstruction.trimmingCharacters(in: .whitespacesAndNewlines)
              .count
            Text("\(count)/\(TranslationWritingStyle.maxInstructionCharacters)文字")
              .font(.system(size: 12))
              .foregroundStyle(
                count > TranslationWritingStyle.maxInstructionCharacters
                  ? Color.red : Color.utterSecondary)
            Spacer()
            Button("また使えるように保存") { model.saveCustomInstruction() }
              .font(.system(size: 13))
              .disabled(
                count == 0 || count > TranslationWritingStyle.maxInstructionCharacters
                  || model.writingStyles.customStyles.count
                    >= TranslationWritingStyle.maxCustomStyles
              )
          }
          if model.isCustomInstructionTooLong {
            Text(
              "独自の指示が\(TranslationWritingStyle.maxInstructionCharacters)文字を超えているため、翻訳できません。短くしてください。"
            )
            .font(.system(size: 12))
            .foregroundStyle(Color.red)
          }
        }
        if let style = model.writingStyles.selectedStyle, style.japaneseOnly,
          !model.isCustomInstructionOpen || model.customInstruction.allSatisfy(\.isWhitespace)
        {
          Text("「\(style.name)」は日本語に訳すときだけ添えます。ほかの言語に訳すときは添えません。")
            .font(.system(size: 12))
            .foregroundStyle(Color.utterSecondary)
        }
        Button("文体を管理") { isManagingStyles = true }
          .font(.system(size: 13))
      }
    }
    .utterCard()
  }

  /// 「@ 文脈や訳し方を追加」（iTRN-09）。選んだ文脈は箱の中に出し、× で外す
  @ViewBuilder
  private var situationRow: some View {
    if let situation = model.situation {
      HStack(spacing: 6) {
        Text("@ \(situation)")
          .font(.system(size: 14))
          .lineLimit(2)
          .accessibilityLabel("文脈：\(situation)")
        Button {
          model.setSituation(nil)
        } label: {
          Image(systemName: "xmark.circle.fill")
        }
        .accessibilityLabel("文脈を外す")
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 6)
      .background(Color.utterBackground, in: Capsule())
    } else {
      Button {
        isPickingSituation = true
      } label: {
        Label("文脈や訳し方を追加", systemImage: "at")
          .font(.system(size: 14))
      }
      .buttonStyle(.plain)
      .foregroundStyle(Color.utterSecondary)
    }
  }

  // MARK: - 結果

  @ViewBuilder
  private var resultContent: some View {
    if let source = model.source {
      VStack(alignment: .leading, spacing: 6) {
        UtterSectionLabel(
          model.resultKind == .proofread
            ? "元の文" : TranslationScreenText.sourceLanguageName(model.sourceLanguage))
        Text(source)
          .font(.system(size: 16))
          .textSelection(.enabled)
      }
      .utterCard()
    }
    if case .problem(let problem) = model.phase {
      problemCard(problem)
    }
    if model.phase == .translating, model.candidates.isEmpty {
      HStack(spacing: 10) {
        ProgressView()
        Text(progressText)
          .foregroundStyle(Color.utterSecondary)
        Spacer()
      }
      .utterCard()
    }
    if !model.candidates.isEmpty {
      candidateCard
      if let note = model.note, !note.isEmpty {
        VStack(alignment: .leading, spacing: 6) {
          HStack {
            UtterSectionLabel(noteLabel)
            Spacer()
            // 長押しの選択は段落ごとになるため、元の文をまとめてコピーするボタンを置く
            if model.phase == .finished {
              Button("解説をコピー", systemImage: "doc.on.doc") { model.copyNote() }
                .labelStyle(.iconOnly)
                .foregroundStyle(Color.utterSecondary)
            }
          }
          TranslationMarkdownText(text: note).selectable(model.phase == .finished)
        }
        .utterCard()
      }
      if !model.keyPhrases.isEmpty {
        keyPhrasesCard
      }
      if model.phase == .finished, model.resultKind == .translation {
        suggestionsCard
      }
      ForEach(model.followUps) { followUp in
        followUpCard(followUp)
      }
    }
  }

  private var progressText: String {
    switch model.resultKind {
    case .proofread: "文を確かめています…"
    case .conversation: "会話を訳しています…"
    case .translation, .image: "訳案を作っています…"
    }
  }

  private var noteLabel: String {
    switch model.resultKind {
    case .proofread: "直したところ"
    case .conversation: "相手が求めていること"
    case .translation, .image: "解説"
    }
  }

  private func problemCard(_ problem: TranslationScreenProblem) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      Label(TranslationScreenText.text(for: problem), systemImage: "exclamationmark.circle")
        .font(.system(size: 15))
      if model.canRetry {
        Button("もう一度送る") { model.retry() }
          .buttonStyle(UtterOutlineButtonStyle())
      }
      if model.canEditInput {
        Button("入力に戻って直す") {
          model.editInput()
          focus = .input
        }
        .buttonStyle(UtterOutlineButtonStyle())
      }
    }
    .utterCard()
  }

  private var candidateCard: some View {
    VStack(alignment: .leading, spacing: 12) {
      if model.resultKind == .proofread {
        UtterSectionLabel("添削後")
      }
      if model.candidates.count > 1 {
        Picker(
          "トーン",
          selection: Binding(
            get: { model.selectedCandidate?.tone ?? .natural }, set: { model.selectedTone = $0 })
        ) {
          ForEach(model.candidates, id: \.tone) { candidate in
            Text(TranslationScreenText.name(of: candidate.tone)).tag(candidate.tone)
          }
        }
        .pickerStyle(.segmented)
      }
      if let candidate = model.selectedCandidate {
        Text(candidate.text)
          .font(.system(size: 19, weight: .semibold))
          // 届き終わるまで（止めた訳案も）OS の選択でコピーさせない。コピーは検証を通った訳案だけ
          .selectable(model.phase == .finished)
        if let reading = model.readings[candidate.tone], !reading.isEmpty {
          Text(reading).font(.system(size: 13)).foregroundStyle(Color.utterSecondary)
        }
      }
      if let tone = model.inProgressTone {
        HStack(spacing: 8) {
          ProgressView().controlSize(.small)
          Text("「\(TranslationScreenText.name(of: tone))」を作っています…")
            .font(.system(size: 13)).foregroundStyle(Color.utterSecondary)
        }
      }
      if model.phase == .finished {
        candidateActions
      }
      adjustmentStatus
      backTranslationStatus
    }
    .utterCard()
  }

  private var candidateActions: some View {
    HStack(spacing: 8) {
      if model.resultKind == .translation {
        translationActions
      }
      Spacer()
      Button {
        model.copySelected()
      } label: {
        Label(
          model.copiedTone == model.selectedCandidate?.tone && model.copiedTone != nil
            ? "コピーしました" : "コピー", systemImage: "doc.on.doc")
      }
    }
    .font(.system(size: 14))
    .buttonStyle(.bordered)
    .buttonBorderShape(.capsule)
  }

  /// 言い直し・戻し訳（訳した結果だけ。添削の結果には出さない, iTRN-10）
  @ViewBuilder
  private var translationActions: some View {
    Menu {
      ForEach(TranslationAdjustment.allCases, id: \.self) { chip in
        Button(TranslationScreenText.name(of: chip)) { model.adjust(chip) }
      }
    } label: {
      Label("調整", systemImage: "slider.horizontal.3")
    }
    .disabled(!model.canFollowUp)
    Button {
      model.backTranslate()
    } label: {
      Label("戻して確認", systemImage: "arrow.uturn.backward")
    }
    .disabled(!model.canFollowUp)
  }

  @ViewBuilder
  private var adjustmentStatus: some View {
    if let adjustment = model.adjustment {
      HStack(spacing: 8) {
        if let problem = adjustment.problem {
          Text(TranslationScreenText.text(for: problem))
            .font(.system(size: 13)).foregroundStyle(Color.utterSecondary)
        } else {
          ProgressView().controlSize(.small)
          Text("「\(TranslationScreenText.name(of: adjustment.adjustment))」で言い直しています…")
            .font(.system(size: 13)).foregroundStyle(Color.utterSecondary)
        }
      }
    }
  }

  @ViewBuilder
  private var backTranslationStatus: some View {
    if let back = model.backTranslation {
      VStack(alignment: .leading, spacing: 4) {
        UtterSectionLabel(
          "戻し訳（\(TranslationScreenText.name(of: back.tone))・\(TranslationScreenText.sourceLanguageName(model.sourceLanguage))）"
        )
        if let problem = back.problem {
          Text(TranslationScreenText.text(for: problem)).font(.system(size: 13))
        } else if back.isRunning, back.text.isEmpty {
          ProgressView().controlSize(.small)
        } else {
          Text(back.text).font(.system(size: 15)).selectable(!back.isRunning)
        }
      }
      .padding(12)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(Color.utterBackground, in: RoundedRectangle(cornerRadius: 12))
    }
  }

  private var keyPhrasesCard: some View {
    VStack(alignment: .leading, spacing: 12) {
      Button {
        withAnimation { model.toggleKeyPhrases() }
      } label: {
        HStack {
          Text("キーフレーズ").font(.system(size: 15, weight: .bold))
          Text("by AI")
            .font(.system(size: 11))
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(Color.utterBackground, in: Capsule())
          Spacer()
          Image(systemName: model.keyPhrasesExpanded ? "chevron.up" : "chevron.down")
        }
        .foregroundStyle(Color.utterText)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityValue(model.keyPhrasesExpanded ? "開いている" : "閉じている")
      if model.keyPhrasesExpanded {
        ForEach(Array(model.keyPhrases.enumerated()), id: \.offset) { _, phrase in
          keyPhraseRow(phrase)
        }
      }
    }
    .utterCard()
  }

  private func keyPhraseRow(_ phrase: TranslationKeyPhrase) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 6) {
        Text(phrase.phrase).font(.system(size: 16, weight: .semibold))
        if phrase.isFrequent {
          UtterWarningPill(text: "頻出")
        }
      }
      if let pronunciation = phrase.pronunciation, !pronunciation.isEmpty {
        Text(pronunciation).font(.system(size: 13)).foregroundStyle(Color.utterSecondary)
      }
      ForEach(Array(phrase.meanings.enumerated()), id: \.offset) { _, meaning in
        Text("\(TranslationScreenText.name(of: meaning.partOfSpeech))　\(meaning.text)")
          .font(.system(size: 14))
      }
      if let example = phrase.example {
        Text(example.sentence).font(.system(size: 14)).italic()
        Text(example.translation).font(.system(size: 13)).foregroundStyle(Color.utterSecondary)
      }
      if !phrase.synonyms.isEmpty {
        Text("類語　\(phrase.synonyms.joined(separator: "、"))")
          .font(.system(size: 13)).foregroundStyle(Color.utterSecondary)
      }
    }
    .textSelection(.enabled)
    .padding(.top, 4)
  }

  private var suggestionsCard: some View {
    VStack(alignment: .leading, spacing: 8) {
      ForEach(Self.suggestions, id: \.label) { suggestion in
        Button {
          model.ask(suggestion.question)
        } label: {
          Label(suggestion.label, systemImage: "sparkles")
            .font(.system(size: 14))
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .disabled(!model.canFollowUp)
      }
    }
    .padding(.horizontal, 4)
  }

  private func followUpCard(_ followUp: TranslationScreenModel.FollowUp) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .firstTextBaseline) {
        Text(followUp.question)
          .font(.system(size: 14, weight: .semibold))
          .foregroundStyle(Color.utterSecondary)
        Spacer()
        if !followUp.isRunning, followUp.problem == nil, !followUp.answer.isEmpty {
          Button("回答をコピー", systemImage: "doc.on.doc") { model.copyAnswer(of: followUp.id) }
            .labelStyle(.iconOnly)
            .foregroundStyle(Color.utterSecondary)
        }
      }
      if let problem = followUp.problem {
        Text(TranslationScreenText.text(for: problem)).font(.system(size: 14))
      } else if followUp.isRunning, followUp.answer.isEmpty {
        ProgressView().controlSize(.small)
      } else {
        TranslationMarkdownText(text: followUp.answer).selectable(!followUp.isRunning)
      }
    }
    .utterCard()
  }

  // MARK: - 下の欄

  /// 送っている間は、何を送っていても同じ場所に「中断」を出す（iTRN-01）
  private var stopBar: some View {
    HStack(spacing: 10) {
      ProgressView().controlSize(.small)
      Text("受け取っています…").font(.system(size: 13)).foregroundStyle(Color.utterSecondary)
      Spacer()
      Button("中断") { model.stop() }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 6)
    .background(.bar)
  }

  private var questionBar: some View {
    HStack(spacing: 8) {
      Button {
        isShowingAdjust = true
      } label: {
        Image(systemName: "slider.horizontal.3")
          .frame(width: 44, height: 44)
      }
      .accessibilityLabel("調整")
      TextField("追加で質問する", text: $model.question, axis: .vertical)
        .lineLimit(1...4)
        .focused($focus, equals: .question)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.utterCard, in: RoundedRectangle(cornerRadius: 20))
      Button {
        model.ask()
      } label: {
        Image(systemName: "arrow.up.circle.fill").font(.system(size: 30))
      }
      .disabled(!model.canAsk)
      .accessibilityLabel("質問を送る")
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
    .background(.bar)
  }
}

/// 「文体を管理」のシート（iTRN-12）。独自のスタイルの追加・編集・削除・複製と、文体の非表示・非表示の解除
struct TranslationWritingStyleManageSheet: View {
  let model: TranslationScreenModel
  @State private var editing: TranslationWritingStyle?
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      List {
        Section {
          ForEach(model.writingStyles.customStyles) { style in
            styleRow(style)
              .swipeActions {
                Button("削除", role: .destructive) { model.deleteWritingStyle(style.id) }
                Button("複製") { model.duplicateWritingStyle(style.id) }
                  .disabled(
                    model.writingStyles.customStyles.count
                      >= TranslationWritingStyle.maxCustomStyles)
                Button("編集") { editing = style }
              }
          }
          Button("独自のスタイルを追加", systemImage: "plus") {
            editing = TranslationWritingStyle(name: "", instruction: "")
          }
          .disabled(
            model.writingStyles.customStyles.count >= TranslationWritingStyle.maxCustomStyles)
        } header: {
          Text("独自のスタイル")
        } footer: {
          Text("\(TranslationWritingStyle.maxCustomStyles)個まで。行を左にスワイプすると編集・複製・削除できます。")
        }
        Section("組み込みの文体") {
          ForEach(TranslationWritingStyle.builtIns) { style in
            styleRow(style)
          }
        }
      }
      .utterListStyle()
      .navigationTitle("文体を管理")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("閉じる") { dismiss() }
        }
      }
      .sheet(item: $editing) { style in
        TranslationWritingStyleEditor(model: model, style: style)
      }
    }
  }

  private func styleRow(_ style: TranslationWritingStyle) -> some View {
    Toggle(
      isOn: Binding(
        get: { !model.writingStyles.isHidden(style.id) },
        set: { model.setWritingStyleHidden(!$0, id: style.id) })
    ) {
      VStack(alignment: .leading, spacing: 2) {
        Text(style.name)
        Text(style.japaneseOnly ? "日本語のときだけ・\(style.instruction)" : style.instruction)
          .font(.system(size: 12)).foregroundStyle(Color.utterSecondary).lineLimit(2)
      }
    }
    .accessibilityHint("オフにするとチップに出しません")
  }
}

/// 独自のスタイルの追加・編集（名前は20文字まで、指示は300文字まで）
struct TranslationWritingStyleEditor: View {
  let model: TranslationScreenModel
  @State var style: TranslationWritingStyle
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      Form {
        Section {
          TextField("名前", text: $style.name)
        } footer: {
          Text("\(TranslationWritingStyle.maxNameCharacters)文字まで")
        }
        Section {
          TextField("訳し方の指示", text: $style.instruction, axis: .vertical)
            .lineLimit(3...8)
          Toggle("訳す先が日本語のときだけ使う", isOn: $style.japaneseOnly)
        } footer: {
          Text("\(TranslationWritingStyle.maxInstructionCharacters)文字まで")
        }
      }
      .utterListStyle()
      .navigationTitle(style.name.isEmpty ? "独自のスタイル" : style.name)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("キャンセル") { dismiss() }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button("保存") {
            if model.saveWritingStyle(style.trimmed()) { dismiss() }
          }
          .disabled(!style.trimmed().isUsable)
        }
      }
    }
  }
}

/// 「@ 文脈や訳し方を追加」のシート（iTRN-09）。候補を選ぶか自由に書くと、次に送る文に添える
struct TranslationSituationSheet: View {
  let model: TranslationScreenModel
  @State private var text = ""
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      Form {
        Section {
          ForEach(TranslationScreenModel.situationPresets, id: \.self) { preset in
            Button(preset) {
              model.setSituation(preset)
              dismiss()
            }
            .foregroundStyle(Color.utterText)
          }
        } footer: {
          Text("本文の入力欄で @ と入力しても開けます。")
        }
        Section {
          TextField("自由に書く（例：相手は取引先の部長）", text: $text, axis: .vertical)
            .lineLimit(1...4)
        } footer: {
          Text("\(TranslationLimits.maxSituationCharacters)文字まで。次に訳す文に添えて送ります。")
        }
      }
      .utterListStyle()
      .navigationTitle("文脈や訳し方を追加")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("閉じる") { dismiss() }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button("追加") {
            model.setSituation(text)
            dismiss()
          }
          .disabled(
            text.allSatisfy(\.isWhitespace)
              || text.trimmingCharacters(in: .whitespacesAndNewlines).count
                > TranslationLimits.maxSituationCharacters
          )
        }
      }
      .onAppear { text = model.situation ?? "" }
    }
  }
}

/// 調整のシート（iTRN-05 / TRN-16）。選んだ値は次の送信から使い、いま出ている訳案は言い直さない
struct TranslationAdjustSheet: View {
  let model: TranslationScreenModel
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      Form {
        Section {
          Picker(
            "AIモデル", selection: Binding(get: { model.modelTier }, set: { model.setModelTier($0) })
          ) {
            ForEach(TranslationModelTier.allCases, id: \.self) { tier in
              Text(TranslationScreenText.name(of: tier)).tag(tier)
            }
          }
          .pickerStyle(.segmented)
        } header: {
          Text("AIモデル")
        } footer: {
          Text("センシティブ用モデル：機密を含む文のための別のモデルは、呼ぶモデルが決まっていないため、まだ選べません。")
        }
        Section("翻訳スタイル") {
          Picker("翻訳スタイル", selection: Binding(get: { model.style }, set: { model.setStyle($0) })) {
            ForEach(TranslationStyleChoice.allCases, id: \.self) { style in
              Text(TranslationScreenText.name(of: style)).tag(style)
            }
          }
          .pickerStyle(.segmented)
        }
        Section {
          Picker("ヨミガナ", selection: Binding(get: { model.reading }, set: { model.setReading($0) }))
          {
            ForEach(TranslationReadingChoice.allCases, id: \.self) { reading in
              Text(TranslationScreenText.name(of: reading)).tag(reading)
            }
          }
          .pickerStyle(.segmented)
        } header: {
          Text("ヨミガナ")
        } footer: {
          Text("選んだ値は、次の翻訳から使います。いま出ている訳案は変わりません。")
        }
      }
      .utterListStyle()
      .navigationTitle("調整")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("閉じる") { dismiss() }
        }
      }
    }
  }
}

extension View {
  /// 届いている途中の文は OS の選択（長押しのコピー）を切る。届き終わったら選べるようにする
  @ViewBuilder
  fileprivate func selectable(_ enabled: Bool) -> some View {
    if enabled {
      textSelection(.enabled)
    } else {
      textSelection(.disabled)
    }
  }
}
