import PhotosUI
import SwiftUI
import UIKit
import UtterPersistence
import UtteriOSKit

// 設定 > キーボード の「カスタムタブ」と「着せ替え」（iOS-IME-06, iAC-17, #284）。
// 作ったものは App Group に書き、キーボードは表示のたびに読む。プレビューはキーの配置と色だけで、変換しない。
// 共有のための通信（読み込み・公開）はない

/// App Group がない・読めない・保存できないときの案内
private struct KeyboardCustomizationStatus: View {
  let model: KeyboardCustomizationModel

  var body: some View {
    if !model.isAvailable {
      Section {
        Text("App Group を使えない（未設定、または署名の不備）ため、キーボードと共有できません。")
      }
    }
    if model.isLocked {
      Section {
        Text("保存済みの内容を今は読めないため、変えられません。iPhone のロックを解除してから開き直してください。")
          .foregroundStyle(.red)
      }
    } else if model.loadFailed {
      Section {
        Text("保存済みの内容を読めませんでした。表示している内容は保存済みのものと違うことがあります。変えると、表示している内容で保存し直します。")
          .foregroundStyle(.red)
      }
    }
    if model.saveFailed {
      Section {
        Text("保存できませんでした。もう一度お試しください。").foregroundStyle(.red)
      }
    }
  }
}

// MARK: - カスタムタブ

/// カスタムタブの一覧
struct CustomTabListView: View {
  let model: KeyboardCustomizationModel
  @State private var editingTabID: UUID?

  var body: some View {
    List {
      KeyboardCustomizationStatus(model: model)
      Section {
        if model.customization.tabs.isEmpty {
          Text("まだカスタムタブはありません。").foregroundStyle(Color.utterSecondary)
        }
        ForEach(model.customization.tabs) { tab in
          NavigationLink {
            CustomTabEditView(model: model, tabID: tab.id)
          } label: {
            VStack(alignment: .leading, spacing: 2) {
              Text(tab.displayName)
              Text("\(tab.rowCount) 行 × \(tab.columnCount) 列")
                .font(.footnote).foregroundStyle(Color.utterSecondary)
            }
          }
        }
        .onDelete { model.removeTabs(at: $0) }
        .onMove { model.moveTabs(from: $0, to: $1) }
      } footer: {
        Text(
          "作ったタブは、キーボードの文字の面のタブバーに並びます（キーボードのフルアクセスがオンのとき）。キーには、文字を入れる・消す・空白・改行・カーソルの移動・「あいう」へ戻るを割り当てられます。"
        )
      }
    }
    .disabled(!model.isAvailable || model.isLocked)
    .navigationTitle("カスタムタブ")
    .navigationDestination(item: $editingTabID) { id in
      CustomTabEditView(model: model, tabID: id)
    }
    .toolbar {
      ToolbarItem(placement: .primaryAction) {
        Button {
          editingTabID = model.addTab(name: "タブ \(model.customization.tabs.count + 1)")?.id
        } label: {
          Image(systemName: "plus")
        }
        .accessibilityLabel("タブを足す")
        .disabled(!model.isAvailable)
      }
      ToolbarItem(placement: .secondaryAction) {
        EditButton()
      }
    }
    .onAppear { model.reload() }
  }
}

/// カスタムタブの編集。名前は入力の手を止めたとき・画面を離れるときに、大きさとキーは変えるたびに保存する
struct CustomTabEditView: View {
  let model: KeyboardCustomizationModel
  let tabID: UUID
  @State private var editingKey: EditingKeyIndex?
  @State private var nameDraft: String?
  @State private var nameSave: Task<Void, Never>?

  private var tab: KeyboardCustomTab? {
    model.customization.tabs.first { $0.id == tabID }
  }

