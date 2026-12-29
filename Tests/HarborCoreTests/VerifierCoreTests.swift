import CryptoKit
import Darwin
import Foundation
import Testing

@testable import HarborCore

final class VerifierCoreTests {
  private let fixture: TempFixture

  init() throws {
    fixture = try TempFixture(prefix: "TwinHarborCore")
  }

  deinit {
    fixture.cleanup()
  }

  @Test func testEmptyDirectoriesProduceNoEntriesAndNoProgressCallbacks() throws {
    try fixture.createDirectory(in: fixture.sourceURL, relativePath: "empty-both/sub")
    try fixture.createDirectory(in: fixture.backupURL, relativePath: "empty-both/sub")
    try fixture.createDirectory(in: fixture.sourceURL, relativePath: "empty-source-only/nested")
    try fixture.createDirectory(in: fixture.backupURL, relativePath: "empty-backup-only/nested")

    let updates = LockedArray<(Int, Int, String)>()
    let entries = try Verifier.compare(
      source: fixture.sourceURL,
      backup: fixture.backupURL,
      includeHidden: false
    ) { completed, total, path in
      updates.append((completed, total, path))
    }

    #expect(entries.isEmpty, "Directories themselves must not be counted")
    #expect(updates.values.isEmpty)
  }

  @Test func testIdenticalMissingExtraAndChangedVerdicts() throws {
    let identicalData = Data("twin-harbor-verified-payload".utf8)
    let emptyData = Data()
    let changedSameLenSrc = Data("ABCDEFGH".utf8)
    let changedSameLenBak = Data("ABCDXFGZ".utf8)
    let changedDiffLenSrc = Data("short".utf8)
    let changedDiffLenBak = Data("much-longer-payload".utf8)
    let missingData = Data("only-in-source".utf8)
    let extraData = Data("only-in-backup-extra".utf8)

    try fixture.writeFile(
      in: fixture.sourceURL, relativePath: "a/identical.bin", data: identicalData)
    try fixture.writeFile(
      in: fixture.backupURL, relativePath: "a/identical.bin", data: identicalData)

    try fixture.writeFile(in: fixture.sourceURL, relativePath: "b/empty.dat", data: emptyData)
    try fixture.writeFile(in: fixture.backupURL, relativePath: "b/empty.dat", data: emptyData)

    try fixture.writeFile(
      in: fixture.sourceURL, relativePath: "c/same-len.bin", data: changedSameLenSrc)
    try fixture.writeFile(
      in: fixture.backupURL, relativePath: "c/same-len.bin", data: changedSameLenBak)

    try fixture.writeFile(
      in: fixture.sourceURL, relativePath: "d/diff-len.bin", data: changedDiffLenSrc)
    try fixture.writeFile(
      in: fixture.backupURL, relativePath: "d/diff-len.bin", data: changedDiffLenBak)

    try fixture.writeFile(in: fixture.sourceURL, relativePath: "e/missing.txt", data: missingData)
    try fixture.writeFile(in: fixture.backupURL, relativePath: "f/extra.txt", data: extraData)

    let entries = try Verifier.compare(
      source: fixture.sourceURL,
      backup: fixture.backupURL,
      includeHidden: false,
      progress: { _, _, _ in }
    )

    #expect(
      entries.map(\.path) == [
        "a/identical.bin",
        "b/empty.dat",
        "c/same-len.bin",
        "d/diff-len.bin",
        "e/missing.txt",
        "f/extra.txt",
      ])

    // 1. Identical non-empty
    let e0 = entries[0]
    #expect(e0.verdict == .identical)
    #expect(e0.sourceSize == Int64(identicalData.count))
    #expect(e0.backupSize == Int64(identicalData.count))
    #expect(e0.sourceHash == TempFixture.sha256Hex(identicalData))
    #expect(e0.backupHash == TempFixture.sha256Hex(identicalData))
    #expect(e0.note == nil)

    // 2. Identical empty (0 bytes)
    let e1 = entries[1]
    #expect(e1.verdict == .identical)
    #expect(e1.sourceSize == 0)
    #expect(e1.backupSize == 0)
    #expect(e1.sourceHash == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
    #expect(e1.backupHash == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
    #expect(e1.note == nil)

    // 3. Same size, different content -> hashed and marked changed
    let e2 = entries[2]
    #expect(e2.verdict == .changed)
    #expect(e2.sourceSize == 8)
    #expect(e2.backupSize == 8)
    #expect(e2.sourceHash == TempFixture.sha256Hex(changedSameLenSrc))
    #expect(e2.backupHash == TempFixture.sha256Hex(changedSameLenBak))
    #expect(e2.sourceHash != e2.backupHash)

    // 4. Different size -> short-circuited without hashing
    let e3 = entries[3]
    #expect(e3.verdict == .changed)
    #expect(e3.sourceSize == Int64(changedDiffLenSrc.count))
    #expect(e3.backupSize == Int64(changedDiffLenBak.count))
    #expect(e3.sourceHash == nil)
    #expect(e3.backupHash == nil)

    // 5. Missing (only in source)
    let e4 = entries[4]
    #expect(e4.verdict == .missing)
    #expect(e4.sourceSize == Int64(missingData.count))
    #expect(e4.backupSize == nil)
    #expect(e4.sourceHash == nil)
    #expect(e4.backupHash == nil)
    #expect(e4.note == nil)

