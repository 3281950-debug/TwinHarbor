import Foundation
import Testing

@testable import HarborCore

struct ReportTests {
  private func row(_ verdict: Verdict, path: String = "folder/readme") -> Entry {
    Entry(
      path: path, verdict: verdict, sourceSize: 12, backupSize: nil, sourceHash: nil,
      backupHash: nil, note: nil)
  }

  @Test func exitCodes() {
    #expect(Report([], includeHidden: false).exitCode == 3)
    #expect(Report([row(.identical)], includeHidden: true).exitCode == 0)
    for verdict in [Verdict.changed, .extra, .missing] {
      #expect(Report([row(verdict)], includeHidden: false).exitCode == 1)
    }
    let incomplete = Report([row(.issue), row(.changed)], includeHidden: true)
    #expect(incomplete.exitCode == 2)
    #expect(incomplete.count(.changed) == 1)
    #expect(incomplete.count(.identical) == 0)
  }

  @Test func spreadsheetOutput() {
    let item = row(.missing, path: " =1+2,\"x\"\n.csv")
    let text = String(decoding: Report([item], includeHidden: false).csv(), as: UTF8.self)
    #expect(text.contains("\"' =1+2,\"\"x\"\"\n.csv\",\"missing\",\"12\""))
  }

  @Test func jsonPreservesNames() throws {
    let name = "航海/+route\n.csv"
    let report = Report([row(.missing, path: name)], includeHidden: true)
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let saved = try decoder.decode(Report.self, from: report.json())
    #expect(saved.entries.first?.path == name)
    #expect(saved.includeHidden)
    #expect(saved.version == 1)
  }
}
