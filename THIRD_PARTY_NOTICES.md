# 第三者ソフトウェアの表示（Third-Party Notices）

utter（[Apache License 2.0](LICENSE)）の配布物に含まれる第三者のソフトウェアと、そのライセンス表示。
表示の正本はこのファイル（リポジトリ）とし、アプリ内の謝辞画面は設けない（[ライセンス・依存関係](docs/ライセンス・依存関係.md) D-3）。
例外として、Sparkle の `LICENSE` はアプリの `Contents/Resources/Licenses/` にも同梱している（同 2.1）。
公式バイナリの配布物（アプリかリリースのアーカイブ）にこのファイルを同梱するかは、最初の公式バイナリを配布する前に #59 で決める。現在は自前ビルドのみで、配布物はない。

- 確認日：2026-10-27（azooKey とその依存は 2026-12-03、#280）
- 対象：macOS アプリ（`Apps/macOS`、XPC STT Worker を含む）と iOS アプリ（`Apps/iOS`、キーボード拡張を含む）にリンク・同梱される依存。`Packages/*/Package.swift`・各 `Package.resolved`・`Apps/*/project.yml`（`Apps/macOS/Specs/*.yml` を含む）・`Vendor/azooKey/UPSTREAM.md` から確かめた
- ライセンス本文は、`Package.resolved` で固定したリビジョンの各リポジトリの `LICENSE` から写した（改変なし）
- 依存の版を上げたときは、このファイルと [ライセンス・依存関係](docs/ライセンス・依存関係.md) の表を見直す

## 一覧

