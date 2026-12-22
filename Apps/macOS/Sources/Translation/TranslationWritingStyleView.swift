import SwiftUI
import UtterAI
import UtterPersistence

/// 入力画面の「文体を調整」をオンにしたときの文体の並び（TRN-14）。押して1つ選び、もう一度押すと外す。
/// 「＋」で独自の指示の欄を開き、歯車で「文体を管理」を開く
struct TranslationWritingStyleBar: View {
  let model: TranslationPanelModel
  let actions: TranslationPanelActions
  /// 独自の指示の欄で送るキー（入力欄と同じ）を押したとき。入力欄の文を訳す
  var submit: () -> Void = {}

  private var isTargetJapanese: Bool { model.emptyTarget == .japanese }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 8) {
          ForEach(model.writingStyles.visibleStyles) { style in
            chip(style)
          }
          Button {
            model.isCustomInstructionOpen.toggle()
          } label: {
            Image(systemName: model.isCustomInstructionOpen ? "xmark" : "plus")
              .frame(width: 30, height: 30)
              .background(UtterTheme.translationRow, in: Circle())
              .contentShape(Circle())
          }
          .buttonStyle(.plain)
          .help(model.isCustomInstructionOpen ? "独自の指示を閉じる" : "独自の指示を書く")
          .accessibilityLabel("独自の指示")
          Button {
            model.isManagingWritingStyles = true
          } label: {
            Image(systemName: "gearshape")
              .frame(width: 30, height: 30)
              .contentShape(Circle())
          }
          .buttonStyle(.plain)
          .help("文体を管理")
          .accessibilityLabel("文体を管理")
        }
        .padding(.vertical, 2)
      }
      if model.isCustomInstructionOpen {
        customInstruction
      }
    }
  }

  private func chip(_ style: TranslationWritingStyle) -> some View {
    let isSelected = model.writingStyles.selectedID == style.id
    // 日本語のときだけ使う文体は、訳す先が日本語のときだけ選べる
    let isAvailable = !style.japaneseOnly || isTargetJapanese
    return Button {
      var settings = model.writingStyles
      settings.selectedID = isSelected ? nil : style.id
      actions.updateWritingStyles(settings)
    } label: {
      HStack(spacing: 6) {
        Circle()
          .fill(style.color.swiftUIColor)
          .frame(width: 8, height: 8)
        Text(style.name)
      }
      .font(.callout)
      .padding(.horizontal, 13)
      .frame(height: 30)
      .background(
        isSelected ? UtterTheme.translationAccent.opacity(0.25) : UtterTheme.translationRow,
        in: Capsule()
      )
      .overlay(
        Capsule().strokeBorder(isSelected ? UtterTheme.translationAccent : Color.clear)
      )
      .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    // 選んでいる文体は、訳す先を変えて使えなくなっても押して外せる
    .disabled(!isAvailable && !isSelected)
    .opacity(isAvailable ? 1 : 0.45)
    .help(isAvailable ? style.instruction : "訳す先が日本語のときだけ使えます")
    .accessibilityLabel(style.name)
    .accessibilityValue(isSelected ? "選んでいます" : "")
  }

  /// 独自の指示の欄。保存すると、また使えるように独自のスタイルに足して選ぶ
  private var customInstruction: some View {
    let instruction = model.customInstruction.trimmingCharacters(in: .whitespacesAndNewlines)
    let isTooLong = instruction.count > TranslationWritingStyle.maxInstructionCharacters
    let isFull = model.writingStyles.customStyles.count >= TranslationWritingStyle.maxCustomStyles
    return VStack(alignment: .leading, spacing: 6) {
      // 入力欄と同じキー（Enter・⌘Enter・⌃Enter。「Enter キーで送信」がオフなら Ctrl+Enter・⌘Enter）で、入力欄の文を訳す
      AskQuestionFieldView(
        text: Binding(get: { model.customInstruction }, set: { model.customInstruction = $0 }),
        placeholder: "例: 子どもに話しかけるように簡単な言葉を使って", isEnabled: true,
        accessibilityLabel: "独自の指示", allowsNewline: false,
        submitModifier: model.composeKeys.submit,
        extraSubmitModifiers: model.composeKeys.extraSubmit, focusesOnAppear: false,
        onSubmit: submit
      )
      .padding(.horizontal, 8)
      .frame(height: 34)
      .background(UtterTheme.translationRow, in: RoundedRectangle(cornerRadius: 10))
      HStack {
        Text(
          isTooLong
            ? "指示は\(TranslationWritingStyle.maxInstructionCharacters)文字までです（いま\(instruction.count)文字）。"
            : "本文の入力欄で @ と入力して、訳し方を伝えることもできます"
        )
        .font(.caption)
        .foregroundStyle(UtterTheme.translationSecondaryText)
        Spacer()
        Button("また使えるように保存") {
          guard let settings = model.savingCustomInstruction() else { return }
          actions.updateWritingStyles(settings)
          model.customInstruction = ""
          model.isCustomInstructionOpen = false
        }
        .buttonStyle(.plain)
        .font(.caption.weight(.bold))
        .foregroundStyle(UtterTheme.translationAccent)
        .disabled(instruction.isEmpty || isTooLong || isFull)
        .help(
          isFull
            ? "独自のスタイルは\(TranslationWritingStyle.maxCustomStyles)件まで保存できます"
            : "この指示を独自のスタイルとして保存し、次から一覧で選べるようにします")
      }
    }
  }
}

