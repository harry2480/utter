import SwiftUI
import UtterPersistence
import UtteriOSKit

/// 「キーボード」の文字入力の設定（iOS-IME-04・07, iAC-15, #283）。入力方式の既定・ライブ変換・学習・「学習を消す」
struct KeyboardInputSettingsView: View {
  let model: KeyboardInputSettingsModel
  @State private var isConfirmingReset = false

  var body: some View {
    Form {
      if !model.isAvailable {
        Section {
          Text(
            "App Group を使えない（未設定、または署名の不備）ため、キーボードと設定を共有できません。キーボードは既定の設定（ライブ変換オン・学習オフ。入力方式はキーボードの上の行で選んだ方式、選んでいなければフリック）で動きます。"
          )
        }
      }
      Section {
        // 今の値を選び直したときも保存し直す（キーボード上で選んだ方式より本体アプリの設定を使わせる）ため、
        // 選び直しを伝えない Picker ではなく、行のボタンにする
        ForEach(KeyboardInputStyle.allCases, id: \.self) { style in
          inputStyleRow(style)
        }
      } header: {
        Text("入力方式")
      } footer: {
        Text(
          "キーボードを開いたときの日本語の配列です（英字もこれに合わせ、ローマ字なら QWERTY になります）。キーボードの上の行のボタンでも切り替えられ、後から変えたほうを使います。ここで今の方式を選び直すと、キーボードで選んだ方式よりこちらを使います。"
        )
      }
      Section {
        Toggle(
          "ライブ変換",
          isOn: Binding(
            get: { model.settings.liveConversion }, set: { model.setLiveConversion($0) })
        )
        .tint(Color.utterAccent)
      } header: {
        Text("文字入力")
      } footer: {
        Text("ライブ変換は、入力中の文字を自動で変換します。")
      }
      Section {
        Toggle(
          "学習する",
          isOn: Binding(
            get: { model.settings.learningEnabled }, set: { model.setLearningEnabled($0) })
        )
        .tint(Color.utterAccent)
        Button("学習を消す", role: .destructive) { isConfirmingReset = true }
        if model.learningResetRequested {
          Text("学習を消す指示を保存しました。")
            .foregroundStyle(.secondary)
        }
      } header: {
        Text("学習")
      } footer: {
        Text(
          "学習は、選んだ候補で次からの並びを変えます。既定はオフで、オンのときだけキーボードの中（この iPhone の中だけ）に保存し、本体アプリとの共有場所には置きません。オフにすると学習を使いません（データは消えません）。キーボードのフルアクセスがオフのときは設定を読めないため、既定の設定（入力方式はキーボードの上の行で選んだ方式）で入力して学習しません。そのとき学習のデータは残り、「学習を消す」も次に設定を読めたときに実行します。"
        )
      }
      if model.loadFailed {
        Section {
          Text("保存済みの設定を読めませんでした。表示している値は保存済みのものと違うことがあります。変えると、表示している値で保存し直します。")
            .foregroundStyle(.red)
        }
      }
      if model.saveFailed {
        Section {
          Text("設定を保存できませんでした。もう一度お試しください。").foregroundStyle(.red)
        }
      }
    }
    .disabled(!model.isAvailable)
    .navigationTitle("文字入力")
    .onAppear { model.reload() }
    .confirmationDialog(
      "学習を消しますか？", isPresented: $isConfirmingReset, titleVisibility: .visible
    ) {
      Button("学習を消す", role: .destructive) { model.resetLearning() }
    } message: {
      Text("キーボードが選んだ候補から覚えた並びを消します。元に戻せません。")
    }
  }

  /// 入力方式の1行。選んでいる方式に印を付ける
  private func inputStyleRow(_ style: KeyboardInputStyle) -> some View {
    let selected = model.settings.inputStyle == style
    return Button {
      model.setInputStyle(style)
    } label: {
      HStack {
        Text(Self.inputStyleName(style)).foregroundStyle(Color.primary)
        Spacer()
        if selected {
          Image(systemName: "checkmark").foregroundStyle(Color.utterAccent)
        }
      }
      .contentShape(Rectangle())
    }
    .accessibilityAddTraits(selected ? .isSelected : [])
  }

  private static func inputStyleName(_ style: KeyboardInputStyle) -> String {
    switch style {
    case .flick: "フリック"
    case .roman: "ローマ字"
    }
  }
}
