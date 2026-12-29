import Darwin
import Foundation

/// POSIX device + inode identity for a filesystem object.
struct FileIdentity: Hashable, Sendable {
  let device: dev_t
  let inode: ino_t

  init(stat buf: stat) {
    self.device = buf.st_dev
    self.inode = buf.st_ino
  }
}

/// Snapshot of regular-file metadata captured via `lstat`/`fstatat`/`fstat`.
struct FileMetadata: Equatable, Sendable {
  let device: dev_t
  let inode: ino_t
  let size: Int64
  let mtimeSec: Int
  let mtimeNsec: Int
  let ctimeSec: Int
  let ctimeNsec: Int

  init(stat buf: stat) {
    self.device = buf.st_dev
    self.inode = buf.st_ino
    self.size = Int64(buf.st_size)
    self.mtimeSec = buf.st_mtimespec.tv_sec
    self.mtimeNsec = buf.st_mtimespec.tv_nsec
    self.ctimeSec = buf.st_ctimespec.tv_sec
    self.ctimeNsec = buf.st_ctimespec.tv_nsec
  }
}

/// Classification of non-regular, non-directory, non-symlink POSIX entries.
enum SpecialFileKind: String, Equatable, Sendable {
  case fifo = "FIFO (named pipe)"
  case socket = "Unix domain socket"
  case characterDevice = "character device"
  case blockDevice = "block device"
  case whiteout = "whiteout"
  case unknown = "unsupported special file"

  static func classify(mode: mode_t) -> SpecialFileKind {
    switch mode & S_IFMT {
    case S_IFIFO:
      return .fifo
    case S_IFSOCK:
      return .socket
    case S_IFCHR:
      return .characterDevice
    case S_IFBLK:
      return .blockDevice
    case S_IFWHT:
      return .whiteout
    default:
      return .unknown
    }
  }
}

/// Scanned entry observed on one side of the comparison.
enum ScannedNode: Sendable {
  case regularFile(fsPath: String, metadata: FileMetadata)
  case symlink(fsPath: String)
  case special(kind: SpecialFileKind)
  case directoryError(reason: String)
  case statError(reason: String)
  case unicodeCollision(names: [String])
}

/// Complete read-only inventory collected from one root directory.
struct TreeSnapshot: Sendable {
  /// Non-directory entries plus unreadable/failed directories, keyed by relative path.
  let items: [String: ScannedNode]
  /// Preserved display spelling for each key (keeps exact relative path from filesystem).
  let displayPaths: [String: String]
  /// Relative paths of readable directories (used only for type-conflict detection; never emitted on their own).
  let readableDirectories: Set<String>
  /// Relative paths whose descendants could not be verified on this side (traversal failure, symlink, stat error, or collision).
  let opaqueAncestors: [String: String]
}

/// Validated canonical root directory representation.
struct ValidatedRoot: Sendable {
  let canonicalPath: String
  let identity: FileIdentity
}

enum POSIXErrorFormat {
  static func message(for code: Int32) -> String {
    if let cString = strerror(code) {
      return String(cString: cString)
    }
    return "POSIX error \(code)"
  }
}

/// Validates root directories before traversal, rejecting missing, non-directory, unreadable, identical, or nested roots.
enum RootValidator {
  static func validate(source: URL, backup: URL) throws -> (
    source: ValidatedRoot, backup: ValidatedRoot
  ) {
    try Task.checkCancellation()

    let validatedSource = try validateSingleRoot(url: source, role: "source")
    try Task.checkCancellation()

    let validatedBackup = try validateSingleRoot(url: backup, role: "backup")
    try Task.checkCancellation()

    if validatedSource.identity == validatedBackup.identity
      || validatedSource.canonicalPath == validatedBackup.canonicalPath
    {
      throw VerifierError.sameDirectory(path: validatedSource.canonicalPath)
    }

    if isPath(validatedBackup.canonicalPath, inside: validatedSource.canonicalPath)
      || hasAncestor(
        identity: validatedSource.identity, startingFrom: validatedBackup.canonicalPath)
    {
      throw VerifierError.nestedDirectories(
        parentRole: "source",
        parentPath: validatedSource.canonicalPath,
        childRole: "backup",
        childPath: validatedBackup.canonicalPath
      )
    }

    if isPath(validatedSource.canonicalPath, inside: validatedBackup.canonicalPath)
      || hasAncestor(
        identity: validatedBackup.identity, startingFrom: validatedSource.canonicalPath)
    {
      throw VerifierError.nestedDirectories(
        parentRole: "backup",
        parentPath: validatedBackup.canonicalPath,
        childRole: "source",
        childPath: validatedSource.canonicalPath
      )
    }

    return (validatedSource, validatedBackup)
  }

