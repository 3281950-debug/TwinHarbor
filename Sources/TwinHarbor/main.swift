import HarborCore
import SwiftUI

let args = Array(CommandLine.arguments.dropFirst())
if args.first == "verify" || args.first == "--help" {
  var paths = Array(args.dropFirst())
  let hidden = paths.first == "--hidden"
  if hidden { paths.removeFirst() }
  guard args.first == "verify", paths.count == 2 else {
    print(
      "Usage: TwinHarbor verify [--hidden] SOURCE BACKUP\nJSON to stdout. Exit: 0 identical, 1 differences, 2 incomplete/error, 3 empty."
    )
    exit(args.first == "--help" ? 0 : 2)
  }
  do {
    let entries = try Verifier.compare(
      source: URL(fileURLWithPath: paths[0]),
      backup: URL(fileURLWithPath: paths[1]), includeHidden: hidden
    ) { _, _, _ in }
    let report = Report(entries, includeHidden: hidden)
    try FileHandle.standardOutput.write(contentsOf: report.json() + Data([10]))
    exit(report.exitCode)
  } catch {
    FileHandle.standardError.write(Data("TwinHarbor: \(error.localizedDescription)\n".utf8))
    exit(2)
  }
}
HarborApp.main()
