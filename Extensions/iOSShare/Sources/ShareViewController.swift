import SwiftUI
import UIKit
import UniformTypeIdentifiers
import UtterPersistence

/// 共有メニューの「utter で翻訳」（iTRN-15）。他のアプリで選んだ文か画像を受け取り、App Group に期限付きで置いて本体アプリの翻訳タブへ渡す。
///
/// 共有拡張はテキストか画像1枚だけを受け取り（両方あればテキスト。画像の文字は本体アプリが端末の中で読み取る）、Claude への送信・API キー・同意の確認・マイクを持たない（送る前の確認は本体アプリが行う）。
/// 本体アプリは公開 API（`OpenURLAction`。自アプリの URL スキームで、URL には受け渡しの ID だけを入れる）で開く。
/// 開けない環境では「utter を開くと翻訳タブに入っています」と案内する。非公開 API・responder chain の `openURL` は使わない
final class ShareViewController: UIViewController {
  private let state = ShareState()

  override func viewDidLoad() {
    super.viewDidLoad()
    let host = UIHostingController(
      rootView: ShareView(state: state) { [weak self] in
        // 受け取っている途中に閉じたら、受け渡しを置かない
        self?.state.isClosed = true
        self?.extensionContext?.completeRequest(returningItems: nil)
      })
    addChild(host)
    host.view.frame = view.bounds
    host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    view.addSubview(host.view)
    host.didMove(toParent: self)
    Task { await receive() }
  }

  private func receive() async {
    let configuration = ShareConfiguration(bundle: .main)
    guard let groupID = configuration.appGroupID,
      let store = TranslationShareHandoffStore(groupIdentifier: groupID)
    else {
      state.phase = .failed("共有から翻訳を使えない設定です。")
      return
    }
    let shared: Shared
    if let text = await Self.sharedText(in: extensionContext) {
      shared = .text(text)
    } else if let image = await Self.sharedImage(in: extensionContext) {
      shared = .image(image)
    } else {
      state.phase = .failed("共有された文・画像を読み取れませんでした。")
      return
    }
    guard !state.isClosed else { return }
    do {
      let id =
        switch shared {
        case .text(let text): try store.save(text, now: Date())
        case .image(let data): try store.saveImage(data, now: Date())
        }
      state.phase = .saved(
        configuration.urlScheme.flatMap {
          HostAppLaunchRequest.translateSharedURL(scheme: $0, handoffID: id)
        })
    } catch .tooLong {
      state.phase = .failed(
        "文が長すぎるため渡しませんでした（\(TranslationShareHandoffStore.maxCharacters)文字まで）。")
    } catch .imageTooLarge {
      state.phase = .failed("画像が大きすぎるため渡しませんでした（30MBまで）。")
    } catch .empty {
      state.phase = .failed("共有された文・画像が空でした。")
    } catch {
      state.phase = .failed("受け渡しの準備ができませんでした。")
    }
  }

  private enum Shared {
    case text(String)
    case image(Data)
  }

  /// 共有された最初の画像を、元の形式のデータのまま読む（Vision がそのまま読める）
  private static func sharedImage(in context: NSExtensionContext?) async -> Data? {
    let providers =
      (context?.inputItems as? [NSExtensionItem])?.flatMap { $0.attachments ?? [] } ?? []
    guard
      let provider = providers.first(where: {
        $0.hasItemConformingToTypeIdentifier(UTType.image.identifier)
      })
    else { return nil }
    if let data = await loadData(provider, type: .image) { return data }
    // データで出せないアプリ（UIImage だけを渡すもの）は JPEG にする
    let item = try? await provider.loadItem(forTypeIdentifier: UTType.image.identifier)
    if let url = item as? URL { return try? Data(contentsOf: url) }
    return (item as? UIImage)?.jpegData(compressionQuality: 0.9)
  }

  private static func loadData(_ provider: NSItemProvider, type: UTType) async -> Data? {
    await withCheckedContinuation { continuation in
      _ = provider.loadDataRepresentation(for: type) { data, _ in
        continuation.resume(returning: data)
      }
    }
  }

  /// 共有された最初のテキストを読む
  private static func sharedText(in context: NSExtensionContext?) async -> String? {
    let providers =
      (context?.inputItems as? [NSExtensionItem])?.flatMap { $0.attachments ?? [] } ?? []
    for provider in providers
    where provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
      let item = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier)
      // 文字列のほか、UTF-8 のデータで渡すアプリもある
      if let text = item as? String { return text }
      if let data = item as? Data, let text = String(data: data, encoding: .utf8) { return text }
    }
    return nil
  }
}

/// 共有拡張の Info.plist に置いた設定
struct ShareConfiguration {
  let appGroupID: String?
  let urlScheme: String?

  init(bundle: Bundle) {
    appGroupID = Self.nonEmpty(bundle.object(forInfoDictionaryKey: "UtterAppGroupID"))
    urlScheme = Self.nonEmpty(bundle.object(forInfoDictionaryKey: "UtterHostAppURLScheme"))
  }

  private static func nonEmpty(_ value: Any?) -> String? {
    guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
      !text.isEmpty
    else { return nil }
    return text
  }
}

@MainActor
@Observable
final class ShareState {
  enum Phase: Equatable {
    case receiving
    /// 置けた。本体アプリを開く URL（スキームがなければ `nil`）
    case saved(URL?)
    case failed(String)
  }

  var phase = Phase.receiving
  /// 「閉じる」を押した
  var isClosed = false
  /// 本体アプリを開けなかった
  var openFailed = false
}

struct ShareView: View {
  let state: ShareState
  let close: () -> Void
  @Environment(\.openURL) private var openURL

  var body: some View {
    NavigationStack {
      VStack(alignment: .leading, spacing: 16) {
        switch state.phase {
        case .receiving:
          ProgressView("受け取っています…")
        case .saved(let url):
          Label("翻訳タブへ渡しました", systemImage: "checkmark.circle")
            .font(.headline)
          Text("utter を開くと翻訳タブの入力欄に入っています（画像は文字を読み取って入れます）。「翻訳する」を押したときだけ訳します（5分たつと消えます）。")
            .foregroundStyle(.secondary)
          if let url, !state.openFailed {
            Button {
              openURL(url) { accepted in
                if accepted { close() } else { state.openFailed = true }
              }
            } label: {
              // アクセントの上の文字はダークモードで濃い色にする（本体アプリのボタンと同じ）
              Text("utter を開く").foregroundStyle(Color.utterOnAccent)
            }
            .buttonStyle(.borderedProminent)
          }
          if state.openFailed {
            Text("ここからは開けませんでした。ホーム画面から utter を開いてください。")
              .foregroundStyle(.secondary)
          }
        case .failed(let message):
          Label(message, systemImage: "exclamationmark.circle")
        }
        Spacer()
      }
      .padding(20)
      .frame(maxWidth: .infinity, alignment: .leading)
      // 共有拡張にはアクセントカラーの設定がなく、ダークモードで白地に白い文字になるため、本体アプリと同じ色にする
      .tint(Color.utterAccent)
      .navigationTitle("utter で翻訳")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("閉じる", action: close)
        }
      }
    }
  }
}