  var body: some View {
    Form {
      if let tab {
        Section {
          TextField(
            "タブの名前",
            text: Binding(
              get: { nameDraft ?? tab.name },
              set: { name in
                nameDraft = name
                scheduleNameSave()
              }))
          Stepper(
            "行: \(tab.rowCount)",
            value: Binding(
              get: { tab.rowCount },
              set: { rows in
                guard let current = self.tab else { return }
                model.updateTab(current.resized(rowCount: rows, columnCount: current.columnCount))
              }),
            in: KeyboardCustomTab.rowRange)
          Stepper(
            "列: \(tab.columnCount)",
            value: Binding(
              get: { tab.columnCount },
              set: { columns in
                guard let current = self.tab else { return }
                model.updateTab(current.resized(rowCount: current.rowCount, columnCount: columns))
              }),
            in: KeyboardCustomTab.columnRange)
        } footer: {
          Text("行・列を減らすと、はみ出したキーは消えます。")
        }
        Section {
          CustomTabPreview(tab: tab, theme: model.customization.selectedTheme) { index in
            editingKey = EditingKeyIndex(index: index)
          }
          .listRowInsets(EdgeInsets())
        } header: {
          Text("キー")
        } footer: {
          Text("キーを押すと、働きと入れる文字を変えられます。プレビューはキーの配置だけで、変換しません。")
        }
        KeyboardCustomizationStatus(model: model)
      } else {
        Text("このタブは消されました。").foregroundStyle(Color.utterSecondary)
      }
    }
    .disabled(model.isLocked)
    .navigationTitle(tab?.displayName ?? "カスタムタブ")
    .navigationBarTitleDisplayMode(.inline)
    .onDisappear { saveName() }
    .sheet(item: $editingKey) { editing in
      let index = editing.index
      if let tab, tab.keys.indices.contains(index) {
        CustomKeyEditView(key: tab.keys[index]) { key in
          guard let current = self.tab, current.keys.indices.contains(index) else { return false }
          var edited = current
          edited.keys[index] = key
          return model.updateTab(edited)
        }
      }
    }
  }

  /// 入力の手を止めてから保存する（1文字ごとにファイルを書かない）
  private func scheduleNameSave() {
    nameSave?.cancel()
    nameSave = Task {
      try? await Task.sleep(for: .milliseconds(500))
      guard !Task.isCancelled else { return }
      saveName()
    }
  }

  private func saveName() {
    nameSave?.cancel()
    guard let nameDraft, var current = tab, current.name != nameDraft else { return }
    current.name = nameDraft
    // 保存できなければ、入力中の名前を捨てて保存済みの名前に戻す（画面の値を保存済みと食い違わせない）
    if !model.updateTab(current) { self.nameDraft = nil }
  }
}

/// 編集しているキーの位置（シートを出すため）
struct EditingKeyIndex: Identifiable {
  let index: Int
  var id: Int { index }
}

/// タブのキーの配置のプレビュー（変換しない）
struct CustomTabPreview: View {
  let tab: KeyboardCustomTab
  let theme: KeyboardTheme?
  /// 背景の画像の上に重ねるとき（背景の色を塗らない。キーボードも背景画像があるときは背景の色を塗らない）
  var drawsBackgroundColor = true
  var onTapKey: ((Int) -> Void)?

  var body: some View {
    let colors = KeyboardPreviewColors(theme: theme)
    VStack(spacing: 6) {
      ForEach(0..<tab.rowCount, id: \.self) { row in
        HStack(spacing: 6) {
          ForEach(0..<tab.columnCount, id: \.self) { column in
            let index = row * tab.columnCount + column
            let key = tab.keys[index]
            Button {
              onTapKey?(index)
            } label: {
              KeyPreviewCell(key: key, colors: colors)
            }
            .buttonStyle(.plain)
            .disabled(onTapKey == nil)
            .accessibilityLabel(
              key.kind == .empty ? "空のキー \(row + 1) 行 \(column + 1) 列" : key.displayLabel)
          }
        }
      }
    }
    .padding(8)
    .background(drawsBackgroundColor ? colors.background : .clear)
  }
}

private struct KeyPreviewCell: View {
  let key: KeyboardCustomKey
  let colors: KeyboardPreviewColors

  var body: some View {
    ZStack {
      RoundedRectangle(cornerRadius: 5)
        .fill(fill)
        .overlay {
          if key.kind == .empty {
            RoundedRectangle(cornerRadius: 5)
              .strokeBorder(colors.text.opacity(0.3), style: StrokeStyle(lineWidth: 1, dash: [3]))
          }
        }
      Text(key.displayLabel)
        .font(.system(size: 16))
        .foregroundStyle(colors.text)
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        .padding(.horizontal, 2)
    }
    .frame(height: 42)
    .frame(maxWidth: .infinity)
  }

  private var fill: Color {
    switch key.kind {
    case .empty: .clear
    case .input: colors.key
    default: colors.specialKey
    }
  }
}

/// キーの編集
struct CustomKeyEditView: View {
  @State private var key: KeyboardCustomKey
  /// 保存する。保存できたかを返す
  let onSave: (KeyboardCustomKey) -> Bool
  @State private var saveFailed = false
  @Environment(\.dismiss) private var dismiss

