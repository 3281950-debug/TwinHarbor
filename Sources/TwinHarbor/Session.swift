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
  @Published var query = ""
  @Published var filter: Verdict?
  @Published var detail: String?
  @Published var problem: String?
  @Published var sample: URL?
  private var job: Task<Report, Error>?
  var ready: Bool { source != nil && backup != nil }
  var demo: Bool {
    sample != nil && source?.deletingLastPathComponent() == sample
      && backup?.deletingLastPathComponent() == sample
  }

  func choose(_ left: Bool) {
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
    let original = source
    source = backup
    backup = original
    invalidate()
  }

  func invalidate() {
    report = nil
    query = ""
    filter = nil
    detail = nil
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
        if !worker.isCancelled { report = value }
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

  func save(csv: Bool) {
    guard let report else { return }
    let panel = NSSavePanel()
    panel.allowedContentTypes = [csv ? .commaSeparatedText : .json]
    panel.nameFieldStringValue = "TwinHarbor." + (csv ? "csv" : "json")
    guard panel.runModal() == .OK, let url = panel.url else { return }
    let dest = url.resolvingSymlinksInPath().standardizedFileURL.path.lowercased()
    for root in [source, backup].compactMap({ $0 }) {
      let base = root.resolvingSymlinksInPath().standardizedFileURL.path.lowercased()
      if dest == base || dest.hasPrefix(base + "/") {
        problem = tr("请保存到核验文件夹之外。", "Save outside both compared folders.")
        return
      }
    }
    do {
      let data = try csv ? report.csv() : report.json()
      try data.write(to: url, options: .atomic)
    } catch { problem = error.localizedDescription }
  }

  func example() {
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
