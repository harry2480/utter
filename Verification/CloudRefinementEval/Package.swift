// swift-tools-version: 6.2
import PackageDescription

// 評価セットをクラウド整形（Claude）で整形し、utter-eval が読む結果の JSON を書き出す検証用の道具（#342, TXT-02, #291）。
// 本番コードではなく、Packages/ からは参照しない。ネットワークに出る道具のため scripts/verify.sh には組み込まない
// （README の手順で手動でビルド・テストする。テストは Stub の送信部を使い、ネットワークに出ない）。
let package = Package(
  name: "CloudRefinementEval",
  platforms: [.macOS(.v26)],
  products: [
    .executable(name: "cloud-refinement-eval", targets: ["cloud-refinement-eval"])
  ],
  dependencies: [
    // 整形の経路（RefinementRouter・ClaudeProvider・指示文・検証・仕上げ）と予算の判定は本番の型をそのまま使う
    .package(path: "../../Packages/UtterAI"),
    .package(path: "../../Packages/UtterCore"),
    .package(path: "../../Packages/UtterText"),
    // 評価セットの読み込みと、結果の JSON を utter-eval と同じ型で書き出すため
    .package(path: "../../Packages/UtterEvaluation"),
  ],
  targets: [
    // 引数の解釈・出力先の検査・上限の判定・整形の実行・JSON の書き出し。送信部を差し替えてテストできる
    .target(
      name: "CloudRefinementEval",
      dependencies: [
        .product(name: "UtterAI", package: "UtterAI"),
        .product(name: "UtterCore", package: "UtterCore"),
        .product(name: "UtterText", package: "UtterText"),
        .product(name: "UtterEvaluation", package: "UtterEvaluation"),
        .product(name: "UtterEvaluationSets", package: "UtterEvaluation"),
      ]),
    .executableTarget(
      name: "cloud-refinement-eval",
      dependencies: ["CloudRefinementEval"]),
    .testTarget(
      name: "CloudRefinementEvalTests",
      dependencies: [
        "CloudRefinementEval",
        .product(name: "UtterAI", package: "UtterAI"),
        .product(name: "UtterCore", package: "UtterCore"),
        .product(name: "UtterEvaluation", package: "UtterEvaluation"),
      ]),
  ],
  swiftLanguageModes: [.v6]
)
