import AppKit
import SwiftUI
import UtterAI
import UtterPersistence
import UtterText

/// 翻訳ウィンドウの中身（2.8節, TRN-02〜06・12〜14, #441）。
///
/// 左の列に、アプリのマーク・訳す先の言語・「あたらしく翻訳」・履歴の一覧（消せる）・今月の推定費用を置く。
/// 右に、原文のカード（言語のチップとコピー・入力欄で直す）、読み込み中の表示（点が弾む）、訳案のカード
/// （トーンの切り替え・訳文・解説・「調整」「戻して確認」「入力欄に置き換え ↵」）、キーフレーズのカード（開閉できる, TRN-15）を置き、
/// 下に別の文を打って訳す入力欄を置く。
/// - Tab で次の訳案、Enter で置き換え（置き換えられない翻訳ではコピー）、⌘C でコピー、Esc で閉じる（Esc はウィンドウが受ける）
/// - 下の入力欄は、調整パネルの「Enter キーで送信」（既定はオフ）がオフなら Enter・Shift+Enter で改行し、
///   オンなら Enter で送り Shift+Enter で改行する。どちらでも ⌘Enter・⌃Enter で送る（TRN-16）。
///   日本語入力の変換中の Enter は確定に使う。打っている間は Tab・Enter・⌘C を訳案に使わない
/// - 下の入力欄の左の調整アイコンで、調整パネル（AI モデル・翻訳スタイル・ヨミガナ・Enter で送信, TRN-16）を上に開く。
///   もう一度押すか、パネルの外を押すか、Esc で閉じる。選んだ値は次の翻訳から使い、いまの訳案は変えない
/// - 「@」を打つか「調整」の「状況を足す」で、状況（相手・場面など）の入力欄を出す。決めると同じ原文で訳し直す（#442）
/// - 開くときは小さく浮かび上がり、訳案・解説は下からふわっと出す。「動きを減らす」がオンなら動かさない
/// - 色は `TranslationPanelPalette`（外観に合わせてライト・ダークを切り替え、文字は 4.5:1 以上）で、後ろが透けない面を敷く
///
/// - 訳案が届き終わったら、キーフレーズの下（なければ訳案の下）に続きの質問の候補を出し、その下に質問と回答のやり取りを出す（TRN-17）。
///   「追加で質問する」で下の入力欄を質問を打つ欄にする（案内文と送るボタンが変わる。Esc・新しい翻訳で訳す欄に戻る）。
///   回答の途中の Esc は回答を止める（ウィンドウが受ける）
struct TranslationWindowView: View {
  let model: TranslationPanelModel
  let actions: TranslationPanelActions
  /// 透明なタイトルバーの分の余白を上に取るか。本体ウィンドウの中に出すときは取らない（TRN-14）
  var reservesTitleBar = true
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @FocusState private var focused: Bool
  /// 入力中の状況（画面を移しても残るよう、モデルに持つ）
  private var situationDraft: String {
    get { model.situationDraft }
    nonmutating set { model.situationDraft = newValue }
  }
  /// 下の入力欄に打っている文（画面を移しても残るよう、モデルに持つ）
  private var composeDraft: String {
    get { model.composeDraft }
    nonmutating set { model.composeDraft = newValue }
  }
  /// 開く動きを済ませたか
  @State private var appeared = false
  /// 下の入力欄の高さ。調整パネルをそのすぐ上に開くのに使う
  @State private var composeBarHeight: CGFloat = 92
  /// 原文を全部見せているか。訳す文が変わるたびに畳む
  @State private var sourceExpanded = false
  /// 原文のカードで直している文（画面を移しても残るよう、モデルに持つ）
  private var sourceDraft: String {
    get { model.sourceDraft }
    nonmutating set { model.sourceDraft = newValue }
  }
  /// 結果が見えている範囲より下に続いているか。続いているときだけ「↓」を出す
  @State private var hasMoreBelow = false

  /// 設定画面を開く前に、下の入力欄の打ちかけの文を預ける操作。設定画面へ移るとウィンドウを閉じるため
  private var windowActions: TranslationPanelActions {
    var windowActions = actions
    let open = actions.openSettings
    windowActions.openSettings = { [model, composeDraft] destination in
      model.keepDraftForSettings(composeDraft)
      open(destination)
    }
    return windowActions
  }

