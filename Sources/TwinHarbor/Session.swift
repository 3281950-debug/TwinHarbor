import AppKit
import HarborCore
import SwiftUI
import UniformTypeIdentifiers

func tr(_ chinese: String, _ english: String) -> String {
  Locale.preferredLanguages.first?.hasPrefix("zh") == true ? chinese : english
}

private final class Meter: @unchecked Sendable {
  private let lock = NSLock()
  private var tick = (0, 0, "")
  func update(_ done: Int, _ total: Int, _ path: String) {
    lock.withLock { tick = (done, total, path) }
  }
  func snapshot() -> (Int, Int, String) { lock.withLock { tick } }
}

@MainActor final class Session: ObservableObject {
  @Published var source: URL?
  @Published var backup: URL?
  @Published var hidden = false { didSet { invalidate() } }
  @Published var report: Report?
  @Published var running = false
  @Published var meter = (0, 0, "")
  @Published var scope: VerdictFilter = .all {
    didSet {
      guard !suppressFilterScheduling, scope != oldValue else { return }
      detail = nil
      scheduleFilter(debounce: false)
    }
  }
  @Published var query = "" {
    didSet {
      guard !suppressFilterScheduling, query != oldValue else { return }
      detail = nil
      scheduleFilter(debounce: true)
    }
  }
  @Published private(set) var visibleSnapshot: FilteredSnapshot?
  @Published private(set) var filtering = false
  @Published var detail: String?
  @Published var problem: String?
  @Published var sample: URL?

  private var reportID: UUID?
  private var job: Task<Report, Error>?
  private var filterJob: Task<Void, Never>?
  private var suppressFilterScheduling = false

  var ready: Bool { source != nil && backup != nil }
  var demo: Bool {
    sample != nil && source?.deletingLastPathComponent() == sample
      && backup?.deletingLastPathComponent() == sample
  }

  var activeFilter: EntryFilter {
    EntryFilter(scope: scope, query: query)
  }

  var hasCurrentVisibleSnapshot: Bool {
    !running && !filtering
      && visibleSnapshot?.isCurrent(for: reportID, filter: activeFilter) == true
  }

  /// Entries shown in the results list (kept stable during debounce to avoid flicker; cleared on invalidation).
  var displayedEntries: [Entry] {
    guard report != nil else { return [] }
    return visibleSnapshot?.entries ?? []
  }

  var currentVisibleCount: Int {
    guard hasCurrentVisibleSnapshot, let visibleSnapshot else { return 0 }
    return visibleSnapshot.entries.count
  }

  var canExportVisibleCSV: Bool {
    visibleSnapshot?.canExportCSV(
      for: reportID, filter: activeFilter, isRunning: running, isFiltering: filtering) == true
  }

  var canExportFullJSON: Bool {
    report != nil && !running
  }

  var canExportFullCSV: Bool {
    guard let report, !running else { return false }
    return !report.entries.isEmpty
  }

  func choose(_ left: Bool) {
    guard !running else { return }
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.prompt = left ? tr("选择源文件夹", "Choose source") : tr("选择备份文件夹", "Choose backup")
    if panel.runModal() == .OK, let url = panel.url { set(left, url) }
  }

