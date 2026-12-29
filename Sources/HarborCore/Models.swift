import Foundation

/// Classification result for a compared relative path between source and backup trees.
public enum Verdict: String, Codable, CaseIterable, Sendable {
  case identical
  case missing
  case extra
  case changed
  case issue
}

/// Comparison record for a single relative path.
public struct Entry: Codable, Sendable, Equatable, Hashable {
  public let path: String
  public let verdict: Verdict
  public let sourceSize: Int64?
  public let backupSize: Int64?
  public let sourceHash: String?
  public let backupHash: String?
  public let note: String?

  public init(
    path: String,
    verdict: Verdict,
    sourceSize: Int64? = nil,
    backupSize: Int64? = nil,
    sourceHash: String? = nil,
    backupHash: String? = nil,
    note: String? = nil
  ) {
    self.path = path
    self.verdict = verdict
    self.sourceSize = sourceSize
    self.backupSize = backupSize
    self.sourceHash = sourceHash
    self.backupHash = backupHash
    self.note = note
  }
}

/// Errors thrown before comparison can begin (invalid or overlapping root directories).
public enum VerifierError: Error, LocalizedError, Sendable, Equatable {
  case notFileURL(role: String, url: URL)
  case directoryNotFound(role: String, path: String)
  case notADirectory(role: String, path: String)
  case unreadableDirectory(role: String, path: String, reason: String)
  case sameDirectory(path: String)
  case nestedDirectories(
    parentRole: String, parentPath: String, childRole: String, childPath: String)

  public var errorDescription: String? {
    switch self {
    case .notFileURL(let role, let url):
      return "The \(role) URL is not a local file URL: \(url.absoluteString)"
    case .directoryNotFound(let role, let path):
      return "The \(role) directory does not exist: \(path)"
    case .notADirectory(let role, let path):
      return "The \(role) path is not a directory: \(path)"
    case .unreadableDirectory(let role, let path, let reason):
      return "The \(role) directory could not be read (\(path)): \(reason)"
    case .sameDirectory(let path):
      return "Source and backup point to the same directory: \(path)"
    case .nestedDirectories(let parentRole, let parentPath, let childRole, let childPath):
      return
        "The \(childRole) directory (\(childPath)) is nested inside the \(parentRole) directory (\(parentPath))."
    }
  }
}