  var body: some View {
    HStack(spacing: 0) {
      // 本体ウィンドウの中に出すときは、ツールバーに「アプリに戻る」がある
      TranslationSidebar(
        model: model, actions: windowActions, showsReturnToApp: reservesTitleBar
      )
      .frame(width: 280)
      Rectangle()
        .fill(UtterTheme.translationStroke)
        .frame(width: 1)
        .accessibilityHidden(true)
      VStack(spacing: 0) {
        // 透明なタイトルバーの分の余白（翻訳ウィンドウのときだけ）。閉じるボタンは置かない（Esc で閉じる。ほかの窓を押すと後ろへ回る）。
        // 本体ウィンドウの中に出すときはタイトルバーがない
        if reservesTitleBar {
          Color.clear
            .frame(height: 28)
            .accessibilityHidden(true)
        }
        ScrollViewReader { proxy in
          ScrollView {
            VStack(alignment: .leading, spacing: 12) {
              if let content = model.content {
                sourceCard(content)
                result(content)
                // 言い直し（TRN-06）。訳案が届き終わったら、訳案の下に並べる
                if content.showsFollowUpSuggestions {
                  TranslationAdjustChipList(
                    isEnabled: content.canFollowUp, adjust: actions.adjust,
                    startEditingSituation: { startEditingSituation(nil) }
                  )
                  .transition(.opacity.combined(with: .offset(y: 8)))
                }
                // キーフレーズ（TRN-15）。訳案が届き終わり、1つ以上あるときだけ出す
                if content.showsKeyPhrases {
                  TranslationKeyPhraseCard(
                    phrases: content.keyPhrases, isExpanded: content.keyPhrasesExpanded,
                    toggle: actions.toggleKeyPhrases
                  )
                  .transition(.opacity.combined(with: .offset(y: 8)))
                }
                // 続きの質問（TRN-17）。候補はキーフレーズの下（なければ訳案の下）、やり取りはその下に届いた順に出す
                if content.showsFollowUpSuggestions {
                  TranslationFollowUpSuggestionList(
                    content: content, selectNextTone: actions.selectNext,
                    ask: actions.askSuggestion, startAsking: { model.startAskingFollowUp() }
                  )
                  .transition(.opacity.combined(with: .offset(y: 8)))
                }
                if !content.followUps.isEmpty {
                  TranslationFollowUpConversation(
                    turns: content.followUps, stop: actions.stopFollowUp,
                    copy: actions.copyFollowUp,
                    openSettings: windowActions.openSettings)
                }
                situation(content)
                // 訳す先を変えて使えなくなった文体（関西弁など）は、送っていないため出さない
                // 会話の訳には文体を添えない（返信を訳すときだけ添える）ため、会話では出さない
                if !content.isConversation, let style = content.writingStyle,
                  style.applies(to: content.target)
                {
                  appliedWritingStyleChip(style)
                }
                if content.isConversation, content.phase == .finished {
                  TranslationConversationReplyCard(
                    content: content, draft: Bindable(model).conversationReplyDraft,
                    keys: model.composeKeys, actions: actions,
                    onFocusChange: { model.isComposing = $0 })
                }
              } else {
                emptyState
              }
              // 「↓」で送る先（結果のいちばん下）
              Color.clear
                .frame(height: 1)
                .id(Self.bottomAnchor)
                .accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(motion(.easeOut(duration: 0.4)), value: model.content?.phase)
            .animation(motion(.easeOut(duration: 0.4)), value: model.content?.candidates.isEmpty)
            .animation(motion(.easeOut(duration: 0.4)), value: model.content?.showsKeyPhrases)
            .animation(motion(.easeOut(duration: 0.25)), value: model.content?.keyPhrasesExpanded)
            .animation(
              motion(.easeOut(duration: 0.4)), value: model.content?.showsFollowUpSuggestions)
          }
          // 見えている範囲の下に、目で分かるほどの続きがあるか
          .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.contentOffset.y + geometry.containerSize.height
              < geometry.contentSize.height - Self.moreBelowThreshold
          } action: { _, more in
            hasMoreBelow = more
          }
          // 続きがあるときだけ、下の真ん中に「↓」を出す。押すといちばん下まで送る
          .overlay(alignment: .bottom) {
            if hasMoreBelow, model.content != nil {
              Button {
                withAnimation(motion(.easeOut(duration: 0.3))) {
                  proxy.scrollTo(Self.bottomAnchor, anchor: .bottom)
                }
              } label: {
                Image(systemName: "arrow.down")
                  .font(.body.weight(.semibold))
                  .frame(width: 36, height: 36)
                  .background(UtterTheme.translationCard, in: Circle())
                  .overlay(Circle().strokeBorder(UtterTheme.translationStroke))
                  .contentShape(Circle())
              }
              .buttonStyle(.plain)
              .padding(.bottom, 20)
              .help("いちばん下まで送る")
              .accessibilityLabel("いちばん下まで送る")
              .transition(.opacity)
            }
          }
          .animation(motion(.easeOut(duration: 0.2)), value: hasMoreBelow)
          // 訳している途中は、右下に中断の案内を出す。1回押したら、もう一度押すよう促す（TRN-14）
          .overlay(alignment: .bottomTrailing) {
            if model.content?.canCancelTranslation == true {
              cancelHint
                .padding([.trailing, .bottom], 16)
                .transition(.opacity)
            }
          }
          .animation(motion(.easeOut(duration: 0.2)), value: model.content?.canCancelTranslation)
          .animation(motion(.easeOut(duration: 0.15)), value: model.isCancelArmed)
          // 質問を足した・回答が届いたら、いちばん新しいやり取りまで送る
          .onChange(of: model.content?.source) { _, _ in
            sourceExpanded = false
            model.isEditingSource = false
          }
          .onChange(of: model.content?.followUps.last) { _, last in
            guard let last else { return }
            withAnimation(motion(.easeOut(duration: 0.25))) {
              proxy.scrollTo(last.id, anchor: .bottom)
            }
          }
        }
        // 翻訳のない状態では、上の大きな箱で打つ
        if model.content != nil {
          composeBar
            .onGeometryChange(for: CGFloat.self) {
              $0.size.height
            } action: {
              composeBarHeight = $0
            }
        }
      }
      // コピーしたら、下の入力欄の上に「コピーしました」をしばらく出す
      .overlay(alignment: .bottom) {
        if model.showsCopied {
          Label("コピーしました", systemImage: "checkmark")
            .font(.callout.weight(.semibold))
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(UtterTheme.translationCard, in: Capsule())
            .overlay(Capsule().strokeBorder(UtterTheme.translationStroke))
            .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
            .padding(.bottom, (model.content != nil ? composeBarHeight : 0) + 12)
            .transition(.opacity.combined(with: .offset(y: 6)))
            .allowsHitTesting(false)
            .accessibilityAddTraits(.isStaticText)
        }
      }
      .animation(motion(.easeOut(duration: 0.2)), value: model.showsCopied)
      // 出している間に続けてコピーしても、コピーできるたびに VoiceOver で読み上げる
      .onChange(of: model.copiedCount) {
        NSAccessibility.post(
          element: NSApp as Any, notification: .announcementRequested,
          userInfo: [
            .announcement: "コピーしました", .priority: NSAccessibilityPriorityLevel.high.rawValue,
          ])
      }
      // 調整パネル（TRN-16）。開いている間は、パネルの外を押すと閉じる
      .overlay {
        if model.isAdjustPanelOpen {
          Color.black.opacity(0.001)
            .contentShape(Rectangle())
            .onTapGesture { model.isAdjustPanelOpen = false }
            .accessibilityHidden(true)
        }
      }
      .overlay(alignment: model.content == nil ? .topLeading : .bottomLeading) {
        if model.isAdjustPanelOpen {
          TranslationAdjustPanel(
            options: model.adjustOptions, choose: actions.setAdjustOptions,
            openSettings: { windowActions.openSettings(.translation) }
          )
          .padding(.leading, 14)
          // 下の入力欄のすぐ上に開く。翻訳のない状態では、上の大きな箱に重ねて上から開く
          .padding(.bottom, model.content == nil ? 0 : composeBarHeight)
          .padding(.top, model.content == nil ? 48 : 0)
          .transition(
            .opacity.combined(with: .offset(y: 6)).combined(
              with: .scale(scale: 0.98, anchor: .bottomLeading)))
        }
      }
      .animation(motion(.easeOut(duration: 0.2)), value: model.isAdjustPanelOpen)
      .background(UtterTheme.translationSurface)
    }
    .foregroundStyle(UtterTheme.translationText)
    .background(UtterTheme.translationSurface)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    // 開くときは 0.5 秒で小さく浮かび上がる（画面の案）。「動きを減らす」なら最初から出す
    .scaleEffect(appeared || reduceMotion ? 1 : 0.97)
    .opacity(appeared || reduceMotion ? 1 : 0)
    .focusable()
    .focusEffectDisabled()
    .focused($focused)
    .onAppear {
      withAnimation(motion(.timingCurve(0.22, 0.7, 0.2, 1, duration: 0.5))) { appeared = true }
      // 選んだ文の翻訳で開いたら訳案の操作（Tab・Enter）に、空で開いたら下の入力欄にフォーカスを置く
      focused = model.content != nil
      // 設定画面へ移る前に打ちかけていた文を、入力欄に戻す
      if let kept = model.takeKeptDraft() { composeDraft = kept }
    }
    // 打った文が、もう一度試せない理由（選んだモデルの単価がないなど）で断られたら、入力欄に戻して直して送れるようにする
    .onChange(of: model.content?.phase) { _, _ in
      guard let content = model.content,
        let restored = content.draftToRestore(over: composeDraft)
      else { return }
      composeDraft = restored
    }
    // 入力画面で本文の最後に「@」を打ち足したら、文脈や訳し方の候補を開く（TRN-14）
    .onChange(of: composeDraft) { old, new in
      // 画像を読めなかった理由は、利用者が文を打ち始めたら消す
      if case .problem = model.imageReadState { model.imageReadState = .idle }
      guard model.content == nil, new.dropLast() == old,
        new.hasSuffix("@") || new.hasSuffix("＠")
      else { return }
      model.isPickingEmptySituation = true
      model.pickerOpenedByTypedMark = true
    }
    // 状況の入力欄で打っている間は、訳案の操作に使わない（Enter は状況を決める、⌘C は入力欄の文をコピーする）
    .onChange(of: model.isEditingSituation) { _, isEditing in
      // Esc（ウィンドウが受ける）で入力をやめたときも、打ちかけの状況を捨てて訳案の操作に戻す
      guard !isEditing else { return }
      situationDraft = ""
      focused = true
    }
    // 原文を直すのをやめたら（Esc・「やめる」・訳し直し）、訳案の操作に戻す
    .onChange(of: model.isEditingSource) { _, isEditing in
      guard !isEditing else { return }
      model.isComposing = false
      focused = true
    }
    .onKeyPress(.tab) {
      guard acceptsCandidateKeys else { return .ignored }
      actions.selectNext()
      return .handled
    }
    .onKeyPress(.return) {
      guard acceptsCandidateKeys, let content = model.content else { return .ignored }
      // 置き換えられない翻訳（選んだ場所が読み取り専用・打った文・履歴）と「わかりやすく」は、Enter でコピーする
      if content.canReplace, content.resultTab == .translation {
        actions.replace()
      } else {
        actions.copy()
      }
      return .handled
    }
    .onKeyPress(characters: ["c"], phases: .down) { press in
      guard press.modifiers == .command, acceptsCandidateKeys else { return .ignored }
      actions.copy()
      return .handled
    }
    .onKeyPress(characters: ["@", "＠"], phases: .down) { press in
      let modifiers = press.modifiers.subtracting(.capsLock)
      guard modifiers.isEmpty || modifiers == .shift, acceptsCandidateKeys,
        model.content?.isPage != true
      else {
        return .ignored
      }
      startEditingSituation(nil)
      return .handled
    }
  }

  /// 訳案の操作のキー（Tab・Enter・⌘C・@）を受けるか。状況・下の入力欄で打っている間は受けない
  private var acceptsCandidateKeys: Bool {
    model.content != nil && !model.isEditingSituation && !model.isEditingSource
      && !model.isComposing
  }

