import CryptoKit
import Darwin
import Foundation
import Testing

/// Shared temporary filesystem fixture helper with permission restoration on cleanup.
final class TempFixture {
  let rootURL: URL
  let sourceURL: URL
  let backupURL: URL
  private var chmodRestoreList: [(path: String, mode: mode_t)] = []

  init(prefix: String = "TwinHarborTest", directory: URL = FileManager.default.temporaryDirectory)
    throws
  {
    let base =
      directory
      .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
    let src = base.appendingPathComponent("source", isDirectory: true)
    let bak = base.appendingPathComponent("backup", isDirectory: true)
    try FileManager.default.createDirectory(
      at: base, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    try FileManager.default.createDirectory(at: src, withIntermediateDirectories: false)
    try FileManager.default.createDirectory(at: bak, withIntermediateDirectories: true)
    self.rootURL = base
    self.sourceURL = src
    self.backupURL = bak
  }

  func cleanup() {
    for item in chmodRestoreList.reversed() {
      chmod(item.path, item.mode)
    }
    chmodRestoreList.removeAll()
    try? FileManager.default.removeItem(at: rootURL)
  }

  @discardableResult
  func writeFile(in base: URL, relativePath: String, data: Data) throws -> URL {
    let url = base.appendingPathComponent(relativePath)
    let parent = url.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
    try data.write(to: url, options: .atomic)
    return url
  }

  @discardableResult
  func writeText(in base: URL, relativePath: String, text: String) throws -> URL {
    try writeFile(in: base, relativePath: relativePath, data: Data(text.utf8))
  }

  @discardableResult
  func createDirectory(in base: URL, relativePath: String) throws -> URL {
    let url = base.appendingPathComponent(relativePath, isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }

  func setPermissions(_ mode: mode_t, restoreMode: mode_t, at url: URL) throws {
    chmodRestoreList.append((path: url.path, mode: restoreMode))
    guard chmod(url.path, mode) == 0 else {
      throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
    }
  }

  @discardableResult
  func createSymlink(in base: URL, relativePath: String, destination: String) throws -> URL {
    let url = base.appendingPathComponent(relativePath)
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(atPath: url.path, withDestinationPath: destination)
    return url
  }

  func createFIFO(in base: URL, relativePath: String) throws -> URL {
    let url = base.appendingPathComponent(relativePath)
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    guard mkfifo(url.path, 0o644) == 0 else {
      throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
    }
    return url
  }

  func createUnixSocket(in base: URL, relativePath: String) throws -> (url: URL, fd: Int32) {
    let url = base.appendingPathComponent(relativePath)
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)

    let sockFD = socket(AF_UNIX, SOCK_STREAM, 0)
    guard sockFD >= 0 else {
      throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
    }

    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let pathBytes = Array(url.path.utf8)
    let maxLen = MemoryLayout.size(ofValue: addr.sun_path) - 1
    guard pathBytes.count <= maxLen else {
      close(sockFD)
      throw NSError(domain: NSPOSIXErrorDomain, code: Int(ENAMETOOLONG))
    }
    withUnsafeMutableBytes(of: &addr.sun_path) { rawBuf in
      for (index, byte) in pathBytes.enumerated() {
        rawBuf[index] = byte
      }
      rawBuf[pathBytes.count] = 0
    }

    let bindResult = withUnsafePointer(to: &addr) { ptr in
      ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
        bind(sockFD, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
    guard bindResult == 0 else {
      let err = errno
      close(sockFD)
      throw NSError(domain: NSPOSIXErrorDomain, code: Int(err))
    }
    return (url, sockFD)
  }

  static func sha256Hex(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }
}

/// Thread-safe collector for `@Sendable` progress updates in tests.
final class LockedArray<Element: Sendable>: @unchecked Sendable {
  private let lock = NSLock()
  private var storage: [Element] = []

  func append(_ element: Element) {
    lock.lock()
    storage.append(element)
    lock.unlock()
  }

  var values: [Element] {
    lock.lock()
    defer { lock.unlock() }
    return storage
  }
}
