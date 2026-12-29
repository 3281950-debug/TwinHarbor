import Darwin
import Foundation
import Testing

@testable import HarborCore

final class RootValidationTests {
  private let fixture: TempFixture

  init() throws {
    fixture = try TempFixture(prefix: "TwinHarborRoot")
  }

  deinit {
    fixture.cleanup()
  }

  @Test func testRejectsSameDirectoryDirectAndTrailingSlash() throws {
    expectFailure(
      try Verifier.compare(
        source: fixture.sourceURL, backup: fixture.sourceURL, includeHidden: false,
        progress: { _, _, _ in })
    ) { error in
      guard case VerifierError.sameDirectory = error else {
        Issue.record("Expected sameDirectory, got \(error)")
        return
      }
    }

    let withSlash = URL(fileURLWithPath: fixture.sourceURL.path + "/", isDirectory: true)
    expectFailure(
      try Verifier.compare(
        source: fixture.sourceURL, backup: withSlash, includeHidden: false, progress: { _, _, _ in }
      )
    ) { error in
      guard case VerifierError.sameDirectory = error else {
        Issue.record("Expected sameDirectory, got \(error)")
        return
      }
    }
  }

  @Test func testRejectsSameDirectoryViaSymlinkAlias() throws {
    let symlinkRoot = fixture.rootURL.appendingPathComponent("alias-to-source")
    try FileManager.default.createSymbolicLink(
      atPath: symlinkRoot.path, withDestinationPath: fixture.sourceURL.path)

    expectFailure(
      try Verifier.compare(
        source: fixture.sourceURL, backup: symlinkRoot, includeHidden: false,
        progress: { _, _, _ in })
    ) { error in
      guard case VerifierError.sameDirectory = error else {
        Issue.record("Expected sameDirectory, got \(error)")
        return
      }
    }
  }

  @Test func testRejectsNestedDirectoriesBothDirectionsAndViaSymlink() throws {
    let nestedInsideSource = try fixture.createDirectory(
      in: fixture.sourceURL, relativePath: "a/b/nested-backup")
    expectFailure(
      try Verifier.compare(
        source: fixture.sourceURL, backup: nestedInsideSource, includeHidden: false,
        progress: { _, _, _ in })
    ) { error in
      guard
        case VerifierError.nestedDirectories(parentRole: "source", _, childRole: "backup", _) =
          error
      else {
        Issue.record("Expected nestedDirectories (backup inside source), got \(error)")
        return
      }
    }

    let nestedInsideBackup = try fixture.createDirectory(
      in: fixture.backupURL, relativePath: "inner-source")
    expectFailure(
      try Verifier.compare(
        source: nestedInsideBackup, backup: fixture.backupURL, includeHidden: false,
        progress: { _, _, _ in })
    ) { error in
      guard
        case VerifierError.nestedDirectories(parentRole: "backup", _, childRole: "source", _) =
          error
      else {
        Issue.record("Expected nestedDirectories (source inside backup), got \(error)")
        return
      }
    }

    // Symlink pointing to nested subdirectory inside source must also be rejected.
    let aliasToNested = fixture.rootURL.appendingPathComponent("alias-nested")
    try FileManager.default.createSymbolicLink(
      atPath: aliasToNested.path, withDestinationPath: nestedInsideSource.path)
    expectFailure(
      try Verifier.compare(
        source: fixture.sourceURL, backup: aliasToNested, includeHidden: false,
        progress: { _, _, _ in })
    ) { error in
      guard case VerifierError.nestedDirectories = error else {
        Issue.record("Expected nestedDirectories via symlink, got \(error)")
        return
      }
    }
  }

  @Test func testAllowsSiblingDirectoriesWithSharedStringPrefix() throws {
    let dirA = fixture.rootURL.appendingPathComponent("archive", isDirectory: true)
    let dirB = fixture.rootURL.appendingPathComponent("archive-2026", isDirectory: true)
    try FileManager.default.createDirectory(at: dirA, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: dirB, withIntermediateDirectories: true)
    try fixture.writeText(in: dirA, relativePath: "ok.txt", text: "yes")
    try fixture.writeText(in: dirB, relativePath: "ok.txt", text: "yes")

    let entries = try Verifier.compare(
      source: dirA, backup: dirB, includeHidden: false, progress: { _, _, _ in })
    #expect(entries.count == 1)
    #expect(entries[0].verdict == .identical)
  }