  init(key: KeyboardCustomKey, onSave: @escaping (KeyboardCustomKey) -> Bool) {
    _key = State(initialValue: key)
    self.onSave = onSave
  }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          Picker("働き", selection: $key.kind) {
            ForEach(KeyboardCustomKey.Kind.allCases, id: \.self) { kind in
              Text(Self.title(of: kind)).tag(kind)
            }
          }
          // 改行キーは azooKey のキー（入力欄に合わせて表示が変わる）を使うため、表示名を変えられない
          if key.kind != .empty, key.kind != .enter {
            TextField("キーに出す文字（空なら既定）", text: $key.label)
              .textInputAutocapitalization(.never)
              .autocorrectionDisabled()
          }
          if key.kind == .input {
            TextField("入れる文字", text: $key.input)
              .textInputAutocapitalization(.never)
              .autocorrectionDisabled()
          }
        }
        if key.kind == .input {
          Section {
            ForEach(KeyboardCustomKey.FlickDirection.allCases, id: \.self) { direction in
              TextField(
                Self.title(of: direction),
                text: Binding(
                  get: { key.flicks[direction]?.input ?? "" },
                  set: { input in
                    key.flicks[direction] = input.isEmpty ? nil : .init(input: input)
                  })
              )
              .textInputAutocapitalization(.never)
              .autocorrectionDisabled()
            }
          } header: {
            Text("フリック")
          } footer: {
            Text("キーを各方向にはじいたときに入れる文字です。空なら何もしません。")
          }
        }
        if saveFailed {
          Section {
            Text("保存できませんでした。もう一度お試しください。").foregroundStyle(.red)
          }
        }
      }
      .navigationTitle("キー")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("やめる") { dismiss() }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button("保存") {
            // 保存できたときだけ閉じる。できなければ編集中の内容を残して、もう一度保存できるようにする
            saveFailed = !onSave(key)
            if !saveFailed { dismiss() }
          }
        }
      }
    }
  }

  static func title(of kind: KeyboardCustomKey.Kind) -> String {
    switch kind {
    case .empty: "なし（空き）"
    case .input: "文字を入れる"
    case .delete: "1文字消す"
    case .space: "空白"
    case .enter: "改行・確定"
    case .cursorLeft: "カーソルを左へ"
    case .cursorRight: "カーソルを右へ"
    case .backToJapanese: "「あいう」へ戻る"
    }
  }

  static func title(of direction: KeyboardCustomKey.FlickDirection) -> String {
    switch direction {
    case .left: "左"
    case .top: "上"
    case .right: "右"
    case .bottom: "下"
    }
  }
}

// MARK: - 着せ替え

/// 着せ替えの一覧と、使うものの選択
struct KeyboardThemeListView: View {
  let model: KeyboardCustomizationModel
  @State private var editingThemeID: UUID?

  var body: some View {
    List {
      KeyboardCustomizationStatus(model: model)
      Section {
        Picker(
          "使う着せ替え",
          selection: Binding(
            get: { model.customization.selectedThemeID },
            set: { model.selectTheme($0) })
        ) {
          Text("既定").tag(UUID?.none)
          ForEach(model.customization.themes) { theme in
            Text(theme.displayName).tag(UUID?.some(theme.id))
          }
        }
      } footer: {
        Text("キーボードの文字の面の色と背景を変えます（キーボードのフルアクセスがオンのとき）。")
      }
      Section {
        ForEach(model.customization.themes) { theme in
          NavigationLink {
            KeyboardThemeEditView(model: model, themeID: theme.id)
          } label: {
            HStack {
              ThemeSwatch(theme: theme)
              Text(theme.displayName)
            }
          }
        }
        .onDelete { model.removeThemes(at: $0) }
      } header: {
        Text("作った着せ替え")
      }
    }
    .disabled(!model.isAvailable || model.isLocked)
    .navigationTitle("着せ替え")
    .navigationDestination(item: $editingThemeID) { id in
      KeyboardThemeEditView(model: model, themeID: id)
    }
    .toolbar {
      ToolbarItem(placement: .primaryAction) {
        Button {
          editingThemeID =
            model.addTheme(name: "着せ替え \(model.customization.themes.count + 1)")?.id
        } label: {
          Image(systemName: "plus")
        }
        .accessibilityLabel("着せ替えを足す")
        .disabled(!model.isAvailable)
      }
    }
    .onAppear { model.reload() }
  }
}

