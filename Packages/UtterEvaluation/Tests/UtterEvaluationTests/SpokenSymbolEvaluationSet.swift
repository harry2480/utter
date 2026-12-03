/// 話した記号の名前の評価セット（AC-21, TXT-05, #288）。音声を使わず、STT の出力を模した文を直接変換・整形する。
///
/// - `expected`: 記号にすべき発話の、Local Basic（変換の後に `BasicFormatter.natural`）の正解。`nil` なら語のまま残すべき発話で、
///   変換で1文字でも変わったら誤変換と数える
/// - `command`: ターミナル向け（CTX-01 のコマンド保護）として変換・整形する
///
/// 発話はすべて架空で、実在の個人情報を含めない。規則と結果は docs/精度評価.md の
/// 「話した記号の名前の評価セット」と一致させる。
struct SpokenSymbolSample: Sendable {
  enum Kind: String, CaseIterable, Sendable {
    /// ファイルパス・URL の一部
    case path
    /// メールアドレス・アカウント名
    case email
    /// コード・式・バージョン
    case code
    /// Terminal のコマンド（コマンド保護）
    case command
    /// 日本語の文の中の記号（前後とも日本語・名前だけ・? !）
    case japanese
    /// 英文の区切り（カンマ・セミコロンの後と、英単語の後の `$` の前の空白, #339）
    case english
    /// 語のまま残すべき発話
    case keep
  }

  let id: String
  let kind: Kind
  let utterance: String
  var expected: String?
  var command = false
}

enum SpokenSymbolEvaluationSet {
  static let samples: [SpokenSymbolSample] =
    path + email + code + command + japanese + english + keep

  static let path: [SpokenSymbolSample] = [
    .init(id: "SP01", kind: .path, utterance: "src スラッシュ app を開いて", expected: "src/app を開いて。"),
    .init(
      id: "SP02", kind: .path, utterance: "Sources スラッシュ main ドット swift を直す",
      expected: "Sources/main.swift を直す。"),
    .init(
      id: "SP03", kind: .path, utterance: "ドット ドット スラッシュ config にある", expected: "../config にある。"),
    .init(
      id: "SP04", kind: .path, utterance: "docs スラッシュ README ドット md を読んで",
      expected: "docs/README.md を読んで。"),
    .init(
      id: "SP05", kind: .path, utterance: "C コロン バックスラッシュ Users に保存", expected: "C:\\Users に保存。"),
    .init(
      id: "SP06", kind: .path, utterance: "test アンダーバー data スラッシュ sample ドット json",
      expected: "test_data/sample.json"),
    .init(
      id: "SP07", kind: .path, utterance: "example ドット com スラッシュ docs にあります",
      expected: "example.com/docs にあります。"),
    .init(
      id: "SP08", kind: .path, utterance: "チルダ スラッシュ Downloads に入れた", expected: "~/Downloads に入れた。"),
    // 英数字に空白なしで続く名前も、後ろが英数字なら変える（#339）
    .init(
      id: "SP09", kind: .path, utterance: "Sourcesスラッシュmainドットswift を開く",
      expected: "Sources/main.swift を開く。"),
  ]

  static let email: [SpokenSymbolSample] = [
    .init(
      id: "SE01", kind: .email, utterance: "user アットマーク example ドット com に送って",
      expected: "user@example.com に送って。"),
    .init(
      id: "SE02", kind: .email, utterance: "宛先は info アットマーク example ドット jp です",
      expected: "宛先は info@example.jp です。"),
    .init(
      id: "SE03", kind: .email, utterance: "taro ドット yamada アットマーク example ドット org",
      expected: "taro.yamada@example.org"),
    .init(
      id: "SE04", kind: .email, utterance: "アカウントは アットマーク utter アンダーバー dev です",
      expected: "アカウントは @utter_dev です。"),
    .init(
      id: "SE05", kind: .email, utterance: "dev ハイフン team アットマーク example ドット com",
      expected: "dev-team@example.com"),
  ]