  private static func validateSingleRoot(url: URL, role: String) throws -> ValidatedRoot {
    guard url.isFileURL else {
      throw VerifierError.notFileURL(role: role, url: url)
    }

    let rawPath = url.path
    guard !rawPath.isEmpty else {
      throw VerifierError.directoryNotFound(role: role, path: rawPath)
    }

    // First stat following symlinks on the root itself so aliases like /tmp -> /private/tmp work.
    var st = stat()
    if stat(rawPath, &st) != 0 {
      let err = errno
      switch err {
      case ENOENT, ENOTDIR:
        throw VerifierError.directoryNotFound(role: role, path: rawPath)
      default:
        throw VerifierError.unreadableDirectory(
          role: role,
          path: rawPath,
          reason: POSIXErrorFormat.message(for: err)
        )
      }
    }

    guard (st.st_mode & S_IFMT) == S_IFDIR else {
      throw VerifierError.notADirectory(role: role, path: rawPath)
    }

    // Open read-only as a directory to verify read permission and retrieve canonical path via F_GETPATH.
    let fd = open(rawPath, O_RDONLY | O_DIRECTORY)
    if fd < 0 {
      let err = errno
      switch err {
      case ENOENT:
        throw VerifierError.directoryNotFound(role: role, path: rawPath)
      case ENOTDIR:
        throw VerifierError.notADirectory(role: role, path: rawPath)
      default:
        throw VerifierError.unreadableDirectory(
          role: role,
          path: rawPath,
          reason: POSIXErrorFormat.message(for: err)
        )
      }
    }
    defer { close(fd) }

    var fdStat = stat()
    if fstat(fd, &fdStat) != 0 {
      let err = errno
      throw VerifierError.unreadableDirectory(
        role: role,
        path: rawPath,
        reason: POSIXErrorFormat.message(for: err)
      )
    }

    guard (fdStat.st_mode & S_IFMT) == S_IFDIR else {
      throw VerifierError.notADirectory(role: role, path: rawPath)
    }

    let canonicalPath = canonicalPathFromFD(fd) ?? resolveFallbackPath(rawPath)
    return ValidatedRoot(canonicalPath: canonicalPath, identity: FileIdentity(stat: fdStat))
  }

  private static func canonicalPathFromFD(_ fd: Int32) -> String? {
    var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
    let result = buffer.withUnsafeMutableBufferPointer { ptr -> Int32 in
      guard let base = ptr.baseAddress else { return -1 }
      return fcntl(fd, F_GETPATH, base)
    }
    guard result == 0 else { return nil }
    return normalizeTrailingSlash(String(cString: buffer))
  }

  private static func resolveFallbackPath(_ rawPath: String) -> String {
    if let resolved = realpath(rawPath, nil) {
      defer { free(resolved) }
      return normalizeTrailingSlash(String(cString: resolved))
    }
    return normalizeTrailingSlash(URL(fileURLWithPath: rawPath).standardizedFileURL.path)
  }

  private static func normalizeTrailingSlash(_ path: String) -> String {
    guard path.count > 1 else { return path }
    var trimmed = path
    while trimmed.count > 1 && trimmed.hasSuffix("/") {
      trimmed.removeLast()
    }
    return trimmed
  }

  static func isPath(_ candidateChild: String, inside parent: String) -> Bool {
    let childNorm = normalizeTrailingSlash(candidateChild)
    let parentNorm = normalizeTrailingSlash(parent)
    guard childNorm != parentNorm else { return false }
    if parentNorm == "/" {
      return childNorm.hasPrefix("/")
    }
    return childNorm.hasPrefix(parentNorm + "/")
  }

  /// Walks up parent directories via `stat` to catch nesting even across case-insensitivity, firmlinks, or mount aliases.
  private static func hasAncestor(identity target: FileIdentity, startingFrom canonicalPath: String)
    -> Bool
  {
    var current = canonicalPath
    var visitedIdentities = Set<FileIdentity>()

    while true {
      let parent = parentDirectory(of: current)
      if parent == current {
        return false
      }

      var st = stat()
      guard stat(parent, &st) == 0 else {
        return false
      }
      let parentID = FileIdentity(stat: st)
      if parentID == target {
        return true
      }
      if !visitedIdentities.insert(parentID).inserted {
        return false
      }
      current = parent
    }
  }

