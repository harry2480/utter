import SwiftUI
import UtterText

/// 本体ウィンドウの「辞書」画面（TXT-03, AC-07, CTX-03, #314）。
///
/// 辞書（辞書語）と置換（置換ルール）を切り替えて、追加・編集・削除する。編集・検証・保存は旧辞書ウィンドウと同じ
/// `DictionaryEditorModel` に任せ（同じものを共有し、2つの画面の内容が食い違わないようにする）、ここは入力欄と一覧だけを持つ
struct DictionaryScreen: View {
  let model: DictionaryEditorModel

  @State private var form = DictionaryScreenForm()

  var body: some View {
    VStack(alignment: .leading, spacing: UtterSpacing.large) {
      Picker("一覧", selection: $form.section) {
        ForEach(DictionaryScreenSection.allCases) { section in
          Text(section.title).tag(section)
        }
      }
      .pickerStyle(.segmented)
      .labelsHidden()
      .fixedSize()

      UtterSectionHeader(title: form.section.title, subtitle: form.section.summary)

      if let message = model.errorMessage {
        DictionaryScreenWarning(message: message)
      }

      switch model.state {
      case .loading:
        ProgressView()
          .frame(maxWidth: .infinity)
      case .failed(.unreadable):
        DictionaryScreenWarning(message: "辞書を読み込めませんでした。画面を開き直してください")
      case .failed(.inconsistent):
        DictionaryScreenWarning(
          message: "保存された辞書に矛盾があります（同じ読みに一致する置換ルールが複数あります）。内容を上書きしないよう、編集を止めています")
      case .loaded(let editor):
        switch form.section {
        case .terms:
          DictionaryTermsCard(model: model, editor: editor, form: $form)
        case .rules:
          DictionaryRulesCard(model: model, editor: editor, form: $form)
        }
      }
    }
    .disabled(model.isBusy)
    .task { await model.load() }
  }
}

/// 辞書語の一覧と入力欄
private struct DictionaryTermsCard: View {
  let model: DictionaryEditorModel
  let editor: DictionaryEditor
  @Binding var form: DictionaryScreenForm

  var body: some View {
    UtterCard {
      if editor.terms.isEmpty {
        DictionaryEmptyRow(message: DictionaryScreenSection.terms.emptyMessage)
      }
      ForEach(Array(editor.terms.enumerated()), id: \.element.spelling) { index, term in
        DictionaryRow(
          isEditing: form.editingTermIndex == index,
          onEdit: { form.editTerm(at: index, spelling: term.spelling) },
          onDelete: {
            Task {
              if await model.removeTerm(at: index) {
                form.termRemoved(at: index)
              }
            }
          }
        ) {
          Text(term.spelling)
            .font(UtterTypography.rowTitle)
            .foregroundStyle(UtterTheme.windowText)
            .textSelection(.enabled)
        }
        .accessibilityLabel(term.spelling)
        UtterCardDivider()
      }
      HStack(spacing: UtterSpacing.small) {
        TextField("辞書語", text: $form.termInput)
          .textFieldStyle(.roundedBorder)
          .onSubmit(submit)
        Button(form.editingTermIndex == nil ? "追加" : "更新", action: submit)
        if form.editingTermIndex != nil {
          Button("取消") { form.resetTerm() }
        }
      }
      .padding(.vertical, UtterSpacing.small)
    }
  }

  private func submit() {
    let input = form.termInput
    let editing = form.editingTermIndex
    Task {
      let saved =
        if let editing {
          await model.updateTerm(at: editing, to: input)
        } else {
          await model.addTerm(input)
        }
      if saved { form.resetTerm() }
    }
  }
}

/// 置換ルールの一覧と入力欄
private struct DictionaryRulesCard: View {
  let model: DictionaryEditorModel
  let editor: DictionaryEditor
  @Binding var form: DictionaryScreenForm

