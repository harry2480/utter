import SwiftUI
import UtterCore

/// ペット画面の「日記」（PET-11）。日ごとの様子と、月ごとの振り返りを出す
struct PetDiarySection: View {
  /// 新しい順
  let days: [PetDiaryDay]
  /// 記念カードに描くペット
  let pet: PetMemoryCard.Pet
  let customPets: [CustomPetID]
  let customName: (CustomPetID) -> String

  @State private var showsMemorableOnly = false
  @State private var showsAll = false
  /// 記念カードにする日
  @State private var cardDay: PetDiaryDay?

  /// はじめに出す日数
  private static let shortCount = 5

  var body: some View {
    let entries = showsMemorableOnly ? days.filter(\.isMemorable) : days
    let shown = showsAll ? entries : Array(entries.prefix(Self.shortCount))
    VStack(alignment: .leading, spacing: UtterSpacing.medium) {
      UtterSectionHeader(
        title: "日記", subtitle: "先月から今日までの様子です。ペットを表示している間の、使った量と育成のできごとだけで作り、話した内容は残しません")
      if days.isEmpty {
        caption("先月からの日記はまだありません。ペットを表示して音声入力をすると、その日の様子が残ります")
      } else {
        summaries
        Picker("日記の絞り込み", selection: $showsMemorableOnly) {
          Text("すべて").tag(false)
          Text("大事な日").tag(true)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        if entries.isEmpty {
          caption("大事な日はまだありません。進化・ふ化・レベル・実績のあった日が並びます")
        } else {
          UtterCard {
            ForEach(shown, id: \.day) { entry in
              if entry != shown.first { UtterCardDivider() }
              HStack(spacing: UtterSpacing.medium) {
                row(entry)
                Button("カードにする…") { cardDay = entry }
                  .accessibilityLabel("\(entry.day.diaryTitle)を記念カードにする")
              }
            }
          }
          if entries.count > Self.shortCount {
            Button(showsAll ? "少なく表示" : "\(entries.count) 日分をすべて表示") { showsAll.toggle() }
          }
        }
      }
    }
    .sheet(
      isPresented: Binding(get: { cardDay != nil }, set: { if !$0 { cardDay = nil } })
    ) {
      if let cardDay {
        PetMemoryCardSheet(
          card: PetMemoryCard(
            entry: cardDay, pet: pet,
            eventTexts: PetMemoryCard.EventText.texts(of: cardDay.events, itemName: \.displayName)),
          close: { self.cardDay = nil })
      }
    }
  }

  @ViewBuilder private var summaries: some View {
    let months = PetMonthSummary.summaries(of: days)
    if !months.isEmpty {
      UtterCard {
        ForEach(months) { month in
          if month != months.first { UtterCardDivider() }
          UtterValueRow(
            title: "\(month.month)月の振り返り",
            detail: "\(month.dayCount) 日・\(month.inputCount.formatted()) 回。"
              + "いちばん話した日は \(month.bestDay.day.diaryTitle)"
              + "（\(month.bestDay.characterCount.formatted()) 文字）",
            value: "\(month.characterCount.formatted()) 文字")
        }
      }
    }
  }

  private func row(_ entry: PetDiaryDay) -> some View {
    VStack(alignment: .leading, spacing: UtterSpacing.extraSmall) {
      HStack(alignment: .firstTextBaseline) {
        Text(entry.day.diaryTitle).foregroundStyle(UtterTheme.windowText)
        Spacer()
        Text(
          entry.inputCount > 0
            ? "\(entry.characterCount.formatted()) 文字・\(entry.inputCount.formatted()) 回"
            : "音声入力なし"
        )
        .font(UtterTypography.caption)
        .foregroundStyle(UtterTheme.windowSecondaryText)
      }
      Text("「\(entry.message)」").foregroundStyle(UtterTheme.windowText)
      ForEach(Array(entry.events.enumerated()), id: \.offset) { _, event in
        Label {
          Text(text(event))
        } icon: {
          Image(systemName: event.symbol).accessibilityHidden(true)
        }
        .font(UtterTypography.caption)
        .foregroundStyle(UtterTheme.windowSecondaryText)
      }
    }
    .font(UtterTypography.rowTitle)
    .padding(.vertical, UtterSpacing.small)
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .combine)
  }

  private func text(_ event: PetEvent) -> String {
    event.text(
      petName: { PetEvent.petName($0, customPets: customPets, customName: customName) },
      itemName: \.displayName)
  }

  private func caption(_ text: String) -> some View {
    Text(text)
      .font(UtterTypography.caption)
      .foregroundStyle(UtterTheme.windowSecondaryText)
  }
}

extension PetEvent {
  fileprivate var symbol: String {
    switch self {
    case .reachedLevel: "arrow.up.circle"
    case .evolved: "sparkles"
    case .hatched: "heart"
    case .achievement: "medal"
    case .item: "tshirt"
    case .furniture: "sofa"
    case .season: "gift"
    }
  }
}
