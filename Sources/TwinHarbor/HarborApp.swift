import HarborCore
import SwiftUI

private func adaptive(_ light: NSColor, _ dark: NSColor) -> Color {
  Color(
    nsColor: NSColor(name: nil) { appearance in
      appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
    })
}
let teal = adaptive(
  NSColor(srgbRed: 0.015, green: 0.45, blue: 0.42, alpha: 1),
  NSColor(srgbRed: 0.23, green: 0.82, blue: 0.75, alpha: 1))
let blue = adaptive(
  NSColor(srgbRed: 0.18, green: 0.36, blue: 0.76, alpha: 1),
  NSColor(srgbRed: 0.45, green: 0.65, blue: 1, alpha: 1))
let surface = Color(nsColor: .controlBackgroundColor)

final class AppDelegate: NSObject, NSApplicationDelegate {
  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.setActivationPolicy(.regular)
    NSApp.activate(ignoringOtherApps: true)
  }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct HarborApp: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
  @StateObject private var session = Session()
  var body: some Scene {
    Window("TwinHarbor", id: "main") {
      Dashboard(s: session)
        .frame(minWidth: 850, minHeight: 600)
    }
    .defaultSize(width: 1000, height: 715)
    .windowStyle(.hiddenTitleBar)
    .commands {
      CommandGroup(replacing: .newItem) {
        Button(tr("选择源文件夹…", "Choose source…")) { session.choose(true) }
          .keyboardShortcut("o").disabled(session.running)
        Button(tr("选择备份文件夹…", "Choose backup…")) { session.choose(false) }
          .keyboardShortcut("o", modifiers: [.command, .shift]).disabled(session.running)
      }
    }
  }
}

struct Dashboard: View {
  @ObservedObject var s: Session
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Environment(\.colorScheme) private var colorScheme
  @LocalState private var swapHovering = false
  @LocalState private var swapTurns = 0