  static let code: [SpokenSymbolSample] = [
    .init(id: "SC01", kind: .code, utterance: "a イコール b プラス 1", expected: "a=b+1"),
    .init(
      id: "SC02", kind: .code, utterance: "user ドット name を表示する", expected: "user.name を表示する。"),
    .init(
      id: "SC03", kind: .code, utterance: "items かっこ開き 0 かっこ閉じ を返す", expected: "items(0) を返す。"),
    .init(
      id: "SC04", kind: .code, utterance: "list 角かっこ開き i 角かっこ閉じ", expected: "list[i]"),
    .init(id: "SC05", kind: .code, utterance: "x アスタリスク 2", expected: "x*2"),
    .init(id: "SC06", kind: .code, utterance: "v2 ドット 1 ドット 0 を出す", expected: "v2.1.0 を出す。"),
    .init(id: "SC07", kind: .code, utterance: "割引は 30 パーセント です", expected: "割引は 30% です。"),
    .init(id: "SC08", kind: .code, utterance: "シャープ include", expected: "#include"),
    .init(
      id: "SC09", kind: .code, utterance: "a パイプ パイプ b", expected: "a||b"),
    .init(id: "SC10", kind: .code, utterance: "気温はマイナス5度", expected: "気温は-5度。"),
    .init(
      id: "SC11", kind: .code, utterance: "キーと値をセミコロンで区切る", expected: "キーと値を;で区切る。"),
    .init(
      id: "SC12", kind: .code, utterance: "波かっこ開き key コロン 1 波かっこ閉じ", expected: "{key:1}"),
  ]

  static let command: [SpokenSymbolSample] = [
    .init(id: "ST01", kind: .command, utterance: "ls ハイフン la", expected: "ls -la", command: true),
    .init(
      id: "ST02", kind: .command, utterance: "cd ドット ドット スラッシュ src", expected: "cd ../src",
      command: true),
    .init(
      id: "ST03", kind: .command, utterance: "git commit ハイフン m", expected: "git commit -m",
      command: true),
    .init(
      id: "ST04", kind: .command, utterance: "npm install ハイフン ハイフン save ハイフン dev",
      expected: "npm install --save-dev", command: true),
    .init(
      id: "ST05", kind: .command, utterance: "git add ドット", expected: "git add .", command: true),
    .init(
      id: "ST06", kind: .command, utterance: "echo ドルマーク HOME", expected: "echo $HOME",
      command: true),
    .init(
      id: "ST07", kind: .command, utterance: "cat log ドット txt パイプ grep error",
      expected: "cat log.txt|grep error", command: true),
    .init(
      id: "ST08", kind: .command, utterance: "rm アスタリスク ドット tmp", expected: "rm *.tmp",
      command: true),
    .init(
      id: "ST09", kind: .command, utterance: "swift test ハイフン ハイフン filter Core",
      expected: "swift test --filter Core", command: true),
  ]

  static let japanese: [SpokenSymbolSample] = [
    .init(id: "SJ01", kind: .japanese, utterance: "東京スラッシュ大阪", expected: "東京/大阪。"),
    .init(id: "SJ02", kind: .japanese, utterance: "本当ですかクエスチョンマーク", expected: "本当ですか？"),
    .init(id: "SJ03", kind: .japanese, utterance: "すごいビックリマーク", expected: "すごい！"),
    .init(id: "SJ04", kind: .japanese, utterance: "かっこ開き注意かっこ閉じ", expected: "(注意)"),
    .init(id: "SJ05", kind: .japanese, utterance: "スラッシュ", expected: "/"),
    .init(id: "SJ06", kind: .japanese, utterance: "名前アンダーバー番号の形にする", expected: "名前_番号の形にする。"),
    .init(id: "SJ07", kind: .japanese, utterance: "OK ビックリマーク", expected: "OK!"),
  ]