  /// 訳している途中の中断の案内（Esc ×2）
  private var cancelHint: some View {
    HStack(spacing: 8) {
      Text(model.isCancelArmed ? "もう一度押すと中断" : "中断する")
      Text("Esc")
        .font(.system(.callout, design: .monospaced).weight(.semibold))
        .padding(.horizontal, 6)
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(UtterTheme.translationStroke))
      if !model.isCancelArmed { Text("×2") }
    }
    .font(.callout)
    .foregroundStyle(
      model.isCancelArmed ? UtterTheme.translationText : UtterTheme.translationSecondaryText
    )
    .padding(.horizontal, 14)
    .padding(.vertical, 6)
    .background(UtterTheme.translationCard, in: Capsule())
    .overlay(
      Capsule().strokeBorder(
        model.isCancelArmed ? UtterTheme.translationAccent : UtterTheme.translationStroke)
    )
    .allowsHitTesting(false)
    .accessibilityElement(children: .combine)
    .accessibilityLabel(model.isCancelArmed ? "もう一度 Esc を押すと中断します" : "Esc を2回押すと中断します")
  }

  /// 「↓」で送る先の印
  private static let bottomAnchor = "translation-bottom"
  /// 下に続きがあるとみなす、見えている範囲の外の高さ（少しだけはみ出しているときは出さない）
  private static let moreBelowThreshold: CGFloat = 24

  /// 「動きを減らす」なら動かさない
  private func motion(_ animation: Animation) -> Animation? {
    reduceMotion ? nil : animation
  }

  // MARK: - 空の状態

  /// 翻訳のない状態の入力画面（TRN-14）。上の大きな箱で打って訳す。
  /// 文体・文脈・添削・画像を翻訳・会話を翻訳を使える
  private var emptyState: some View {
    VStack(alignment: .leading, spacing: 16) {
      emptyComposeBox
      HStack(spacing: 16) {
        imageTile
        conversationTile
      }
      HStack(spacing: 8) {
        PulsingDot(animated: !reduceMotion)
        Text("他のアプリでもテキストを選んでショートカットを押すと、すぐ翻訳できます")
      }
      .font(.callout)
      .foregroundStyle(UtterTheme.translationSecondaryText)
      .frame(maxWidth: .infinity)
    }
    .padding(.horizontal, 20)
    .padding(.top, 12)
  }

  /// 大きな入力の箱。上の段に「文体を調整」と訳す先、中に入力欄、下の段に調整・添削・翻訳
  private var emptyComposeBox: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 10) {
        Toggle(
          "文体を調整",
          isOn: Binding(
            get: { model.writingStyles.isEnabled },
            set: { isOn in
              var settings = model.writingStyles
              settings.isEnabled = isOn
              actions.updateWritingStyles(settings)
              if !isOn { model.isCustomInstructionOpen = false }
            })
        )
        .toggleStyle(.switch)
        .controlSize(.small)
        .font(.body.weight(.bold))
        .help("訳し方の文体（丁寧・カジュアル・仕事メールなど）を選んで訳す")
        Spacer()
        TranslationTargetMenu(target: model.emptyTarget, choose: actions.chooseTarget, style: .pill)
      }
      .padding(.horizontal, 8)
      .padding(.top, 2)
      if model.isConversationComposing {
        conversationModeBanner
          .padding(.horizontal, 8)
      }
      if model.writingStyles.isEnabled {
        TranslationWritingStyleBar(model: model, actions: actions, submit: submitCompose)
          .padding(.horizontal, 8)
      }
      VStack(alignment: .leading, spacing: 12) {
        AskQuestionFieldView(
          text: Bindable(model).composeDraft,
          placeholder: model.isConversationComposing
            ? "メールや DM のやり取りを貼り付け…" : "好きな言語で入力…", isEnabled: true,
          accessibilityLabel: model.isConversationComposing ? "訳す会話" : "翻訳する文",
          allowsNewline: true,
          newlineModifier: model.composeKeys.newline, submitModifier: model.composeKeys.submit,
          extraSubmitModifiers: model.composeKeys.extraSubmit,
          extraNewlineModifiers: model.composeKeys.extraNewline,
          focusRequest: model.composeFocusRequest, fontSize: 19,
          onSubmit: submitCompose, onFocusChange: { model.isComposing = $0 },
          onImage: receiveImage
        )
        .frame(maxHeight: .infinity)
        imageReadStatus
        emptySituationRow
        let characters = composeDraft.trimmingCharacters(in: .whitespacesAndNewlines).count
        if characters > TranslationComposeMode.translate.maxCharacters {
          Text("訳す文は\(TranslationComposeMode.translate.maxCharacters)文字までです（いま\(characters)文字）。")
            .font(.callout)
            .foregroundStyle(UtterTheme.translationSecondaryText)
        } else if TranslationPageLink(composeDraft) != nil {
          pageLinkHint
        }
        HStack(spacing: 10) {
          adjustButton(bottomPadding: 0)
          Spacer()
          // 会話の入力では、リンクは会話として訳さないため押せなくする
          let isEmpty =
            composeDraft.allSatisfy(\.isWhitespace)
            || (model.isConversationComposing && TranslationPageLink(composeDraft) != nil)
          // リンクはページを読ませる入口（TRN-19）のため、添削しない
          let cannotProofread = isEmpty || TranslationPageLink(composeDraft) != nil
          if !model.isConversationComposing {
            Button(action: submitProofread) {
              Text("添削する")
                .font(.body.weight(.bold))
                .padding(.horizontal, 18)
                .frame(height: 40)
                .overlay(Capsule().strokeBorder(UtterTheme.translationStroke))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .foregroundStyle(
              cannotProofread ? UtterTheme.translationSecondaryText : UtterTheme.translationText
            )
            .disabled(cannotProofread)
            .help("訳さずに、同じ言語のまま誤字・文法・言い回しを直す")
          }
          Button(action: submitCompose) {
            HStack(spacing: 8) {
              Text(model.isConversationComposing ? "会話を訳す" : "翻訳する")
              Image(systemName: "arrow.up")
            }
            .font(.body.weight(.bold))
            .padding(.horizontal, 16)
            .frame(height: 40)
            .foregroundStyle(
              isEmpty ? UtterTheme.translationSecondaryText : UtterTheme.translationOnAccent
            )
            .background(
              isEmpty ? UtterTheme.translationRow : UtterTheme.translationAccent, in: Capsule()
            )
            .contentShape(Capsule())
          }
          .buttonStyle(.plain)
          .disabled(isEmpty)
          .help(
            "\(model.isConversationComposing ? "会話を訳す" : "翻訳する")（\(model.composeKeys.submitKeysLabel)・\(model.composeKeys.newlineLabel) で改行）"
          )
        }
      }
      .padding(.horizontal, 18)
      .padding(.vertical, 16)
      // 「@」の候補を開いたら、候補の分だけ箱を伸ばす
      .frame(minHeight: 300)
      .background(UtterTheme.translationRow, in: RoundedRectangle(cornerRadius: 20))
      .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(UtterTheme.translationStroke))
    }
    .padding(12)
    .background(UtterTheme.translationCard, in: RoundedRectangle(cornerRadius: 26))
    .overlay(RoundedRectangle(cornerRadius: 26).strokeBorder(UtterTheme.translationStroke))
    .sheet(
      isPresented: Binding(
        get: { model.isManagingWritingStyles },
        set: { model.isManagingWritingStyles = $0 })
    ) {
      TranslationWritingStyleManagerView(
        settings: model.writingStyles, update: actions.updateWritingStyles,
        close: { model.isManagingWritingStyles = false })
    }
  }

  /// 訳すときに添えた文体（TRN-14）。訳し直し・言い直しでも同じ文体を使う
  private func appliedWritingStyleChip(_ style: TranslationAppliedWritingStyle) -> some View {
    Label("文体: \(style.name)", systemImage: "textformat")
      .font(.callout)
      .lineLimit(1)
      .truncationMode(.tail)
      .padding(.horizontal, 12)
      .frame(height: 28)
      .overlay(Capsule().strokeBorder(UtterTheme.translationStroke))
      .foregroundStyle(UtterTheme.translationSecondaryText)
      .help(style.instruction)
      .accessibilityLabel("文体")
      .accessibilityValue(style.name)
  }

  /// 入力画面の「@ 文脈や訳し方を追加」（TRN-14・#442）。押すと候補を開き、選んだ文脈は次に訳す文に添える
  private var emptySituationRow: some View {
    // 候補は「@」の行の下に並べて場所を取る（重ねると、スクロールの範囲の外へはみ出して押せなくなる）
    VStack(alignment: .leading, spacing: 8) {
      emptySituationButtons
      if model.isPickingEmptySituation {
        TranslationEmptySituationPicker(
          selected: model.emptySituation,
          pick: { situation in
            model.emptySituation = situation
            model.isPickingEmptySituation = false
            // 本文の最後に打って候補を開いた「@」は、候補を開くための印なので外す（ボタンで開いたときは本文を変えない）
            if model.pickerOpenedByTypedMark,
              composeDraft.hasSuffix("@") || composeDraft.hasSuffix("＠")
            {
              composeDraft.removeLast()
            }
            model.pickerOpenedByTypedMark = false
          },
          close: { model.isPickingEmptySituation = false }
        )
        .transition(.opacity.combined(with: .offset(y: -6)))
      }
    }
    .animation(motion(.easeOut(duration: 0.18)), value: model.isPickingEmptySituation)
  }

  /// 「@ 文脈や訳し方を追加」の行（選んだ文脈と、外すボタン）
  private var emptySituationButtons: some View {
    HStack(spacing: 8) {
      Button {
        model.isPickingEmptySituation.toggle()
        model.pickerOpenedByTypedMark = false
      } label: {
        HStack(spacing: 8) {
          Text("@")
            .frame(width: 26, height: 26)
            .overlay(
              RoundedRectangle(cornerRadius: 7).strokeBorder(UtterTheme.translationStroke))
          Text(model.emptySituation ?? "文脈や訳し方を追加")
            .lineLimit(1)
            .truncationMode(.tail)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .foregroundStyle(
        model.emptySituation == nil
          ? UtterTheme.translationSecondaryText : UtterTheme.translationText
      )
      .help("文脈や訳し方を添えて訳す（本文の最後に @ と打っても開けます）")
      .accessibilityLabel(
        model.emptySituation.map { "文脈や訳し方: \($0)。押すと選び直せます" } ?? "文脈や訳し方を追加")
      if model.emptySituation != nil {
        Button {
          model.emptySituation = nil
        } label: {
          Image(systemName: "xmark.circle.fill")
            .foregroundStyle(UtterTheme.translationSecondaryText)
        }
        .buttonStyle(.plain)
        .help("文脈や訳し方を外す")
        .accessibilityLabel("文脈や訳し方を外す")
      }
    }
    .font(.callout)
  }

  /// 会話を翻訳（TRN-14）の入口。押すと入力欄を会話の入力にする（もう一度押すとふつうの翻訳に戻す）
  private var conversationTile: some View {
    Button {
      model.isConversationComposing.toggle()
      model.composeFocusRequest += 1
    } label: {
      VStack(alignment: .leading, spacing: 8) {
        Label("会話を翻訳", systemImage: "bubble.left.and.bubble.right")
          .font(.body.weight(.bold))
        Text("メールや DM など、文章の会話を翻訳")
          .font(.callout)
          .foregroundStyle(UtterTheme.translationSecondaryText)
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 14)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(
        model.isConversationComposing ? UtterTheme.translationAccent.opacity(0.15) : Color.clear,
        in: RoundedRectangle(cornerRadius: 18)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 18).strokeBorder(
          model.isConversationComposing
            ? UtterTheme.translationAccent : UtterTheme.translationStroke, lineWidth: 1.5)
      )
      .contentShape(RoundedRectangle(cornerRadius: 18))
    }
    .buttonStyle(.plain)
    .help("やり取りを貼り付けて話し手ごとに訳し、訳を見ながら返信を書いて相手の言語に訳せます")
    .accessibilityLabel("会話を翻訳")
    .accessibilityValue(model.isConversationComposing ? "選んでいます" : "")
  }

  /// 入力欄を会話の入力にしている間の案内。押すとふつうの翻訳に戻す
  private var conversationModeBanner: some View {
    HStack(spacing: 8) {
      Label("会話を翻訳", systemImage: "bubble.left.and.bubble.right")
        .font(.callout.weight(.semibold))
      Text("訳したあとに、返信を書いて相手の言語に訳せます")
        .font(.caption)
        .foregroundStyle(UtterTheme.translationSecondaryText)
      Spacer()
      Button {
        model.isConversationComposing = false
      } label: {
        Image(systemName: "xmark.circle.fill")
          .foregroundStyle(UtterTheme.translationSecondaryText)
      }
      .buttonStyle(.plain)
      .help("ふつうの翻訳に戻す")
      .accessibilityLabel("ふつうの翻訳に戻す")
    }
  }

  /// 画像を翻訳（TRN-14）の入口。押すと画像のファイルを選ぶ。入力欄への貼り付け・ドラッグ & ドロップでも受ける
  private var imageTile: some View {
    Button(action: chooseImageFile) {
      VStack(alignment: .leading, spacing: 8) {
        Label("画像を翻訳", systemImage: "photo")
          .font(.body.weight(.bold))
        Text("貼り付けやドラッグ & ドロップでも")
          .font(.callout)
          .foregroundStyle(UtterTheme.translationSecondaryText)
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 14)
      .frame(maxWidth: .infinity, alignment: .leading)
      .overlay(
        RoundedRectangle(cornerRadius: 18).strokeBorder(
          UtterTheme.translationStroke, lineWidth: 1.5)
      )
      .contentShape(RoundedRectangle(cornerRadius: 18))
    }
    .buttonStyle(.plain)
    .disabled(model.imageReadState == .reading)
    .help("画像の中の文字を Mac の中で読み取って訳します（画像は送らず、読み取った文字だけを送ります）")
    .accessibilityLabel("画像を翻訳")
    .accessibilityHint("画像のファイルを選びます。入力欄への貼り付けやドラッグ & ドロップでも読み取れます")
  }

  /// 画像から文字を読み取っている間と、読み取れなかったときの案内
  @ViewBuilder private var imageReadStatus: some View {
    switch model.imageReadState {
    case .idle:
      EmptyView()
    case .reading:
      HStack(spacing: 8) {
        ProgressView().controlSize(.small)
        Text("画像から文字を読み取っています…")
      }
      .font(.callout)
      .foregroundStyle(UtterTheme.translationSecondaryText)
    case .problem(let problem):
      Label(problem.message, systemImage: "exclamationmark.circle")
        .font(.callout)
        .foregroundStyle(UtterTheme.translationSecondaryText)
    }
  }

  /// 画像のファイルを選ぶ
  private func chooseImageFile() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.image]
    panel.allowsMultipleSelection = false
    panel.canChooseDirectories = false
    // 翻訳ウィンドウは手前に浮かせているため、選ぶ画面をその上に出す
    panel.level = .modalPanel
    panel.message = "文字を読み取る画像を選んでください（画像は Mac の中で読み、送りません）"
    panel.begin { response in
      guard response == .OK, let url = panel.url else { return }
      Task { @MainActor in
        readImage(.file(url))
      }
    }
  }

  /// 入力欄に貼り付け・ドロップした画像を受ける。画像でなければ `false`（文字の貼り付けとして入れる）
  private func receiveImage(_ pasteboard: NSPasteboard) -> Bool {
    guard let input = TranslationImageInput.from(pasteboard) else { return false }
    readImage(input)
    return true
  }

  /// 画像から文字を読み取り、入力欄の後ろに足して、そのまま訳す（画像は送らず、読み取った文字だけを送る）。
  /// 打ちかけの文・会話の入力があるとき・長すぎるとき・訳している途中は、足すだけにして入力欄に残す
  private func readImage(_ input: TranslationImageInput) {
    // 受けたときに番号を取る（読み取りが始まる前に閉じても、後から届いた文字を足さない）
    let number = model.beginImageRead()
    Task { @MainActor in
      guard let text = await model.readImage(input, number: number) else { return }
      let previous = composeDraft
      composeDraft = TranslationImageInput.appending(text, to: previous)
      model.composeFocusRequest += 1
      guard
        TranslationImageInput.translatesRightAway(
          previousDraft: previous, text: text,
          isTranslateMode: model.composeMode == .translate,
          isConversation: model.isConversationComposing,
          isTranslating: model.content?.phase == .translating,
          maxCharacters: TranslationComposeMode.translate.maxCharacters)
      else { return }
      submitCompose()
    }
  }

  // MARK: - 原文

  /// 原文のカード（TRN-03）。言語のチップと訳す先を先に出し、訳案が届く前から確かめられるようにする
  private func sourceCard(_ content: TranslationPanelContent) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        Group {
          if content.isPage {
            Label("リンク", systemImage: "link")
          } else {
            Text(TranslationMessage.sourceLanguageName(content.sourceLanguage))
          }
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .frame(height: 28)
        .overlay(
          Capsule().strokeBorder(
            UtterTheme.translationStroke, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        )
        .accessibilityLabel(content.isPage ? "原文" : "原文の言語")
        .accessibilityValue(
          content.isPage ? "リンク" : TranslationMessage.sourceLanguageName(content.sourceLanguage))
        Image(systemName: "arrow.right")
          .foregroundStyle(UtterTheme.translationSecondaryText)
          .accessibilityLabel("から")
        if content.isProofread {
          // 添削は同じ言語のまま直す。訳す先を選ぶと、同じ原文を訳す
          Label("添削", systemImage: "checkmark.seal")
            .font(.callout)
            .padding(.horizontal, 12)
            .frame(height: 28)
            .overlay(Capsule().strokeBorder(UtterTheme.translationStroke))
            .accessibilityLabel("添削（同じ言語のまま直す）")
        }
        TranslationTargetMenu(
          target: content.target, choose: actions.chooseTarget, style: .chip
        )
        .help(content.isProofread ? "訳す先を選ぶと、この原文を訳します" : "訳す先")
      }
      if model.isEditingSource {
        sourceEditor
      } else {
        // 原文は1行に畳んでおき、右の矢印で開く（訳案を先に見せる）
        HStack(alignment: .top, spacing: 8) {
          Text(content.source)
            .font(.system(size: 15))
            .lineSpacing(3)
            .lineLimit(sourceExpanded ? 8 : 1)
            .truncationMode(.tail)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel("原文")
            .accessibilityValue(content.source)
          Button {
            sourceExpanded.toggle()
          } label: {
            Image(systemName: sourceExpanded ? "chevron.up" : "chevron.up.chevron.down")
              .frame(width: 24, height: 22)
              .contentShape(Rectangle())
          }
          .buttonStyle(.borderless)
          .foregroundStyle(UtterTheme.translationSecondaryText)
          .accessibilityLabel("原文の全体")
          .accessibilityValue(sourceExpanded ? "開いています" : "畳んでいます")
          .help(sourceExpanded ? "原文を畳む" : "原文を全部見る")
        }
        .animation(motion(.easeOut(duration: 0.2)), value: sourceExpanded)
        HStack(spacing: 4) {
          IconButton(systemName: "doc.on.doc", title: "原文をコピー") { actions.copySource() }
          IconButton(
            systemName: "square.and.pencil",
            title: content.isPage
              ? "リンクを直して読み直す" : content.isProofread ? "原文を直して添削し直す" : "原文を直して訳し直す"
          ) {
            sourceDraft = content.source
            model.isEditingSource = true
          }
          Spacer()
          Text(Self.sourceKindNote(content))
            .font(.caption)
            .foregroundStyle(UtterTheme.translationSecondaryText)
        }
      }
    }
    .padding(.horizontal, 18)
    .padding(.vertical, 14)
    .background(UtterTheme.translationCard, in: RoundedRectangle(cornerRadius: 22))
    .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(UtterTheme.translationStroke))
  }

  /// 原文をその場で直す欄。Enter（設定による）で訳し直し、Esc か「やめる」で元に戻す。
  /// 訳し直した文は打った文と同じ扱いで、コピーして使う
  private var sourceEditor: some View {
    VStack(alignment: .leading, spacing: 8) {
      AskQuestionFieldView(
        text: Bindable(model).sourceDraft, placeholder: "原文", isEnabled: true,
        accessibilityLabel: "原文を直す", allowsNewline: true,
        newlineModifier: model.composeKeys.newline, submitModifier: model.composeKeys.submit,
        extraSubmitModifiers: model.composeKeys.extraSubmit,
        extraNewlineModifiers: model.composeKeys.extraNewline,
        fontSize: 15, onSubmit: submitSourceEdit, onFocusChange: { model.isComposing = $0 }
      )
      .frame(height: 120)
      .padding(.horizontal, 8)
      .padding(.vertical, 4)
      .background(UtterTheme.translationRow, in: RoundedRectangle(cornerRadius: 14))
      .overlay(
        RoundedRectangle(cornerRadius: 14).strokeBorder(UtterTheme.translationAccent.opacity(0.6)))
      let characters = sourceDraft.trimmingCharacters(in: .whitespacesAndNewlines).count
      if characters > TranslationComposeMode.translate.maxCharacters {
        Text("訳す文は\(TranslationComposeMode.translate.maxCharacters)文字までです（いま\(characters)文字）。")
          .font(.callout)
          .foregroundStyle(UtterTheme.translationSecondaryText)
      }
      HStack(spacing: 8) {
        let proofreads = model.content?.isProofread == true
        Text(proofreads ? "添削した文はコピーして使います" : "直した文の訳はコピーして使います")
          .font(.caption)
          .foregroundStyle(UtterTheme.translationSecondaryText)
        Spacer()
        OutlineButton(title: "やめる", systemImage: "xmark") { model.isEditingSource = false }
          .help("直すのをやめる（Esc）")
        PrimaryButton(title: proofreads ? "添削し直す ↵" : "訳し直す ↵", action: submitSourceEdit)
          .disabled(!canSubmitSourceEdit)
          .help(
            "\(proofreads ? "添削し直す" : "訳し直す")（\(model.composeKeys.submitKeysLabel)・\(model.composeKeys.newlineLabel) で改行）"
          )
      }
    }
  }

  /// 直した原文を送れるか。空でなく、訳す文の上限（TRN-09）に収まるときだけ
  private var canSubmitSourceEdit: Bool {
    let characters = sourceDraft.trimmingCharacters(in: .whitespacesAndNewlines).count
    return characters > 0 && characters <= TranslationComposeMode.translate.maxCharacters
  }

  /// 直した原文を訳し直す。送れない（送っている途中・上限）ときは、編集欄と前の訳案を残す
  private func submitSourceEdit() {
    guard canSubmitSourceEdit else { return }
    let sent =
      if model.content?.isProofread == true {
        actions.proofreadText(sourceDraft, model.content?.situation)
      } else if let content = model.content, content.isConversation {
        actions.translateConversation(
          sourceDraft,
          TranslationTypedOptions(situation: content.situation, writingStyle: content.writingStyle))
      } else {
        actions.translateEditedSource(sourceDraft)
      }
    guard sent else { return }
    model.isEditingSource = false
    focused = true
  }

  /// 原文の出どころの案内。置き換えられないときは、コピーして使うことを伝える
  static func sourceKindNote(_ content: TranslationPanelContent) -> String {
    if content.isPage { return "Claude がリンクのページを読んで全文訳します。訳はコピーして使います" }
    if content.isProofread { return "添削した文はコピーして使います" }
    if content.isConversation { return "会話の訳はコピーして使います" }
    return switch content.sourceKind {
    case .typed: "打った文の訳はコピーして使います"
    case .history: "履歴の訳はコピーして使います"
    case .selection: content.canReplace ? "" : "置き換えられない場所のため、コピーして使います"
    }
  }

  // MARK: - 訳案

  @ViewBuilder
  private func result(_ content: TranslationPanelContent) -> some View {
    switch content.phase {
    case .alreadyInTarget:
      messageCard {
        Text("この文はすでに\(TranslationMessage.name(of: content.target))です。別の言語を選ぶと訳します。")
          .fixedSize(horizontal: false, vertical: true)
      }
    case .confirmingPage:
      messageCard {
        VStack(alignment: .leading, spacing: 10) {
          Label("リンクのページを読みに行きます", systemImage: "link")
            .font(.headline)
          Text(TranslationMessage.pageReadingConfirmation)
            .fixedSize(horizontal: false, vertical: true)
          Text("確かめるのは初めての1回だけです。設定の「AIと料金」での翻訳の送信の許可に、リンクを送ることも含まれます。")
            .font(.caption)
            .foregroundStyle(UtterTheme.translationSecondaryText)
            .fixedSize(horizontal: false, vertical: true)
          HStack {
            Spacer()
            PrimaryButton(title: "ページを読みに行く") { actions.confirmPageReading() }
              .help("リンクを Claude に渡し、ページを読んで全文訳します")
          }
        }
      }
    case .problem(let problem):
      messageCard {
        VStack(alignment: .leading, spacing: 8) {
          Text(TranslationMessage.text(for: problem))
            .fixedSize(horizontal: false, vertical: true)
          HStack {
            if let destination = problem.settingsDestination {
              Button(TranslationMessage.buttonTitle(for: destination)) {
                windowActions.openSettings(destination)
              }
            }
            if problem.canRetry {
              Button("もう一度試す") { actions.retry() }
            }
          }
        }
      }
    case .translating, .finished:
      if content.candidates.isEmpty {
        loading(content)
          .transition(.opacity)
      } else {
        VStack(alignment: .leading, spacing: 10) {
          HStack(spacing: 10) {
            AppMark(size: 28)
            Text(Self.resultHeading(content))
              .font(.callout)
              .foregroundStyle(UtterTheme.translationSecondaryText)
          }
          .padding(.leading, 4)
          TranslationResultCard(
            content: content, actions: windowActions, reduceMotion: reduceMotion)
        }
        .transition(.opacity.combined(with: .offset(y: 8)))
      }
    }
  }

  /// 訳案の上の見出し
  static func resultHeading(_ content: TranslationPanelContent) -> String {
    if content.isPageReply, content.phase == .finished { return "Claude からの返事（ページの訳ではありません）" }
    if content.isProofread { return content.phase == .finished ? "添削しました" : "添削しています…" }
    if content.isConversation { return content.phase == .finished ? "会話を訳しました" : "会話を訳しています…" }
    return switch (content.isPage, content.phase == .finished) {
    case (true, true): "ページを訳しました"
    case (true, false): "ページを訳しています…"
    case (false, true): "翻訳しました"
    case (false, false): "訳しています…"
    }
  }

  /// 読み込み中（点が順に弾む）
  private func loading(_ content: TranslationPanelContent) -> some View {
    let text =
      content.isPage
      ? "ページを読んでいます…"
      : content.isProofread ? "添削しています…" : content.isConversation ? "会話を訳しています…" : "訳しています…"
    return HStack(spacing: 12) {
      AppMark(size: 30)
      BouncingDots(animated: !reduceMotion)
      Text(text)
        .font(.callout)
        .foregroundStyle(UtterTheme.translationSecondaryText)
    }
    .padding(6)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(text)
  }

  private func messageCard(@ViewBuilder _ body: () -> some View) -> some View {
    body()
      .padding(16)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(UtterTheme.translationRow, in: RoundedRectangle(cornerRadius: 24))
  }

  // MARK: - 状況（@）

  /// 「@」の状況（TRN-06）。決めた状況はチップのように出し、押すと変えられる。外すと状況なしで訳し直す
  @ViewBuilder
  private func situation(_ content: TranslationPanelContent) -> some View {
    if model.isEditingSituation {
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
          text: Bindable(model).situationDraft, placeholder: "相手・場面（例：取引先へのメール）", isEnabled: true,
          accessibilityLabel: "状況", allowsNewline: false,
          // 改行しない欄も、設定によらず ⌘Enter・⌃Enter で決める（Enter でも決める, TRN-16）
          newlineModifier: .shift, extraSubmitModifiers: model.composeKeys.extraSubmit,
          onSubmit: { submitSituation(situationDraft) }
        )
        .frame(height: 28)
        .background(UtterTheme.translationCard, in: RoundedRectangle(cornerRadius: 6))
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
        Button("やめる") { model.isEditingSituation = false }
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

  private func startEditingSituation(_ current: String?) {
    // ウィンドウを開いたまま設定で消した直近の状況を、候補に残さない
    actions.refreshSituations()
    situationDraft = current ?? ""
    model.isEditingSituation = true
  }

  /// 状況を決めて訳し直す。上限を超えていれば送らず、入力欄を残して理由を出す
  private func submitSituation(_ text: String) {
    if actions.applySituation(text) {
      model.isEditingSituation = false
    } else {
      situationDraft = text
    }
  }

  // MARK: - 下の入力欄

  /// 入力欄にリンクだけを打ったときの案内（TRN-19）
  private var pageLinkHint: some View {
    Label(TranslationMessage.pageLinkHint, systemImage: "link")
      .font(.callout)
      .foregroundStyle(UtterTheme.translationSecondaryText)
  }

  /// 別の文を打って訳す入力欄（TRN-13）。送る・改行するキーは「Enter キーで送信」の設定による（TRN-16）。
  /// 「追加で質問する」の後は、いまの翻訳について続きの質問を打つ欄になる（TRN-17）
  private var composeBar: some View {
    VStack(alignment: .leading, spacing: 4) {
      let mode = model.composeMode
      if mode == .question {
        questionModeBanner
      }
      let characters = composeDraft.trimmingCharacters(in: .whitespacesAndNewlines).count
      if characters > mode.maxCharacters {
        Text(
          "\(mode == .question ? "質問" : "訳す文")は\(mode.maxCharacters)文字までです（いま\(characters)文字）。"
        )
        .font(.callout)
        .foregroundStyle(UtterTheme.translationSecondaryText)
      } else if mode == .translate, TranslationPageLink(composeDraft) != nil {
        pageLinkHint
      }
      // 訳したあとの入力欄に入れた画像も、読み取りの途中と読めない理由を出す（TRN-14）
      if mode == .translate { imageReadStatus }
      HStack(alignment: .bottom, spacing: 10) {
        adjustButton()
        AskQuestionFieldView(
          text: Bindable(model).composeDraft, placeholder: mode.placeholder, isEnabled: true,
          accessibilityLabel: mode.placeholder, allowsNewline: true,
          newlineModifier: model.composeKeys.newline, submitModifier: model.composeKeys.submit,
          extraSubmitModifiers: model.composeKeys.extraSubmit,
          extraNewlineModifiers: model.composeKeys.extraNewline,
          focusesOnAppear: false, focusRequest: model.composeFocusRequest,
          onSubmit: submitCompose, onFocusChange: { model.isComposing = $0 },
          // 画像を翻訳（TRN-14）は訳す欄だけで受ける（質問を打つ欄では受けない）
          onImage: mode == .translate ? receiveImage : nil
        )
        .frame(height: 64)
        Button(action: submitCompose) {
          Image(systemName: "arrow.up")
            .font(.body.weight(.semibold))
            .frame(width: 32, height: 32)
            .foregroundStyle(UtterTheme.translationOnAccent)
            .background(UtterTheme.translationAccent, in: Circle())
        }
        .buttonStyle(.plain)
        .disabled(composeDraft.allSatisfy(\.isWhitespace))
        .opacity(composeDraft.allSatisfy(\.isWhitespace) ? 0.4 : 1)
        .accessibilityLabel(mode.submitTitle)
        .help("\(mode.submitTitle)（\(model.composeKeys.submitKeysLabel)）")
      }
      .padding(.leading, 12)
      .padding(.trailing, 8)
      .padding(.vertical, 8)
      .background(UtterTheme.translationCard, in: RoundedRectangle(cornerRadius: 24))
      .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(UtterTheme.translationStroke))
    }
    .padding(14)
  }

  /// 調整パネル（TRN-16）を開く・閉じるアイコン。開いている間は丸く光らせる
  private func adjustButton(bottomPadding: CGFloat = 16) -> some View {
    let isOpen = model.isAdjustPanelOpen
    return Button {
      if !isOpen { actions.refreshAdjustOptions() }
      model.isAdjustPanelOpen.toggle()
    } label: {
      Image(systemName: "slider.horizontal.3")
        .font(.body.weight(.medium))
        .frame(width: 32, height: 32)
        .foregroundStyle(
          isOpen ? UtterTheme.translationAccent : UtterTheme.translationSecondaryText
        )
        .background(isOpen ? UtterTheme.translationSelectedRow : Color.clear, in: Circle())
        .overlay(Circle().strokeBorder(isOpen ? UtterTheme.translationAccent : Color.clear))
        .shadow(color: isOpen ? UtterTheme.translationAccent.opacity(0.5) : .clear, radius: 6)
        .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .padding(.bottom, bottomPadding)
    .accessibilityLabel("調整")
    .accessibilityValue(isOpen ? "開いています" : "閉じています")
    .help("AI モデル・訳し方などを調整")
  }

  /// 質問を打つ欄にしている間の案内。× で別の文を訳す欄に戻す
  private var questionModeBanner: some View {
    HStack(spacing: 6) {
      Image(systemName: "bubble.left.and.text.bubble.right")
        .accessibilityHidden(true)
      Text("この翻訳について質問します（費用がかかります）")
      Spacer()
      Button {
        model.composeMode = .translate
      } label: {
        Image(systemName: "xmark.circle.fill")
      }
      .buttonStyle(.borderless)
      .accessibilityLabel("質問をやめて、別のテキストを翻訳する欄に戻す")
      .help("質問をやめる（Esc）")
    }
    .font(.caption)
    .foregroundStyle(UtterTheme.translationSecondaryText)
    .padding(.horizontal, 12)
  }

  /// 入力画面の文を訳さずに添削する（TRN-14）。「@」の文脈を選んでいれば添える
  private func submitProofread() {
    guard actions.proofreadText(composeDraft, model.emptySituation) else { return }
    composeDraft = ""
    // 読み取りの途中に送ったら、後から読み取れた文字を次の入力欄に足さない
    model.cancelImageRead()
    focused = true
  }

  private func submitCompose() {
    switch model.composeMode {
    case .translate:
      // 入力画面で「@」の文脈を選んでいれば添える（訳したあとの入力欄では、訳案の「@」を使う）
      // 入力画面では「文体を調整」で選んだ文体も添える
      // 独自の指示が上限を超えていれば、選んだ文体に黙って替えずに送らない（直せるよう打った文を残す）
      if model.content == nil, model.isCustomInstructionTooLong { return }
      let sent =
        if model.content == nil, model.isConversationComposing {
          actions.translateConversation(
            composeDraft,
            TranslationTypedOptions(
              situation: model.emptySituation, writingStyle: model.appliedWritingStyle))
        } else if let failed = model.content, failed.resendsTypedAsConversation {
          // 断られて入力欄に戻した会話は、直して送り直しても会話として訳す
          actions.translateConversation(
            composeDraft,
            TranslationTypedOptions(situation: failed.situation, writingStyle: failed.writingStyle))
        } else if model.content == nil {
          actions.translateTypedText(
            composeDraft,
            TranslationTypedOptions(
              situation: model.emptySituation, writingStyle: model.appliedWritingStyle))
        } else {
          // 訳したあとの入力欄から送るときも、保存した文体を添える（この翻訳だけの独自の指示は持ち越さない）
          actions.translateTypedText(
            composeDraft,
            TranslationTypedOptions(
              situation: nil,
              writingStyle: model.writingStyles.isEnabled
                ? model.writingStyles.selectedStyle.map(TranslationAppliedWritingStyle.init) : nil))
        }
      guard sent else { return }
      composeDraft = ""
      // 読み取りの途中に送ったら、後から読み取れた文字を次の入力欄に足さない
      model.cancelImageRead()
      // 訳案の操作（Tab・Enter でコピー）に移る
      focused = true
    case .question:
      // 送れない（送っている途中・上限）ときは、打った質問を残す。続けて質問できるよう、質問を打つ欄のままにする
      guard actions.askFollowUp(composeDraft) else { return }
      composeDraft = ""
    }
  }

}

