import Foundation
import HarborCore
import Testing

struct FilterTests {
  private func makeEntry(
    _ path: String,
    _ verdict: Verdict,
    sourceSize: Int64? = 10,
    backupSize: Int64? = 10,
    note: String? = nil
  ) -> Entry {
    Entry(
      path: path,
      verdict: verdict,
      sourceSize: sourceSize,
      backupSize: backupSize,
      sourceHash: nil,
      backupHash: nil,
      note: note
    )
  }

  private func sampleReport() -> Report {
    let entries: [Entry] = [
      makeEntry("Archive/Old plan.txt", .extra, sourceSize: nil, backupSize: 2),
      makeEntry("Checklist.md", .identical, sourceSize: 6, backupSize: 6),
      makeEntry("Field notes/Coast.txt", .changed, sourceSize: 6, backupSize: 7, note: "File size differs."),
      makeEntry("Field notes/Island.md", .missing, sourceSize: 5, backupSize: nil),
      makeEntry("Maps/Route.csv", .changed, sourceSize: 5, backupSize: 5, note: "SHA-256 digest differs."),
      makeEntry("Maps/Waypoints.csv", .identical, sourceSize: 6, backupSize: 6),
      makeEntry("Notes/broken-link", .issue, sourceSize: nil, backupSize: nil, note: "Source is a symbolic link (not followed)."),
      makeEntry("Notes/航海日志.txt", .identical, sourceSize: 5, backupSize: 5),
    ]
    return Report(entries, includeHidden: false)
  }

  @Test func verdictFilterMatchesExpectedCases() {
    for verdict in Verdict.allCases {
      #expect(VerdictFilter.all.matches(verdict))
      #expect(VerdictFilter.differences.matches(verdict) == (verdict != .identical))
      for other in Verdict.allCases {
        #expect(VerdictFilter.verdict(verdict).matches(other) == (verdict == other))
      }
    }
  }

