import AppKit
import SwiftUI
import UtterCore

/// 日記の1日を絵にした記念カード（PET-11）。使った量と育成のできごとだけを載せ、話した内容・入力先は載せない
struct PetMemoryCard: Equatable {
  /// カードに描くペット
  struct Pet: Equatable {
    var kind: PetKind
    var custom: CustomPetID?
    var look: PetLook?

    /// 自作のペットは番号しかないので、名前を載せない
    var name: String? {
      custom == nil ? look.map(kind.formName) ?? kind.displayName : nil
    }
  }

  enum Background: CaseIterable {
    case night, grape, forest, cocoa, snow

    var displayName: String {
      switch self {
      case .night: "夜空"
      case .grape: "ぶどう"
      case .forest: "森"
      case .cocoa: "ココア"
      case .snow: "雪"
      }
    }

    var fill: SRGBColor {
      switch self {
      case .night: SRGBColor(0x24324D)
      case .grape: SRGBColor(0x4A3358)
      case .forest: SRGBColor(0x24453A)
      case .cocoa: SRGBColor(0x5A3A2A)
      case .snow: SRGBColor(0xE8EDF5)
      }
    }

    var text: SRGBColor { self == .snow ? SRGBColor(0x1F2937) : SRGBColor(0xFFFFFF) }
  }

  enum Layout: CaseIterable {
    case landscape, square, portrait

    var displayName: String {
      switch self {
      case .landscape: "横長"
      case .square: "正方形"
      case .portrait: "縦長"
      }
    }

    /// 大きさ（pt）。書き出す画像はこの2倍の画素数になる
    var size: CGSize {
      switch self {
      case .landscape: CGSize(width: 600, height: 340)
      case .square: CGSize(width: 480, height: 480)
      case .portrait: CGSize(width: 380, height: 600)
      }
    }
  }

  /// できごとの文。名前を載せないときは、文の中にも名前を入れない
  struct EventText: Equatable {
    let named: String
    let nameless: String

    /// 大事なできごとが「ほか n 件」に隠れないよう、成長・実績・交換の順に並べる。自作のペットは番号しかないので、いつも名前を入れない
    static func texts(of events: [PetEvent], itemName: (PetItem) -> String) -> [EventText] {
      func rank(_ event: PetEvent) -> Int {
        if event.isGrowth { return 0 }
        if case .achievement = event { return 1 }
        return 2
      }
      return (0...2).flatMap { order in events.filter { rank($0) == order } }.map { event in
        EventText(
          named: event.text(
            petName: { CustomPetID(rawValue: $0) == nil ? PetKind(id: $0).displayName : nil },
            itemName: itemName),
          nameless: event.text(petName: { _ in nil }, itemName: itemName))
      }
    }
  }

  let entry: PetDiaryDay
  let pet: Pet
  /// できごとの文
  let eventTexts: [EventText]
  var showsName = true
  var showsAmount = true
  var showsEvents = true
  var background = Background.night
  var layout = Layout.landscape

  /// 載せるできごとの数の上限。残りは「ほか n 件」にする
  static let maximumEvents = 3

  var title: String { "\(entry.day.year)年\(entry.day.diaryTitle)" }

  /// 外せる名前があるか。日記には全ペットのできごとが載るので、描くペットに名前がなくても、できごとの文に入ることがある
  var hasName: Bool {
    pet.name != nil || eventTexts.prefix(Self.maximumEvents).contains { $0.named != $0.nameless }
  }

  /// 一言の下に並べる文。上から順に出す
  var details: [String] {
    var lines: [String] = []
    if showsAmount, entry.inputCount > 0 {
      lines.append("\(entry.characterCount.formatted()) 文字・\(entry.inputCount.formatted()) 回")
    }
    if showsEvents {
      lines += eventTexts.prefix(Self.maximumEvents).map { showsName ? $0.named : $0.nameless }
      if eventTexts.count > Self.maximumEvents {
        lines.append("ほか \(eventTexts.count - Self.maximumEvents) 件")
      }
    }
    return lines
  }

  /// 保存先を選ぶ画面に出すファイル名
  var fileName: String {
    String(format: "utter-%04d-%02d-%02d.png", entry.day.year, entry.day.month, entry.day.day)
  }

  /// 読み上げる文
  var accessibilityText: String {
    ([title, showsName ? pet.name : nil, entry.message].compactMap { $0 } + details)
      .joined(separator: "、")
  }

  /// 書き出す画像（PNG）。描けなければ `nil`
  @MainActor
  func pngData(customPetImages: CustomPetImageCache) -> Data? {
    let renderer = ImageRenderer(
      content: PetMemoryCardView(card: self).environment(\.customPetImages, customPetImages))
    renderer.scale = 2
    return renderer.cgImage.flatMap {
      NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:])
    }
  }
}

/// 記念カードの絵。画像にするので、字の大きさは固定する
struct PetMemoryCardView: View {
  let card: PetMemoryCard

  /// 語の途中で折り返さないよう、文ごとに改行する。幅の狭い縦長では「、」でも改行する
  private var message: String {
    let sentences = card.entry.message.replacing(/。(?=.)/, with: "。\n")
    return card.layout == .portrait ? sentences.replacing("、", with: "、\n") : sentences
  }

  var body: some View {
    let isLandscape = card.layout == .landscape
    let layout =
      isLandscape
      ? AnyLayout(HStackLayout(spacing: 24)) : AnyLayout(VStackLayout(spacing: 16))
    layout {
      VStack(spacing: 8) {
        PetView(
          kind: card.pet.kind, mood: .done, size: card.layout == .portrait ? 220 : 170,
          custom: card.pet.custom, look: card.pet.look, isAnimated: false)
        if card.showsName, let name = card.pet.name {
          Text(name).font(.system(size: 17, weight: .semibold))
        }
      }
      VStack(alignment: isLandscape ? .leading : .center, spacing: 8) {
        Text(card.title).font(.system(size: 15, weight: .medium))
        Text(message)
          .font(.system(size: 21, weight: .bold))
          .fixedSize(horizontal: false, vertical: true)
        ForEach(Array(card.details.enumerated()), id: \.offset) { _, line in
          Text(line)
            .font(.system(size: 14))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
      }
      .multilineTextAlignment(isLandscape ? .leading : .center)
      .frame(maxWidth: .infinity, alignment: isLandscape ? .leading : .center)
    }
    .padding(28)
    .frame(width: card.layout.size.width, height: card.layout.size.height)
    .foregroundStyle(Color(card.background.text))
    .background(Color(card.background.fill))
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(card.accessibilityText)
  }
}
