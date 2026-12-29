import HarborCore
import SwiftUI

extension Verdict {
  var title: String {
    switch self {
    case .identical: return tr("一致", "Identical")
    case .missing: return tr("备份缺失", "Missing")
    case .extra: return tr("备份多出", "Extra")
    case .changed: return tr("内容不同", "Changed")
    case .issue: return tr("无法核验", "Unverified")
    }
  }
  var tint: Color {
    switch self {
    case .identical: return teal
    case .missing: return .red
    case .extra: return blue
    case .changed: return .orange
    case .issue: return .purple
    }
  }
  var symbol: String {
    switch self {
    case .identical: return "checkmark.circle.fill"
    case .missing: return "minus.circle.fill"
    case .extra: return "plus.circle.fill"
    case .changed: return "arrow.triangle.2.circlepath"
    case .issue: return "exclamationmark.triangle.fill"
    }
  }
}

struct Results: View {
  @ObservedObject var s: Session
  let report: Report
  @LocalState private var visible: [Entry] = []
  private let order: [Verdict] = [.missing, .changed, .extra, .issue, .identical]
  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 6) {
        chip(nil, report.entries.count)
        ForEach(order, id: \.self) { chip($0, report.count($0)) }
        Spacer(minLength: 0)
      }.padding(.horizontal, 14).padding(.vertical, 12)
      Divider()
      HStack(spacing: 8) {
        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
        TextField(tr("搜索相对路径", "Search paths"), text: $s.query).textFieldStyle(.plain)
        if !s.query.isEmpty {
          Button {
            s.query = ""
          } label: {
            Image(systemName: "xmark.circle.fill")
          }.buttonStyle(.plain)
        }
        Text(tr("原件", "Source")).frame(width: 85, alignment: .trailing)
        Text(tr("备份", "Backup")).frame(width: 85, alignment: .trailing)
        Text(tr("状态", "Status")).frame(width: 125, alignment: .center)
      }.foregroundStyle(.secondary).padding(.horizontal, 20).frame(height: 37)
        .background(.primary.opacity(0.03))
      Divider()
      if visible.isEmpty {
        Text(
          report.entries.isEmpty
            ? tr("未发现可核验的文件，请检查隐藏项目设置。", "No files found. Check the hidden items option.")
            : tr("没有符合条件的文件", "No matching files")
        )
        .foregroundStyle(.secondary).frame(maxHeight: .infinity)
      } else {
        ScrollView {
          LazyVStack(spacing: 0) {
            ForEach(visible, id: \.path) { item in
              ResultRow(item: item, source: s.source, backup: s.backup, selection: $s.detail)
            }
          }
        }
      }
    }
    .task(id: FilterKey(verdict: s.filter, text: s.query, completed: report.completed)) {
      let query = s.query
      let verdict = s.filter
      let all = report.entries
      if query.isEmpty && verdict == nil {
        visible = all
        return
      }
      if !query.isEmpty { try? await Task.sleep(for: .milliseconds(130)) }
      guard !Task.isCancelled else { return }
      let rows = await Task.detached {
        all.filter {
          (verdict == nil || verdict == $0.verdict)
            && (query.isEmpty || $0.path.localizedCaseInsensitiveContains(query))
        }
      }.value
      if !Task.isCancelled { visible = rows }
    }
  }

  private struct FilterKey: Equatable {
    let verdict: Verdict?
    let text: String
    let completed: Date
  }

  func chip(_ verdict: Verdict?, _ count: Int) -> some View {
    let selected = s.filter == verdict
    return Button {
      s.filter = verdict
      s.detail = nil
    } label: {
      HStack(spacing: 5) {
        if let verdict {
          Circle().fill(verdict.tint).frame(width: 7, height: 7)
        }
        Text(verdict?.title ?? tr("全部", "All"))
        Text(count.formatted()).fontWeight(.semibold).monospacedDigit()
      }.font(.callout).padding(.horizontal, 10).padding(.vertical, 7)
        .background(selected ? teal.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
    }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
  }
}

struct ResultRow: View {
  let item: Entry
  let source: URL?
  let backup: URL?
  @Binding var selection: String?
  @LocalState private var hover = false
  var expanded: Bool { selection == item.path }
  var body: some View {
    VStack(spacing: 0) {
      Button {
        selection = expanded ? nil : item.path
      } label: {
        HStack(spacing: 8) {
          Image(systemName: "chevron.right").font(.caption.bold()).rotationEffect(
            .degrees(expanded ? 90 : 0)
          )
          .foregroundStyle(.secondary)
          Text(item.path).lineLimit(1).truncationMode(.middle).help(item.path)
          Spacer(minLength: 0)
          sizeLabel(item.sourceSize)
          sizeLabel(item.backupSize)
          HStack(spacing: 5) {
            Image(systemName: item.verdict.symbol).foregroundStyle(item.verdict.tint)
            Text(item.verdict.title).font(.callout)
          }.frame(width: 125)
        }.frame(height: 40).padding(.horizontal, 20).contentShape(Rectangle())
      }.buttonStyle(.plain).onHover { hover = $0 }
      if expanded {
        VStack(alignment: .leading, spacing: 8) {
          Text(item.path).fontWeight(.medium).textSelection(.enabled)
          if let note = item.note {
            Text(explanation(note)).foregroundStyle(.secondary).textSelection(.enabled)
          }
          detailLine(tr("原件", "Source"), source, item.sourceHash, item.sourceSize)
          detailLine(tr("备份", "Backup"), backup, item.backupHash, item.backupSize)
        }.padding(.leading, 36).padding(.trailing, 20).padding(.bottom, 12)
      }
      Divider().opacity(0.6)
    }.background(expanded ? teal.opacity(0.055) : hover ? .primary.opacity(0.035) : .clear)
  }
  private func explanation(_ note: String) -> String {
    switch note {
    case "File size differs.": return tr("文件大小不同，无需计算摘要。", note)
    case "SHA-256 digest differs.": return tr("文件大小相同，但 SHA-256 摘要不同。", note)
    case "Type conflict: source is a directory, backup is a regular file.":
      return tr("原件是文件夹，备份中同名项目是文件。", note)
    case "Type conflict: source is a regular file, backup is a directory.":
      return tr("原件是文件，备份中同名项目是文件夹。", note)
    default: return note
    }
  }

  func sizeLabel(_ bytes: Int64?) -> some View {
    Text(bytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "—")
      .monospacedDigit().font(.callout).foregroundStyle(.secondary)
      .frame(width: 85, alignment: .trailing).help(bytes.map { "\($0) bytes" } ?? "")
  }
  func detailLine(_ title: String, _ root: URL?, _ hash: String?, _ bytes: Int64?) -> some View {
    HStack {
      Text(title).frame(width: 58, alignment: .leading)
      Text(hash ?? tr("未计算摘要", "No digest")).textSelection(.enabled)
        .font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
      Spacer()
      if let root, bytes != nil {
        Button(tr("在访达中显示", "Show in Finder")) {
          NSWorkspace.shared.activateFileViewerSelecting([root.appendingPathComponent(item.path)])
        }.controlSize(.small)
      }
    }
  }
}