// MARK: - 左の列

/// 左の列（TRN-12・14）。訳す先・あたらしく翻訳・履歴の一覧・今月の推定費用
private struct TranslationSidebar: View {
  let model: TranslationPanelModel
  let actions: TranslationPanelActions
  /// 上に「アプリに戻る」を出すか（翻訳ウィンドウのときだけ）
  let showsReturnToApp: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      if showsReturnToApp {
        Button(action: actions.returnToApp) {
          Label("アプリに戻る", systemImage: "chevron.left")
            .font(.callout)
            .frame(height: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(UtterTheme.translationSecondaryText)
        .help("翻訳を閉じて、ホームに戻る")
      }
      HStack(spacing: 8) {
        AppMark(size: 30)
        Spacer()
        TranslationTargetMenu(
          target: model.content?.target ?? model.emptyTarget, choose: actions.chooseTarget,
          style: .pill)
      }
      Button(action: actions.startNew) {
        Label("あたらしく翻訳", systemImage: "square.and.pencil")
          .font(.body.weight(.semibold))
          .frame(maxWidth: .infinity)
          .frame(height: 40)
          .contentShape(Capsule())
      }
      .buttonStyle(.plain)
      .overlay(Capsule().strokeBorder(UtterTheme.translationStroke))
      .help("翻訳のない状態にして、入力画面で打てるようにする")
      history
      Spacer(minLength: 0)
      if let usage = model.usageText {
        Rectangle()
          .fill(UtterTheme.translationStroke)
          .frame(height: 1)
          .accessibilityHidden(true)
        HStack {
          Spacer()
          Text("今月の推定費用　\(usage)")
            .font(.caption)
            .foregroundStyle(UtterTheme.translationSecondaryText)
            .padding(.horizontal, 14)
            .frame(height: 32)
            .background(UtterTheme.translationCard, in: Capsule())
            .overlay(Capsule().strokeBorder(UtterTheme.translationStroke))
            .help("クラウドへの送信すべて（文章を整える・翻訳など）の今月の推定費用です")
        }
      }
    }
    .padding(16)
    .frame(maxHeight: .infinity, alignment: .top)
    .background(UtterTheme.translationSidebar)
  }

