import Foundation

/// Scope for filtering verification entries by verdict.
public enum VerdictFilter: Hashable, Sendable {
  case all
  case differences
  case verdict(Verdict)

  /// Returns `true` when an entry with the given verdict belongs to this scope.
  public func matches(_ verdict: Verdict) -> Bool {
    switch self {
    case .all:
      return true
    case .differences:
      return verdict != .identical
    case .verdict(let target):
      return verdict == target
    }
  }
}

/// Composable result filter combining a verdict scope and a relative-path search query.
public struct EntryFilter: Equatable, Hashable, Sendable {
  public var scope: VerdictFilter
  public var query: String

  public static let cleared = EntryFilter(scope: .all, query: "")

  public init(scope: VerdictFilter = .all, query: String = "") {
    self.scope = scope
    self.query = query
  }

  /// Trimmed search text used for case-insensitive substring matching (interior spaces preserved).
  public var normalizedQuery: String {
    query.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  /// Whether any verdict scope filter or non-empty search query is currently active.
  public var isActive: Bool {
    scope != .all || !normalizedQuery.isEmpty
  }

  /// Evaluates whether a single entry matches both the scope and relative-path query.
  public func matches(_ entry: Entry) -> Bool {
    guard scope.matches(entry.verdict) else { return false }
    let needle = normalizedQuery
    return needle.isEmpty || entry.path.localizedCaseInsensitiveContains(needle)
  }

  /// Filters entries while preserving their original deterministic sort order.
  public func apply(to entries: [Entry]) -> [Entry] {
    guard isActive else { return entries }
    let needle = normalizedQuery
    return entries.filter { entry in
      scope.matches(entry.verdict)
        && (needle.isEmpty || entry.path.localizedCaseInsensitiveContains(needle))
    }
  }

  /// Default filename when exporting the currently visible rows as CSV.
  public var suggestedCSVFilename: String {
    if !isActive {
      return "TwinHarbor.csv"
    }
    if scope == .differences && normalizedQuery.isEmpty {
      return "TwinHarbor-differences.csv"
    }
    return "TwinHarbor-filtered.csv"
  }
}

/// Immutable snapshot binding computed visible entries to a report generation and filter,
/// ensuring stale or empty filtered views are never exported.
public struct FilteredSnapshot: Equatable, Sendable {
  public let reportID: UUID
  public let filter: EntryFilter
  public let entries: [Entry]

  public init(reportID: UUID, filter: EntryFilter, entries: [Entry]) {
    self.reportID = reportID
    self.filter = filter
    self.entries = entries
  }

  /// Returns `true` only when this snapshot matches the active report generation and filter.
  public func isCurrent(for reportID: UUID?, filter: EntryFilter) -> Bool {
    guard let reportID else { return false }
    return self.reportID == reportID && self.filter == filter
  }

  /// Returns `true` only when exporting these visible entries as CSV is safe, up-to-date, and non-empty.
  public func canExportCSV(
    for reportID: UUID?,
    filter: EntryFilter,
    isRunning: Bool,
    isFiltering: Bool
  ) -> Bool {
    !isRunning && !isFiltering && isCurrent(for: reportID, filter: filter) && !entries.isEmpty
  }
}

/// Guards export destinations so reports are never written inside the compared source or backup trees.
public enum ExportDestinationGuard {
  public static func isInsideComparedRoots(destination: URL, roots: [URL]) -> Bool {
    let destPath = resolvedCanonicalPath(for: destination).lowercased()
    for root in roots {
      let basePath = resolvedCanonicalPath(for: root).lowercased()
      if basePath == "/" {
        return destPath.hasPrefix("/")
      }
      if destPath == basePath || destPath.hasPrefix(basePath + "/") {
        return true
      }
    }
    return false
  }

  private static func resolvedCanonicalPath(for url: URL) -> String {
    let candidate = url.resolvingSymlinksInPath().standardizedFileURL
    let raw: String
    if FileManager.default.fileExists(atPath: candidate.path) {
      raw = candidate.path
    } else {
      let resolvedParent = url.deletingLastPathComponent()
        .resolvingSymlinksInPath()
        .standardizedFileURL
      raw = resolvedParent.appendingPathComponent(url.lastPathComponent).standardizedFileURL.path
    }
    guard raw.count > 1 else { return raw }
    var trimmed = raw
    while trimmed.count > 1 && trimmed.hasSuffix("/") {
      trimmed.removeLast()
    }
    return trimmed
  }
}
