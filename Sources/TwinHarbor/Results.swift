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
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Namespace private var filterNamespace
  private let order: [Verdict] = [.missing, .changed, .extra, .issue, .identical]

  var body: some View {
    let rows = s.displayedEntries
    VStack(spacing: 0) {
      // Single-layer restrained Liquid Glass selection pill over the solid header bar
      ScrollView(.horizontal, showsIndicators: false) {
        AdaptiveGlassGroup(spacing: 6) {
          HStack(spacing: 5) {
            FilterChip(
              title: tr("全部", "All"),
              count: report.entries.count,
              selected: s.scope == .all,
              tint: teal,
              namespace: filterNamespace,
              action: { selectScope(.all) }
            )
            FilterChip(
              title: tr("差异清单", "Differences"),
              count: report.differenceCount,
              selected: s.scope == .differences,
              tint: .orange,
              systemImage: s.scope == .differences
                ? "line.3.horizontal.decrease.circle.fill"
                : "line.3.horizontal.decrease.circle",
              iconTint: report.differenceCount > 0 || s.scope == .differences
                ? .orange : .secondary,
              namespace: filterNamespace,
              helpText: tr(
                "只看所有非一致项目（缺失、内容不同、多出、无法核验）",
                "Show all non-identical items (missing, changed, extra, unverified)"
              ),
              action: { selectScope(.differences) }
            )
            Divider().frame(height: 16).padding(.horizontal, 2)
            ForEach(order, id: \.self) { verdict in
              FilterChip(
                title: verdict.title,
                count: report.count(verdict),
                selected: s.scope == .verdict(verdict),
                tint: verdict.tint,
                dotColor: verdict.tint,
                namespace: filterNamespace,
                action: { selectScope(.verdict(verdict)) }
              )
            }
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
          .accessibilityLabel(tr("清除搜索", "Clear search"))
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

  private func selectScope(_ newScope: VerdictFilter) {
    guard s.scope != newScope else { return }
    if reduceMotion {
      s.scope = newScope
    } else {
      withAnimation(.snappy(duration: 0.22)) {
        s.scope = newScope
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
          .foregroundStyle(s.scope == .differences ? .orange : teal)
          .font(.callout)
        Text(visibleCountSummary)
          .font(.callout)
          .monospacedDigit()
          .foregroundStyle(.primary)
      }
      Spacer(minLength: 8)
      AdaptiveGlassGroup(spacing: 8) {
        HStack(spacing: 8) {
          Button {
            s.saveVisibleCSV()
          } label: {
            Label(tr("导出可见 CSV", "Export visible CSV"), systemImage: "square.and.arrow.up")
          }
          .harborGlassButton()
          .controlSize(.small)
          .disabled(!s.canExportVisibleCSV)

          Button(tr("清除筛选", "Clear filters")) {
            if reduceMotion {
              s.clearFilters()
            } else {
              withAnimation(.snappy(duration: 0.20)) {
                s.clearFilters()
              }
            }
          }
          .harborGlassButton()
          .controlSize(.small)
        }
      }
    }
    .padding(.horizontal, 16)
    .frame(height: 38)
    .background(teal.opacity(reduceTransparency ? 0.11 : 0.065))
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
        .harborGlassButton()
        .controlSize(.small)
      } else {
        Text(tr("没有符合条件的文件", "No matching files"))
          .foregroundStyle(.secondary)
        Button(tr("清除筛选", "Clear filters")) {
          s.clearFilters()
        }
        .harborGlassButton()
        .controlSize(.small)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

private struct FilterChip: View {
  let title: String
  let count: Int
  let selected: Bool
  let tint: Color
  var dotColor: Color? = nil
  var systemImage: String? = nil
  var iconTint: Color? = nil
  let namespace: Namespace.ID
  var helpText: String? = nil
  let action: () -> Void

  @LocalState private var hovering = false

  var body: some View {
    Button(action: action) {
      HStack(spacing: 5) {
        if let systemImage {
          Image(systemName: systemImage)
            .foregroundStyle(iconTint ?? tint)
            .font(.callout)
        } else if let dotColor {
          Circle().fill(dotColor).frame(width: 7, height: 7)
        }
        Text(title)
          .fontWeight(selected ? .medium : .regular)
        Text(count.formatted())
          .fontWeight(.semibold)
          .monospacedDigit()
      }
      .font(.callout)
      .padding(.horizontal, 10)
      .padding(.vertical, 6)
      .contentShape(Capsule())
      .fixedSize(horizontal: true, vertical: false)
    }
    .buttonStyle(.plain)
    .harborFilterSelection(
      selected: selected,
      hovering: hovering,
      tint: tint,
      namespace: namespace
    )
    .onHover { hovering = $0 }
    .help(helpText ?? title)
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
