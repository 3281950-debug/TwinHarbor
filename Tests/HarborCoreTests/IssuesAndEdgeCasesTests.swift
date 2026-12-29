import Darwin
import Foundation
import Testing

@testable import HarborCore

final class IssuesAndEdgeCasesTests {
  private let fixture: TempFixture

  init() throws {
    fixture = try TempFixture(prefix: "TwinHarborIssues")
  }

  deinit {
    fixture.cleanup()
  }

  @Test func testSymlinksAreNeverFollowedAndReportIssue() throws {
    let externalDir = try fixture.createDirectory(
      in: fixture.rootURL, relativePath: "external-secret")
    try fixture.writeText(in: externalDir, relativePath: "outside.txt", text: "must not traverse")
    let targetFile = try fixture.writeText(
      in: fixture.sourceURL, relativePath: "real.txt", text: "real")
    try fixture.writeText(in: fixture.backupURL, relativePath: "real.txt", text: "real")

    // 1. Symlink to file (both sides)
    try fixture.createSymlink(
      in: fixture.sourceURL, relativePath: "link-to-file", destination: targetFile.path)
    try fixture.createSymlink(
      in: fixture.backupURL, relativePath: "link-to-file", destination: targetFile.path)

    // 2. Symlink to external directory (source only)
    try fixture.createSymlink(
      in: fixture.sourceURL, relativePath: "link-to-dir", destination: externalDir.path)

    // 3. Dangling symlink (backup only)
    try fixture.createSymlink(
      in: fixture.backupURL, relativePath: "dangling-link", destination: "/does/not/exist/anywhere")

    // 4. Symlink cycle inside source (a -> b, b -> a)
    try fixture.createSymlink(
      in: fixture.sourceURL, relativePath: "cycle-a", destination: "cycle-b")
    try fixture.createSymlink(
      in: fixture.sourceURL, relativePath: "cycle-b", destination: "cycle-a")

    // 5. Symlink to directory in source vs real directory with file in backup
    try fixture.createSymlink(
      in: fixture.sourceURL, relativePath: "dir-vs-link", destination: externalDir.path)
    try fixture.writeText(
      in: fixture.backupURL, relativePath: "dir-vs-link/child.txt", text: "backed up")

    let entries = try Verifier.compare(
      source: fixture.sourceURL,
      backup: fixture.backupURL,
      includeHidden: false,
      progress: { _, _, _ in }
    )

    let byPath = Dictionary(uniqueKeysWithValues: entries.map { ($0.path, $0) })

    // Verify symlink to externalDir was NEVER followed.
    #expect(byPath["link-to-dir/outside.txt"] == nil)
    #expect(byPath["real.txt"]?.verdict == .identical)
    #expect(byPath["link-to-file"]?.verdict == .issue)
    #expect(byPath["link-to-dir"]?.verdict == .issue)
    #expect(byPath["dangling-link"]?.verdict == .issue)
    #expect(byPath["cycle-a"]?.verdict == .issue)
    #expect(byPath["cycle-b"]?.verdict == .issue)
    #expect(byPath["dir-vs-link"]?.verdict == .issue)
    // Child inside backup directory whose parent in source is an unfollowed symlink must report .issue (never false .extra).
    #expect(byPath["dir-vs-link/child.txt"]?.verdict == .issue)
    #expect(byPath["dir-vs-link/child.txt"]?.note != nil)
  }

  @Test func testSpecialFilesFIFOAndUnixSocketReportIssueWithoutHanging() throws {
    // Darwin limits sockaddr_un.sun_path to 104 bytes. Per-user temporary paths can exceed it.
    let fixture = try TempFixture(prefix: "ipc", directory: URL(fileURLWithPath: "/private/tmp"))
    defer { fixture.cleanup() }
    _ = try fixture.createFIFO(in: fixture.sourceURL, relativePath: "pipe.fifo")
    let (_, sockFD) = try fixture.createUnixSocket(in: fixture.backupURL, relativePath: "ipc.sock")
    defer { close(sockFD) }

    try fixture.writeText(in: fixture.sourceURL, relativePath: "ok.txt", text: "fine")
    try fixture.writeText(in: fixture.backupURL, relativePath: "ok.txt", text: "fine")

    let entries = try Verifier.compare(
      source: fixture.sourceURL,
      backup: fixture.backupURL,
      includeHidden: false,
      progress: { _, _, _ in }
    )

    let byPath = Dictionary(uniqueKeysWithValues: entries.map { ($0.path, $0) })
    #expect(byPath["ok.txt"]?.verdict == .identical)
    #expect(byPath["pipe.fifo"]?.verdict == .issue)
    #expect(byPath["pipe.fifo"]?.note?.contains("FIFO") == true)
    #expect(byPath["ipc.sock"]?.verdict == .issue)
    #expect(byPath["ipc.sock"]?.note?.contains("socket") == true)
  }

  @Test func testSpecialFileKindClassification() {
    #expect(SpecialFileKind.classify(mode: S_IFIFO) == .fifo)
    #expect(SpecialFileKind.classify(mode: S_IFSOCK) == .socket)
    #expect(SpecialFileKind.classify(mode: S_IFCHR) == .characterDevice)
    #expect(SpecialFileKind.classify(mode: S_IFBLK) == .blockDevice)
    #expect(SpecialFileKind.classify(mode: S_IFWHT) == .whiteout)
    #expect(SpecialFileKind.classify(mode: 0) == .unknown)
  }