  var body: some View {
    let canSwap = !s.running && (s.source != nil || s.backup != nil)
    VStack(spacing: 16) {
      // Top bar: brand identity + floating Liquid Glass controls
      HStack(spacing: 12) {
        Image(nsImage: Bundle.main.image(forResource: "AppIcon") ?? NSApp.applicationIconImage)
          .resizable()
          .frame(width: 42, height: 42)
          .shadow(color: .black.opacity(colorScheme == .dark ? 0.25 : 0.10), radius: 4, y: 1)
        VStack(alignment: .leading, spacing: 2) {
          Text("TwinHarbor").font(.system(size: 21, weight: .bold, design: .rounded))
          Text(tr("本地备份核验", "Local backup verification"))
            .font(.callout)
            .foregroundStyle(.secondary)
        }
        Spacer(minLength: 12)
        AdaptiveGlassGroup(spacing: 10) {
          HStack(spacing: 10) {
            if s.demo {
              Label(tr("示例文件", "Sample files"), systemImage: "flask")
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
              Button(tr("退出示例", "Close sample")) {
                s.set(true, nil)
                s.set(false, nil)
              }
              .harborGlassButton()
              .disabled(s.running)
            } else if !s.ready && s.source == nil && s.backup == nil {
              Button(tr("试用示例", "Try sample")) { s.example() }
                .harborGlassButton()
            }
            Menu {
              Button {
                s.saveVisibleCSV()
              } label: {
                if s.activeFilter.isActive && s.hasCurrentVisibleSnapshot {
                  Text(
                    tr(
                      "导出当前可见 (CSV，\(s.currentVisibleCount.formatted()) 项)",
                      "Export visible (CSV, \(s.currentVisibleCount.formatted()))"
                    ))
                } else {
                  Text(tr("导出当前可见 (CSV)", "Export visible (CSV)"))
                }
              }
              .disabled(!s.canExportVisibleCSV)
              Divider()
              Button(tr("导出完整报告 (JSON)", "Export full report (JSON)")) { s.saveFull(csv: false) }
                .disabled(!s.canExportFullJSON)
              Button(tr("导出完整报告 (CSV)", "Export full report (CSV)")) { s.saveFull(csv: true) }
                .disabled(!s.canExportFullCSV)
            } label: {
              Label(tr("导出", "Export"), systemImage: "square.and.arrow.up")
            }
            .harborGlassMenuButton()
            .fixedSize()
            .disabled(!s.canExportFullJSON)
          }
        }
      }

      // Source & Backup folder selector cards + Swap button in a unified Liquid Glass group
      AdaptiveGlassGroup(spacing: 12) {
        HStack(spacing: 12) {
          FolderCard(s: s, left: true)
          Button {
            if !reduceMotion {
              withAnimation(.snappy(duration: 0.24)) {
                swapTurns += 1
              }
            }
            s.swapFolders()
          } label: {
            Image(systemName: "arrow.left.arrow.right")
              .font(.system(size: 14, weight: .semibold))
              .foregroundStyle(canSwap ? .primary : .tertiary)
              .rotationEffect(.degrees(reduceMotion ? 0 : Double(swapTurns * 180)))
              .frame(width: 36, height: 36)
              .contentShape(Circle())
          }
          .buttonStyle(.plain)
          .harborCircularControl(enabled: canSwap, hovering: swapHovering)
          .onHover { swapHovering = $0 }
          .help(tr("交换文件夹", "Swap folders"))
          .accessibilityLabel(tr("交换文件夹", "Swap folders"))
          .disabled(!canSwap)
          FolderCard(s: s, left: false)
        }
      }
      .disabled(s.running)

      // Verification options + prominent Liquid Glass CTA
      HStack(spacing: 14) {
        Toggle(tr("包含隐藏项目", "Include hidden items"), isOn: $s.hidden)
          .disabled(s.running)
        Divider().frame(height: 14)
        Label(tr("只读核验", "Read only"), systemImage: "lock")
          .font(.callout)
          .foregroundStyle(.secondary)
        Spacer(minLength: 12)
        AdaptiveGlassGroup(spacing: 10) {
          if s.running {
            Button(tr("取消", "Cancel")) { s.cancel() }
              .harborGlassButton()
              .controlSize(.large)
              .keyboardShortcut(.cancelAction)
          } else {
            Button {
              s.start()
            } label: {
              Label(
                s.report == nil ? tr("开始核验", "Verify folders") : tr("重新核验", "Verify again"),
                systemImage: s.report == nil ? "play.fill" : "arrow.clockwise"
              )
              .frame(minWidth: 112)
            }
            .harborGlassButton(prominent: true)
            .tint(teal)
            .controlSize(.large)
            .keyboardShortcut("r")
            .disabled(!s.ready)
          }
        }
      }
      .frame(height: 36)

      // Solid, high-contrast results plane (deliberately opaque for crisp readability)
      Group {
        if s.running {
          VStack(spacing: 14) {
            if s.meter.1 > 0 {
              ProgressView(value: Double(s.meter.0), total: Double(s.meter.1)).frame(width: 300)
              Text("\(s.meter.0.formatted()) / \(s.meter.1.formatted())").monospacedDigit()
            } else {
              ProgressView().controlSize(.small)
              Text(tr("正在列出文件…", "Indexing files…"))
            }
            Text(s.meter.2)
              .lineLimit(1)
              .truncationMode(.middle)
              .foregroundStyle(.secondary)
              .padding(.horizontal, 24)
          }
          .padding()
        } else if let report = s.report {
          Results(s: s, report: report)
        } else {
          Welcome(ready: s.ready)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
      .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 16, style: .continuous)
          .stroke(
            .primary.opacity(reduceTransparency ? 0.18 : (colorScheme == .dark ? 0.12 : 0.09)),
            lineWidth: 1
          )
      )
      .shadow(
        color: .black.opacity(reduceTransparency ? 0 : (colorScheme == .dark ? 0.24 : 0.06)),
        radius: 12,
        y: 4
      )

      // Quiet footer metadata strip
      HStack {
        Image(systemName: "checkmark.shield")
        Text("SHA-256")
        Text("·")
        Text(tr("同路径、同大小的文件逐个计算摘要", "Hashes files with matching paths and sizes"))
        Spacer()
        if let time = s.report?.completed {
          Text(time, style: .time)
        }
      }
      .font(.callout)
      .foregroundStyle(.secondary)
    }
    .padding(.horizontal, 26)
    .padding(.top, 6)
    .padding(.bottom, 16)
    .background(HarborBackdrop())
    .alert(
      tr("无法完成操作", "Unable to complete"),
      isPresented: Binding(get: { s.problem != nil }, set: { if !$0 { s.problem = nil } })
    ) {
      Button(tr("好", "OK")) { s.problem = nil }
    } message: {
      Text(s.problem ?? "")
    }
  }
}

