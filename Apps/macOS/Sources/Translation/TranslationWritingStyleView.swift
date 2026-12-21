import SwiftUI
import UtterAI
import UtterPersistence

/// 入力画面の「文体を調整」をオンにしたときの文体の並び（TRN-14）。押して1つ選び、もう一度押すと外す。
/// 「＋」で独自の指示の欄を開く
struct TranslationWritingStyleBar: View {
  let model: TranslationPanelModel
  let actions: TranslationPanelActions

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
      TextField(
        "例: 子どもに話しかけるように簡単な言葉を使って",
        text: Binding(get: { model.customInstruction }, set: { model.customInstruction = $0 })
      )
      .textFieldStyle(.plain)
      .padding(.horizontal, 12)
      .frame(height: 34)
      .background(UtterTheme.translationRow, in: RoundedRectangle(cornerRadius: 10))
      .accessibilityLabel("独自の指示")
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
