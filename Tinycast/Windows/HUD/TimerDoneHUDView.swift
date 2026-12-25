import SwiftUI

struct TimerDoneHUDView: View {
    let item: CountdownItem
    let onStartBreak: (() -> Void)?
    let onExtend: () -> Void
    let onRestart: () -> Void
    let onDismiss: () -> Void

    private static let width: CGFloat = 380
    private static let corner: CGFloat = 20
    private static let glowOpacity = 0.16

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "timer")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.orange)
                Text(heading)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.Colors.textPrimary)
                Spacer(minLength: 8)
                Text(verbatim: CountdownItem.formatRemaining(item.totalDuration))
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Theme.Colors.controlSurface))
                }
                .buttonStyle(.plain)
                .help(String(localized: "Dismiss"))
                .accessibilityLabel(String(localized: "Dismiss"))
            }
            if let title = item.title, !title.isEmpty {
                Text(title)
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.Colors.textPrimary.opacity(0.9))
                    .lineLimit(2)
            }
            HStack(spacing: 8) {
                if let onStartBreak {
                    TimerDoneButton(title: "5m Break", emphasized: true, action: onStartBreak)
                }
                TimerDoneButton(title: "+5m", emphasized: onStartBreak == nil, action: onExtend)
                TimerDoneButton(title: "Restart", emphasized: false, action: onRestart)
                Spacer(minLength: 0)
                TimerDoneButton(title: "Done", emphasized: false, action: onDismiss)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .frame(width: Self.width, alignment: .leading)
        .background(glow)
        .background(GlassEffectView())
        .clipShape(RoundedRectangle(cornerRadius: Self.corner, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Self.corner, style: .continuous)
                .strokeBorder(Theme.Colors.border, lineWidth: 1)
        }
    }

    private var heading: LocalizedStringKey {
        switch item.kind {
        case .countdown: return "Timer Done"
        case .pomodoro: return "Pomodoro Done"
        case .pomodoroBreak: return "Break Done"
        }
    }

    private var glow: some View {
        RoundedRectangle(cornerRadius: Self.corner, style: .continuous).fill(
            LinearGradient(
                colors: [Color.orange.opacity(Self.glowOpacity), .clear],
                startPoint: .topLeading, endPoint: .bottom))
    }
}

private struct TimerDoneButton: View {
    let title: LocalizedStringResource
    let emphasized: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Text(title.resolved())
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(emphasized ? Color.white : Theme.Colors.textPrimary)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(
                    Capsule().fill(
                        emphasized
                            ? AnyShapeStyle(Color.orange.opacity(hovered ? 0.95 : 0.85))
                            : AnyShapeStyle(
                                hovered ? Theme.Colors.controlHover : Theme.Colors.controlSurface)))
                .overlay(
                    Capsule().strokeBorder(
                        emphasized ? Color.clear : Theme.Colors.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}