  @Test func testRejectsMissingNonDirectoryNonFileURLAndUnreadableRoot() throws {
    let missing = fixture.rootURL.appendingPathComponent("does-not-exist", isDirectory: true)
    expectFailure(
      try Verifier.compare(
        source: missing, backup: fixture.backupURL, includeHidden: false, progress: { _, _, _ in })
    ) { error in
      guard case VerifierError.directoryNotFound(role: "source", _) = error else {
        Issue.record("Expected directoryNotFound, got \(error)")
        return
      }
    }

    let regularFile = try fixture.writeText(
      in: fixture.rootURL, relativePath: "not-a-dir.txt", text: "hi")
    expectFailure(
      try Verifier.compare(
        source: fixture.sourceURL, backup: regularFile, includeHidden: false,
        progress: { _, _, _ in })
    ) { error in
      guard case VerifierError.notADirectory(role: "backup", _) = error else {
        Issue.record("Expected notADirectory, got \(error)")
        return
      }
    }

    let remoteURL = try #require(URL(string: "https://example.com/backup"))
    expectFailure(
      try Verifier.compare(
        source: remoteURL, backup: fixture.backupURL, includeHidden: false, progress: { _, _, _ in }
      )
    ) { error in
      guard case VerifierError.notFileURL(role: "source", _) = error else {
        Issue.record("Expected notFileURL, got \(error)")
        return
      }
    }

    let lockedRoot = try fixture.createDirectory(in: fixture.rootURL, relativePath: "locked-root")
    try fixture.setPermissions(0o000, restoreMode: 0o755, at: lockedRoot)
    expectFailure(
      try Verifier.compare(
        source: lockedRoot, backup: fixture.backupURL, includeHidden: false,
        progress: { _, _, _ in })
    ) { error in
      guard case VerifierError.unreadableDirectory(role: "source", _, _) = error else {
        Issue.record("Expected unreadableDirectory, got \(error)")
        return
      }
    }
  }

  @Test func testRejectsCaseInsensitiveSameAndNestedRootsWhenVolumeIsCaseInsensitive() throws {
    let upperDir = fixture.rootURL.appendingPathComponent("CaseDir", isDirectory: true)
    let lowerDir = fixture.rootURL.appendingPathComponent("casedir", isDirectory: true)
    try FileManager.default.createDirectory(at: upperDir, withIntermediateDirectories: true)

    // Probe whether temp volume is case-insensitive.
    var st = stat()
    guard stat(lowerDir.path, &st) == 0 else {
      // Case-sensitive volume; skip only this volume-specific assertion.
      return
    }

    expectFailure(
      try Verifier.compare(
        source: upperDir, backup: lowerDir, includeHidden: false, progress: { _, _, _ in })
    ) { error in
      guard case VerifierError.sameDirectory = error else {
        Issue.record("Expected sameDirectory for case-insensitive alias, got \(error)")
        return
      }
    }

    let sub = try fixture.createDirectory(in: upperDir, relativePath: "child")
    let lowerChild = lowerDir.appendingPathComponent("child", isDirectory: true)
    #expect(FileManager.default.fileExists(atPath: sub.path))
    expectFailure(
      try Verifier.compare(
        source: upperDir, backup: lowerChild, includeHidden: false, progress: { _, _, _ in })
    ) { error in
      guard case VerifierError.nestedDirectories = error else {
        Issue.record("Expected nestedDirectories for case-insensitive child, got \(error)")
        return
      }
    }
  }
}

private func expectFailure<T>(_ run: @autoclosure () throws -> T, check: (Error) -> Void) {
  do {
    _ = try run()
    Issue.record("Expected an error")
  } catch { check(error) }
}
