import SwiftUI
import UniformTypeIdentifiers
import UtterText

/// 本体ウィンドウの「辞書」画面（TXT-03, AC-07, CTX-03, #314）。
///
/// 辞書（辞書語）と置換（置換ルール）を切り替えて、追加・編集・削除する。編集・検証・保存は
/// `DictionaryEditorModel`（`UtterApp` が1つ持つ）に任せ、ここは入力欄と一覧だけを持つ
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
          TextReplacementImportRow(model: model)
        case .rules:
          DictionaryRulesCard(model: model, editor: editor, form: $form)
        }
      }
    }
    .disabled(model.isBusy)
    .task { await model.load() }
    // 編集中の行を削除したときなど、編集中の行が消えたり、編集中の置換ルールが変わったりしたら、編集をやめる
    .onChange(of: model.editor) { _, editor in
      guard let editor else { return }
      form.reconcile(terms: editor.termSpellings, rules: editor.ruleSnapshots)
    }
    // 前の一覧の検証エラーを、切り替えた先の一覧に残さない
    .onChange(of: form.section) {
      model.clearError()
      model.clearImportMessage()
    }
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
      ForEach(editor.terms, id: \.spelling) { term in
        DictionaryRow(
          isEditing: form.editingTerm == term.spelling,
          onEdit: { form.editTerm(spelling: term.spelling) },
          onDelete: { delete(term.spelling) }
        ) {
          HStack(alignment: .firstTextBaseline, spacing: UtterSpacing.small) {
            Text(term.spelling)
              .font(UtterTypography.rowTitle)
              .foregroundStyle(UtterTheme.windowText)
              .textSelection(.enabled)
            if let reading = term.reading {
              Text(reading)
                .font(UtterTypography.caption)
                .foregroundStyle(UtterTheme.windowText)
            }
          }
        }
        .accessibilityLabel(term.reading.map { "\(term.spelling)、読み \($0)" } ?? term.spelling)
        UtterCardDivider()
      }
      HStack(spacing: UtterSpacing.small) {
        TextField("辞書語", text: $form.termInput)
          .textFieldStyle(.roundedBorder)
          .onSubmit(submit)
        Button(form.editingTerm == nil ? "追加" : "更新", action: submit)
        if form.editingTerm != nil {
          Button("取消") { form.resetTerm() }
        }
      }
      .padding(.vertical, UtterSpacing.small)
    }
  }

  /// 押した行を消す。位置はモデルを呼ぶ直前に、保存中でない辞書から引き直す
  /// （保存の途中の辞書から取った位置を、保存の後の辞書に使わない）。
  /// 編集中の行を消したときの入力欄の片付けは、辞書の変化（`onChange(of: model.editor)`）で行う
  private func delete(_ spelling: String) {
    Task {
      guard !model.isBusy, let editor = model.editor,
        let index = editor.termSpellings.firstIndex(of: spelling)
      else { return }
      await model.removeTerm(at: index)
    }
  }

  /// 追加するか、編集中の行を更新する。位置はモデルを呼ぶ直前に、保存中でない辞書から引き直す。
  /// 保存中なら入力を残したまま何もしない。編集中の行がもうなければ（削除したときなど）編集をやめる
  private func submit() {
    Task {
      guard !model.isBusy, let editor = model.editor else { return }
      let input = form.termInput
      if form.editingTerm != nil {
        guard let index = form.editingTermIndex(in: editor.termSpellings) else {
          form.resetTerm()
          return
        }
        if await model.updateTerm(at: index, to: input) { form.resetTerm() }
      } else {
        if await model.addTerm(input) { form.resetTerm() }
      }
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
      ForEach(editor.rules, id: \.pattern) { rule in
        DictionaryRow(
          isEditing: form.editingRule == rule.pattern,
          onEdit: {
            form.editRule(
              pattern: rule.pattern, replacement: rule.replacement, ignoresCase: rule.ignoresCase)
          },
          onDelete: { delete(rule.pattern) }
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
          if form.editingRule != nil {
            Button("取消") { form.resetRule() }
          }
          Button(form.editingRule == nil ? "追加" : "更新", action: submit)
        }
      }
      .padding(.vertical, UtterSpacing.small)
    }
  }

  /// 押した行を消す。位置はモデルを呼ぶ直前に、保存中でない辞書から引き直す。
  /// 編集中の行を消したときの入力欄の片付けは、辞書の変化（`onChange(of: model.editor)`）で行う
  private func delete(_ pattern: String) {
    Task {
      guard !model.isBusy, let editor = model.editor,
        let index = editor.rules.firstIndex(where: { $0.pattern == pattern })
      else { return }
      await model.removeRule(at: index)
    }
  }

  /// 追加するか、編集中の行を更新する。位置はモデルを呼ぶ直前に、保存中でない辞書から引き直す。
  /// 保存中なら入力を残したまま何もしない。編集中のルールがもうないか中身が変わっていれば（削除したときなど）編集をやめる
  private func submit() {
    Task {
      guard !model.isBusy, let editor = model.editor else { return }
      let pattern = form.patternInput
      let replacement = form.replacementInput
      let ignoresCase = form.ignoresCaseInput
      if form.editingRule != nil {
        guard let index = form.editingRuleIndex(in: editor.ruleSnapshots) else {
          form.resetRule()
          return
        }
        if await model.updateRule(
          at: index, pattern: pattern, replacement: replacement, ignoresCase: ignoresCase)
        {
          form.resetRule()
        }
      } else {
        if await model.addRule(
          pattern: pattern, replacement: replacement, ignoresCase: ignoresCase)
        {
          form.resetRule()
        }
      }
    }
  }
}

extension DictionaryEditor {
  /// 辞書語の表記（並びは辞書の並び）
  fileprivate var termSpellings: [String] {
    terms.map(\.spelling)
  }

  /// 置換ルールの中身（並びは辞書の並び）
  fileprivate var ruleSnapshots: [DictionaryRuleSnapshot] {
    rules.map {
      DictionaryRuleSnapshot(
        pattern: $0.pattern, replacement: $0.replacement, ignoresCase: $0.ignoresCase)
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
/// macOS のテキスト置換（日本語入力のユーザ辞書）を書き出したファイルから辞書語を取り込む行（TXT-03）。
///
/// OS の保存先は公開されていないため、利用者がシステム設定から書き出したファイルを選んでもらう
private struct TextReplacementImportRow: View {
  let model: DictionaryEditorModel

  @State private var isPickingFile = false

  var body: some View {
    VStack(alignment: .leading, spacing: UtterSpacing.small) {
      Button("macOS のユーザ辞書から読み込む…") { isPickingFile = true }
      Text(
        "システム設定の「キーボード」→「テキスト置換…」で項目を選び（⌘A ですべて）、Finder へドラッグして書き出したファイルを選んでください。読みがひらがなの語を、読みつきの辞書語として取り込みます。同じ語があれば macOS 側の読みを優先します。読みはクラウド整形に辞書語と一緒に送ります。"
      )
      .font(UtterTypography.caption)
      .foregroundStyle(UtterTheme.windowText)
      .fixedSize(horizontal: false, vertical: true)
      if let message = model.importMessage {
        Text(message)
          .font(UtterTypography.caption)
          .foregroundStyle(UtterTheme.windowText)
      }
    }
    .fileImporter(isPresented: $isPickingFile, allowedContentTypes: [.propertyList]) { result in
      guard case .success(let url) = result else { return }
      Task {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
          await model.importTextReplacements(from: Data())
          return
        }
        await model.importTextReplacements(from: data)
      }
    }
  }
}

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
