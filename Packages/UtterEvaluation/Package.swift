// swift-tools-version: 6.2
import PackageDescription

// 精度評価（9章, AC-04）の計算と集計。アプリ・拡張・Worker からはリンクしない。
let package = Package(
  name: "UtterEvaluation",
  // 開発機で `utter-eval` を実行するための開発用 Package で、iOS アプリ・拡張にはリンクしないため macOS のみ
  platforms: [.macOS(.v26)],
  products: [
    .library(name: "UtterEvaluation", targets: ["UtterEvaluation"]),
    .executable(name: "utter-eval", targets: ["utter-eval"]),
    // 評価セット（Local Basic のフィラー除去）。自動テストと Verification/CloudRefinementEval（#342）が使う
    .library(name: "UtterEvaluationSets", targets: ["UtterEvaluationSets"]),
  ],
  // Local Basic のフィラー除去と話した記号の名前の変換の評価セット（テストだけ）で BasicFormatter・SpokenSymbolConverter を使う
  dependencies: [
    .package(path: "../UtterText")
  ],
  targets: [
    .target(name: "UtterEvaluation"),
    .executableTarget(name: "utter-eval", dependencies: ["UtterEvaluation"]),
    .target(name: "UtterEvaluationSets", dependencies: ["UtterEvaluation"]),
    .testTarget(
      name: "UtterEvaluationTests",
      dependencies: [
        "UtterEvaluation", "UtterEvaluationSets",
        .product(name: "UtterText", package: "UtterText"),
      ]),
  ],
  swiftLanguageModes: [.v6]
)