  func set(_ left: Bool, _ url: URL?) {
    guard !running else { return }
    if let url, (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != true {
      problem = tr("请拖入一个可访问的文件夹。", "Drop an accessible folder.")
      return
    }
    if left { source = url } else { backup = url }
    invalidate()
  }

  func swapFolders() {
    guard !running else { return }
    let original = source
    source = backup
    backup = original
    invalidate()
  }

  func clearFilters() {
    guard scope != .all || !query.isEmpty || detail != nil else { return }
    filterJob?.cancel()
    filterJob = nil
    suppressFilterScheduling = true
    scope = .all
    query = ""
    detail = nil
    suppressFilterScheduling = false
    if let report, let currentReportID = reportID, !running {
      visibleSnapshot = FilteredSnapshot(
        reportID: currentReportID, filter: .cleared, entries: report.entries)
      filtering = false
    } else {
      visibleSnapshot = nil
      filtering = false
    }
  }

  func invalidate() {
    filterJob?.cancel()
    filterJob = nil
    reportID = nil
    report = nil
    visibleSnapshot = nil
    filtering = false
    suppressFilterScheduling = true
    scope = .all
    query = ""
    detail = nil
    suppressFilterScheduling = false
  }

  private func scheduleFilter(debounce: Bool) {
    filterJob?.cancel()
    filterJob = nil

    guard let report, let currentReportID = reportID, !running else {
      visibleSnapshot = nil
      filtering = false
      return
    }

    let currentFilter = activeFilter

    if !currentFilter.isActive {
      visibleSnapshot = FilteredSnapshot(
        reportID: currentReportID, filter: currentFilter, entries: report.entries)
      filtering = false
      return
    }

    if !debounce && report.entries.count <= 2_000 {
      let rows = report.filtered(by: currentFilter)
      visibleSnapshot = FilteredSnapshot(
        reportID: currentReportID, filter: currentFilter, entries: rows)
      filtering = false
      return
    }

    filtering = true
    let allEntries = report.entries
    filterJob = Task {
      if debounce {
        try? await Task.sleep(for: .milliseconds(130))
      }
      guard !Task.isCancelled else { return }
      let rows = await Task.detached(priority: .userInitiated) {
        currentFilter.apply(to: allEntries)
      }.value
      guard !Task.isCancelled, self.reportID == currentReportID,
        self.activeFilter == currentFilter, !self.running
      else { return }
      self.visibleSnapshot = FilteredSnapshot(
        reportID: currentReportID, filter: currentFilter, entries: rows)
      self.filtering = false
      self.filterJob = nil
    }
  }

  func start() {
    guard let source, let backup, !running else { return }
    invalidate()
    running = true
    meter = (0, 0, "")
    let counter = Meter()
    let include = hidden
    let worker = Task.detached(priority: .userInitiated) {
      let entries = try Verifier.compare(source: source, backup: backup, includeHidden: include) {
        counter.update($0, $1, $2)
      }
      try Task.checkCancellation()
      return Report(entries, includeHidden: include)
    }
    job = worker
    Task {
      let polling = Task {
        while !Task.isCancelled {
          meter = counter.snapshot()
          try? await Task.sleep(for: .milliseconds(100))
        }
      }
      defer {
        polling.cancel()
        running = false
        job = nil
      }
      do {
        let value = try await worker.value
        if !worker.isCancelled {
          let newID = UUID()
          reportID = newID
          report = value
          visibleSnapshot = FilteredSnapshot(
            reportID: newID, filter: .cleared, entries: value.entries)
          filtering = false
        }
      } catch {
        if !worker.isCancelled {
          switch error {
          case VerifierError.sameDirectory:
            problem = tr("源文件夹和备份指向同一位置。请选择两个独立的文件夹。", error.localizedDescription)
          case VerifierError.nestedDirectories:
            problem = tr("不能核验互相包含的文件夹。请选择两个独立的文件夹。", error.localizedDescription)
          default:
            problem = error.localizedDescription
          }
        }
      }
    }
  }

  func cancel() { job?.cancel() }

  func saveFull(csv: Bool) {
    guard let report, let capturedID = reportID, !running else { return }
    if csv && report.entries.isEmpty { return }
    let capturedRoots = [source, backup].compactMap { $0 }
    let defaultFilename = "TwinHarbor." + (csv ? "csv" : "json")
    guard
      let url = chooseExportURL(
        csv: csv, defaultFilename: defaultFilename, roots: capturedRoots)
    else { return }
    guard !running, reportID == capturedID else {
      problem = tr("核验结果已更新，请重新导出。", "Results have changed. Please export again.")
      return
    }
    do {
      let data = try csv ? report.csv() : report.json()
      try data.write(to: url, options: .atomic)
    } catch { problem = error.localizedDescription }
  }

  func saveVisibleCSV() {
    guard let capturedID = reportID,
      let snapshot = visibleSnapshot,
      snapshot.canExportCSV(
        for: capturedID, filter: activeFilter, isRunning: running, isFiltering: filtering)
    else { return }
    let capturedFilter = snapshot.filter
    let capturedRoots = [source, backup].compactMap { $0 }
    guard
      let url = chooseExportURL(
        csv: true, defaultFilename: capturedFilter.suggestedCSVFilename, roots: capturedRoots)
    else { return }
    guard !running, !filtering, reportID == capturedID, activeFilter == capturedFilter else {
      problem = tr(
        "当前筛选或核验结果已更新，请重新导出。", "Current filter or results changed. Please export again.")
      return
    }
    do {
      let data = Report.csv(for: snapshot.entries)
      try data.write(to: url, options: .atomic)
    } catch { problem = error.localizedDescription }
  }

  private func chooseExportURL(csv: Bool, defaultFilename: String, roots: [URL]) -> URL? {
    let panel = NSSavePanel()
    panel.allowedContentTypes = [csv ? .commaSeparatedText : .json]
    panel.nameFieldStringValue = defaultFilename
    guard panel.runModal() == .OK, let url = panel.url else { return nil }
    if ExportDestinationGuard.isInsideComparedRoots(destination: url, roots: roots) {
      problem = tr("请保存到核验文件夹之外。", "Save outside both compared folders.")
      return nil
    }
    return url
  }

  func example() {
    guard !running else { return }
    do {
      let fm = FileManager.default
      let root = fm.temporaryDirectory.appendingPathComponent(
        "TwinHarbor-" + UUID().uuidString, isDirectory: true)
      try fm.createDirectory(at: root, withIntermediateDirectories: false)
      let a = root.appendingPathComponent("Studio", isDirectory: true)
      let b = root.appendingPathComponent("Studio Backup", isDirectory: true)
      let pairs: [(String, String?, String?)] = [
        ("Field notes/Coast.txt", "Harbor", "Harbour"),
        ("Field notes/Island.md", "North", nil),
        ("Maps/Route.csv", "42,27", "42,28"),
        ("Maps/Waypoints.csv", "sunset", "sunset"),
        ("Archive/Old plan.txt", nil, "v1"),
        ("Checklist.md", "Packed", "Packed"),
        ("Notes/航海日志.txt", "Day 3", "Day 3"),
        ("Notes/.Draft", "draft", nil),
      ]
      for (name, original, copy) in pairs {
        for (folder, value) in [(a, original), (b, copy)] {
          guard let value else { continue }
          let file = folder.appendingPathComponent(name)
          try fm.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
          try Data(value.utf8).write(to: file)
        }
      }
      source = a
      backup = b
      sample = root
      start()
    } catch { problem = error.localizedDescription }
  }
}
