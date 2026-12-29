import CryptoKit
import Darwin
import Foundation

/// Outcome of streaming a regular file through SHA-256 with strict mutation checks.
enum HashOutcome: Sendable, Equatable {
  case success(hash: String)
  case failure(reason: String)
}

/// Read-only streaming SHA-256 file hasher with a reusable chunk buffer and TOCTOU/mutation detection.
final class StreamHasher {
  static let defaultChunkSize: Int = 1_048_576  // 1 MiB

  private let chunkSize: Int
  private let buffer: UnsafeMutableRawBufferPointer
  private let onChunkRead: (() -> Void)?

  init(chunkSize: Int = StreamHasher.defaultChunkSize, onChunkRead: (() -> Void)? = nil) {
    precondition(chunkSize > 0, "chunkSize must be positive")
    self.chunkSize = chunkSize
    self.buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: chunkSize, alignment: 64)
    self.onChunkRead = onChunkRead
  }

  deinit {
    buffer.deallocate()
  }

  /// Streams a regular file from disk without following symlinks and detects any read error or concurrent mutation.
  func hashFile(at fsPath: String, expected: FileMetadata) throws -> HashOutcome {
    try Task.checkCancellation()

    // Check all components of the canonical path. A FIFO substitution must not block open.
    let fd = open(fsPath, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC)
    if fd < 0 {
      let err = errno
      if err == ELOOP {
        return .failure(reason: "file was replaced by a symbolic link before read")
      }
      return .failure(reason: "failed to open file: \(POSIXErrorFormat.message(for: err))")
    }
    defer { close(fd) }

    var preStat = stat()
    if fstat(fd, &preStat) != 0 {
      let err = errno
      return .failure(reason: "failed to inspect open file: \(POSIXErrorFormat.message(for: err))")
    }

    guard (preStat.st_mode & S_IFMT) == S_IFREG else {
      return .failure(reason: "file type changed before read")
    }

    let preMetadata = FileMetadata(stat: preStat)
    if preMetadata != expected {
      return .failure(reason: "file changed between scan and read")
    }

    var hasher = SHA256()
    var totalBytesRead: Int64 = 0
    guard let baseAddress = buffer.baseAddress else {
      return .failure(reason: "internal buffer allocation error")
    }

    while true {
      try Task.checkCancellation()

      let bytesRead = read(fd, baseAddress, chunkSize)
      if bytesRead < 0 {
        let err = errno
        if err == EINTR {
          continue
        }
        return .failure(reason: "failed while reading file: \(POSIXErrorFormat.message(for: err))")
      }

      if bytesRead == 0 {
        break
      }

      totalBytesRead += Int64(bytesRead)
      if totalBytesRead > expected.size {
        return .failure(reason: "file grew during read")
      }

      let slice = UnsafeRawBufferPointer(start: baseAddress, count: bytesRead)
      hasher.update(bufferPointer: slice)

      onChunkRead?()
    }

    try Task.checkCancellation()

    if totalBytesRead != expected.size {
      return .failure(
        reason:
          "file size changed during read (expected \(expected.size) bytes, read \(totalBytesRead) bytes)"
      )
    }

    // Re-check open descriptor metadata to detect in-place overwrites, truncations, or metadata changes during read.
    var postFDStat = stat()
    if fstat(fd, &postFDStat) != 0 {
      let err = errno
      return .failure(
        reason: "failed to verify file after read: \(POSIXErrorFormat.message(for: err))")
    }
    guard (postFDStat.st_mode & S_IFMT) == S_IFREG else {
      return .failure(reason: "file type changed during read")
    }
    if FileMetadata(stat: postFDStat) != preMetadata {
      return .failure(reason: "file was modified during read")
    }

    // Re-check path via lstat to detect atomic rename/replacement while reading the old inode.
    var postPathStat = stat()
    if lstat(fsPath, &postPathStat) != 0 {
      let err = errno
      return .failure(
        reason:
          "file disappeared or became inaccessible during read: \(POSIXErrorFormat.message(for: err))"
      )
    }
    guard (postPathStat.st_mode & S_IFMT) == S_IFREG else {
      return .failure(reason: "file was replaced by a non-regular entry during read")
    }
    if FileMetadata(stat: postPathStat) != preMetadata {
      return .failure(reason: "file was replaced or modified at path during read")
    }

    let digest = hasher.finalize()
    return .success(hash: Self.hexString(from: digest))
  }

  /// Re-verifies via `lstat` that a previously hashed path still matches its scanned metadata.
  static func verifyUnchangedOnDisk(at fsPath: String, expected: FileMetadata) -> String? {
    var st = stat()
    if lstat(fsPath, &st) != 0 {
      let err = errno
      return
        "file disappeared or became inaccessible after read: \(POSIXErrorFormat.message(for: err))"
    }
    guard (st.st_mode & S_IFMT) == S_IFREG else {
      return "file was replaced by a non-regular entry after read"
    }
    if FileMetadata(stat: st) != expected {
      return "file was modified or replaced after read"
    }
    return nil
  }

  static func hexString(from digest: SHA256.Digest) -> String {
    let hexDigits: [UInt8] = [
      0x30, 0x31, 0x32, 0x33, 0x34, 0x35, 0x36, 0x37,
      0x38, 0x39, 0x61, 0x62, 0x63, 0x64, 0x65, 0x66,
    ]
    var output = [UInt8]()
    output.reserveCapacity(64)
    for byte in digest {
      output.append(hexDigits[Int(byte >> 4)])
      output.append(hexDigits[Int(byte & 0x0F)])
    }
    return String(decoding: output, as: UTF8.self)
  }
}
