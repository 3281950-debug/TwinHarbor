import Foundation
import HarborCore
import Testing

@Test func replacingParentWithLinkDuringScanIsAnIssue() throws {
  let fm = FileManager.default
  let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? fm.removeItem(at: root) }
  let src = root.appendingPathComponent("source")
  let dst = root.appendingPathComponent("backup")
  for folder in [src, dst] {
    let sub = folder.appendingPathComponent("sub")
    try fm.createDirectory(at: sub, withIntermediateDirectories: true)
    try Data("cargo".utf8).write(to: sub.appendingPathComponent("data"))
  }
  let parent = src.appendingPathComponent("sub")
  let moved = root.appendingPathComponent("moved")
  let entries = try Verifier.compare(source: src, backup: dst, includeHidden: true) { done, _, _ in
    guard done == 0 else { return }
    do {
      try FileManager.default.moveItem(at: parent, to: moved)
      try FileManager.default.createSymbolicLink(at: parent, withDestinationURL: moved)
    } catch { Issue.record(error) }
  }
  #expect(entries.count == 1)
  #expect(entries.first?.verdict == .issue)
}
