import CryptoKit
import Foundation
import Testing

@testable import HarborCore

final class ScaleAndChunkingTests {
  private let fixture: TempFixture

  init() throws {
    fixture = try TempFixture(prefix: "TwinHarborScale")
  }

  deinit {
    fixture.cleanup()
  }

  @Test func testLargeMultiChunkFilesIdenticalAndSingleTailBitFlip() throws {
    let fileSize = 24 * 1024 * 1024  // 24 MiB -> 24 chunks at 1 MiB chunk size
    var pattern = Data(count: fileSize)
    pattern.withUnsafeMutableBytes { rawBuf in
      let bytes = rawBuf.bindMemory(to: UInt8.self)
      for i in stride(from: 0, to: bytes.count, by: 4096) {
        bytes[i] = UInt8((i / 4096) & 0xFF)
      }
      bytes[bytes.count - 1] = 0xAA
    }

    let expectedHash = TempFixture.sha256Hex(pattern)

    try fixture.writeFile(in: fixture.sourceURL, relativePath: "huge-same.bin", data: pattern)
    try fixture.writeFile(in: fixture.backupURL, relativePath: "huge-same.bin", data: pattern)

    try fixture.writeFile(in: fixture.sourceURL, relativePath: "huge-tail-flip.bin", data: pattern)
    var corrupted = pattern
    corrupted[fileSize - 1] ^= 0x01  // Flip 1 bit in the very last byte
    let corruptedHash = TempFixture.sha256Hex(corrupted)
    try fixture.writeFile(
      in: fixture.backupURL, relativePath: "huge-tail-flip.bin", data: corrupted)

    let entries = try Verifier.compare(
      source: fixture.sourceURL,
      backup: fixture.backupURL,
      includeHidden: false,
      progress: { _, _, _ in }
    )

    #expect(entries.count == 2)

    #expect(entries[0].path == "huge-same.bin")
    #expect(entries[0].verdict == .identical)
    #expect(entries[0].sourceSize == Int64(fileSize))
    #expect(entries[0].backupSize == Int64(fileSize))
    #expect(entries[0].sourceHash == expectedHash)
    #expect(entries[0].backupHash == expectedHash)

    #expect(entries[1].path == "huge-tail-flip.bin")
    #expect(entries[1].verdict == .changed)
    #expect(entries[1].sourceSize == Int64(fileSize))
    #expect(entries[1].backupSize == Int64(fileSize))
    #expect(entries[1].sourceHash == expectedHash)
    #expect(entries[1].backupHash == corruptedHash)
  }

  @Test func testLargeTreeWithMixedVerdicts() throws {
    // Generate 1,500 files across 30 nested directories covering all 5 verdicts.
    let dirCount = 30
    let filesPerDir = 50

    var expectedIdentical = 0
    var expectedChangedSize = 0
    var expectedChangedHash = 0
    var expectedMissing = 0
    var expectedExtra = 0
    var expectedIssue = 0

    for d in 0..<dirCount {
      let dirName = String(format: "bucket-%02d/sub-%02d", d, d % 5)
      for f in 0..<filesPerDir {
        let globalIndex = d * filesPerDir + f
        let relPath = String(format: "%@/file-%04d.dat", dirName, globalIndex)
        let basePayload = Data(
          "bucket=\(d);file=\(globalIndex);payload=\(String(repeating: "x", count: 256))".utf8)

        switch globalIndex % 25 {
        case 0:
          try fixture.writeFile(in: fixture.sourceURL, relativePath: relPath, data: basePayload)
          expectedMissing += 1
        case 1:
          try fixture.writeFile(in: fixture.backupURL, relativePath: relPath, data: basePayload)
          expectedExtra += 1
        case 2:
          try fixture.writeFile(in: fixture.sourceURL, relativePath: relPath, data: basePayload)
          try fixture.writeFile(
            in: fixture.backupURL, relativePath: relPath, data: basePayload + Data("extra".utf8))
          expectedChangedSize += 1
        case 3:
          var flipped = basePayload
          flipped[flipped.count - 1] ^= 0xFF
          try fixture.writeFile(in: fixture.sourceURL, relativePath: relPath, data: basePayload)
          try fixture.writeFile(in: fixture.backupURL, relativePath: relPath, data: flipped)
          expectedChangedHash += 1
        case 4 where f < 5:
          try fixture.createSymlink(
            in: fixture.sourceURL, relativePath: relPath, destination: "/tmp")
          expectedIssue += 1
        default:
          try fixture.writeFile(in: fixture.sourceURL, relativePath: relPath, data: basePayload)
          try fixture.writeFile(in: fixture.backupURL, relativePath: relPath, data: basePayload)
          expectedIdentical += 1
        }
      }
    }

    let entries = try Verifier.compare(
      source: fixture.sourceURL,
      backup: fixture.backupURL,
      includeHidden: false,
      progress: { _, _, _ in }
    )

    let totalExpected =
      expectedIdentical + expectedChangedSize + expectedChangedHash + expectedMissing
      + expectedExtra + expectedIssue
    #expect(entries.count == totalExpected)

    let counts = Dictionary(grouping: entries, by: \.verdict).mapValues(\.count)
    #expect(counts[.identical] ?? 0 == expectedIdentical)
    #expect(counts[.changed] ?? 0 == expectedChangedSize + expectedChangedHash)
    #expect(counts[.missing] ?? 0 == expectedMissing)
    #expect(counts[.extra] ?? 0 == expectedExtra)
    #expect(counts[.issue] ?? 0 == expectedIssue)

    // Confirm entries are strictly sorted by path.
    let paths = entries.map(\.path)
    #expect(paths == paths.sorted())
  }
}
