import CloudRefinementEval
import Foundation

// 評価セットをクラウド整形（Claude）で整形し、utter-eval が読む結果の JSON を書き出す（#342）。
// 使い方は `cloud-refinement-eval --help` と README.md。処理は CloudRefinementEvalCommand にあり、ここでは結線だけを行う。
// `--yes` がなければ送らない（dry-run）。標準出力・標準エラーには件数・識別子・区分・費用だけを出す。

let command = CloudRefinementEvalCommand(
  arguments: CommandLine.arguments,
  environment: ProcessInfo.processInfo.environment,
  currentDirectory: FileManager.default.currentDirectoryPath,
  standardOutput: { FileHandle.standardOutput.write(Data($0.utf8)) },
  standardError: { FileHandle.standardError.write(Data($0.utf8)) })
exit(await command.run())
