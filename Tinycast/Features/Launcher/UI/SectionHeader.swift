import SwiftUI

struct SectionHeader: View {
    @Environment(\.metrics) private var metrics
    let title: String
    /// The first header hugs the top; later ones get spacing above, reading as below.
    var isFirst = false
    var icon: String?
    var count: Int?
    var showsTopDivider = false
    var trailingTitle: String?
    var trailingShortcut: String?
    var onTrailingAction: (() -> Void)?
    var configure: (() -> Void)?
    var configureHelp = String(localized: "Configure…")

    var body: some View {
        VStack(spacing: 0) {
            if showsTopDivider && !isFirst {
                Rectangle()
                    .fill(Theme.Colors.separator.opacity(0.6))
                    .frame(height: 1)
                    .padding(.top, metrics.spacing.md)
                    .padding(.bottom, metrics.spacing.sm)
            }
            HStack(spacing: metrics.spacing.sm) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Theme.Colors.textTertiary)
                }
                Text(title)
                    .lineLimit(1)
                if let count, count > 0 {
                    Text("\(count)")
                        .font(.system(size: 10.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(Theme.Colors.textTertiary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Theme.Colors.controlSurface))
                }
                if let configure {
                    Button(action: configure) {
                        Image(systemName: "gearshape")
                            .imageScale(.small)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(configureHelp)
                }
                Spacer(minLength: 0)
                if let trailingTitle, let onTrailingAction {
                    SectionTrailingButton(
                        title: trailingTitle, shortcut: trailingShortcut, action: onTrailingAction)
                }
            }
            .font(metrics.typography.sectionHeader)
            .foregroundStyle(.secondary)
            .padding(.top, isFirst ? metrics.spacing.xs : (showsTopDivider ? 0 : metrics.spacing.sectionSpacing))
            .padding(.bottom, metrics.spacing.sectionHeaderBottom)
        }
        .padding(.horizontal, metrics.spacing.md)
    }
}

private struct SectionTrailingButton: View {
    let title: String
    let shortcut: String?
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                if let shortcut {
                    KeyCapChip(text: shortcut, style: .outline, scale: .compact)
                }
            }
            .foregroundStyle(hovered ? Theme.Colors.textPrimary : Theme.Colors.textTertiary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(hovered ? Theme.Colors.rowHover : .clear))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .animation(.easeOut(duration: Theme.Duration.hover), value: hovered)
    }
}
