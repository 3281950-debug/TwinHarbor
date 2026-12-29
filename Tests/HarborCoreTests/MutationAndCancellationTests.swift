import Darwin
import Foundation
import Testing

@testable import HarborCore

final class MutationAndCancellationTests {
  private let fixture: TempFixture

  init() throws {
    fixture = try TempFixture(prefix: "TwinHarborMutation")
  }

  deinit {
    fixture.cleanup()
  }

  @Test func testMutationBetweenScanAndReadReportsIssueForAllMutationTypes() throws {
    let targetSameSize = try fixture.writeText(
      in: fixture.sourceURL, relativePath: "b-samesize.txt", text: "AAAA")
    try fixture.writeText(in: fixture.backupURL, relativePath: "b-samesize.txt", text: "AAAA")

    let targetDeleted = try fixture.writeText(
      in: fixture.sourceURL, relativePath: "c-deleted.txt", text: "BBBB")
    try fixture.writeText(in: fixture.backupURL, relativePath: "c-deleted.txt", text: "BBBB")

    let targetSymlinked = try fixture.writeText(
      in: fixture.sourceURL, relativePath: "d-symlink.txt", text: "CCCC")
    try fixture.writeText(in: fixture.backupURL, relativePath: "d-symlink.txt", text: "CCCC")

    let targetFIFO = try fixture.writeText(
      in: fixture.sourceURL, relativePath: "e-fifo.txt", text: "DDDD")
    try fixture.writeText(in: fixture.backupURL, relativePath: "e-fifo.txt", text: "DDDD")

    // Trigger file processed first in lexicographic order.
    try fixture.writeText(in: fixture.sourceURL, relativePath: "a-trigger.txt", text: "trigger")
    try fixture.writeText(in: fixture.backupURL, relativePath: "a-trigger.txt", text: "trigger")

    let decoyPath = try fixture.writeText(
      in: fixture.rootURL, relativePath: "decoy.txt", text: "CCCC"
    ).path

    let mutated = LockedArray<Bool>()
    let entries = try Verifier.compare(
      source: fixture.sourceURL,
      backup: fixture.backupURL,
      includeHidden: false
    ) { completed, _, currentPath in
      if completed == 1 && currentPath == "a-trigger.txt" && mutated.values.isEmpty {
        mutated.append(true)
        // 1. Overwrite with same size (different bytes & updated mtime/ctime/inode)
        try? Data("ZZZZ".utf8).write(to: targetSameSize, options: .atomic)
        // 2. Delete
        try? FileManager.default.removeItem(at: targetDeleted)
        // 3. Replace with symlink to decoy with identical content
        try? FileManager.default.removeItem(at: targetSymlinked)
        try? FileManager.default.createSymbolicLink(
          atPath: targetSymlinked.path, withDestinationPath: decoyPath)
        // 4. Replace with FIFO (must not hang on open!)
        try? FileManager.default.removeItem(at: targetFIFO)
        _ = mkfifo(targetFIFO.path, 0o644)
      }
    }

    let byPath = Dictionary(uniqueKeysWithValues: entries.map { ($0.path, $0) })
    #expect(byPath["a-trigger.txt"]?.verdict == .identical)
    #expect(byPath["b-samesize.txt"]?.verdict == .issue)
    #expect(byPath["c-deleted.txt"]?.verdict == .issue)
    #expect(byPath["d-symlink.txt"]?.verdict == .issue)
    #expect(byPath["e-fifo.txt"]?.verdict == .issue)
  }

