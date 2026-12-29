import SwiftUI

/// Subtle shallow-sea coastal backdrop that gives macOS 26 Liquid Glass controls
/// real luminosity and refraction while degrading cleanly under Reduce Transparency.
struct HarborBackdrop: View {
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  var body: some View {
    ZStack {
      Color(nsColor: .windowBackgroundColor)

      if !reduceTransparency {
        GeometryReader { proxy in
          let w = proxy.size.width
          let h = proxy.size.height
          let isDark = colorScheme == .dark

          ZStack {
            // Soft upper shallow-sea wash behind top bar, folder cards, and verify controls.
            LinearGradient(
              colors: isDark
                ? [
                  Color(red: 0.05, green: 0.30, blue: 0.34).opacity(0.46),
                  Color(red: 0.07, green: 0.22, blue: 0.38).opacity(0.24),
                  .clear,
                ]
                : [
                  Color(red: 0.62, green: 0.87, blue: 0.88).opacity(0.42),
                  Color(red: 0.72, green: 0.84, blue: 0.96).opacity(0.22),
                  .clear,
                ],
              startPoint: .top,
              endPoint: UnitPoint(x: 0.5, y: 0.58)
            )

            // Left coastal seafoam glow behind the Source glass card.
            RadialGradient(
              colors: [
                (isDark
                  ? Color(red: 0.14, green: 0.66, blue: 0.62).opacity(0.26)
                  : Color(red: 0.14, green: 0.72, blue: 0.68).opacity(0.20)),
                .clear,
              ],
              center: .center,
              startRadius: 10,
              endRadius: max(w * 0.42, 260)
            )
            .frame(width: w * 0.75, height: max(h * 0.55, 280))
            .position(x: w * 0.22, y: 118)

            // Right harbor sky-blue glow behind the Backup glass card and Export menu.
            RadialGradient(
              colors: [
                (isDark
                  ? Color(red: 0.24, green: 0.52, blue: 0.92).opacity(0.24)
                  : Color(red: 0.28, green: 0.56, blue: 0.94).opacity(0.18)),
                .clear,
              ],
              center: .center,
              startRadius: 10,
              endRadius: max(w * 0.40, 250)
            )
            .frame(width: w * 0.72, height: max(h * 0.55, 280))
            .position(x: w * 0.80, y: 106)

            // Whisper-soft coastal wave contours behind the glass chrome for tactile refraction.
            Canvas { ctx, size in
              for i in 0..<5 {
                var path = Path()
                let step = 8.0
                for x in stride(from: 0.0, through: size.width + step, by: step) {
                  let t = x / max(size.width, 1)
                  let base = 44.0 + Double(i) * 34.0
                  let y = base + 14.0 * sin(5.5 * t + Double(i) * 0.65) - 8.0 * cos(3.2 * t)
                  if x == 0 {
                    path.move(to: CGPoint(x: x, y: y))
                  } else {
                    path.addLine(to: CGPoint(x: x, y: y))
                  }
                }
                ctx.stroke(
                  path,
                  with: .linearGradient(
                    Gradient(colors: [
                      teal.opacity(isDark ? 0.16 : 0.12),
                      blue.opacity(isDark ? 0.14 : 0.10),
                    ]),
                    startPoint: .zero,
                    endPoint: CGPoint(x: size.width, y: 0)
                  ),
                  lineWidth: 1.2
                )
              }
            }
            .frame(height: 230)
            .frame(maxHeight: .infinity, alignment: .top)
            .mask(
              LinearGradient(
                colors: [.white, .white.opacity(0.6), .clear],
                startPoint: .top,
                endPoint: .bottom
              )
            )
          }
        }
      }
    }
    .ignoresSafeArea()
  }
}

/// Groups sibling Liquid Glass controls in a shared `GlassEffectContainer` on macOS 26+
/// (when Reduce Transparency is off), falling back transparently on macOS 14/15.
struct AdaptiveGlassGroup<Content: View>: View {
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  let spacing: CGFloat
  @ViewBuilder let content: () -> Content

  init(spacing: CGFloat = 10, @ViewBuilder content: @escaping () -> Content) {
    self.spacing = spacing
    self.content = content
  }

  var body: some View {
    if #available(macOS 26, *), !reduceTransparency {
      GlassEffectContainer(spacing: spacing) {
        content()
      }
    } else {
      content()
    }
  }
}

private struct HarborGlassButtonModifier: ViewModifier {
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  let prominent: Bool