  @Test func differencesScopeAndReportCounts() {
    let report = sampleReport()
    #expect(report.count(.all) == 8)
    #expect(report.count(.identical) == 3)
    #expect(report.differenceCount == 5)
    #expect(report.count(.differences) == 5)

    let diffs = report.filtered(by: EntryFilter(scope: .differences))
    #expect(diffs.count == 5)
    #expect(diffs.allSatisfy { $0.verdict != .identical })
    #expect(diffs.map(\.path) == [
      "Archive/Old plan.txt",
      "Field notes/Coast.txt",
      "Field notes/Island.md",
      "Maps/Route.csv",
      "Notes/broken-link",
    ])
  }

  @Test func differencesStackedWithPathSearchAndClear() {
    let report = sampleReport()

    // Case-insensitive search stacked with differences excludes matching-path identical entries.
    let mapsDiffs = EntryFilter(scope: .differences, query: "  maps/  ")
    #expect(mapsDiffs.isActive)
    #expect(mapsDiffs.normalizedQuery == "maps/")
    let filteredMaps = report.filtered(by: mapsDiffs)
    #expect(filteredMaps.map(\.path) == ["Maps/Route.csv"])

    // Interior spaces in query are preserved.
    let fieldNotesDiffs = EntryFilter(scope: .differences, query: "  Field notes ")
    #expect(report.filtered(by: fieldNotesDiffs).map(\.path) == [
      "Field notes/Coast.txt",
      "Field notes/Island.md",
    ])

    // Unicode search works when stacked with `.all` or `.verdict`.
    let unicodeQuery = EntryFilter(scope: .all, query: "航海")
    #expect(unicodeQuery.isActive)
    #expect(report.filtered(by: unicodeQuery).map(\.path) == ["Notes/航海日志.txt"])
    #expect(report.filtered(by: EntryFilter(scope: .differences, query: "航海")).isEmpty)

    // Whitespace-only query is not treated as an active search filter.
    let whitespaceOnly = EntryFilter(scope: .all, query: "  \t\n ")
    #expect(!whitespaceOnly.isActive)
    #expect(report.filtered(by: whitespaceOnly).count == report.entries.count)

    // Clearing filter restores all entries in deterministic order.
    #expect(!EntryFilter.cleared.isActive)
    #expect(report.filtered(by: .cleared) == report.entries)
  }

  @Test func allIdenticalReportHasZeroDifferences() {
    let report = Report(
      [
        makeEntry("a.txt", .identical),
        makeEntry("b.txt", .identical),
      ],
      includeHidden: false
    )
    #expect(report.differenceCount == 0)
    #expect(report.filtered(by: EntryFilter(scope: .differences)).isEmpty)
  }

  @Test func suggestedCSVFilenamesReflectFilterState() {
    #expect(EntryFilter.cleared.suggestedCSVFilename == "TwinHarbor.csv")
    #expect(EntryFilter(scope: .all, query: "   ").suggestedCSVFilename == "TwinHarbor.csv")
    #expect(EntryFilter(scope: .differences).suggestedCSVFilename == "TwinHarbor-differences.csv")
    #expect(
      EntryFilter(scope: .differences, query: "  ").suggestedCSVFilename
        == "TwinHarbor-differences.csv")
    #expect(
      EntryFilter(scope: .differences, query: "Maps").suggestedCSVFilename
        == "TwinHarbor-filtered.csv")
    #expect(
      EntryFilter(scope: .verdict(.missing)).suggestedCSVFilename == "TwinHarbor-filtered.csv")
    #expect(
      EntryFilter(scope: .all, query: "Route").suggestedCSVFilename == "TwinHarbor-filtered.csv")
  }

  @Test func filteredCSVExportPreservesFormulaSafetyAndFullReportStaysComplete() throws {
    let entries: [Entry] = [
      makeEntry("=SUM(A1:A2).csv", .missing, sourceSize: 42, backupSize: nil),
      makeEntry("＋cmd.txt", .changed, sourceSize: 10, backupSize: 12, note: "@formula"),
      makeEntry("safe/same.txt", .identical, sourceSize: 8, backupSize: 8),
    ]
    let report = Report(entries, includeHidden: true)

    let diffFilter = EntryFilter(scope: .differences)
    let visibleCSV = String(decoding: report.csv(filteredBy: diffFilter), as: UTF8.self)
    #expect(visibleCSV.hasPrefix("\u{FEFF}path,verdict,sourceBytes,backupBytes,sourceSHA256,backupSHA256,note\r\n"))
    #expect(visibleCSV.contains("\"'=SUM(A1:A2).csv\",\"missing\",\"42\""))
    #expect(visibleCSV.contains("\"'＋cmd.txt\",\"changed\",\"10\",\"12\",\"\",\"\",\"'@formula\""))
    #expect(!visibleCSV.contains("safe/same.txt"))

    // Full CSV and JSON still retain every entry, including identical rows.
    let fullCSV = String(decoding: report.csv(), as: UTF8.self)
    #expect(fullCSV.contains("safe/same.txt"))
    #expect(fullCSV.contains("\"'=SUM(A1:A2).csv\""))

    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let decoded = try decoder.decode(Report.self, from: report.json())
    #expect(decoded.entries.count == 3)
    #expect(decoded.entries[0].path == "=SUM(A1:A2).csv")
  }

  @Test func filteredSnapshotPreventsEmptyAndStaleCSVExports() {
    let reportA = UUID()
    let reportB = UUID()
    let filterDiff = EntryFilter(scope: .differences)
    let filterSearch = EntryFilter(scope: .differences, query: "Maps")
    let rows = [makeEntry("Maps/Route.csv", .changed)]

    let current = FilteredSnapshot(reportID: reportA, filter: filterDiff, entries: rows)
    #expect(current.isCurrent(for: reportA, filter: filterDiff))
    #expect(
      current.canExportCSV(
        for: reportA, filter: filterDiff, isRunning: false, isFiltering: false))

    // Empty visible results disable CSV export.
    let empty = FilteredSnapshot(reportID: reportA, filter: filterDiff, entries: [])
    #expect(empty.isCurrent(for: reportA, filter: filterDiff))
    #expect(
      !empty.canExportCSV(
        for: reportA, filter: filterDiff, isRunning: false, isFiltering: false))

    // Stale report ID (new verification or invalidated report) disables export.
    #expect(!current.isCurrent(for: reportB, filter: filterDiff))
    #expect(!current.isCurrent(for: nil, filter: filterDiff))
    #expect(
      !current.canExportCSV(
        for: reportB, filter: filterDiff, isRunning: false, isFiltering: false))
    #expect(
      !current.canExportCSV(
        for: nil, filter: filterDiff, isRunning: false, isFiltering: false))

    // Stale filter (user changed search/scope before background filter completed) disables export.
    #expect(!current.isCurrent(for: reportA, filter: filterSearch))
    #expect(
      !current.canExportCSV(
        for: reportA, filter: filterSearch, isRunning: false, isFiltering: false))

    // Active verification or in-flight filter disables export.
    #expect(
      !current.canExportCSV(
        for: reportA, filter: filterDiff, isRunning: true, isFiltering: false))
    #expect(
      !current.canExportCSV(
        for: reportA, filter: filterDiff, isRunning: false, isFiltering: true))
  }

  @Test func exportDestinationGuardBlocksComparedRootsAndAllowsSiblings() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(
      "TwinHarbor-ExportGuard-\(UUID().uuidString)", isDirectory: true)
    let src = root.appendingPathComponent("Archive", isDirectory: true)
    let bak = root.appendingPathComponent("Archive Backup", isDirectory: true)
    let sibling = root.appendingPathComponent("Archive-Reports", isDirectory: true)
    let alias = root.appendingPathComponent("Archive-Link")
    try fm.createDirectory(at: src.appendingPathComponent("nested"), withIntermediateDirectories: true)
    try fm.createDirectory(at: bak, withIntermediateDirectories: true)
    try fm.createDirectory(at: sibling, withIntermediateDirectories: true)
    try fm.createSymbolicLink(at: alias, withDestinationURL: src)
    defer { try? fm.removeItem(at: root) }

    // Non-existent new CSV inside source, nested dir, backup, or symlink alias must be blocked.
    #expect(
      ExportDestinationGuard.isInsideComparedRoots(
        destination: src.appendingPathComponent("report.csv"), roots: [src, bak]))
    #expect(
      ExportDestinationGuard.isInsideComparedRoots(
        destination: src.appendingPathComponent("nested/report.csv"), roots: [src, bak]))
    #expect(
      ExportDestinationGuard.isInsideComparedRoots(
        destination: bak.appendingPathComponent("report.csv"), roots: [src, bak]))
    #expect(
      ExportDestinationGuard.isInsideComparedRoots(
        destination: alias.appendingPathComponent("report.csv"), roots: [src, bak]))

    // Sibling folder with shared string prefix and parent folder must be allowed.
    #expect(
      !ExportDestinationGuard.isInsideComparedRoots(
        destination: sibling.appendingPathComponent("TwinHarbor-differences.csv"), roots: [src, bak]))
    #expect(
      !ExportDestinationGuard.isInsideComparedRoots(
        destination: root.appendingPathComponent("TwinHarbor-differences.csv"), roots: [src, bak]))
  }

  @Test func largeScaleFilteringPreservesOrderAndExactCounts() {
    var entries: [Entry] = []
    entries.reserveCapacity(25_000)
    for i in 0..<25_000 {
      let verdict: Verdict
      switch i % 10 {
      case 0: verdict = .missing
      case 1: verdict = .extra
      case 2, 3: verdict = .changed
      case 4 where i % 100 == 4: verdict = .issue
      default: verdict = .identical
      }
      entries.append(makeEntry(String(format: "bucket-%02d/item-%05d.txt", i % 50, i), verdict))
    }
    let report = Report(entries, includeHidden: false)
    let expectedDiffs = 2_500 + 2_500 + 5_000 + 250
    #expect(report.differenceCount == expectedDiffs)

    let diffs = report.filtered(by: EntryFilter(scope: .differences))
    #expect(diffs.count == expectedDiffs)
    #expect(diffs.allSatisfy { $0.verdict != .identical })

    let bucketZeroDiffs = report.filtered(
      by: EntryFilter(scope: .differences, query: "bucket-00/"))
    // In bucket-00 (i % 50 == 0), i % 10 is always 0 -> all 500 items are .missing.
    #expect(bucketZeroDiffs.count == 500)
    #expect(bucketZeroDiffs.allSatisfy { $0.verdict == .missing && $0.path.hasPrefix("bucket-00/") })
    #expect(bucketZeroDiffs.map(\.path) == bucketZeroDiffs.map(\.path).sorted())
  }
}