  @ViewBuilder
  private var history: some View {
    if model.history.isEnabled {
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 3) {
          ForEach(model.history.items) { item in
            historyRow(item, isSelected: item.id == model.history.selectedID)
          }
          if model.history.items.isEmpty {
            Text("訳した文がここに並びます。")
              .font(.callout)
              .foregroundStyle(UtterTheme.translationSecondaryText)
              .padding(.horizontal, 12)
          }
        }
      }
      .accessibilityLabel("翻訳の履歴")
      if model.history.canUndoDeletion {
        // 消してから数秒の間だけ出す。押すと消した件を一覧に戻す
        HStack(spacing: 8) {
          Text("履歴を消しました")
            .font(.callout)
            .foregroundStyle(UtterTheme.translationSecondaryText)
          Spacer(minLength: 0)
          Button("元に戻す", action: actions.undoDeleteHistory)
            .buttonStyle(.borderless)
            .foregroundStyle(UtterTheme.translationAccent)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(UtterTheme.translationRow, in: RoundedRectangle(cornerRadius: 12))
        .transition(.opacity)
      }
    } else {
      Text("履歴を残さない設定です。設定の「翻訳」で変えられます。")
        .font(.callout)
        .foregroundStyle(UtterTheme.translationSecondaryText)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 4)
    }
  }

  private func historyRow(_ item: TranslationHistoryList.Item, isSelected: Bool) -> some View {
    TranslationHistoryRow(
      item: item, isSelected: isSelected, open: { actions.openHistory(item.id) },
      delete: { actions.deleteHistory(item.id) })
  }
}

