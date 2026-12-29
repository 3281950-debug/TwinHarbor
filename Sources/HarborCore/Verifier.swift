import Foundation

/// Read-only recursive backup verification engine comparing a source directory against a backup directory.
public enum Verifier {
  /// Compares `source` and `backup` recursively by relative path and returns stably sorted verification entries.
  ///
  /// - Parameters:
  ///   - source: Local file URL of the source root directory.
  ///   - backup: Local file URL of the backup root directory.
  ///   - includeHidden: Whether dot-prefixed entries and macOS `UF_HIDDEN` entries are included.
  ///   - progress: Callback invoked with `(completedCount, totalCount, currentRelativePath)`.
  /// - Returns: Stably sorted array of `Entry` records (directories themselves are omitted unless they have an issue).
  public static func compare(
    source: URL,
    backup: URL,
    includeHidden: Bool = false,
    progress: @Sendable (Int, Int, String) -> Void = { _, _, _ in }
  ) throws -> [Entry] {
    try compareInternal(
      source: source,
      backup: backup,
      includeHidden: includeHidden,
      chunkSize: StreamHasher.defaultChunkSize,
      onChunkRead: nil,
      progress: progress
    )
  }

  /// Internal entry point allowing deterministic tests to customize chunk size and mid-read observation hooks.
  static func compareInternal(
    source: URL,
    backup: URL,
    includeHidden: Bool,
    chunkSize: Int,
    onChunkRead: (() -> Void)?,
    progress: @Sendable (Int, Int, String) -> Void
  ) throws -> [Entry] {
    try Task.checkCancellation()

    let (validatedSource, validatedBackup) = try RootValidator.validate(
      source: source, backup: backup)

    let sourceSnapshot = try DirectoryScanner.scan(
      root: validatedSource,
      role: "source",
      includeHidden: includeHidden
    )
    try Task.checkCancellation()

    let backupSnapshot = try DirectoryScanner.scan(
      root: validatedBackup,
      role: "backup",
      includeHidden: includeHidden
    )
    try Task.checkCancellation()

    // Build deterministic sorted union of all relative paths that require an output entry.
    var allPathKeys = Set<String>()
    allPathKeys.reserveCapacity(sourceSnapshot.items.count + backupSnapshot.items.count)
    for key in sourceSnapshot.items.keys {
      allPathKeys.insert(key)
    }
    for key in backupSnapshot.items.keys {
      allPathKeys.insert(key)
    }

    let sortedKeys = allPathKeys.sorted { lhs, rhs in
      if lhs != rhs {
        return lhs < rhs
      }
      return lhs.utf8.lexicographicallyPrecedes(rhs.utf8)
    }

    let total = sortedKeys.count
    guard total > 0 else {
      return []
    }

    let hasher = StreamHasher(chunkSize: chunkSize, onChunkRead: onChunkRead)
    var entries: [Entry] = []
    entries.reserveCapacity(total)

    let largeFileProgressThreshold: Int64 = 16 * 1_048_576  // 16 MiB

    let firstDisplayPath = displayPath(
      for: sortedKeys[0], source: sourceSnapshot, backup: backupSnapshot)
    progress(0, total, firstDisplayPath)

    for (index, key) in sortedKeys.enumerated() {
      try Task.checkCancellation()

      let currentPath = displayPath(for: key, source: sourceSnapshot, backup: backupSnapshot)
      let srcNode = sourceSnapshot.items[key]
      let bakNode = backupSnapshot.items[key]

      // Announce large files right before hashing so the UI updates currentPath immediately.
      if index > 0,
        case .regularFile(_, let srcMeta) = srcNode,
        case .regularFile(_, let bakMeta) = bakNode,
        srcMeta.size == bakMeta.size,
        srcMeta.size >= largeFileProgressThreshold
      {
        progress(index, total, currentPath)
      }

      let entry = try evaluatePath(
        displayPath: currentPath,
        key: key,
        sourceNode: srcNode,
        backupNode: bakNode,
        sourceSnapshot: sourceSnapshot,
        backupSnapshot: backupSnapshot,
        hasher: hasher
      )
      entries.append(entry)

      progress(index + 1, total, currentPath)
    }

    return entries
  }