  func body(content: Content) -> some View {
    if #available(macOS 26, *), !reduceTransparency {
      if prominent {
        content.buttonStyle(.glassProminent)
      } else {
        content.buttonStyle(.glass)
      }
    } else {
      if prominent {
        content.buttonStyle(.borderedProminent)
      } else {
        content.buttonStyle(.bordered)
      }
    }
  }
}

private struct HarborFolderCardSurfaceModifier: ViewModifier {
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Environment(\.colorScheme) private var colorScheme
  let cornerRadius: CGFloat
  let accent: Color
  let hovering: Bool
  let targeted: Bool
  let empty: Bool
  let interactive: Bool

  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    let strokeOpacity: Double =
      targeted ? 0.95 : (hovering ? 0.72 : (empty ? 0.38 : 0.22))
    let strokeStyle = StrokeStyle(
      lineWidth: targeted ? 2 : 1,
      dash: empty && !targeted ? [5, 4] : []
    )

    if #available(macOS 26, *), !reduceTransparency {
      let glass: Glass =
        targeted
        ? .regular.tint(accent.opacity(0.28)).interactive(interactive)
        : .regular.interactive(interactive)
      content
        .glassEffect(glass, in: shape)
        .overlay(shape.stroke(accent.opacity(strokeOpacity), style: strokeStyle))
    } else {
      content
        .background(surface, in: shape)
        .overlay(shape.stroke(accent.opacity(strokeOpacity), style: strokeStyle))
        .shadow(
          color: .black.opacity(colorScheme == .dark ? 0.18 : 0.05),
          radius: hovering ? 8 : 4,
          y: 2
        )
    }
  }
}

private struct HarborCircularControlModifier: ViewModifier {
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  let enabled: Bool
  let hovering: Bool

  func body(content: Content) -> some View {
    if #available(macOS 26, *), !reduceTransparency {
      content
        .glassEffect(.regular.interactive(enabled), in: Circle())
        .overlay(
          Circle().stroke(.primary.opacity(hovering && enabled ? 0.18 : 0.08), lineWidth: 1)
        )
    } else {
      content
        .background(surface, in: Circle())
        .overlay(
          Circle().stroke(.primary.opacity(hovering && enabled ? 0.26 : 0.14), lineWidth: 1)
        )
    }
  }
}

private struct HarborFilterSelectionModifier: ViewModifier {
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  let selected: Bool
  let hovering: Bool
  let tint: Color
  let namespace: Namespace.ID

  func body(content: Content) -> some View {
    let shape = Capsule()
    if selected {
      if #available(macOS 26, *), !reduceTransparency {
        content
          .glassEffect(.regular.tint(tint.opacity(0.22)).interactive(), in: shape)
          .glassEffectID("active-filter-chip", in: namespace)
          .glassEffectTransition(reduceMotion ? .identity : .matchedGeometry)
      } else {
        content
          .background(
            tint.opacity(reduceTransparency ? 0.22 : 0.14),
            in: shape
          )
          .overlay(shape.stroke(tint.opacity(0.42), lineWidth: 1))
      }
    } else {
      content
        .background(hovering ? Color.primary.opacity(0.06) : Color.clear, in: shape)
    }
  }
}

extension View {
  func harborGlassButton(prominent: Bool = false) -> some View {
    modifier(HarborGlassButtonModifier(prominent: prominent))
  }

  func harborGlassMenuButton() -> some View {
    self.menuStyle(.button).harborGlassButton(prominent: false)
  }

  func harborFolderSurface(
    cornerRadius: CGFloat = 16,
    accent: Color,
    hovering: Bool,
    targeted: Bool,
    empty: Bool,
    interactive: Bool
  ) -> some View {
    modifier(
      HarborFolderCardSurfaceModifier(
        cornerRadius: cornerRadius,
        accent: accent,
        hovering: hovering,
        targeted: targeted,
        empty: empty,
        interactive: interactive
      )
    )
  }

  func harborCircularControl(enabled: Bool, hovering: Bool) -> some View {
    modifier(HarborCircularControlModifier(enabled: enabled, hovering: hovering))
  }

  func harborFilterSelection(
    selected: Bool,
    hovering: Bool,
    tint: Color,
    namespace: Namespace.ID
  ) -> some View {
    modifier(
      HarborFilterSelectionModifier(
        selected: selected,
        hovering: hovering,
        tint: tint,
        namespace: namespace
      )
    )
  }
}