/// 履歴の1行（TRN-12）。押すと開き直す。マウスを載せた・選んでいる行には消すボタンを出し、右クリックでも消せる
private struct TranslationHistoryRow: View {
  let item: TranslationHistoryList.Item
  let isSelected: Bool
  let open: () -> Void
  let delete: () -> Void
  @State private var isHovered = false

  var body: some View {
    HStack(spacing: 0) {
      Button(action: open) {
        Text(item.title)
          .lineLimit(1)
          .truncationMode(.tail)
          .fontWeight(isSelected ? .semibold : .regular)
          .foregroundStyle(
            isSelected ? UtterTheme.translationText : UtterTheme.translationSecondaryText
          )
          .padding(.leading, 12)
          .padding(.vertical, 8)
          .frame(maxWidth: .infinity, alignment: .leading)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityAddTraits(isSelected ? .isSelected : [])
      .accessibilityHint("履歴の翻訳を開きます（コピーだけ使えます）")
      Button(action: delete) {
        Image(systemName: "trash")
          .font(.caption)
          .frame(width: 28, height: 28)
          .contentShape(Rectangle())
      }
      .buttonStyle(.borderless)
      .foregroundStyle(UtterTheme.translationSecondaryText)
      .opacity(isHovered || isSelected ? 1 : 0)
      // 見えない間は押せなくする（見えないボタンで消さない）
      .allowsHitTesting(isHovered || isSelected)
      .accessibilityLabel("この履歴を消す")
      .help("この履歴を消す")
      .padding(.trailing, 4)
    }
    .background(
      isSelected ? UtterTheme.translationSelectedRow : Color.clear,
      in: RoundedRectangle(cornerRadius: 12)
    )
    .onHover { isHovered = $0 }
    .contextMenu {
      Button("この履歴を消す", systemImage: "trash", role: .destructive, action: delete)
    }
  }
}

// MARK: - 訳案のカード

/// 訳案のカード。「翻訳｜わかりやすく」のタブ・訳文（またはわかりやすくした文）・戻し訳・操作の行・解説を出す
private struct TranslationResultCard: View {
  let content: TranslationPanelContent
  let actions: TranslationPanelActions
  let reduceMotion: Bool

  /// 出している訳案。選んでいる訳案、届いている途中なら最初の案
  private var shown: TranslationCandidate? {
    content.candidates.first { $0.tone == content.selectedTone } ?? content.candidates.first
  }