  @Test func testMidReadInPlaceSameSizeOverwriteReportsIssue() throws {
    let payload = Data(repeating: 0x41, count: 32 * 1024)
    let srcURL = try fixture.writeFile(
      in: fixture.sourceURL, relativePath: "stream.bin", data: payload)
    try fixture.writeFile(in: fixture.backupURL, relativePath: "stream.bin", data: payload)

    // Ensure mtime/ctime advances distinctly when mutated.
    usleep(10_000)

    var chunkCount = 0
    let entries = try Verifier.compareInternal(
      source: fixture.sourceURL,
      backup: fixture.backupURL,
      includeHidden: false,
      chunkSize: 4096,
      onChunkRead: {
        chunkCount += 1
        if chunkCount == 2 {
          // In-place overwrite keeping the EXACT same file length and inode.
          let fd = open(srcURL.path, O_WRONLY)
          if fd >= 0 {
            let patch: [UInt8] = [0xFF, 0xFE, 0xFD, 0xFC]
            _ = pwrite(fd, patch, patch.count, 0)
            close(fd)
          }
        }
      },
      progress: { _, _, _ in }
    )

    #expect(entries.count == 1)
    #expect(entries[0].verdict == .issue)
    #expect(
      entries[0].note?.contains("modified") == true || entries[0].note?.contains("changed") == true)
  }

  @Test func testMidReadTruncationAndAppendAndAtomicRenameReportIssue() throws {
    // Case 1: Truncation mid-read
    let payload = Data(repeating: 0x55, count: 32 * 1024)
    let truncURL = try fixture.writeFile(
      in: fixture.sourceURL, relativePath: "trunc.bin", data: payload)
    try fixture.writeFile(in: fixture.backupURL, relativePath: "trunc.bin", data: payload)

    var truncChunks = 0
    let truncEntries = try Verifier.compareInternal(
      source: fixture.sourceURL,
      backup: fixture.backupURL,
      includeHidden: false,
      chunkSize: 4096,
      onChunkRead: {
        truncChunks += 1
        if truncChunks == 1 {
          _ = truncate(truncURL.path, 4096)
        }
      },
      progress: { _, _, _ in }
    )
    #expect(truncEntries.count == 1)
    #expect(truncEntries[0].verdict == .issue)

    // Reset fixture for Case 2: Append mid-read
    try FileManager.default.removeItem(at: truncURL)
    try FileManager.default.removeItem(at: fixture.backupURL.appendingPathComponent("trunc.bin"))

    let growURL = try fixture.writeFile(
      in: fixture.sourceURL, relativePath: "grow.bin", data: payload)
    try fixture.writeFile(in: fixture.backupURL, relativePath: "grow.bin", data: payload)

    var growChunks = 0
    let growEntries = try Verifier.compareInternal(
      source: fixture.sourceURL,
      backup: fixture.backupURL,
      includeHidden: false,
      chunkSize: 4096,
      onChunkRead: {
        growChunks += 1
        if growChunks == 1 {
          let fd = open(growURL.path, O_WRONLY | O_APPEND)
          if fd >= 0 {
            let extra = [UInt8](repeating: 0x99, count: 8192)
            _ = write(fd, extra, extra.count)
            close(fd)
          }
        }
      },
      progress: { _, _, _ in }
    )
    #expect(growEntries.count == 1)
    #expect(growEntries[0].verdict == .issue)

    // Reset fixture for Case 3: Atomic rename replacement mid-read (old fd reads unchanged bytes, path now points to new inode!)
    try FileManager.default.removeItem(at: growURL)
    try FileManager.default.removeItem(at: fixture.backupURL.appendingPathComponent("grow.bin"))

    let atomicURL = try fixture.writeFile(
      in: fixture.sourceURL, relativePath: "atomic.bin", data: payload)
    try fixture.writeFile(in: fixture.backupURL, relativePath: "atomic.bin", data: payload)

    var atomicChunks = 0
    let atomicEntries = try Verifier.compareInternal(
      source: fixture.sourceURL,
      backup: fixture.backupURL,
      includeHidden: false,
      chunkSize: 4096,
      onChunkRead: {
        atomicChunks += 1
        if atomicChunks == 1 {
          // Atomically swap a brand new file with identical length at the same path.
          try? Data(repeating: 0x77, count: 32 * 1024).write(to: atomicURL, options: .atomic)
        }
      },
      progress: { _, _, _ in }
    )
    #expect(atomicEntries.count == 1)
    #expect(atomicEntries[0].verdict == .issue)
  }

  @Test func testSourceMutatedWhileBackupIsBeingHashedReportsIssue() throws {
    let payload = Data(repeating: 0x33, count: 16 * 1024)
    let srcURL = try fixture.writeFile(
      in: fixture.sourceURL, relativePath: "drift.bin", data: payload)
    try fixture.writeFile(in: fixture.backupURL, relativePath: "drift.bin", data: payload)

    // With 4 KiB chunk size on 16 KiB files, source reads chunks 1..4 and backup reads chunks 5..8.
    var totalChunks = 0
    let entries = try Verifier.compareInternal(
      source: fixture.sourceURL,
      backup: fixture.backupURL,
      includeHidden: false,
      chunkSize: 4096,
      onChunkRead: {
        totalChunks += 1
        if totalChunks == 6 {
          // Mutate source while backup is mid-hash!
          try? Data(repeating: 0x44, count: 16 * 1024).write(to: srcURL, options: .atomic)
        }
      },
      progress: { _, _, _ in }
    )

    #expect(entries.count == 1)
    #expect(entries[0].verdict == .issue)
    #expect(entries[0].note?.contains("Source") == true)
  }

  @Test func testProgressCallbackInvariants() throws {
    for i in 0..<12 {
      let name = String(format: "file-%02d.txt", i)
      try fixture.writeText(in: fixture.sourceURL, relativePath: name, text: "payload-\(i)")
      try fixture.writeText(in: fixture.backupURL, relativePath: name, text: "payload-\(i)")
    }

    let updates = LockedArray<(Int, Int, String)>()
    let entries = try Verifier.compare(
      source: fixture.sourceURL,
      backup: fixture.backupURL,
      includeHidden: false
    ) { completed, total, path in
      updates.append((completed, total, path))
    }

    let recorded = updates.values
    #expect(entries.count == 12)
    #expect(!(recorded.isEmpty))
    #expect(recorded.first?.0 == 0)
    #expect(recorded.last?.0 == 12)

    var previousCompleted = -1
    for (completed, total, path) in recorded {
      #expect(total == 12)
      #expect(completed >= 0)
      #expect(completed <= total)
      #expect(completed >= previousCompleted)
      #expect(!(path.isEmpty))
      previousCompleted = completed
    }
  }

  @Test func testPreCancelledTaskImmediatelyThrowsCancellationError() async throws {
    try fixture.writeText(in: fixture.sourceURL, relativePath: "a.txt", text: "data")
    try fixture.writeText(in: fixture.backupURL, relativePath: "a.txt", text: "data")

    let sourceURL = fixture.sourceURL
    let backupURL = fixture.backupURL

    let task = Task<Void, Error> {
      await Task.yield()
      _ = try Verifier.compare(
        source: sourceURL, backup: backupURL, includeHidden: false, progress: { _, _, _ in })
    }
    task.cancel()

    do {
      try await task.value
      Issue.record("Expected CancellationError")
    } catch is CancellationError {
      // Expected.
    }
  }

  @Test func testMidRunCancellationStopsPromptly() async throws {
    for i in 0..<200 {
      let name = String(format: "item-%03d.bin", i)
      let data = Data(repeating: UInt8(i & 0xFF), count: 16 * 1024)
      try fixture.writeFile(in: fixture.sourceURL, relativePath: name, data: data)
      try fixture.writeFile(in: fixture.backupURL, relativePath: name, data: data)
    }

    let sourceURL = fixture.sourceURL
    let backupURL = fixture.backupURL
    let maxObserved = LockedArray<Int>()

    let taskBox = LockedArray<Task<[Entry], Error>>()
    let task = Task.detached { () throws -> [Entry] in
      try Verifier.compare(source: sourceURL, backup: backupURL, includeHidden: false) {
        completed, _, _ in
        maxObserved.append(completed)
        if completed == 5 {
          taskBox.values.first?.cancel()
        }
      }
    }
    taskBox.append(task)

    do {
      _ = try await task.value
      Issue.record("Expected CancellationError mid-run")
    } catch is CancellationError {
      let highest = maxObserved.values.max() ?? 0
      #expect(highest < 50, "Cancellation must stop promptly instead of processing all 200 items")
    }
  }

  @Test func testMidChunkedLargeFileCancellationStopsPromptly() async throws {
    let largeData = Data(repeating: 0x2A, count: 8 * 1024 * 1024)  // 8 MiB
    try fixture.writeFile(in: fixture.sourceURL, relativePath: "large.bin", data: largeData)
    try fixture.writeFile(in: fixture.backupURL, relativePath: "large.bin", data: largeData)

    let sourceURL = fixture.sourceURL
    let backupURL = fixture.backupURL
    let chunksObserved = LockedArray<Int>()
    let taskBox = LockedArray<Task<[Entry], Error>>()

    let task = Task.detached { () throws -> [Entry] in
      var counter = 0
      return try Verifier.compareInternal(
        source: sourceURL,
        backup: backupURL,
        includeHidden: false,
        chunkSize: 64 * 1024,  // 128 chunks per file
        onChunkRead: {
          counter += 1
          chunksObserved.append(counter)
          if counter == 4 {
            taskBox.values.first?.cancel()
          }
        },
        progress: { _, _, _ in }
      )
    }
    taskBox.append(task)

    do {
      _ = try await task.value
      Issue.record("Expected CancellationError inside streaming hash loop")
    } catch is CancellationError {
      let count = chunksObserved.values.count
      #expect(count < 20, "Cancellation must abort inside the chunked read loop")
    }
  }
}