struct FolderCard: View {
  @ObservedObject var s: Session
  let left: Bool
  @LocalState private var hovering = false
  @LocalState private var targeted = false
  var url: URL? { left ? s.source : s.backup }
  var accent: Color { left ? teal : blue }

  var body: some View {
    HStack(spacing: 10) {
      Button {
        s.choose(left)
      } label: {
        HStack(spacing: 14) {
          Image(systemName: left ? "folder.fill" : "externaldrive.fill")
            .font(.system(size: 25))
            .foregroundStyle(accent)
            .frame(width: 52, height: 52)
            .background(
              accent.opacity(targeted ? 0.22 : 0.13),
              in: RoundedRectangle(cornerRadius: 13, style: .continuous)
            )
          VStack(alignment: .leading, spacing: 4) {
            Text(left ? tr("源文件夹", "SOURCE") : tr("备份文件夹", "BACKUP"))
              .font(.system(size: 11, weight: .bold))
              .tracking(1)
              .foregroundStyle(accent)
            Text(url?.lastPathComponent ?? tr("选择或拖入文件夹", "Choose or drop a folder"))
              .font(.system(size: 16, weight: .semibold))
              .lineLimit(1)
              .truncationMode(.middle)
            Text(
              s.demo
                ? tr("临时示例目录", "Temporary sample folder")
                : url?.path
                  ?? (left ? tr("要核对的原件", "The originals") : tr("用来核对的副本", "The copy to check"))
            )
            .font(.callout)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
          }
          Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)

      if url != nil {
        Button {
          s.set(left, nil)
        } label: {
          Image(systemName: "xmark.circle.fill")
            .font(.system(size: 15))
            .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .help(tr("移除选择", "Clear selection"))
        .accessibilityLabel(tr("移除选择", "Clear selection"))
      }
    }
    .padding(.horizontal, 16)
    .frame(maxWidth: .infinity)
    .frame(height: 102)
    .harborFolderSurface(
      cornerRadius: 16,
      accent: accent,
      hovering: hovering,
      targeted: targeted,
      empty: url == nil,
      interactive: !s.running
    )
    .onHover { hovering = $0 }
    .dropDestination(for: URL.self) { urls, _ in
      guard !s.running, urls.count == 1, let first = urls.first, first.isFileURL else {
        return false
      }
      s.set(left, first)
      return true
    } isTargeted: {
      targeted = $0
    }
  }
}

struct Welcome: View {
  let ready: Bool
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  var body: some View {
    ZStack {
      if !reduceTransparency {
        Canvas { ctx, size in
          for i in 0..<10 {
            var p = Path()
            for x in stride(from: 0.0, through: size.width + 4, by: 4) {
              let t = Double(x) / max(Double(size.width), 1)
              let baseline = Double(size.height) - 30.0 + Double(i) * 3.8
              let y = baseline + 16.0 * sin(8.0 * t + Double(i) * 0.09) - 15.0 * cos(4.0 * t)
              if x == 0 {
                p.move(to: CGPoint(x: x, y: y))
              } else {
                p.addLine(to: CGPoint(x: x, y: y))
              }
            }
            ctx.stroke(
              p,
              with: .linearGradient(
                Gradient(colors: [teal.opacity(0.28), blue.opacity(0.14)]),
                startPoint: .zero,
                endPoint: CGPoint(x: size.width, y: 0)
              ),
              lineWidth: 1
            )
          }
        }
      }
      VStack(spacing: 12) {
        Image(systemName: ready ? "checkmark.circle" : "sailboat.fill")
          .font(.system(size: 42))
          .foregroundStyle(teal)
          .padding(.bottom, 4)
        Text(ready ? tr("可以开始核验了", "Ready to verify") : tr("备份和原件一致吗？", "Does your backup match?"))
          .font(.system(size: 21, weight: .semibold))
        Text(
          ready
            ? tr(
              "按 ⌘R 开始。核验期间请勿修改文件。", "Press ⌘R to start. Keep files unchanged during verification.")
            : tr(
              "选好两个文件夹，找出缺失、多出或内容不同的文件。",
              "Choose two folders to find missing, extra or changed files.")
        )
        .foregroundStyle(.secondary)
        .font(.body)
      }
      .padding(.bottom, 24)
    }
  }
}

// Use the property wrapper even when the SDK also exports a State macro.
typealias LocalState<T> = SwiftUI.State<T>