private struct ThemeSwatch: View {
  let theme: KeyboardTheme

  var body: some View {
    let colors = KeyboardPreviewColors(theme: theme)
    HStack(spacing: 2) {
      RoundedRectangle(cornerRadius: 3).fill(colors.key)
      RoundedRectangle(cornerRadius: 3).fill(colors.specialKey)
    }
    .padding(3)
    .frame(width: 36, height: 22)
    .background(colors.background, in: RoundedRectangle(cornerRadius: 4))
    .accessibilityHidden(true)
  }
}

/// 着せ替えの編集。名前と色は手を止めたとき・画面を離れるときに、背景画像は選ぶたびに保存する
struct KeyboardThemeEditView: View {
  let model: KeyboardCustomizationModel
  let themeID: UUID
  /// 編集中の値（色を動かしている間はファイルに書かない）
  @State private var draft: KeyboardTheme?
  @State private var pendingSave: Task<Void, Never>?
  @State private var pickedPhoto: PhotosPickerItem?
  @State private var photoImport: Task<Void, Never>?
  @State private var imageFailed = false
  /// プレビューの背景画像（ファイル名が変わったときだけ読み直す）
  @State private var previewImage: UIImage?

  private var savedTheme: KeyboardTheme? {
    model.customization.themes.first { $0.id == themeID }
  }

  var body: some View {
    Form {
      if let theme = draft ?? savedTheme {
        Section {
          KeyboardThemePreview(theme: theme, image: previewImage)
            .listRowInsets(EdgeInsets())
        } footer: {
          Text("プレビューは色と配置だけで、変換しません。")
        }
        Section {
          TextField("名前", text: binding(\.name))
          ColorPicker("背景", selection: colorBinding(\.backgroundColor))
          ColorPicker("文字のキー", selection: colorBinding(\.keyColor))
          ColorPicker("削除・改行などのキー", selection: colorBinding(\.specialKeyColor))
          ColorPicker("キーの文字", selection: colorBinding(\.textColor))
        }
        Section {
          PhotosPicker(
            theme.backgroundImageFileName == nil ? "背景の画像を選ぶ" : "背景の画像を選び直す",
            selection: $pickedPhoto, matching: .images)
          if theme.backgroundImageFileName != nil {
            Button("背景の画像を外す", role: .destructive) {
              // 取り込み中の写真が後から背景に戻らないよう、取り込みをやめる
              photoImport?.cancel()
              pickedPhoto = nil
              edit { $0.backgroundImageFileName = nil }
              saveNow()
            }
          }
          if imageFailed {
            Text("画像を取り込めませんでした。").foregroundStyle(.red)
          }
        } footer: {
          Text("画像は縮めてこの iPhone の中（本体アプリとキーボードの共有場所）に置き、どこにも送りません。")
        }
        KeyboardCustomizationStatus(model: model)
      } else {
        Text("この着せ替えは消されました。").foregroundStyle(Color.utterSecondary)
      }
    }
    .disabled(model.isLocked)
    .navigationTitle((draft ?? savedTheme)?.displayName ?? "着せ替え")
    .navigationBarTitleDisplayMode(.inline)
    .onAppear { draft = savedTheme }
    .onDisappear {
      saveNow()
      photoImport?.cancel()
    }
    .task(id: (draft ?? savedTheme)?.backgroundImageFileName) {
      let name = (draft ?? savedTheme)?.backgroundImageFileName
      let data = name.flatMap(model.backgroundImageData(fileName:))
      previewImage = await Task.detached { data.flatMap(UIImage.init(data:)) }.value
    }
    .onChange(of: pickedPhoto) { _, item in
      guard let item else { return }
      // 前に選んだ写真の取り込みはやめ、最後に選んだものを使う
      photoImport?.cancel()
      photoImport = Task { await importPhoto(item) }
    }
  }

  private func edit(_ change: (inout KeyboardTheme) -> Void) {
    guard var theme = draft ?? savedTheme else { return }
    change(&theme)
    draft = theme
  }

  private func binding(_ path: WritableKeyPath<KeyboardTheme, String>) -> Binding<String> {
    Binding(
      get: { (draft ?? savedTheme)?[keyPath: path] ?? "" },
      set: { value in
        edit { $0[keyPath: path] = value }
        scheduleSave()
      })
  }