  private var showsPlain: Bool { content.resultTab == .plain }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      // URL 翻訳（TRN-19）の訳は長いため「わかりやすく」に書き直さず、タブを出さない
      if !content.isFixedResult { tabs }
      if showsPlain {
        plainBody
          .padding(.horizontal, 20)
          .padding(.top, 12)
          .padding(.bottom, 6)
      } else if let shown {
        // 訳案は Markdown の見た目で出す。置き換え・コピーには記法のままの文を使う
        MarkdownText(text: shown.text, size: 16, lineSpacing: 4)
          .padding(.horizontal, 20)
          .padding(.top, 12)
          .padding(.bottom, 6)
          .accessibilityElement(children: .ignore)
          .accessibilityLabel(
            content.isPageReply
              ? "Claude からの返事"
              : content.isPage
                ? "ページの訳"
                : content.isProofread
                  ? "添削した文"
                  : content.isConversation
                    ? "会話の訳" : "訳案（\(TranslationMessage.name(of: shown.tone))）"
          )
          .accessibilityValue(shown.text)
        // ヨミガナ（TRN-16）。表示するだけで、置き換え・コピー（Enter・⌘C）には入れない
        if let reading = content.readings[shown.tone], shown.tone != content.inProgress {
          Text(reading)
            .font(.callout)
            .foregroundStyle(UtterTheme.translationSecondaryText)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 20)
            .padding(.bottom, 6)
            .accessibilityLabel("ヨミガナ")
            .accessibilityValue(reading)
        }
        if let state = content.backTranslation, state.tone == shown.tone {
          BackTranslationView(state: state, openSettings: actions.openSettings)
            .padding(.horizontal, 20)
            .padding(.bottom, 6)
        }
      }
      actionRow
      if let adjustment = content.adjustment {
        adjusting(adjustment)
          .padding(.horizontal, 20)
          .padding(.bottom, 10)
      }
      // 返事の印の注記は見出しで示すため、解説には出さない
      let lines = content.isPageReply ? [] : TranslationNoteLines.split(content.note)
      if !lines.isEmpty, !showsPlain {
        notes(lines)
          .transition(.opacity.combined(with: .offset(y: 8)))
      }
      if content.canContinuePage {
        // 長いページの訳が応答の上限で切れたときだけ出す。押すと続きを1回訳して後ろにつなげる
        Button(action: actions.continuePage) {
          Label("続きを訳す", systemImage: "arrow.down.to.line")
            .font(.callout.weight(.semibold))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(UtterTheme.translationCard, in: Capsule())
        }
        .buttonStyle(.plain)
        .foregroundStyle(UtterTheme.translationAccent)
        .padding([.horizontal, .bottom], 10)
        .help("ページの訳の続きを Claude に訳させ、今の訳の後につなげます")
      } else if content.isContinuingPage {
        HStack(spacing: 8) {
          ProgressView().controlSize(.small)
          Text("続きを訳しています…")
            .font(.callout)
            .foregroundStyle(UtterTheme.translationSecondaryText)
        }
        .padding([.horizontal, .bottom], 12)
      }
    }
    .background(UtterTheme.translationRow, in: RoundedRectangle(cornerRadius: 24))
    .animation(reduceMotion ? nil : .easeOut(duration: 0.4).delay(0.15), value: content.note)
  }

  /// 「翻訳｜わかりやすく」のタブ（TRN-18）。「わかりやすく」は訳案が届き終わってから押せる
  private var tabs: some View {
    HStack(spacing: 2) {
      tabButton("翻訳", tab: .translation, isEnabled: true)
      tabButton("わかりやすく", tab: .plain, isEnabled: content.canShowPlain)
    }
    .padding(3)
    .background(UtterTheme.translationCard, in: Capsule())
    .padding(.horizontal, 16)
    .padding(.top, 14)
  }

  private func tabButton(_ title: String, tab: TranslationResultTab, isEnabled: Bool) -> some View {
    let isSelected = content.resultTab == tab
    return Button {
      actions.selectResultTab(tab)
    } label: {
      HStack(spacing: 4) {
        Text(title)
        if tab == .translation, content.inProgress != nil || content.phase == .translating {
          ProgressView().controlSize(.mini)
        }
        if tab == .plain, content.plain?.isRunning == true {
          ProgressView().controlSize(.mini)
        }
        if tab == .translation, let replaced = content.replacedTone, replaced == shown?.tone {
          Image(systemName: "checkmark")
            .accessibilityLabel("置き換え済み")
        }
      }
      .font(.callout.weight(isSelected ? .semibold : .regular))
      .foregroundStyle(
        isSelected ? UtterTheme.translationText : UtterTheme.translationSecondaryText
      )
      .padding(.horizontal, 18)
      .frame(height: 28)
      .background(isSelected ? UtterTheme.translationSelectedRow : Color.clear, in: Capsule())
      .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .disabled(!isEnabled)
    .accessibilityAddTraits(isSelected ? .isSelected : [])
    .help(tab == .plain ? "訳した文を、その分野に詳しくない人にもわかるように書き直します" : "訳案を出します")
  }

  /// わかりやすくした文（TRN-18）。届いている途中・失敗も出す
  @ViewBuilder
  private var plainBody: some View {
    if let plain = content.plain {
      if let problem = plain.problem {
        VStack(alignment: .leading, spacing: 6) {
          Text(TranslationMessage.plainFailure(problem))
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
          if let destination = problem.settingsDestination {
            Button(TranslationMessage.buttonTitle(for: destination)) {
              actions.openSettings(destination)
            }
            .controlSize(.small)
          }
        }
      } else if let text = plain.text, !text.isEmpty {
        MarkdownText(text: text, size: 15, lineSpacing: 4)
          .accessibilityElement(children: .ignore)
          .accessibilityLabel("わかりやすく")
          .accessibilityValue(text)
      } else {
        HStack(spacing: 6) {
          ProgressView().controlSize(.small)
          Text("わかりやすく書き直しています…")
            .foregroundStyle(UtterTheme.translationSecondaryText)
        }
      }
    }
  }

  /// コピー・読み上げ・戻して確認・元に戻す・置き換え（またはコピー）。
  /// 「わかりやすく」のタブではコピーだけ（置き換え・読み上げ・戻し訳はしない）
  private var actionRow: some View {
    HStack(spacing: 6) {
      if showsPlain {
        IconButton(systemName: "doc.on.doc", title: "わかりやすくした文をコピー（⌘C）") { actions.copy() }
          .disabled(content.applicablePlainText == nil)
        Spacer()
        PrimaryButton(title: "コピー ↵") { actions.copy() }
          .disabled(content.applicablePlainText == nil)
      } else {
        IconButton(systemName: "doc.on.doc", title: "訳案をコピー（⌘C）") { actions.copy() }
          .disabled(content.applicableCandidate == nil)
        // 声のない言語・届いている途中の訳案では読み上げのボタンを出さない（#443）
        if content.canSpeak, let shown, shown.tone != content.inProgress {
          let isSpeaking = shown.tone == content.speakingTone
          IconButton(
            systemName: isSpeaking ? "stop.fill" : "speaker.wave.2",
            title: isSpeaking ? "読み上げを止める" : "読み上げる"
          ) { actions.speak(shown.tone) }
        }
        Spacer()
        if content.phase == .finished, !content.isFixedResult, let shown {
          let isShowing = content.backTranslation?.tone == shown.tone
          OutlineButton(
            title: isShowing ? "戻し訳を隠す" : "戻して確認", systemImage: "arrow.uturn.backward"
          ) { actions.backTranslate(shown.tone) }
          .disabled(!(content.canFollowUp || isShowing))
          .help("訳案を原文の言語へ戻して確かめる")
        }
        if content.canUndo {
          OutlineButton(title: "元に戻す", systemImage: "arrow.uturn.left") { actions.undo() }
        }
        // 置き換え・コピーは、全体が届いて検証を通った訳案だけ（途中の訳案は表示だけ）。
        // Enter はウィンドウの onKeyPress で受ける（既定のボタンにもすると、1回の Enter で2回置き換えるおそれがある）
        if content.canReplace {
          PrimaryButton(title: "入力欄に置き換え ↵") { actions.replace() }
            .disabled(
              content.applicableCandidate == nil
                || content.applicableCandidate?.tone == content.replacedTone)
        } else {
          PrimaryButton(title: "コピー ↵") { actions.copy() }
            .disabled(content.applicableCandidate == nil)
        }
      }
    }
    .padding(.horizontal, 12)
    .padding(.top, 2)
    .padding(.bottom, 12)
  }

  /// 言い直している訳案（表示だけ）と、言い直せなかった理由。前の訳案は上に残す
  @ViewBuilder
  private func adjusting(_ adjustment: TranslationAdjustmentState) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      if let problem = adjustment.problem {
        Text(TranslationMessage.adjustmentFailure(problem))
          .font(.callout)
          .fixedSize(horizontal: false, vertical: true)
        if let destination = problem.settingsDestination {
          Button(TranslationMessage.buttonTitle(for: destination)) {
            actions.openSettings(destination)
          }
          .controlSize(.small)
        }
      } else {
        HStack(spacing: 6) {
          ProgressView().controlSize(.small)
          Text("「\(TranslationMessage.name(of: adjustment.adjustment))」で言い直しています…")
            .foregroundStyle(UtterTheme.translationSecondaryText)
        }
        ForEach(adjustment.candidates, id: \.tone) { candidate in
          MarkdownText(text: candidate.text)
            .foregroundStyle(UtterTheme.translationSecondaryText)
        }
      }
    }
  }

  /// 解説（行ごとに点を付けて並べる）
  private func notes(_ lines: [String]) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
        HStack(alignment: .firstTextBaseline, spacing: 12) {
          Circle()
            .fill(UtterTheme.translationAccent)
            .frame(width: 6, height: 6)
            .accessibilityHidden(true)
          Text(MarkdownInline.styled(line))
            .font(.callout)
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
        }
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(UtterTheme.translationCard, in: RoundedRectangle(cornerRadius: 18))
    .padding([.horizontal, .bottom], 6)
    .accessibilityElement(children: .combine)
    .accessibilityLabel("解説")
  }
}

/// 言い直しの一覧（TRN-06）。訳案の下に、対になるチップを左右に並べ、そのほかは1行に1つ並べる。
/// 押すと前の訳案を材料に1回だけ送る（TRN-07）。送っている間は押せない
private struct TranslationAdjustChipList: View {
  let isEnabled: Bool
  let adjust: (TranslationAdjustment) -> Void
  let startEditingSituation: () -> Void

  /// 並べる行。2つの行は左右に対で出す
  private static let rows: [[TranslationAdjustment]] = [
    [.moreCasual, .morePolite], [.matterOfFact, .catchy], [.shorter, .moreDetailed],
    [.moreNative], [.lessMachineLike], [.alternative],
  ]