  // #339 で足した。カンマ・セミコロンの後の空白と、英単語の後の `$` の前の空白を残す
  static let english: [SpokenSymbolSample] = [
    .init(id: "SN01", kind: .english, utterance: "Hello カンマ world", expected: "Hello, world"),
    .init(
      id: "SN02", kind: .english, utterance: "first カンマ second セミコロン third",
      expected: "first, second; third"),
    .init(
      id: "SN03", kind: .english, utterance: "red カンマ green カンマ blue の3色にする",
      expected: "red, green, blue の3色にする。"),
    .init(
      id: "SN04", kind: .english, utterance: "echo ドルマーク HOME を実行する",
      expected: "echo $HOME を実行する。"),
    .init(id: "SN05", kind: .english, utterance: "price is ドルマーク 5", expected: "price is $5"),
  ]

  static let keep: [SpokenSymbolSample] = [
    .init(id: "SK01", kind: .keep, utterance: "シャープな印象のデザイン"),
    .init(id: "SK02", kind: .keep, utterance: "ドット柄のシャツを着る"),
    .init(id: "SK03", kind: .keep, utterance: "プラス思考でいこう"),
    .init(id: "SK04", kind: .keep, utterance: "スラッシュメタルが好きです"),
    .init(id: "SK05", kind: .keep, utterance: "スラッシュという記号を使う"),
    .init(id: "SK06", kind: .keep, utterance: "かっこいい車ですね"),
    .init(id: "SK07", kind: .keep, utterance: "スラッシュの意味を調べる"),
    .init(id: "SK08", kind: .keep, utterance: "ハッシュタグをつけて投稿する"),
    .init(id: "SK09", kind: .keep, utterance: "大なり小なり問題はある"),
    .init(id: "SK10", kind: .keep, utterance: "冷蔵庫のチルド室に入れる"),
    .init(id: "SK11", kind: .keep, utterance: "グラフの縦棒を太くする"),
    .init(id: "SK12", kind: .keep, utterance: "水道のパイプを交換する"),
    .init(id: "SK13", kind: .keep, utterance: "どっと疲れが出た"),
    .init(id: "SK14", kind: .keep, utterance: "コロンビアのコーヒー"),
    .init(id: "SK15", kind: .keep, utterance: "プラスチックの箱"),
    .init(id: "SK16", kind: .keep, utterance: "50パーセントオフのセール"),
    .init(id: "SK17", kind: .keep, utterance: "マイナス思考をやめたい"),
    .init(id: "SK18", kind: .keep, utterance: "イコールではないと思う"),
    .init(id: "SK19", kind: .keep, utterance: "シャープペンを貸して"),
    .init(id: "SK20", kind: .keep, utterance: "パイプラインを組む"),
    .init(id: "SK21", kind: .keep, utterance: "ドットコム企業の話"),
    .init(id: "SK22", kind: .keep, utterance: "コンマ一秒の差"),
    .init(id: "SK23", kind: .keep, utterance: "ハイフンって何"),
    .init(id: "SK24", kind: .keep, utterance: "プラスの効果がある"),
    .init(id: "SK25", kind: .keep, utterance: "シャープの製品を買った"),
    .init(id: "SK26", kind: .keep, utterance: "あっとまーくの読み方"),
    .init(id: "SK27", kind: .keep, utterance: "落ちるだろう"),
    .init(id: "SK28", kind: .keep, utterance: "1ドットずれる"),
    // #339 で足した。英数字に空白なしで続き、後ろが日本語か文の端の普通の語
    .init(id: "SK29", kind: .keep, utterance: "PVCパイプを交換する"),
    .init(id: "SK30", kind: .keep, utterance: "3コロン"),
    .init(id: "SK31", kind: .keep, utterance: "4Kシャープのテレビ"),
    .init(id: "SK32", kind: .keep, utterance: "3Dドット絵を描く"),
    .init(id: "SK33", kind: .keep, utterance: "USBケーブルとPVCパイプ"),
  ]
}
