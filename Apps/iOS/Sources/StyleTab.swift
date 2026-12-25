import SwiftUI
import UtterAI
import UtterPersistence
import UtteriOSKit

/// 「スタイル」のタブ（#298）。「すべてのアプリ」の文体と、カスタム指示（書式・トーン・句読点）を決める。
///
/// iOS のキーボードからは入力先のアプリが分からないため、アプリ別の文体は作らない。
/// カスタム指示は Claude への整形の指示に添える（書き方の希望としてだけ扱い、整形の規則より優先しない）
struct StyleTab: View {
  let home: HomeSettingsModel
  /// 文体を変えたら、次の録音に使う
  let onStyleChanged: () -> Void
  @AppStorage("styleHintDismissed") private var hintDismissed = false
  @State private var customInstruction = ""

  var body: some View {
    NavigationStack {
      List {
        if !hintDismissed {
          Section {
            VStack(alignment: .leading, spacing: 10) {
              HStack(alignment: .top) {
                Text("好きな書き方を Claude に伝えましょう。")
                  .font(.system(size: 15))
                Spacer()
                Button {
                  hintDismissed = true
                } label: {
                  Image(systemName: "xmark").foregroundStyle(Color.utterSecondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("説明を閉じる")
              }
              VStack(alignment: .leading, spacing: 6) {
                Text("指示").font(.system(size: 12)).foregroundStyle(Color.utterSecondary)
                Text("文末は「です・ます」で書く。").font(.system(size: 15, weight: .semibold))
                Text("Claude が書く内容").font(.system(size: 12)).foregroundStyle(Color.utterSecondary)
                Text("明日の打ち合わせは10時からです。").font(.system(size: 15))
              }
              .padding(12)
              .frame(maxWidth: .infinity, alignment: .leading)
              .background(Color.utterBackground, in: RoundedRectangle(cornerRadius: 12))
            }
          }
        }
        Section {
          Picker(
            "文体",
            selection: Binding(
              get: { home.style },
              set: { style in
                home.select(style)
                onStyleChanged()
              })
          ) {
            Text("そのまま").tag(RefinementMode.raw)
            Text("自然に").tag(RefinementMode.natural)
            Text("整理して").tag(RefinementMode.structured)
          }
          .pickerStyle(.segmented)
          if home.saveFailed {
            Text("文体を保存できませんでした。").foregroundStyle(.red)
          }
        } header: {
          Text("すべてのアプリ")
        } footer: {
          Text(home.style.styleDescription)
        }
        Section {
          NavigationLink {
            CustomInstructionView(instruction: $customInstruction)
          } label: {
            HStack {
              Text("カスタム指示")
              Spacer()
              Text(customInstruction.isEmpty ? "なし" : "設定済み")
                .foregroundStyle(Color.utterSecondary)
            }
          }
        } footer: {
          Text("書式・トーン・句読点をカスタマイズ。「そのまま」のときは使いません。")
        }
      }
      .utterListStyle()
      .navigationTitle("スタイル")
      .onAppear {
        home.reload()
        customInstruction = AppSettingsStore(defaults: .standard).load().customInstruction
      }
    }
  }
}

/// カスタム指示を書く画面。保存すると次の整形から Claude への指示に添える
private struct CustomInstructionView: View {
  @Binding var instruction: String
  @State private var draft = ""
  @State private var saveFailed = false
  @Environment(\.dismiss) private var dismiss

  private static let limit = RefinementRequest.maximumCustomInstructionLength

  var body: some View {
    Form {
      Section {
        TextEditor(text: $draft)
          .frame(minHeight: 160)
      } footer: {
        Text(
          "例: 「です・ます」で書く／箇条書きの記号は「・」にする／読点を多めに打つ。数字・URL・固有名詞の書き方は変えられません。\(Self.limit) 文字まで。文章を整えるときの規則（意味を変えない・話していない内容を足さない）より優先しません。Claude で文章を整えるときの指示に添えて送ります。"
        )
      }
      if saveFailed {
        Text("保存できませんでした。").foregroundStyle(.red)
      }
    }
    .navigationTitle("カスタム指示")
    .toolbar {
      ToolbarItem(placement: .confirmationAction) {
        Button("保存") {
          let store = AppSettingsStore(defaults: .standard)
          var settings = store.load()
          settings.customInstruction = String(draft.prefix(Self.limit))
          do {
            try store.save(settings)
            instruction = settings.customInstruction
            dismiss()
          } catch {
            saveFailed = true
          }
        }
      }
    }
    .onAppear { draft = instruction }
  }
}