  private static func displayPath(
    for key: String,
    source: TreeSnapshot,
    backup: TreeSnapshot
  ) -> String {
    source.displayPaths[key] ?? backup.displayPaths[key] ?? key
  }

  private static func evaluatePath(
    displayPath: String,
    key: String,
    sourceNode: ScannedNode?,
    backupNode: ScannedNode?,
    sourceSnapshot: TreeSnapshot,
    backupSnapshot: TreeSnapshot,
    hasher: StreamHasher
  ) throws -> Entry {
    switch (sourceNode, backupNode) {
    case (.regularFile(let srcPath, let srcMeta), .regularFile(let bakPath, let bakMeta)):
      return try compareRegularFiles(
        displayPath: displayPath,
        sourcePath: srcPath,
        sourceMeta: srcMeta,
        backupPath: bakPath,
        backupMeta: bakMeta,
        hasher: hasher
      )

    case (.regularFile(_, let srcMeta), nil):
      if backupSnapshot.readableDirectories.contains(key) {
        return Entry(
          path: displayPath,
          verdict: .issue,
          sourceSize: srcMeta.size,
          backupSize: nil,
          sourceHash: nil,
          backupHash: nil,
          note: "Type conflict: source is a regular file, backup is a directory."
        )
      }
      if let opaque = findOpaqueAncestor(of: key, in: backupSnapshot.opaqueAncestors) {
        return Entry(
          path: displayPath,
          verdict: .issue,
          sourceSize: srcMeta.size,
          backupSize: nil,
          sourceHash: nil,
          backupHash: nil,
          note:
            "Cannot verify against backup because parent '\(opaque.ancestor)' could not be verified (\(opaque.reason))."
        )
      }
      return Entry(
        path: displayPath,
        verdict: .missing,
        sourceSize: srcMeta.size,
        backupSize: nil,
        sourceHash: nil,
        backupHash: nil,
        note: nil
      )

    case (nil, .regularFile(_, let bakMeta)):
      if sourceSnapshot.readableDirectories.contains(key) {
        return Entry(
          path: displayPath,
          verdict: .issue,
          sourceSize: nil,
          backupSize: bakMeta.size,
          sourceHash: nil,
          backupHash: nil,
          note: "Type conflict: source is a directory, backup is a regular file."
        )
      }
      if let opaque = findOpaqueAncestor(of: key, in: sourceSnapshot.opaqueAncestors) {
        return Entry(
          path: displayPath,
          verdict: .issue,
          sourceSize: nil,
          backupSize: bakMeta.size,
          sourceHash: nil,
          backupHash: nil,
          note:
            "Cannot verify against source because parent '\(opaque.ancestor)' could not be verified (\(opaque.reason))."
        )
      }
      return Entry(
        path: displayPath,
        verdict: .extra,
        sourceSize: nil,
        backupSize: bakMeta.size,
        sourceHash: nil,
        backupHash: nil,
        note: nil
      )

    default:
      return buildIssueEntry(
        displayPath: displayPath,
        key: key,
        sourceNode: sourceNode,
        backupNode: backupNode,
        sourceIsDirectory: sourceSnapshot.readableDirectories.contains(key),
        backupIsDirectory: backupSnapshot.readableDirectories.contains(key)
      )
    }
  }