  @Test func testFileVersusDirectoryTypeConflictsIncludingEmptyDirectory() throws {
    // Source has file, backup has EMPTY directory.
    try fixture.writeText(in: fixture.sourceURL, relativePath: "conflict-empty", text: "file-data")
    try fixture.createDirectory(in: fixture.backupURL, relativePath: "conflict-empty")

    // Source has directory with child, backup has regular file.
    try fixture.writeText(
      in: fixture.sourceURL, relativePath: "conflict-populated/child.txt", text: "inside")
    try fixture.writeText(
      in: fixture.backupURL, relativePath: "conflict-populated", text: "blocking-file")

    let entries = try Verifier.compare(
      source: fixture.sourceURL,
      backup: fixture.backupURL,
      includeHidden: false,
      progress: { _, _, _ in }
    )

    let byPath = Dictionary(uniqueKeysWithValues: entries.map { ($0.path, $0) })
    #expect(byPath["conflict-empty"]?.verdict == .issue)
    #expect(byPath["conflict-empty"]?.sourceSize == 9)
    #expect(byPath["conflict-empty"]?.backupSize == nil)

    #expect(byPath["conflict-populated"]?.verdict == .issue)
    #expect(byPath["conflict-populated"]?.sourceSize == nil)
    #expect(byPath["conflict-populated"]?.backupSize == 13)
    #expect(byPath["conflict-populated/child.txt"]?.verdict == .missing)
  }

  @Test func testUnreadableRegularFilesIncludingZeroByteNeverReportIdentical() throws {
    let unreadableSrc = try fixture.writeText(
      in: fixture.sourceURL, relativePath: "locked.bin", text: "secret123")
    try fixture.writeText(in: fixture.backupURL, relativePath: "locked.bin", text: "secret123")
    try fixture.setPermissions(0o000, restoreMode: 0o644, at: unreadableSrc)

    let unreadableBak = try fixture.writeText(
      in: fixture.backupURL, relativePath: "locked-bak.bin", text: "secret456")
    try fixture.writeText(in: fixture.sourceURL, relativePath: "locked-bak.bin", text: "secret456")
    try fixture.setPermissions(0o000, restoreMode: 0o644, at: unreadableBak)

    // Even 0-byte unreadable files must NOT short-circuit to .identical.
    let zeroLocked = try fixture.writeFile(
      in: fixture.sourceURL, relativePath: "zero-locked.bin", data: Data())
    try fixture.writeFile(in: fixture.backupURL, relativePath: "zero-locked.bin", data: Data())
    try fixture.setPermissions(0o000, restoreMode: 0o644, at: zeroLocked)

    let entries = try Verifier.compare(
      source: fixture.sourceURL,
      backup: fixture.backupURL,
      includeHidden: false,
      progress: { _, _, _ in }
    )

    #expect(entries.count == 3)
    for entry in entries {
      #expect(entry.verdict == .issue, "Unreadable file \(entry.path) must report .issue")
      #expect(entry.note != nil)
    }
  }

  @Test func testUnreadableSubdirectoriesReportIssueAndDoNotFalseMissingOrExtra() throws {
    // Sibling readable file must still succeed.
    try fixture.writeText(in: fixture.sourceURL, relativePath: "good/ok.txt", text: "hello")
    try fixture.writeText(in: fixture.backupURL, relativePath: "good/ok.txt", text: "hello")

    // 000 directory in source while backup has a file inside it.
    let lockedSrcDir = try fixture.createDirectory(
      in: fixture.sourceURL, relativePath: "locked-src")
    try fixture.writeText(
      in: fixture.sourceURL, relativePath: "locked-src/secret.txt", text: "top-secret")
    try fixture.writeText(
      in: fixture.backupURL, relativePath: "locked-src/secret.txt", text: "top-secret")
    try fixture.setPermissions(0o000, restoreMode: 0o755, at: lockedSrcDir)

    // 100 (execute-only, unreadable) directory in backup while source has a file inside it.
    let execOnlyBakDir = try fixture.createDirectory(
      in: fixture.backupURL, relativePath: "exec-only-bak")
    try fixture.writeText(in: fixture.sourceURL, relativePath: "exec-only-bak/a.txt", text: "data")
    try fixture.writeText(in: fixture.backupURL, relativePath: "exec-only-bak/a.txt", text: "data")
    try fixture.setPermissions(0o100, restoreMode: 0o755, at: execOnlyBakDir)

    // 400 (read-only, non-searchable) directory in source -> readdir succeeds, fstatat fails with EACCES.
    let readOnlyDir = try fixture.createDirectory(
      in: fixture.sourceURL, relativePath: "no-exec-src")
    try fixture.writeText(in: fixture.sourceURL, relativePath: "no-exec-src/item.txt", text: "item")
    try fixture.writeText(in: fixture.backupURL, relativePath: "no-exec-src/item.txt", text: "item")
    try fixture.setPermissions(0o400, restoreMode: 0o755, at: readOnlyDir)

    let entries = try Verifier.compare(
      source: fixture.sourceURL,
      backup: fixture.backupURL,
      includeHidden: false,
      progress: { _, _, _ in }
    )

    let byPath = Dictionary(uniqueKeysWithValues: entries.map { ($0.path, $0) })

    #expect(byPath["good/ok.txt"]?.verdict == .identical)

    #expect(byPath["locked-src"]?.verdict == .issue)
    #expect(byPath["locked-src/secret.txt"]?.verdict == .issue, "Must not falsely report .extra")

    #expect(byPath["exec-only-bak"]?.verdict == .issue)
    #expect(byPath["exec-only-bak/a.txt"]?.verdict == .issue, "Must not falsely report .missing")

    #expect(byPath["no-exec-src/item.txt"]?.verdict == .issue, "fstatat failure must report .issue")
  }
}
