// swift-tools-version: 6.2
// utter: 上流の Keyboard ターゲット（Xcode のプロジェクト）のうち、つなぎの部分（Display/）を Swift Package にしたもの。
// 上流のキーボードの画面の親（KeyboardViewController）は写さず、utter の Extensions/iOSKeyboard が代わりに持つ。

import PackageDescription

let package = Package(
    name: "AzooKeyKeyboard",
    platforms: [.iOS(.v17)],
    products: [
        .library(
            name: "AzooKeyKeyboard",
            targets: ["AzooKeyKeyboard"]
        ),
    ],
    dependencies: [
        .package(path: "../AzooKeyCore"),
        // AzooKeyCore と同じ revision（Zenzai の trait なし）
        .package(url: "https://github.com/azooKey/AzooKeyKanaKanjiConverter", revision: "93766c46e31fa6a18b7ced49dab31337780f6f45"),
        .package(url: "https://github.com/apple/swift-collections", from: "1.0.0"),
    ],
    targets: [
        .target(
            name: "AzooKeyKeyboard",
            dependencies: [
                .product(name: "AzooKeyUtils", package: "AzooKeyCore"),
                .product(name: "CustardKit", package: "AzooKeyCore"),
                .product(name: "KeyboardExtensionUtils", package: "AzooKeyCore"),
                .product(name: "KeyboardViews", package: "AzooKeyCore"),
                .product(name: "KanaKanjiConverterModule", package: "AzooKeyKanaKanjiConverter"),
                .product(name: "SwiftUtils", package: "AzooKeyKanaKanjiConverter"),
                .product(name: "OrderedCollections", package: "swift-collections"),
            ],
            path: "Display",
            swiftSettings: [
                .enableUpcomingFeature("ExistentialAny"),
            ]
        ),
    ]
)