| 名前 | 版（リビジョン） | ライセンス | 組み込み先 |
|---|---|---|---|
| [GRDB.swift](#grdbswift) | 7.12.0（`92a554cd0d5e8d67cb18993c6054e73fe42c066c`） | MIT | macOS アプリ・iOS アプリ（UtterPersistence 経由） |
| [Sparkle](#sparkle) | 2.10.0（`eef1a539a373c1f1a320624b1130fc5de7b2e100`） | MIT ＋ 同梱の外部コード（BSD 2条項型・MIT・zlib 型） | macOS アプリ（自動更新。既定で無効だがリンク・同梱する） |
| [azooKey](#azookey)（AzooKeyCore とキーボードのつなぎの部分） | v3.1.1（`754a9ad17cf300596d761845466b9faa652835f5`） | MIT | iOS キーボード拡張（文字の面。`Vendor/azooKey` にコピーし、utter の変更は `Vendor/azooKey/patches/`） |
| [AzooKeyKanaKanjiConverter](#azookeykanakanjiconverter) | `93766c46e31fa6a18b7ced49dab31337780f6f45` | MIT | iOS キーボード拡張（かな漢字変換。Zenzai の trait なし） |
| [azooKey の標準辞書](#azookey-の標準辞書azookey_dictionary_storage)（azooKey_dictionary_storage） | `4d418525b090cf49c219819d05a7e3cc2a4346eb` | Apache-2.0 | iOS キーボード拡張（`AzooKeyDictionary/` に同梱。`LICENSE` も同梱） |
| [swift-tokenizers](#swift-tokenizers) | 0.0.1（`4a606f66e0cc4d7d9f0197649e812f7fc86a4c34`） | Apache-2.0 | iOS キーボード拡張（変換エンジンの依存） |
| [Jinja](#jinja) | 1.1.2（`31c4dd39bcdc07eaa42a384bdc88ea599022b800`） | MIT | iOS キーボード拡張（swift-tokenizers の依存） |
| [swift-algorithms](#swift-algorithmsswift-collectionsswift-numerics) | 1.2.1（`87e50f483c54e6efd60e885f7f5aa946cee68023`） | Apache-2.0（Runtime Library Exception 付き） | iOS キーボード拡張（変換エンジンの依存） |
| [swift-collections](#swift-algorithmsswift-collectionsswift-numerics) | 1.7.7（`1fafba0208bc3daf47ecd707fc41d2f40c4337e7`） | Apache-2.0（Runtime Library Exception 付き） | iOS キーボード拡張（変換エンジン・つなぎの部分の依存） |
| [swift-numerics](#swift-algorithmsswift-collectionsswift-numerics) | 1.1.1（`0c0290ff6b24942dadb83a929ffaaa1481df04a2`） | Apache-2.0（Runtime Library Exception 付き） | iOS キーボード拡張（swift-algorithms の依存） |

## 現在は配布物に含まれないもの

| 名前 | 理由 |
|---|---|
| WhisperKit（[argmaxinc/argmax-oss-swift](https://github.com/argmaxinc/argmax-oss-swift)）1.1.1（`1bbc57cb7fe6410248a685b1c5a3c6d56adc2ed4`） | `Packages/UtterSpeechWhisperKit` の依存だが、アプリと STT Worker にはリンクしていない（[既知の制限](docs/既知の制限.md)）。ライセンスは MIT（[LICENSE](https://github.com/argmaxinc/argmax-oss-swift/blob/1bbc57cb7fe6410248a685b1c5a3c6d56adc2ed4/LICENSE)）で、`Sources/ArgmaxCore/External` は huggingface/swift-transformers 由来の Apache-2.0（[NOTICES](https://github.com/argmaxinc/argmax-oss-swift/blob/1bbc57cb7fe6410248a685b1c5a3c6d56adc2ed4/NOTICES)）。アプリにリンクする時点で、両方の表示をこのファイルに加える |
| swift-argument-parser 1.8.2 | WhisperKit の CLI ターゲットと `Verification/` の検証用ツールだけが使う。アプリには組み込まない |
| azooKey の絵文字辞書（[azooKey_emoji_dictionary_storage](https://github.com/ensan-hcl/azooKey_emoji_dictionary_storage)）・追加辞書 | LICENSE がないため同梱しない（D-10）。変換エンジンのサブモジュールとして SwiftPM が取得するが、`KanaKanjiConverterModuleWithDefaultDictionary` をリンクせず、アプリに写さない（`scripts/verify.sh` が確かめる） |
| Zenzai（llama.cpp のバイナリ・zenz のモデル。モデルは CC-BY-SA-4.0） | 使わない（iOS-IME-08）。変換エンジンの `ZenzaiCPU` の trait を外してリンクしない。SwiftPM は取得の際に llama.cpp のバイナリを落とすが、アプリには入らない。モデルは取得しない |
| STT モデルの重み・トークナイザー（OpenAI Whisper、`argmaxinc/whisperkit-coreml`、`openai/whisper-*`） | アプリに同梱せず、utter も再配布しない（利用者が取得元から取得する）。ライセンスは [ライセンス・依存関係](docs/ライセンス・依存関係.md) 2.2 |
| Apple の OS 標準フレームワーク（Speech、CryptoKit、AppKit、UIKit など） | OS の一部で、utter は再配布しない |

## 対象外

- テスト専用の依存（Swift Testing、XCTest、XCUITest）：テストターゲットだけが使い、配布物に入らない
- ビルド時だけ使う道具（Xcode とツールチェーン、XcodeGen、swift-format、ShellCheck など）と、`Verification/` の検証用パッケージ：配布物に入らない

---

## GRDB.swift

- 取得元：<https://github.com/groue/GRDB.swift>
- 版：7.12.0（リビジョン `92a554cd0d5e8d67cb18993c6054e73fe42c066c`）
- ライセンス：MIT
- 本文の出典：<https://github.com/groue/GRDB.swift/blob/92a554cd0d5e8d67cb18993c6054e73fe42c066c/LICENSE>

```text
Copyright (C) 2015-2025 Gwendal Roué

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
```

## Sparkle

- 取得元：<https://github.com/sparkle-project/Sparkle>
- 版：2.10.0（リビジョン `eef1a539a373c1f1a320624b1130fc5de7b2e100`）
- ライセンス：MIT（本体）。同梱の外部コードとして bsdiff/bspatch（Colin Percival、BSD 2条項型）、sais-lite（Yuta Mori、MIT）、ed25519（Orson Peters、zlib 型）、SUSignatureVerifier.m（Mark Hamlin、BSD 2条項型）を含む
- 本文の出典：<https://github.com/sparkle-project/Sparkle/blob/eef1a539a373c1f1a320624b1130fc5de7b2e100/LICENSE>
- 本文：[Apps/macOS/Licenses/Sparkle-LICENSE.txt](Apps/macOS/Licenses/Sparkle-LICENSE.txt)（上の `LICENSE` と同一。`scripts/verify.sh` が取得した版の `LICENSE` と一致することを確かめ、アプリの `Contents/Resources/Licenses/` にも同梱する）

本体の著作権表示（同ファイルの冒頭）：

```text
Copyright (c) 2006-2013 Andy Matuschak.
Copyright (c) 2009-2013 Elgato Systems GmbH.
Copyright (c) 2011-2014 Kornel Lesiński.
Copyright (c) 2015-2017 Mayur Pawashe.
Copyright (c) 2014 C.W. Betts.
Copyright (c) 2014 Petroules Corporation.
Copyright (c) 2014 Big Nerd Ranch.
All rights reserved.
```

## azooKey

- 取得元：<https://github.com/azooKey/azooKey>
- 版：v3.1.1（コミット `754a9ad17cf300596d761845466b9faa652835f5`）。`AzooKeyCore/` と `Keyboard/Display/` のつなぎの部分だけを `Vendor/azooKey/upstream/` にコピーし、utter の変更を `Vendor/azooKey/patches/` に分けて持つ（[Vendor/azooKey/UPSTREAM.md](Vendor/azooKey/UPSTREAM.md)）
- ライセンス：MIT
- 本文：[Vendor/azooKey/LICENSE](Vendor/azooKey/LICENSE)（上流の `LICENSE` をそのまま写したもの。`scripts/update-azookey.sh` が作り直す）

```text
Copyright (c) 2020-2023 Keita Miwa (ensan).
```

## AzooKeyKanaKanjiConverter

- 取得元：<https://github.com/azooKey/AzooKeyKanaKanjiConverter>
- 版：リビジョン `93766c46e31fa6a18b7ced49dab31337780f6f45`（azooKey v3.1.1 の `AzooKeyCore/Package.swift` が固定するもの）
- ライセンス：MIT（本文は上の azooKey の `LICENSE` と同じ文面で、著作権表示だけが異なる）
- 本文の出典：<https://github.com/azooKey/AzooKeyKanaKanjiConverter/blob/93766c46e31fa6a18b7ced49dab31337780f6f45/LICENSE>

```text
Copyright (c) 2023 Miwa / Ensan
```

## azooKey の標準辞書（azooKey_dictionary_storage）

- 取得元：<https://github.com/ensan-hcl/azooKey_dictionary_storage>（変換エンジンのサブモジュール）
- 版：コミット `4d418525b090cf49c219819d05a7e3cc2a4346eb`（上の変換エンジンのリビジョンが固定するもの）
- ライセンス：Apache License 2.0（`Copyright 2024 Miwa / ensan`）
- 本文の出典：<https://github.com/ensan-hcl/azooKey_dictionary_storage/blob/4d418525b090cf49c219819d05a7e3cc2a4346eb/LICENSE>。キーボード拡張の `AzooKeyDictionary/LICENSE` にも同梱する
- 辞書のデータ（`Dictionary/`）を改変せずに同梱する

## swift-tokenizers

- 取得元：<https://github.com/ensan-hcl/swift-tokenizers>（huggingface/swift-transformers の派生）
- 版：0.0.1（リビジョン `4a606f66e0cc4d7d9f0197649e812f7fc86a4c34`）
- ライセンス：Apache License 2.0（`Copyright 2022 Hugging Face SAS.`）
- 本文の出典：<https://github.com/ensan-hcl/swift-tokenizers/blob/4a606f66e0cc4d7d9f0197649e812f7fc86a4c34/LICENSE>

## Jinja

- 取得元：<https://github.com/johnmai-dev/Jinja>
- 版：1.1.2（リビジョン `31c4dd39bcdc07eaa42a384bdc88ea599022b800`）
- ライセンス：MIT（本文は上の azooKey の `LICENSE` と同じ文面で、著作権表示だけが異なる）
- 本文の出典：<https://github.com/johnmai-dev/Jinja/blob/31c4dd39bcdc07eaa42a384bdc88ea599022b800/LICENSE>

```text
Copyright (c) 2024 John Mai
```

## swift-algorithms・swift-collections・swift-numerics

- 取得元：<https://github.com/apple/swift-algorithms>・<https://github.com/apple/swift-collections>・<https://github.com/apple/swift-numerics>
- 版：swift-algorithms 1.2.1（`87e50f483c54e6efd60e885f7f5aa946cee68023`）、swift-collections 1.7.7（`1fafba0208bc3daf47ecd707fc41d2f40c4337e7`）、swift-numerics 1.1.1（`0c0290ff6b24942dadb83a929ffaaa1481df04a2`）
- ライセンス：Apache License 2.0 with Runtime Library Exception
- 本文の出典：各リポジトリの上のリビジョンの `LICENSE.txt`