  var body: some View {
    VStack(spacing: 8) {
      ForEach(Array(Self.rows.enumerated()), id: \.offset) { _, row in
        HStack(spacing: 0) {
          if row.count == 2 {
            chip(row[0], alignment: .leading)
            Rectangle()
              .fill(UtterTheme.translationStroke)
              .frame(width: 1, height: 22)
              .accessibilityHidden(true)
            chip(row[1], alignment: .trailing)
          } else if let only = row.first {
            chip(only, alignment: .leading)
          }
        }
        .background(UtterTheme.translationRow, in: RoundedRectangle(cornerRadius: 14))
      }
      Button(action: startEditingSituation) {
        Label("@ 状況を足して訳し直す", systemImage: "at")
          .font(.callout)
          .padding(.horizontal, 16)
          .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .foregroundStyle(UtterTheme.translationSecondaryText)
      .background(UtterTheme.translationRow, in: RoundedRectangle(cornerRadius: 14))
    }
    .padding(10)
    .background(UtterTheme.translationCard, in: RoundedRectangle(cornerRadius: 22))
    .frame(maxWidth: 520)
    .frame(maxWidth: .infinity)
    .disabled(!isEnabled)
    .accessibilityElement(children: .contain)
    .accessibilityLabel("言い直す")
  }

  private func chip(_ adjustment: TranslationAdjustment, alignment: Alignment) -> some View {
    Button {
      adjust(adjustment)
    } label: {
      HStack(spacing: 10) {
        if alignment == .trailing { Spacer(minLength: 0) }
        if alignment == .leading {
          Image(systemName: TranslationMessage.symbol(of: adjustment))
            .foregroundStyle(UtterTheme.translationAccent)
            .accessibilityHidden(true)
        }
        Text(TranslationMessage.name(of: adjustment))
        if alignment == .trailing {
          Image(systemName: TranslationMessage.symbol(of: adjustment))
            .foregroundStyle(UtterTheme.translationAccent)
            .accessibilityHidden(true)
        }
        if alignment == .leading { Spacer(minLength: 0) }
      }
      .font(.callout)
      .foregroundStyle(UtterTheme.translationText)
      .padding(.horizontal, 16)
      .frame(maxWidth: .infinity, minHeight: 40)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .help("訳案を「\(TranslationMessage.name(of: adjustment))」で言い直します")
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
        MarkdownText(text: text)
      } else {
        ProgressView().controlSize(.mini)
        Text("戻し訳を作っています…")
      }
    }
    .font(.callout)
    .foregroundStyle(UtterTheme.translationSecondaryText)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("戻し訳")
    .accessibilityValue(accessibilityValue)
  }

  private var accessibilityValue: String {
    if let problem = state.problem { return TranslationMessage.backTranslationFailure(problem) }
    return state.text ?? "作っています"
  }
}

// MARK: - 部品

/// 訳す先の言語の切り替え。左の列では丸い札、原文のカードではチップの形で出す
private struct TranslationTargetMenu: View {
  enum Style {
    case pill
    case chip
  }

  let target: TextLanguage
  let choose: (TextLanguage) -> Void
  let style: Style

  var body: some View {
    Menu {
      ForEach(Self.choices(including: target), id: \.self) { language in
        Button(TranslationMessage.name(of: language)) { choose(language) }
      }
    } label: {
      HStack(spacing: 6) {
        if style == .pill {
          Image(systemName: "arrow.left.arrow.right")
        }
        Text(TranslationMessage.name(of: target))
          .fontWeight(style == .pill ? .bold : .regular)
      }
      .font(.callout)
    }
    .menuStyle(.button)
    .fixedSize()
    .accessibilityLabel("訳す先")
    .accessibilityValue(TranslationMessage.name(of: target))
    .help("訳す先の言語")
  }

  /// 訳す先の選択肢。一覧にない言語を選んでいるときは先頭に足す
  static func choices(including target: TextLanguage) -> [TextLanguage] {
    let choices = TranslationMessage.languageChoices
    return choices.contains(target) ? choices : [target] + choices
  }
}

/// アプリのマーク（アクセントの角丸に「u」）
private struct AppMark: View {
  let size: CGFloat

  var body: some View {
    Text("u")
      .font(.system(size: size * 0.52, weight: .heavy))
      .foregroundStyle(UtterTheme.translationOnAccent)
      .frame(width: size, height: size)
      .background(UtterTheme.translationAccent, in: RoundedRectangle(cornerRadius: size * 0.28))
      .accessibilityHidden(true)
  }
}

/// 案内の横の点。濃くなったり薄くなったりをゆっくり繰り返す。動かさないときは濃いまま出す
private struct PulsingDot: View {
  let animated: Bool

  var body: some View {
    let dot = Circle()
      .fill(UtterTheme.translationAccent)
      .frame(width: 8, height: 8)
      .accessibilityHidden(true)
    if animated {
      dot.phaseAnimator([1, 0.2]) { content, opacity in
        content.opacity(opacity)
      } animation: { _ in
        .easeInOut(duration: 0.9)
      }
    } else {
      dot
    }
  }
}

/// 読み込み中の点。順に弾む。動かさないときは並べるだけ
private struct BouncingDots: View {
  let animated: Bool
  @State private var isUp = false

  var body: some View {
    HStack(spacing: 5) {
      ForEach(0..<3, id: \.self) { index in
        Circle()
          .fill(UtterTheme.translationAccent)
          .frame(width: 6, height: 6)
          .offset(y: animated && isUp ? -3 : 0)
          .opacity(animated ? (isUp ? 1 : 0.25) : 1)
          .animation(
            animated
              ? .easeInOut(duration: 0.5).repeatForever(autoreverses: true)
                .delay(Double(index) * 0.15) : nil,
            value: isUp)
      }
    }
    .onAppear { isUp = animated }
    .accessibilityHidden(true)
  }
}

/// アイコンだけのボタン（名前は読み上げとヘルプに出す）
private struct IconButton: View {
  let systemName: String
  let title: String
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Image(systemName: systemName)
        .frame(width: 32, height: 32)
        .contentShape(Rectangle())
    }
    .buttonStyle(.borderless)
    .foregroundStyle(UtterTheme.translationSecondaryText)
    .accessibilityLabel(title)
    .help(title)
  }
}

/// 枠だけの丸いボタン
private struct OutlineButton: View {
  let title: String
  let systemImage: String
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Label(title, systemImage: systemImage)
        .font(.callout)
        .padding(.horizontal, 14)
        .frame(height: 34)
        .overlay(Capsule().strokeBorder(UtterTheme.translationStroke))
        .contentShape(Capsule())
    }
    .buttonStyle(.plain)
  }
}

/// アクセントの面の丸いボタン（主な操作）
private struct PrimaryButton: View {
  let title: String
  let action: () -> Void
  @Environment(\.isEnabled) private var isEnabled

  var body: some View {
    Button(action: action) {
      Text(title)
        .font(.callout.weight(.bold))
        .foregroundStyle(UtterTheme.translationOnAccent)
        .padding(.horizontal, 14)
        .frame(height: 34)
        .background(UtterTheme.translationAccent, in: Capsule())
        .opacity(isEnabled ? 1 : 0.45)
        .contentShape(Capsule())
    }
    .buttonStyle(.plain)
  }
}

/// 入力画面の「@」の候補（TRN-14・#442）。画面の案の候補と、自由に書く欄を並べる
private struct TranslationEmptySituationPicker: View {
  let selected: String?
  let pick: (String) -> Void
  let close: () -> Void
  @State private var custom = ""

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      HStack {
        Text("文脈や訳し方を追加")
          .font(.caption.weight(.semibold))
          .foregroundStyle(UtterTheme.translationSecondaryText)
        Spacer()
        Button("esc", action: close)
          .buttonStyle(.plain)
          .font(.system(.caption, design: .monospaced))
          .padding(.horizontal, 6)
          .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(UtterTheme.translationStroke))
          .help("閉じる")
          .accessibilityLabel("閉じる")
      }
      .padding(.horizontal, 8)
      .padding(.bottom, 4)
      ForEach(TranslationPanelModel.emptySituationPresets, id: \.self) { preset in
        Button {
          pick(preset)
        } label: {
          HStack(spacing: 8) {
            Image(systemName: selected == preset ? "checkmark" : "at")
              .font(.caption)
              .frame(width: 14)
              .foregroundStyle(UtterTheme.translationSecondaryText)
            Text(preset)
            Spacer(minLength: 0)
          }
          .padding(.horizontal, 8)
          .frame(height: 28)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
      }
      let customCount = custom.trimmingCharacters(in: .whitespacesAndNewlines).count
      // 日本語入力の確定の Enter で決めないよう、ほかの入力欄と同じ入力欄を使う（Enter・⌘Enter・⌃Enter で決める）
      AskQuestionFieldView(
        text: $custom, placeholder: "ほかの文脈や訳し方を書く（Enter で決める）", isEnabled: true,
        accessibilityLabel: "ほかの文脈や訳し方", allowsNewline: false,
        extraSubmitModifiers: [.command, .control], focusesOnAppear: false,
        onSubmit: {
          let text = custom.trimmingCharacters(in: .whitespacesAndNewlines)
          guard !text.isEmpty, text.count <= TranslationLimits.maxSituationCharacters else {
            return
          }
          pick(text)
        }
      )
      .padding(.horizontal, 4)
      .frame(height: 30)
      .background(UtterTheme.translationRow, in: RoundedRectangle(cornerRadius: 8))
      .padding(.top, 4)
      // 長すぎて決められないときは理由を出す（TRN-09）
      if customCount > TranslationLimits.maxSituationCharacters {
        Text("\(TranslationLimits.maxSituationCharacters)文字までです（いま \(customCount)文字）")
          .font(.caption)
          .foregroundStyle(UtterTheme.translationSecondaryText)
          .padding(.horizontal, 8)
      }
    }
    .font(.callout)
    .padding(10)
    .frame(width: 300, alignment: .leading)
    .background(UtterTheme.translationCard, in: RoundedRectangle(cornerRadius: 14))
    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(UtterTheme.translationStroke))
    .shadow(color: .black.opacity(0.35), radius: 16, y: 8)
    .accessibilityElement(children: .contain)
    .accessibilityLabel("文脈や訳し方の候補")
  }
}