  var body: some View {
    UtterCard {
      if editor.rules.isEmpty {
        DictionaryEmptyRow(message: DictionaryScreenSection.rules.emptyMessage)
      }
      ForEach(Array(editor.rules.enumerated()), id: \.element.pattern) { index, rule in
        DictionaryRow(
          isEditing: form.editingRuleIndex == index,
          onEdit: {
            form.editRule(
              at: index, pattern: rule.pattern, replacement: rule.replacement,
              ignoresCase: rule.ignoresCase)
          },
          onDelete: {
            Task {
              if await model.removeRule(at: index) {
                form.ruleRemoved(at: index)
              }
            }
          }
        ) {
          VStack(alignment: .leading, spacing: UtterSpacing.hairline) {
            HStack(spacing: UtterSpacing.small) {
              Text(rule.pattern)
              Image(systemName: "arrow.right")
                .foregroundStyle(UtterTheme.windowSecondaryText)
                .accessibilityHidden(true)
              Text(rule.replacement)
            }
            .font(UtterTypography.rowTitle)
            .foregroundStyle(UtterTheme.windowText)
            if rule.ignoresCase {
              Text("大文字小文字を区別しない")
                .font(UtterTypography.caption)
                .foregroundStyle(UtterTheme.windowSecondaryText)
            }
          }
        }
        .accessibilityLabel(
          "\(rule.pattern) を \(rule.replacement) に置換"
            + (rule.ignoresCase ? "、大文字小文字を区別しない" : ""))
        UtterCardDivider()
      }
      VStack(alignment: .leading, spacing: UtterSpacing.small) {
        HStack(spacing: UtterSpacing.small) {
          TextField("置換前（読み・誤変換）", text: $form.patternInput)
            .textFieldStyle(.roundedBorder)
          Image(systemName: "arrow.right")
            .foregroundStyle(UtterTheme.windowSecondaryText)
            .accessibilityHidden(true)
          TextField("置換後（表記）", text: $form.replacementInput)
            .textFieldStyle(.roundedBorder)
            .onSubmit(submit)
        }
        HStack(spacing: UtterSpacing.small) {
          Toggle("大文字小文字を区別しない", isOn: $form.ignoresCaseInput)
            .toggleStyle(.checkbox)
          Spacer(minLength: UtterSpacing.small)
          if form.editingRuleIndex != nil {
            Button("取消") { form.resetRule() }
          }
          Button(form.editingRuleIndex == nil ? "追加" : "更新", action: submit)
        }
      }
      .padding(.vertical, UtterSpacing.small)
    }
  }

  private func submit() {
    let pattern = form.patternInput
    let replacement = form.replacementInput
    let ignoresCase = form.ignoresCaseInput
    let editing = form.editingRuleIndex
    Task {
      let saved =
        if let editing {
          await model.updateRule(
            at: editing, pattern: pattern, replacement: replacement, ignoresCase: ignoresCase)
        } else {
          await model.addRule(pattern: pattern, replacement: replacement, ignoresCase: ignoresCase)
        }
      if saved { form.resetRule() }
    }
  }
}

/// 一覧の1行。左に中身、右に編集・削除のボタン。編集中の行は印で分かる（色だけに頼らない）
private struct DictionaryRow<Content: View>: View {
  let isEditing: Bool
  let onEdit: () -> Void
  let onDelete: () -> Void
  @ViewBuilder let content: Content

  var body: some View {
    HStack(spacing: UtterSpacing.small) {
      if isEditing {
        Image(systemName: "pencil.circle.fill")
          .foregroundStyle(UtterTheme.windowAccent)
          .accessibilityHidden(true)
      }
      content
      Spacer(minLength: UtterSpacing.small)
      Button("編集", action: onEdit)
      Button("削除", role: .destructive, action: onDelete)
    }
    .frame(minHeight: UtterMetrics.rowMinHeight)
    .padding(.vertical, UtterSpacing.extraSmall)
    .accessibilityElement(children: .contain)
    .accessibilityValue(isEditing ? "編集中" : "")
  }
}

/// 一覧が空のときの行
private struct DictionaryEmptyRow: View {
  let message: String

  var body: some View {
    Text(message)
      .font(UtterTypography.caption)
      .foregroundStyle(UtterTheme.windowSecondaryText)
      .frame(maxWidth: .infinity, minHeight: UtterMetrics.rowMinHeight, alignment: .leading)
    UtterCardDivider()
  }
}

/// 読み込み・保存の失敗の表示
private struct DictionaryScreenWarning: View {
  let message: String

  var body: some View {
    Text(message)
      .font(UtterTypography.caption)
      .foregroundStyle(UtterTheme.windowWarning)
      .fixedSize(horizontal: false, vertical: true)
      .padding(UtterSpacing.small)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(
        UtterTheme.windowWarningFill,
        in: RoundedRectangle(cornerRadius: UtterCornerRadius.row, style: .continuous))
  }
}
