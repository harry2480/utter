import SwiftUI
import UtterPersistence
import UtteriOSKit

/// 「辞書」のタブ（TXT-03, #298）。「辞書」と「置換」を切り替え、右下の＋で足す。
///
/// 辞書語は Claude への整形に添える（CTX-03 の範囲）。読み（ひらがな）を付けた辞書語は、キーボードの変換の候補にも出す
/// （iOS-IME-05, #285）。辞書語を押すと直せる。置換は端末の中で、整形の前に行う
struct DictionaryTab: View {
  let model: DictionaryScreenModel

  enum Kind: Hashable {
    case terms, replacements
  }

  @State private var kind = Kind.terms
  @State private var isAdding = false
  /// 直している辞書語
  @State private var editingTerm: StoredDictionaryTerm?
  @AppStorage("dictionaryHintDismissed") private var hintDismissed = false

  var body: some View {
    NavigationStack {
      List {
        Section {
          Picker("種類", selection: $kind) {
            Text("辞書").tag(Kind.terms)
            Text("置換").tag(Kind.replacements)
          }
          .pickerStyle(.segmented)
          .listRowBackground(Color.clear)
        }
        if !hintDismissed {
          Section {
            HStack(alignment: .top) {
              Text(hint)
                .font(.system(size: 15))
                .foregroundStyle(Color.utterText)
              Spacer()
              Button {
                hintDismissed = true
              } label: {
                Image(systemName: "xmark").foregroundStyle(Color.utterSecondary)
              }
              .buttonStyle(.plain)
              .accessibilityLabel("説明を閉じる")
            }
          }
        }
        if let error = model.errorMessage {
          Section {
            Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
          }
        }
        switch kind {
        case .terms: termsSection
        case .replacements: replacementsSection
        }
      }
      .utterListStyle()
      .navigationTitle("辞書")
      .overlay(alignment: .bottomTrailing) {
        Button {
          isAdding = true
        } label: {
          Image(systemName: "plus")
            .font(.system(size: 24, weight: .semibold))
            .foregroundStyle(Color.utterOnStrongFill)
            .frame(width: 56, height: 56)
            .background(Color.utterStrongFill, in: Circle())
        }
        .accessibilityLabel(kind == .terms ? "辞書語を足す" : "置換を足す")
        .padding(20)
      }
      .sheet(isPresented: $isAdding) {
        DictionaryAddSheet(model: model, kind: kind)
      }
      .sheet(item: $editingTerm) { term in
        DictionaryAddSheet(model: model, kind: .terms, editing: term)
      }
      .task { await model.load() }
    }
  }

  private var hint: String {
    switch kind {
    case .terms: "用語を足すと、Claude があなたの表記で書きます。"
    case .replacements: "話した言い方を、決まった書き方に置き換えます。置き換えはこの端末の中で行います。"
    }
  }

  @ViewBuilder private var termsSection: some View {
    Section {
      if model.isLoaded, model.terms.isEmpty {
        Text("まだ辞書語はありません。").foregroundStyle(Color.utterSecondary)
      }
      ForEach(model.termEntries, id: \.spelling) { term in
        Button {
          editingTerm = term
        } label: {
          VStack(alignment: .leading, spacing: 2) {
            Text(term.spelling).foregroundStyle(Color.utterText)
            if let reading = term.reading {
              Text(reading).font(.footnote).foregroundStyle(Color.utterSecondary)
            }
          }
        }
        .accessibilityHint("押すと直せます")
      }
      .onDelete { offsets in
        let removed = offsets.map { model.terms[$0] }
        Task { for term in removed { await model.removeTerm(term) } }
      }
    } footer: {
      Text(
        "これらの語を入力したとおりに書きます。辞書語は Claude で整えるときに添えます。読みを付けた語は、キーボードで読みを入れたときの変換の候補にも出ます（キーボードのフルアクセスがオンのとき）。"
      )
    }
  }

  @ViewBuilder private var replacementsSection: some View {
    Section {
      if model.isLoaded, model.rules.isEmpty {
        Text("まだ置換はありません。").foregroundStyle(Color.utterSecondary)
      }
      ForEach(model.rules, id: \.pattern) { rule in
        HStack {
          Text(rule.pattern)
          Image(systemName: "arrow.right").foregroundStyle(Color.utterSecondary)
            .accessibilityLabel("を")
          Text(rule.replacement)
        }
        .accessibilityElement(children: .combine)
      }
      .onDelete { offsets in
        let removed = offsets.map { model.rules[$0].pattern }
        Task { for pattern in removed { await model.removeRule(pattern: pattern) } }
      }
    } footer: {
      Text("置換はこの端末の中で、整える前に行います。")
    }
  }
}

/// 辞書語・置換を足すシート。`editing` を渡すと、その辞書語を直す
private struct DictionaryAddSheet: View {
  let model: DictionaryScreenModel
  let kind: DictionaryTab.Kind
  var editing: StoredDictionaryTerm?
  @Environment(\.dismiss) private var dismiss
  @State private var term = ""
  @State private var reading = ""
  @State private var pattern = ""
  @State private var replacement = ""

  var body: some View {
    NavigationStack {
      Form {
        switch kind {
        case .terms:
          TextField("語（例: Claude Code）", text: $term)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
          Section {
            TextField("読み（ひらがな、任意。例: くろーどこーど）", text: $reading)
              .textInputAutocapitalization(.never)
              .autocorrectionDisabled()
          } footer: {
            Text("読みを付けると、キーボードでその読みを入れたときに変換の候補に出ます。")
          }
        case .replacements:
          TextField("読み（話した言い方）", text: $pattern)
            .textInputAutocapitalization(.never)
          TextField("書き（置き換える書き方）", text: $replacement)
            .textInputAutocapitalization(.never)
        }
        if let error = model.errorMessage {
          Text(error).foregroundStyle(.red)
        }
      }
      .navigationTitle(editing != nil ? "辞書語を直す" : kind == .terms ? "辞書語を足す" : "置換を足す")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("やめる") { dismiss() }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button(editing != nil ? "保存" : "足す") {
            Task {
              let saved =
                if let editing {
                  await model.updateTerm(editing.spelling, spelling: term, reading: reading)
                } else if kind == .terms {
                  await model.addTerm(term, reading: reading)
                } else {
                  await model.addRule(pattern: pattern, replacement: replacement)
                }
              if saved { dismiss() }
            }
          }
        }
      }
      .onAppear {
        if let editing {
          term = editing.spelling
          reading = editing.reading ?? ""
        }
      }
    }
  }
}
