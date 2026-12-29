import Foundation

public struct Report: Codable, Sendable {
  public let version: Int
  public let completed: Date
  public let includeHidden: Bool
  public let entries: [Entry]
  public let counts: [String: Int]

  public init(_ entries: [Entry], includeHidden: Bool) {
    self.version = 1
    self.completed = Date()
    self.includeHidden = includeHidden
    self.entries = entries
    var counts = Dictionary(uniqueKeysWithValues: Verdict.allCases.map { ($0.rawValue, 0) })
    for item in entries { counts[item.verdict.rawValue, default: 0] += 1 }
    self.counts = counts
  }

  public func count(_ verdict: Verdict) -> Int { counts[verdict.rawValue] ?? 0 }

  /// Total count of all non-identical entries (`missing`, `extra`, `changed`, `issue`).
  public var differenceCount: Int { entries.count - count(.identical) }

  /// Count of entries matching a given verdict scope.
  public func count(_ scope: VerdictFilter) -> Int {
    switch scope {
    case .all:
      return entries.count
    case .differences:
      return differenceCount
    case .verdict(let verdict):
      return count(verdict)
    }
  }

  /// Returns entries matching `filter` while preserving deterministic order.
  public func filtered(by filter: EntryFilter) -> [Entry] {
    filter.apply(to: entries)
  }

  public var exitCode: Int32 {
    if count(.issue) > 0 { return 2 }
    if entries.isEmpty { return 3 }
    return count(.identical) == entries.count ? 0 : 1
  }

  public func json() throws -> Data {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    return try encoder.encode(self)
  }

  /// Exports all entries in this report to formula-safe UTF-8 BOM CSV.
  public func csv() -> Data {
    Self.csv(for: entries)
  }

  /// Exports only entries matching `filter` to formula-safe UTF-8 BOM CSV.
  public func csv(filteredBy filter: EntryFilter) -> Data {
    Self.csv(for: filtered(by: filter))
  }

  // Preserve the original path in JSON. Quote and neutralize spreadsheet formulas in CSV.
  public static func csv(for entries: [Entry]) -> Data {
    func cell(_ value: String) -> String {
      let first = value.trimmingCharacters(in: .whitespacesAndNewlines).first
      let guardPrefix =
        first.map { "=+-@＝＋－＠".contains($0) } == true || value.hasPrefix("\t")
        || value.hasPrefix("\r") || value.hasPrefix("\n")
      return "\"" + (guardPrefix ? "'" : "") + value.replacingOccurrences(of: "\"", with: "\"\"")
        + "\""
    }
    var output = "\u{FEFF}path,verdict,sourceBytes,backupBytes,sourceSHA256,backupSHA256,note\r\n"
    for row in entries {
      let fields: [String] = [
        row.path, row.verdict.rawValue, row.sourceSize.map(String.init) ?? "",
        row.backupSize.map(String.init) ?? "", row.sourceHash ?? "", row.backupHash ?? "",
        row.note ?? "",
      ]
      output += fields.map(cell).joined(separator: ",") + "\r\n"
    }
    return Data(output.utf8)
  }
}