  private func colorBinding(_ path: WritableKeyPath<KeyboardTheme, KeyboardTheme.Color>)
    -> Binding<Color>
  {
    Binding(
      get: { (draft ?? savedTheme).map { Color($0[keyPath: path]) } ?? .clear },
      set: { value in
        edit { $0[keyPath: path] = KeyboardTheme.Color(value) }
        scheduleSave()
      })
  }

  /// 手を止めてから保存する（色を動かしている間・1文字ごとにファイルを書かない）
  private func scheduleSave() {
    pendingSave?.cancel()
    pendingSave = Task {
      try? await Task.sleep(for: .milliseconds(500))
      guard !Task.isCancelled else { return }
      saveNow()
    }
  }

  private func saveNow() {
    pendingSave?.cancel()
    guard let draft, draft != savedTheme else { return }
    // 保存できなければ、編集中の値を捨てて保存済みの値に戻す（画面の値を保存済みと食い違わせない）
    if !model.updateTheme(draft) { self.draft = savedTheme }
  }

  /// 選んだ写真を縮めて JPEG にし、背景に使う
  private func importPhoto(_ item: PhotosPickerItem) async {
    imageFailed = false
    let data = try? await item.loadTransferable(type: Data.self)
    let jpeg = await Task.detached { data.flatMap(Self.backgroundJPEG(from:)) }.value
    guard !Task.isCancelled else { return }
    pickedPhoto = nil
    guard let jpeg, let name = model.saveBackgroundImage(jpeg) else {
      imageFailed = true
      return
    }
    edit { $0.backgroundImageFileName = name }
    saveNow()
  }

  /// 長い辺を 1200 ピクセルまでに縮めた JPEG
  nonisolated private static func backgroundJPEG(from data: Data) -> Data? {
    guard let image = UIImage(data: data) else { return nil }
    let longest = max(image.size.width, image.size.height)
    guard longest > 0 else { return nil }
    let scale = min(1, 1200 / longest)
    let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in
      image.draw(in: CGRect(origin: .zero, size: size))
    }
    return resized.jpegData(compressionQuality: 0.8)
  }
}

/// 着せ替えのプレビュー（キーの並びの見本。変換しない）
struct KeyboardThemePreview: View {
  let theme: KeyboardTheme
  let image: UIImage?

  private static let sample = KeyboardCustomTab(
    name: "見本", rowCount: 3, columnCount: 4,
    keys: [
      .input("あ"), .input("か"), .input("さ"), .init(kind: .delete),
      .input("た"), .input("な"), .input("は"), .init(kind: .space),
      .input("ま"), .input("や"), .input("ら"), .init(kind: .enter),
    ])

  var body: some View {
    CustomTabPreview(tab: Self.sample, theme: theme, drawsBackgroundColor: image == nil)
      .background {
        if let image {
          Image(uiImage: image).resizable().scaledToFill()
        }
      }
      .clipped()
  }
}

/// プレビューの色。着せ替えがなければ既定に近い色
struct KeyboardPreviewColors {
  let background: Color
  let key: Color
  let specialKey: Color
  let text: Color

  init(theme: KeyboardTheme?) {
    let theme = theme ?? KeyboardTheme(name: "")
    background = Color(theme.backgroundColor)
    key = Color(theme.keyColor)
    specialKey = Color(theme.specialKeyColor)
    text = Color(theme.textColor)
  }
}

extension Color {
  init(_ color: KeyboardTheme.Color) {
    self.init(
      .sRGB, red: color.red, green: color.green, blue: color.blue, opacity: color.opacity)
  }
}

extension KeyboardTheme.Color {
  init(_ color: Color) {
    // 広色域（Display P3）の色も sRGB に直してから成分を取る（0〜1 を超えて色相がずれないように）
    let cgColor = UIColor(color).cgColor
    let srgb =
      CGColorSpace(name: CGColorSpace.sRGB).flatMap {
        cgColor.converted(to: $0, intent: .relativeColorimetric, options: nil)
      } ?? cgColor
    let components = srgb.components ?? []
    if components.count >= 4 {
      self.init(
        red: Double(components[0]), green: Double(components[1]), blue: Double(components[2]),
        opacity: Double(components[3]))
    } else if components.count == 2 {
      self.init(
        red: Double(components[0]), green: Double(components[0]), blue: Double(components[0]),
        opacity: Double(components[1]))
    } else {
      self.init(red: 0, green: 0, blue: 0)
    }
  }
}