  private static func compareRegularFiles(
    displayPath: String,
    sourcePath: String,
    sourceMeta: FileMetadata,
    backupPath: String,
    backupMeta: FileMetadata,
    hasher: StreamHasher
  ) throws -> Entry {
    // Short-circuit when file sizes already differ.
    if sourceMeta.size != backupMeta.size {
      return Entry(
        path: displayPath,
        verdict: .changed,
        sourceSize: sourceMeta.size,
        backupSize: backupMeta.size,
        sourceHash: nil,
        backupHash: nil,
        note: "File size differs."
      )
    }

    let sourceOutcome = try hasher.hashFile(at: sourcePath, expected: sourceMeta)
    let srcHash: String
    switch sourceOutcome {
    case .success(let hash):
      srcHash = hash
    case .failure(let srcReason):
      return Entry(
        path: displayPath,
        verdict: .issue,
        sourceSize: sourceMeta.size,
        backupSize: backupMeta.size,
        sourceHash: nil,
        backupHash: nil,
        note: "Source read failed: \(srcReason)."
      )
    }

    try Task.checkCancellation()
    let backupOutcome = try hasher.hashFile(at: backupPath, expected: backupMeta)
    let bakHash: String
    switch backupOutcome {
    case .success(let hash):
      bakHash = hash
    case .failure(let bakReason):
      return Entry(
        path: displayPath,
        verdict: .issue,
        sourceSize: sourceMeta.size,
        backupSize: backupMeta.size,
        sourceHash: srcHash,
        backupHash: nil,
        note: "Backup read failed: \(bakReason)."
      )
    }

    // Re-verify source remained unchanged while backup was hashed before ever reporting identical.
    if let sourceDrift = StreamHasher.verifyUnchangedOnDisk(at: sourcePath, expected: sourceMeta) {
      return Entry(
        path: displayPath,
        verdict: .issue,
        sourceSize: sourceMeta.size,
        backupSize: backupMeta.size,
        sourceHash: srcHash,
        backupHash: bakHash,
        note: "Source \(sourceDrift)."
      )
    }

    if srcHash == bakHash {
      return Entry(
        path: displayPath,
        verdict: .identical,
        sourceSize: sourceMeta.size,
        backupSize: backupMeta.size,
        sourceHash: srcHash,
        backupHash: bakHash,
        note: nil
      )
    } else {
      return Entry(
        path: displayPath,
        verdict: .changed,
        sourceSize: sourceMeta.size,
        backupSize: backupMeta.size,
        sourceHash: srcHash,
        backupHash: bakHash,
        note: "SHA-256 digest differs."
      )
    }
  }

  private static func buildIssueEntry(
    displayPath: String,
    key: String,
    sourceNode: ScannedNode?,
    backupNode: ScannedNode?,
    sourceIsDirectory: Bool,
    backupIsDirectory: Bool
  ) -> Entry {
    var sourceSize: Int64?
    var backupSize: Int64?

    if case .regularFile(_, let meta) = sourceNode {
      sourceSize = meta.size
    }
    if case .regularFile(_, let meta) = backupNode {
      backupSize = meta.size
    }

    let srcDesc = describeSide(role: "Source", node: sourceNode, isDirectory: sourceIsDirectory)
    let bakDesc = describeSide(role: "Backup", node: backupNode, isDirectory: backupIsDirectory)

    let noteParts = [srcDesc, bakDesc].compactMap { $0 }
    let note = noteParts.isEmpty ? "Unverifiable entry." : noteParts.joined(separator: "; ") + "."

    return Entry(
      path: displayPath,
      verdict: .issue,
      sourceSize: sourceSize,
      backupSize: backupSize,
      sourceHash: nil,
      backupHash: nil,
      note: note
    )
  }

  private static func describeSide(
    role: String,
    node: ScannedNode?,
    isDirectory: Bool
  ) -> String? {
    if let node {
      switch node {
      case .regularFile:
        return "\(role) is a regular file"
      case .symlink:
        return "\(role) is a symbolic link (not followed)"
      case .special(let kind):
        return "\(role) is a \(kind.rawValue) (not followed)"
      case .directoryError(let reason):
        return "\(role) directory traversal failed: \(reason)"
      case .statError(let reason):
        return "\(role) metadata inspection failed: \(reason)"
      case .unicodeCollision(let names):
        return "\(role) has ambiguous Unicode filename collision (\(names.joined(separator: ", ")))"
      }
    }
    if isDirectory {
      return "\(role) is a directory"
    }
    return nil
  }

  private static func findOpaqueAncestor(
    of key: String,
    in opaqueAncestors: [String: String]
  ) -> (ancestor: String, reason: String)? {
    guard !opaqueAncestors.isEmpty else { return nil }

    var searchEnd = key.endIndex
    while let slashIndex = key[..<searchEnd].lastIndex(of: "/") {
      let prefix = String(key[..<slashIndex])
      if let reason = opaqueAncestors[prefix] {
        return (prefix, reason)
      }
      searchEnd = slashIndex
    }
    return nil
  }
}