/// 「文体を管理」（TRN-14）。文体の一覧と、独自のスタイルの追加・複製して編集・非表示
struct TranslationWritingStyleManagerView: View {
  let settings: TranslationWritingStyleSettings
  let update: (TranslationWritingStyleSettings) -> Void
  let close: () -> Void
  /// 直している文体（足す・複製して編集・編集）。`nil` なら一覧を出す
  @State private var editing: TranslationWritingStyle?

  /// 独自のスタイルが上限の件数に達しているか（足す・複製して編集はできない）
  private var isFull: Bool {
    settings.customStyles.count >= TranslationWritingStyle.maxCustomStyles
  }
  private var fullMessage: String {
    "独自のスタイルは\(TranslationWritingStyle.maxCustomStyles)件まで保存できます"
  }

  var body: some View {
    Group {
      if let editing {
        TranslationWritingStyleEditor(
          style: editing,
          save: { style in
            var updated = settings
            // 保存できなければ（件数の上限など）、書いた内容を捨てないよう編集画面のままにする
            guard updated.save(style) else { return }
            update(updated)
            self.editing = nil
          },
          cancel: { self.editing = nil })
      } else {
        list
      }
    }
    .frame(width: 520, height: 560)
  }

  private var list: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(alignment: .top) {
        VStack(alignment: .leading, spacing: 4) {
          Text("文体を管理").font(.title2.weight(.bold))
          Text("よく使う指示を保存しておけば、毎回入力せずに使えます")
            .font(.callout)
            .foregroundStyle(.secondary)
        }
        Spacer()
        Button(action: close) {
          Image(systemName: "xmark")
        }
        .buttonStyle(.borderless)
        .keyboardShortcut(.cancelAction)
        .help("閉じる")
        .accessibilityLabel("閉じる")
      }
      Button {
        editing = TranslationWritingStyle(name: "", instruction: "", color: .green)
      } label: {
        VStack(alignment: .leading, spacing: 4) {
          Label("独自のスタイルを追加", systemImage: "plus")
            .font(.body.weight(.bold))
          Text("既存のアイテムを複製して編集することもできます")
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .overlay(
          RoundedRectangle(cornerRadius: 12).strokeBorder(
            .secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        )
        .contentShape(RoundedRectangle(cornerRadius: 12))
      }
      .buttonStyle(.plain)
      .disabled(isFull)
      .help(isFull ? fullMessage : "独自のスタイルを足します")
      ScrollView {
        VStack(alignment: .leading, spacing: 10) {
          ForEach(settings.allStyles) { style in
            row(style)
            Divider()
          }
        }
      }
    }
    .padding(22)
  }

  private func row(_ style: TranslationWritingStyle) -> some View {
    let isHidden = settings.isHidden(style.id)
    return VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 8) {
        Circle().fill(style.color.swiftUIColor).frame(width: 8, height: 8)
        Text(style.name)
          .font(.body.weight(.semibold))
          .opacity(isHidden ? 0.55 : 1)
        if isHidden {
          Button("非表示を解除") { setHidden(false, style) }
            .buttonStyle(.link)
            .font(.caption)
        }
        Spacer()
        if style.japaneseOnly {
          Text("日本語")
            .font(.caption)
            .padding(.horizontal, 6)
            .overlay(Capsule().strokeBorder(.secondary.opacity(0.5)))
        }
        Menu {
          Button(isHidden ? "非表示を解除" : "非表示にする") { setHidden(!isHidden, style) }
          Button(isFull ? "複製して編集（\(TranslationWritingStyle.maxCustomStyles)件まで）" : "複製して編集") {
            var copy = TranslationWritingStyle(
              name: style.name, instruction: style.instruction, japaneseOnly: style.japaneseOnly,
              color: style.color)
            copy.name = TranslationPanelModel.styleName(from: style.name + "のコピー")
            editing = copy
          }
          .disabled(isFull)
          if !style.isBuiltIn {
            Button("編集") { editing = style }
            Button("削除", role: .destructive) {
              var updated = settings
              updated.delete(id: style.id)
              update(updated)
            }
          }
        } label: {
          Image(systemName: "ellipsis")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("\(style.name)のメニュー")
      }
      Text(style.instruction)
        .font(.callout)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  private func setHidden(_ hidden: Bool, _ style: TranslationWritingStyle) {
    var updated = settings
    updated.setHidden(hidden, id: style.id)
    update(updated)
  }
}

/// 独自のスタイルの名前・指示を書く
private struct TranslationWritingStyleEditor: View {
  @State var style: TranslationWritingStyle
  let save: (TranslationWritingStyle) -> Void
  let cancel: () -> Void

