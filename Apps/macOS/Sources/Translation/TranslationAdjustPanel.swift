import SwiftUI
import UtterPersistence

/// 翻訳ウィンドウの調整パネル（TRN-16）。下の入力欄の左の調整アイコンで、入力欄の上に小さく開く。
///
/// AI モデル（高速・高精度）・翻訳スタイル（直訳・自然）・ヨミガナ・Enter キーで送信を選び、「その他の設定」で設定画面の翻訳タブを開く。
/// 値は設定画面の翻訳タブと同じものを保存し、次の翻訳から使う。いま出ている訳案は言い直さない。
/// 「センシティブ用モデル」は何のモデルを呼ぶかが決まっていないため、説明だけを出し、選べない（押して変わるものを置かない）
struct TranslationAdjustPanel: View {
  let options: TranslationAdjustOptions
  let choose: (TranslationAdjustOptions) -> Void
  let openSettings: () -> Void

  /// 画面の案の説明文（センシティブ用モデル）
  static let sensitiveModelDescription =
    "過激な表現など、通常モデルでは翻訳が止まりやすい文章向けです。すべての内容を翻訳できるとは限りません。"

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      label("AIモデル")
      Picker("AIモデル", selection: binding(\.modelTier)) {
        ForEach(TranslationModelTier.allCases, id: \.self) { tier in
          Text(TranslationMessage.name(of: tier)).tag(tier)
        }
      }
      .pickerStyle(.segmented)
      .labelsHidden()
      sensitiveModel
      label("翻訳スタイル")
        .padding(.top, 4)
      Picker("翻訳スタイル", selection: binding(\.style)) {
        // 画面の案の並び（直訳・自然）
        ForEach(TranslationStyleChoice.allCases, id: \.self) { style in
          Text(TranslationMessage.name(of: style)).tag(style)
        }
      }
      .pickerStyle(.segmented)
      .labelsHidden()
      divider
      HStack {
        VStack(alignment: .leading, spacing: 2) {
          Text("ヨミガナ").font(.callout.weight(.bold))
          Text("日本語の訳文に付けます。置き換え・コピーには入れません")
            .font(.caption)
            .foregroundStyle(UtterTheme.translationSecondaryText)
        }
        Spacer(minLength: 8)
        Picker("ヨミガナ", selection: binding(\.reading)) {
          ForEach(TranslationReadingChoice.allCases, id: \.self) { reading in
            Text(TranslationMessage.name(of: reading)).tag(reading)
          }
        }
        .labelsHidden()
        .fixedSize()
      }
      divider
      Toggle(isOn: binding(\.sendsOnEnter)) {
        VStack(alignment: .leading, spacing: 2) {
          Text("Enterキーで送信").font(.callout.weight(.bold))
          Text(options.sendsOnEnter ? "Shift + Enterで改行" : "Enterで改行・Shift + Enterで送信")
            .font(.caption)
            .foregroundStyle(UtterTheme.translationSecondaryText)
        }
      }
      .toggleStyle(.switch)
      divider
      Button(action: openSettings) {
        HStack {
          Text("その他の設定")
          Spacer()
          Image(systemName: "chevron.right")
            .font(.caption)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .foregroundStyle(UtterTheme.translationSecondaryText)
      .help("設定画面の翻訳タブを開く")
      Text("選んだ値は、次の翻訳から使います。いま出ている訳案は変わりません。")
        .font(.caption)
        .foregroundStyle(UtterTheme.translationSecondaryText)
        .fixedSize(horizontal: false, vertical: true)
    }
    .font(.callout)
    .padding(14)
    .frame(width: 340, alignment: .leading)
    .background(UtterTheme.translationCard, in: RoundedRectangle(cornerRadius: 22))
    .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(UtterTheme.translationStroke))
    .shadow(color: .black.opacity(0.35), radius: 22, y: 10)
    .accessibilityElement(children: .contain)
    .accessibilityLabel("調整")
  }

  /// センシティブ用モデル。呼ぶモデルが決まるまでは、説明だけを出して選べない形にする
  private var sensitiveModel: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 6) {
        Text("センシティブ用モデルを使う")
        Text("準備中")
          .font(.caption2.weight(.semibold))
          .padding(.horizontal, 6)
          .padding(.vertical, 1)
          .overlay(Capsule().strokeBorder(UtterTheme.translationStroke))
      }
      Text(Self.sensitiveModelDescription + "まだ選べません。")
        .font(.caption)
        .fixedSize(horizontal: false, vertical: true)
    }
    .foregroundStyle(UtterTheme.translationSecondaryText)
    .accessibilityElement(children: .combine)
  }

  private var divider: some View {
    Rectangle()
      .fill(UtterTheme.translationStroke)
      .frame(height: 1)
      .accessibilityHidden(true)
  }

  private func label(_ text: String) -> some View {
    Text(text)
      .font(.caption.weight(.semibold))
      .foregroundStyle(UtterTheme.translationSecondaryText)
  }

  /// 1つの項目を選び直したら、ほかの項目はそのままで保存する
  private func binding<Value>(_ keyPath: WritableKeyPath<TranslationAdjustOptions, Value>)
    -> Binding<Value>
  {
    Binding(
      get: { options[keyPath: keyPath] },
      set: { value in
        var updated = options
        updated[keyPath: keyPath] = value
        choose(updated)
      })
  }
}
