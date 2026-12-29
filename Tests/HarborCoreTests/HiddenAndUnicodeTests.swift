import Darwin
import Foundation
import Testing

@testable import HarborCore

final class HiddenAndUnicodeTests {
  private let fixture: TempFixture

  init() throws {
    fixture = try TempFixture(prefix: "TwinHarborUnicode")
  }

  deinit {
    fixture.cleanup()
  }

  @Test func testDotHiddenFilesAndDirectoriesFiltering() throws {
    try fixture.writeText(in: fixture.sourceURL, relativePath: "visible.txt", text: "ok")
    try fixture.writeText(in: fixture.backupURL, relativePath: "visible.txt", text: "ok")

    try fixture.writeText(in: fixture.sourceURL, relativePath: ".env", text: "SECRET=1")
    try fixture.writeText(in: fixture.backupURL, relativePath: ".DS_Store", text: "finder")

    try fixture.writeText(
      in: fixture.sourceURL, relativePath: ".git/HEAD", text: "ref: refs/heads/main")
    try fixture.writeText(
      in: fixture.backupURL, relativePath: ".git/HEAD", text: "ref: refs/heads/other")
    try fixture.createSymlink(
      in: fixture.sourceURL, relativePath: ".git/bad-link", destination: "/nonexistent")

    try fixture.writeText(
      in: fixture.sourceURL, relativePath: "sub/.hidden-dir/deep.txt", text: "hidden")

    // When includeHidden == false, all dot files/dirs (including symlink inside .git) are ignored.
    let excluded = try Verifier.compare(
      source: fixture.sourceURL,
      backup: fixture.backupURL,
      includeHidden: false,
      progress: { _, _, _ in }
    )
    #expect(excluded.map(\.path) == ["visible.txt"])
    #expect(excluded[0].verdict == .identical)

    // When includeHidden == true, all hidden items are verified.
    let included = try Verifier.compare(
      source: fixture.sourceURL,
      backup: fixture.backupURL,
      includeHidden: true,
      progress: { _, _, _ in }
    )
    let byPath = Dictionary(uniqueKeysWithValues: included.map { ($0.path, $0) })
    #expect(byPath[".DS_Store"]?.verdict == .extra)
    #expect(byPath[".env"]?.verdict == .missing)
    #expect(byPath[".git/HEAD"]?.verdict == .changed)
    #expect(byPath[".git/bad-link"]?.verdict == .issue)
    #expect(byPath["sub/.hidden-dir/deep.txt"]?.verdict == .missing)
    #expect(byPath["visible.txt"]?.verdict == .identical)
  }

  @Test func testMacOSUFHiddenFlagFiltering() throws {
    try fixture.writeText(in: fixture.sourceURL, relativePath: "normal.txt", text: "same")
    try fixture.writeText(in: fixture.backupURL, relativePath: "normal.txt", text: "same")

    let flaggedFile = try fixture.writeText(
      in: fixture.sourceURL, relativePath: "secret-flag.txt", text: "flag")
    #expect(chflags(flaggedFile.path, UInt32(UF_HIDDEN)) == 0)

    let flaggedDir = try fixture.createDirectory(
      in: fixture.sourceURL, relativePath: "HiddenFolder")
    try fixture.writeText(
      in: fixture.sourceURL, relativePath: "HiddenFolder/inside.txt", text: "inside")
    #expect(chflags(flaggedDir.path, UInt32(UF_HIDDEN)) == 0)

    let excluded = try Verifier.compare(
      source: fixture.sourceURL,
      backup: fixture.backupURL,
      includeHidden: false,
      progress: { _, _, _ in }
    )
    #expect(excluded.map(\.path) == ["normal.txt"])

    let included = try Verifier.compare(
      source: fixture.sourceURL,
      backup: fixture.backupURL,
      includeHidden: true,
      progress: { _, _, _ in }
    )
    let byPath = Dictionary(uniqueKeysWithValues: included.map { ($0.path, $0) })
    #expect(byPath["normal.txt"]?.verdict == .identical)
    #expect(byPath["secret-flag.txt"]?.verdict == .missing)
    #expect(byPath["HiddenFolder/inside.txt"]?.verdict == .missing)
  }

  @Test func testDotPrefixedParentAboveRootsDoesNotFilterRootContents() throws {
    let hiddenParent = try fixture.createDirectory(
      in: fixture.rootURL, relativePath: ".hidden-container")
    let src = try fixture.createDirectory(in: hiddenParent, relativePath: "src")
    let bak = try fixture.createDirectory(in: hiddenParent, relativePath: "bak")

    try fixture.writeText(in: src, relativePath: "visible.txt", text: "data")
    try fixture.writeText(in: bak, relativePath: "visible.txt", text: "data")

    let entries = try Verifier.compare(
      source: src, backup: bak, includeHidden: false, progress: { _, _, _ in })
    #expect(entries.count == 1)
    #expect(entries[0].path == "visible.txt")
    #expect(entries[0].verdict == .identical)
  }

  @Test func testUnicodeFilenamesEmojiCJKAndNFCvsNFDMatching() throws {
    let unicodePaths = [
      "中文目录/备份报告_2026.txt",
      "日本語/テストファイル.dat",
      "한국어/문서 (최종).md",
      "emoji-🚀/🔥_snapshot.bin",
      "spaces and symbols/a 'b' [1] #hash $100 %.txt",
      "العربية/ملف.txt",
    ]

    for path in unicodePaths {
      try fixture.writeText(in: fixture.sourceURL, relativePath: path, text: "content-\(path)")
      try fixture.writeText(in: fixture.backupURL, relativePath: path, text: "content-\(path)")
    }

    // NFC in source vs NFD in backup (common between APFS and HFS+ external drives).
    let nfcName = "caf\u{00E9}-na\u{00EF}ve.txt"
    let nfdName = "cafe\u{0301}-nai\u{0308}ve.txt"
    #expect(Array(nfcName.utf8) != Array(nfdName.utf8))
    try fixture.writeText(in: fixture.sourceURL, relativePath: nfcName, text: "espresso")
    try fixture.writeText(in: fixture.backupURL, relativePath: nfdName, text: "espresso")

    let entries = try Verifier.compare(
      source: fixture.sourceURL,
      backup: fixture.backupURL,
      includeHidden: false,
      progress: { _, _, _ in }
    )

    #expect(entries.count == unicodePaths.count + 1)
    #expect(entries.allSatisfy { $0.verdict == .identical })
    #expect(entries.contains { $0.path == nfcName && $0.verdict == .identical })
  }
}
