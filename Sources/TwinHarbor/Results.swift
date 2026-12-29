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
  private let order: [Verdict] = [.missing, .changed, .extra, .issue, .identical]

  var body: some View {
    let rows = s.displayedEntries
    VStack(spacing: 0) {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 5) {
          scopeChip(.all, title: tr("全部", "All"), count: report.entries.count)
          differencesChip(count: report.differenceCount)
          Divider().frame(height: 16).padding(.horizontal, 2)
          ForEach(order, id: \.self) { verdict in
            scopeChip(
              .verdict(verdict), title: verdict.title, count: report.count(verdict),
              dotColor: verdict.tint)
          }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
      }
      Divider()
      if s.activeFilter.isActive {
        filterStatusBar
        Divider()
      }
      HStack(spacing: 8) {
        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
        TextField(
          s.scope == .differences
            ? tr("在差异清单中搜索相对路径", "Search paths in differences")
            : tr("搜索相对路径", "Search paths"),
          text: $s.query
        )
        .textFieldStyle(.plain)
        if !s.query.isEmpty {
          Button {
            s.query = ""
          } label: {
            Image(systemName: "xmark.circle.fill")
          }
          .buttonStyle(.plain)
          .help(tr("清除搜索", "Clear search"))
        }
        Text(tr("原件", "Source")).frame(width: 85, alignment: .trailing)
        Text(tr("备份", "Backup")).frame(width: 85, alignment: .trailing)
        Text(tr("状态", "Status")).frame(width: 125, alignment: .center)
      }
      .foregroundStyle(.secondary)
      .padding(.horizontal, 20)
      .frame(height: 37)
      .background(.primary.opacity(0.03))
      Divider()
      if report.entries.isEmpty {
        Text(tr("未发现可核验的文件，请检查隐藏项目设置。", "No files found. Check the hidden items option."))
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if s.filtering && rows.isEmpty {
        HStack(spacing: 8) {
          ProgressView().controlSize(.small)
          Text(tr("正在筛选…", "Filtering…")).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if rows.isEmpty {
        emptyFilteredState
      } else {
        ScrollView {
          LazyVStack(spacing: 0) {
            ForEach(rows, id: \.path) { item in
              ResultRow(item: item, source: s.source, backup: s.backup, selection: $s.detail)
            }
          }
        }
      }
    }
  }

  private var filterStatusBar: some View {
    HStack(spacing: 10) {
      if s.filtering || !s.hasCurrentVisibleSnapshot {
        ProgressView().controlSize(.mini)
        Text(tr("正在筛选…", "Filtering…")).font(.callout).foregroundStyle(.secondary)
      } else {
        Image(systemName: "line.3.horizontal.decrease.circle.fill")
          .foregroundStyle(teal)
          .font(.callout)
        Text(visibleCountSummary)
          .font(.callout)
          .monospacedDigit()
          .foregroundStyle(.primary)
      }
      Spacer(minLength: 8)
      Button {
        s.saveVisibleCSV()
      } label: {
        Label(tr("导出可见 CSV", "Export visible CSV"), systemImage: "square.and.arrow.up")
      }
      .controlSize(.small)
      .disabled(!s.canExportVisibleCSV)
      Button(tr("清除筛选", "Clear filters")) {
        s.clearFilters()
      }
      .controlSize(.small)
    }
    .padding(.horizontal, 16)
    .frame(height: 36)
    .background(teal.opacity(0.06))
  }

  private var visibleCountSummary: String {
    let visible = s.currentVisibleCount.formatted()
    let total = report.entries.count.formatted()
    if s.scope == .differences {
      return tr("差异清单 · 显示 \(visible) / \(total) 项", "Differences · Showing \(visible) of \(total)")
    }
    return tr("显示 \(visible) / \(total) 项", "Showing \(visible) of \(total)")
  }

  private var emptyFilteredState: some View {
    VStack(spacing: 10) {
      if s.scope == .differences && s.activeFilter.normalizedQuery.isEmpty
        && report.differenceCount == 0
      {
        Image(systemName: "checkmark.seal.fill")
          .font(.system(size: 28))
          .foregroundStyle(teal)
        Text(tr("所有文件完全一致，没有差异项目。", "All files are identical — no differences found."))
          .foregroundStyle(.secondary)
        Button(tr("查看全部", "Show all")) {
          s.clearFilters()
        }
        .controlSize(.small)
      } else {
        Text(tr("没有符合条件的文件", "No matching files"))
          .foregroundStyle(.secondary)
        Button(tr("清除筛选", "Clear filters")) {
          s.clearFilters()
        }
        .controlSize(.small)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private func differencesChip(count: Int) -> some View {
    let selected = s.scope == .differences
    return Button {
      s.scope = .differences
    } label: {
      HStack(spacing: 5) {
        Image(
          systemName: selected
            ? "line.3.horizontal.decrease.circle.fill"
            : "line.3.horizontal.decrease.circle"
        )
        .foregroundStyle(count > 0 || selected ? .orange : .secondary)
        .font(.callout)
        Text(tr("差异清单", "Differences"))
        Text(count.formatted()).fontWeight(.semibold).monospacedDigit()
      }
      .font(.callout)
      .padding(.horizontal, 9)
      .padding(.vertical, 6)
      .background(selected ? teal.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 8))
      .overlay(
        RoundedRectangle(cornerRadius: 8)
          .stroke(selected ? teal.opacity(0.35) : .clear, lineWidth: 1)
      )
      .contentShape(Rectangle())
      .fixedSize(horizontal: true, vertical: false)
    }
    .buttonStyle(.plain)
    .help(
      tr(
        "只看所有非一致项目（缺失、内容不同、多出、无法核验）",
        "Show all non-identical items (missing, changed, extra, unverified)"
      )
    )
    .accessibilityAddTraits(selected ? .isSelected : [])
  }

  private func scopeChip(
    _ scope: VerdictFilter, title: String, count: Int, dotColor: Color? = nil
  ) -> some View {
    let selected = s.scope == scope
    return Button {
      s.scope = scope
    } label: {
      HStack(spacing: 5) {
        if let dotColor {
          Circle().fill(dotColor).frame(width: 7, height: 7)
        }
        Text(title)
        Text(count.formatted()).fontWeight(.semibold).monospacedDigit()
      }
      .font(.callout)
      .padding(.horizontal, 9)
      .padding(.vertical, 6)
      .background(selected ? teal.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 8))
      .overlay(
        RoundedRectangle(cornerRadius: 8)
          .stroke(selected ? teal.opacity(0.35) : .clear, lineWidth: 1)
      )
      .contentShape(Rectangle())
      .fixedSize(horizontal: true, vertical: false)
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(selected ? .isSelected : [])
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