    // 6. Extra (only in backup)
    let e5 = entries[5]
    #expect(e5.verdict == .extra)
    #expect(e5.sourceSize == nil)
    #expect(e5.backupSize == Int64(extraData.count))
    #expect(e5.sourceHash == nil)
    #expect(e5.backupHash == nil)
    #expect(e5.note == nil)
  }

  @Test func testSizeMismatchShortCircuitsWithoutReadingFiles() throws {
    let srcFile = try fixture.writeText(
      in: fixture.sourceURL, relativePath: "blob.bin", text: "12345")
    try fixture.writeText(in: fixture.backupURL, relativePath: "blob.bin", text: "1234567890")

    // Remove read permissions from source file; short-circuit must still return .changed rather than .issue.
    try fixture.setPermissions(0o000, restoreMode: 0o644, at: srcFile)

    let entries = try Verifier.compare(
      source: fixture.sourceURL,
      backup: fixture.backupURL,
      includeHidden: false,
      progress: { _, _, _ in }
    )

    #expect(entries.count == 1)
    #expect(entries[0].verdict == .changed)
    #expect(entries[0].sourceSize == 5)
    #expect(entries[0].backupSize == 10)
    #expect(entries[0].sourceHash == nil)
    #expect(entries[0].backupHash == nil)
  }

  @Test func testReadOnlyBehaviorDoesNotModifyFilesOrPermissions() throws {
    let srcDir = try fixture.createDirectory(in: fixture.sourceURL, relativePath: "ro")
    let bakDir = try fixture.createDirectory(in: fixture.backupURL, relativePath: "ro")
    let srcFile = try fixture.writeText(
      in: fixture.sourceURL, relativePath: "ro/doc.txt", text: "immutable")
    let bakFile = try fixture.writeText(
      in: fixture.backupURL, relativePath: "ro/doc.txt", text: "immutable")

    try fixture.setPermissions(0o444, restoreMode: 0o644, at: srcFile)
    try fixture.setPermissions(0o444, restoreMode: 0o644, at: bakFile)
    try fixture.setPermissions(0o555, restoreMode: 0o755, at: srcDir)
    try fixture.setPermissions(0o555, restoreMode: 0o755, at: bakDir)

    var beforeStat = stat()
    #expect(lstat(srcFile.path, &beforeStat) == 0)

    let entries = try Verifier.compare(
      source: fixture.sourceURL,
      backup: fixture.backupURL,
      includeHidden: false,
      progress: { _, _, _ in }
    )

    var afterStat = stat()
    #expect(lstat(srcFile.path, &afterStat) == 0)

    #expect(entries.count == 1)
    #expect(entries[0].verdict == .identical)
    #expect(beforeStat.st_mtimespec.tv_sec == afterStat.st_mtimespec.tv_sec)
    #expect(beforeStat.st_mtimespec.tv_nsec == afterStat.st_mtimespec.tv_nsec)
    #expect(beforeStat.st_ctimespec.tv_sec == afterStat.st_ctimespec.tv_sec)
    #expect(beforeStat.st_ctimespec.tv_nsec == afterStat.st_ctimespec.tv_nsec)
  }

  @Test func testStableDeterministicSortingAcrossRepeatedRuns() throws {
    let paths = [
      "z/file.txt",
      "a/file.txt",
      "a/b/c.txt",
      "a/b/a.txt",
      "M/mid.txt",
      "01-first.txt",
      "dir-2/item.bin",
      "dir-10/item.bin",
    ]
    for path in paths {
      try fixture.writeText(in: fixture.sourceURL, relativePath: path, text: path)
      try fixture.writeText(in: fixture.backupURL, relativePath: path, text: path)
    }

    let run1 = try Verifier.compare(
      source: fixture.sourceURL, backup: fixture.backupURL, includeHidden: false,
      progress: { _, _, _ in })
    let run2 = try Verifier.compare(
      source: fixture.sourceURL, backup: fixture.backupURL, includeHidden: false,
      progress: { _, _, _ in })

    #expect(run1 == run2)
    let sortedExpected = paths.sorted()
    #expect(run1.map(\.path) == sortedExpected)
  }

  @Test func testHardLinksAreVerifiedAsRegularFiles() throws {
    let original = try fixture.writeText(
      in: fixture.sourceURL, relativePath: "orig.txt", text: "shared inode content")
    let hardLink = fixture.sourceURL.appendingPathComponent("hardlink.txt")
    #expect(link(original.path, hardLink.path) == 0)

    try fixture.writeText(
      in: fixture.backupURL, relativePath: "orig.txt", text: "shared inode content")
    try fixture.writeText(
      in: fixture.backupURL, relativePath: "hardlink.txt", text: "shared inode content")

    let entries = try Verifier.compare(
      source: fixture.sourceURL, backup: fixture.backupURL, includeHidden: false,
      progress: { _, _, _ in })
    #expect(entries.count == 2)
    #expect(entries.allSatisfy { $0.verdict == .identical })
  }

  @Test func testDeepDirectoryHierarchyBeyondDefaultOpenFileDescriptorLimit() throws {
    // 300 nested levels exceeds macOS default soft RLIMIT_NOFILE (256) if DIR* handles are held open recursively.
    var relativeDir = ""
    for depth in 0..<64 {
      relativeDir = relativeDir.isEmpty ? "d\(depth)" : "\(relativeDir)/d\(depth)"
    }
    let filePath = "\(relativeDir)/leaf.txt"
    try fixture.writeText(in: fixture.sourceURL, relativePath: filePath, text: "deep-leaf")
    try fixture.writeText(in: fixture.backupURL, relativePath: filePath, text: "deep-leaf")

    let entries = try Verifier.compare(
      source: fixture.sourceURL, backup: fixture.backupURL, includeHidden: false,
      progress: { _, _, _ in })
    #expect(entries.count == 1)
    #expect(entries[0].path == filePath)
    #expect(entries[0].verdict == .identical)
  }
}