  private static func parentDirectory(of normalizedPath: String) -> String {
    guard normalizedPath != "/" else { return "/" }
    guard let slashIndex = normalizedPath.lastIndex(of: "/") else { return "/" }
    if slashIndex == normalizedPath.startIndex {
      return "/"
    }
    return String(normalizedPath[..<slashIndex])
  }
}

/// Iterative, read-only POSIX directory scanner that never follows symlinks and keeps at most one `DIR*` open at a time.
enum DirectoryScanner {
  private struct PendingDirectory {
    let fsPath: String
    let relativePath: String
    let expectedIdentity: FileIdentity?
  }

  static func scan(root: ValidatedRoot, role: String, includeHidden: Bool) throws -> TreeSnapshot {
    var items: [String: ScannedNode] = [:]
    var displayPaths: [String: String] = [:]
    var readableDirectories: Set<String> = []
    var opaqueAncestors: [String: String] = [:]

    var stack: [PendingDirectory] = [
      PendingDirectory(
        fsPath: root.canonicalPath, relativePath: "", expectedIdentity: root.identity)
    ]

    while let current = stack.popLast() {
      try Task.checkCancellation()

      // RootValidator already resolved aliases. Reject a later symlink substitution
      // anywhere in the path, including previously scanned parent directories.
      let openFlags: Int32 = O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC
      let fd = open(current.fsPath, openFlags)
      if fd < 0 {
        let err = errno
        let reason =
          err == ELOOP
          ? "directory was replaced by a symbolic link during traversal"
          : POSIXErrorFormat.message(for: err)
        if current.relativePath.isEmpty {
          throw VerifierError.unreadableDirectory(role: role, path: current.fsPath, reason: reason)
        }
        items[current.relativePath] = .directoryError(reason: reason)
        displayPaths[current.relativePath] = current.relativePath
        opaqueAncestors[current.relativePath] = "failed to traverse \(role) directory: \(reason)"
        readableDirectories.remove(current.relativePath)
        continue
      }

      if let expectedIdentity = current.expectedIdentity {
        var dirStat = stat()
        if fstat(fd, &dirStat) != 0 {
          let reason = POSIXErrorFormat.message(for: errno)
          close(fd)
          if current.relativePath.isEmpty {
            throw VerifierError.unreadableDirectory(
              role: role, path: current.fsPath, reason: reason)
          }
          items[current.relativePath] = .directoryError(reason: reason)
          displayPaths[current.relativePath] = current.relativePath
          opaqueAncestors[current.relativePath] = "failed to inspect \(role) directory: \(reason)"
          readableDirectories.remove(current.relativePath)
          continue
        }
        if FileIdentity(stat: dirStat) != expectedIdentity {
          close(fd)
          let reason = "directory changed during traversal"
          if current.relativePath.isEmpty {
            throw VerifierError.unreadableDirectory(
              role: role, path: current.fsPath, reason: reason)
          }
          items[current.relativePath] = .directoryError(reason: reason)
          displayPaths[current.relativePath] = current.relativePath
          opaqueAncestors[current.relativePath] = "failed to traverse \(role) directory: \(reason)"
          readableDirectories.remove(current.relativePath)
          continue
        }
      }

      guard let dir = fdopendir(fd) else {
        let err = errno
        close(fd)
        let reason = POSIXErrorFormat.message(for: err)
        if current.relativePath.isEmpty {
          throw VerifierError.unreadableDirectory(role: role, path: current.fsPath, reason: reason)
        }
        items[current.relativePath] = .directoryError(reason: reason)
        displayPaths[current.relativePath] = current.relativePath
        opaqueAncestors[current.relativePath] = "failed to traverse \(role) directory: \(reason)"
        readableDirectories.remove(current.relativePath)
        continue
      }

      // Use a closure with defer so DIR* is always closed before moving to child directories,
      // keeping open file descriptor count strictly bounded to 1 regardless of tree depth.
      var childDirectories: [PendingDirectory] = []
      var midReadError: Int32 = 0

      do {
        defer { closedir(dir) }
        let dirFD = dirfd(dir)

        var seenInDirectory: [String: String] = [:]

        while true {
          try Task.checkCancellation()

          errno = 0
          guard let entryPtr = readdir(dir) else {
            midReadError = errno
            break
          }

          let name = extractEntryName(entryPtr)
          if name == "." || name == ".." || name.isEmpty {
            continue
          }

          let childRelativePath =
            current.relativePath.isEmpty
            ? name
            : "\(current.relativePath)/\(name)"
          let childFSPath =
            current.fsPath == "/"
            ? "/\(name)"
            : "\(current.fsPath)/\(name)"

          // Fast dot-file check before lstat when hidden files are excluded.
          if !includeHidden && name.hasPrefix(".") {
            continue
          }

          var st = stat()
          let statResult: Int32
          if dirFD >= 0 {
            statResult = name.withCString { cName in
              fstatat(dirFD, cName, &st, AT_SYMLINK_NOFOLLOW)
            }
          } else {
            statResult = lstat(childFSPath, &st)
          }

          if statResult != 0 {
            let reason = POSIXErrorFormat.message(for: errno)
            recordItem(
              key: childRelativePath,
              node: .statError(reason: reason),
              items: &items,
              displayPaths: &displayPaths,
              opaqueAncestors: &opaqueAncestors,
              opaqueReason: "failed to inspect \(role) entry: \(reason)"
            )
            continue
          }

          // macOS UF_HIDDEN flag check (e.g., `chflags hidden`).
          if !includeHidden && (st.st_flags & UInt32(UF_HIDDEN)) != 0 {
            continue
          }

          // Detect canonical Unicode filename collisions within the same directory.
          if let previousName = seenInDirectory[name] {
            var colliding: [String]
            if case .unicodeCollision(let existingNames) = items[childRelativePath] {
              colliding = existingNames
              colliding.append(name)
            } else {
              colliding = [previousName, name]
            }
            colliding.sort { $0.utf8.lexicographicallyPrecedes($1.utf8) }
            items[childRelativePath] = .unicodeCollision(names: colliding)
            displayPaths[childRelativePath] = childRelativePath
            readableDirectories.remove(childRelativePath)
            opaqueAncestors[childRelativePath] =
              "ambiguous Unicode filename collision in \(role) directory"
            childDirectories.removeAll { $0.relativePath == childRelativePath }
            continue
          }
          seenInDirectory[name] = name

          let fileType = st.st_mode & S_IFMT
          switch fileType {
          case S_IFREG:
            items[childRelativePath] = .regularFile(
              fsPath: childFSPath,
              metadata: FileMetadata(stat: st)
            )
            displayPaths[childRelativePath] = childRelativePath

          case S_IFDIR:
            readableDirectories.insert(childRelativePath)
            childDirectories.append(
              PendingDirectory(
                fsPath: childFSPath,
                relativePath: childRelativePath,
                expectedIdentity: FileIdentity(stat: st)
              )
            )

          case S_IFLNK:
            recordItem(
              key: childRelativePath,
              node: .symlink(fsPath: childFSPath),
              items: &items,
              displayPaths: &displayPaths,
              opaqueAncestors: &opaqueAncestors,
              opaqueReason: "\(role) path is a symbolic link (not followed)"
            )

          default:
            let kind = SpecialFileKind.classify(mode: st.st_mode)
            items[childRelativePath] = .special(kind: kind)
            displayPaths[childRelativePath] = childRelativePath
          }
        }
      }

      if midReadError != 0 {
        let reason = POSIXErrorFormat.message(for: midReadError)
        if current.relativePath.isEmpty {
          throw VerifierError.unreadableDirectory(role: role, path: current.fsPath, reason: reason)
        }
        items[current.relativePath] = .directoryError(reason: reason)
        displayPaths[current.relativePath] = current.relativePath
        opaqueAncestors[current.relativePath] = "failed while reading \(role) directory: \(reason)"
        readableDirectories.remove(current.relativePath)
      }

      // Push in reverse sorted order so LIFO pops in deterministic lexicographic order.
      if !childDirectories.isEmpty {
        childDirectories.sort { $0.relativePath > $1.relativePath }
        stack.append(contentsOf: childDirectories)
      }
    }

    return TreeSnapshot(
      items: items,
      displayPaths: displayPaths,
      readableDirectories: readableDirectories,
      opaqueAncestors: opaqueAncestors
    )
  }

  private static func recordItem(
    key: String,
    node: ScannedNode,
    items: inout [String: ScannedNode],
    displayPaths: inout [String: String],
    opaqueAncestors: inout [String: String],
    opaqueReason: String
  ) {
    items[key] = node
    displayPaths[key] = key
    opaqueAncestors[key] = opaqueReason
  }

  private static func extractEntryName(_ entryPtr: UnsafeMutablePointer<dirent>) -> String {
    let nameLength = Int(entryPtr.pointee.d_namlen)
    return withUnsafePointer(to: &entryPtr.pointee.d_name) { nameTuplePtr in
      nameTuplePtr.withMemoryRebound(to: UInt8.self, capacity: nameLength) { bytePtr in
        let buffer = UnsafeBufferPointer(start: bytePtr, count: nameLength)
        return String(decoding: buffer, as: UTF8.self)
      }
    }
  }
}