  var body: some View {
    let name = style.name.trimmingCharacters(in: .whitespacesAndNewlines)
    let instruction = style.instruction.trimmingCharacters(in: .whitespacesAndNewlines)
    VStack(alignment: .leading, spacing: 14) {
      Text("独自のスタイル").font(.title2.weight(.bold))
      VStack(alignment: .leading, spacing: 6) {
        Text("名前").font(.callout.weight(.semibold))
        TextField("例: 社内チャット", text: $style.name)
          .textFieldStyle(.roundedBorder)
        if name.count > TranslationWritingStyle.maxNameCharacters {
          Text("名前は\(TranslationWritingStyle.maxNameCharacters)文字までです。")
            .font(.caption).foregroundStyle(.secondary)
        }
      }
      VStack(alignment: .leading, spacing: 6) {
        Text("指示").font(.callout.weight(.semibold))
        TextEditor(text: $style.instruction)
          .font(.body)
          .frame(height: 160)
          .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.secondary.opacity(0.4)))
          .accessibilityLabel("指示")
        Text(
          instruction.count > TranslationWritingStyle.maxInstructionCharacters
            ? "指示は\(TranslationWritingStyle.maxInstructionCharacters)文字までです（いま\(instruction.count)文字）。"
            : "\(instruction.count) / \(TranslationWritingStyle.maxInstructionCharacters)文字。訳し方の指示として、翻訳のたびに Claude へ送ります"
        )
        .font(.caption)
        .foregroundStyle(.secondary)
      }
      Toggle("訳す先が日本語のときだけ使う", isOn: $style.japaneseOnly)
      Picker("色", selection: $style.color) {
        ForEach(TranslationWritingStyleColor.allCases, id: \.self) { color in
          Label {
            Text(color.label)
          } icon: {
            Image(systemName: "circle.fill").foregroundStyle(color.swiftUIColor)
          }
          .tag(color)
        }
      }
      .fixedSize()
      Spacer()
      HStack {
        Spacer()
        Button("キャンセル", action: cancel)
          .keyboardShortcut(.cancelAction)
        Button("保存") { save(style) }
          .keyboardShortcut(.defaultAction)
          .disabled(!style.isUsable)
          // 指示の欄（改行を入れられる）の中でも、⌘Enter・⌃Enter で保存する
          .background {
            Group {
              Button("") { save(style) }.keyboardShortcut(.return, modifiers: .command)
              Button("") { save(style) }.keyboardShortcut(.return, modifiers: .control)
            }
            .disabled(!style.isUsable)
            // 隠したボタンのショートカットは効かないため、見えなくするだけにする
            .opacity(0)
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
          }
      }
    }
    .padding(22)
  }
}

extension TranslationWritingStyleColor {
  var swiftUIColor: Color {
    switch self {
    case .yellow: Color(red: 0.96, green: 0.77, blue: 0.26)
    case .orange: Color(red: 0.96, green: 0.65, blue: 0.26)
    case .white: Color(red: 0.91, green: 0.91, blue: 0.93)
    case .blue: Color(red: 0.30, green: 0.55, blue: 1.0)
    case .lightBlue: Color(red: 0.44, green: 0.70, blue: 1.0)
    case .slate: Color(red: 0.56, green: 0.64, blue: 0.75)
    case .tan: Color(red: 0.79, green: 0.65, blue: 0.42)
    case .gray: Color(red: 0.54, green: 0.56, blue: 0.63)
    case .red: Color(red: 0.91, green: 0.47, blue: 0.30)
    case .green: Color(red: 0.36, green: 0.78, blue: 0.50)
    case .purple: Color(red: 0.66, green: 0.52, blue: 0.96)
    }
  }

  var label: String {
    switch self {
    case .yellow: "黄"
    case .orange: "橙"
    case .white: "白"
    case .blue: "青"
    case .lightBlue: "水色"
    case .slate: "青灰"
    case .tan: "茶"
    case .gray: "灰"
    case .red: "赤"
    case .green: "緑"
    case .purple: "紫"
    }
  }
}
