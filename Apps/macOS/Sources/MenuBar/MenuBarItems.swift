import SwiftUI
import UtterCore
import UtterPersistence

/// メニューの先頭に出すセッションの状態（待機中・録音中など, #197）
struct SessionStatusMenuItem: View {
  @Environment(AppComposition.self) private var composition

  var body: some View {
    Text(MenuBarModel.phaseTitle(composition.session.phase))
  }
}

/// メニューの文体・整形の実行先の切り替え（#197）。
///
/// 表示と保存は `MenuBarModel` が持ち、ここは並べるだけにする。保存先は設定画面と同じ。
/// 入力モード・認識モデルの状態・推定費用はメニューに出さず、設定画面で扱う。
/// 同意のない送信先を選んだら同意の画面を開く（同意がない間は送らない, AC-06）
struct MenuBarSwitchItems: View {
  @Environment(MenuBarModel.self) private var model
  @Environment(\.openWindow) private var openWindow

  var body: some View {
    MenuSection(title: "文体") {
      Picker("文体", selection: refinementModeSelection) {
        ForEach(RefinementModeSetting.allCases, id: \.self) { mode in
          Text(MenuBarModel.refinementModeName(mode)).tag(mode)
        }
      }
      .pickerStyle(.segmented)
      .labelsHidden()
      if let app = model.frontmostApp {
        Text("\(app.name) の自動スタイル: \(model.autoStyle(forBundleID: app.bundleID).label)")
          .font(.caption)
          .foregroundStyle(.secondary)
      }
    }
    MenuSection(title: "整形の実行先") {
      // 選択肢は1行のポップアップにまとめる。選んだときの扱い（同意の案内）はラジオボタンのときと同じ
      Picker("整形の実行先", selection: providerSelection) {
        ForEach(RefinementProviderChoice.allCases) { choice in
          Text(title(of: choice)).tag(choice)
        }
      }
      .pickerStyle(.menu)
      .labelsHidden()
      .frame(maxWidth: .infinity, alignment: .leading)
      Text("Claude・ChatGPT は文字を送信します（同意が必要）")
        .font(.caption)
        .foregroundStyle(.secondary)
      if model.saveFailed {
        Text("設定を保存できませんでした")
          .font(.caption)
          .foregroundStyle(UtterTheme.warningText)
      }
    }
  }

  private var refinementModeSelection: Binding<RefinementModeSetting> {
    Binding(
      get: { model.settings.refinementMode },
      set: { _ = model.select(refinementMode: $0) })
  }

  private var providerSelection: Binding<RefinementProviderChoice> {
    Binding(get: { model.provider }, set: { select($0) })
  }

  private func title(of choice: RefinementProviderChoice) -> String {
    MenuBarModel.providerTitle(choice, hasConsent: model.hasConsent(for: choice))
  }

  private func select(_ choice: RefinementProviderChoice) {
    switch model.select(provider: choice) {
    case .consentRequired:
      // 同意の画面へ案内する。同意はその画面で利用者が行う
      openWindow(id: ConsentSettingsScene.windowID)
      bringToFront()
    case .saved, .saveFailed:
      break
    }
  }
}

/// メニューの区切り。見出しと、その下の内容
struct MenuSection<Content: View>: View {
  let title: String?
  @ViewBuilder let content: Content

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      if let title {
        Text(title)
          .font(.caption.weight(.bold))
          .foregroundStyle(.secondary)
      }
      content
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}
