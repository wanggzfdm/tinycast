import SwiftUI

/// A translation result card: original text up top, translation below, with quick actions.
struct TranslationHUDView: View {
    let source: String
    let translation: String
    var phonetics: PhoneticsStore?
    var speech: SpeechSpeaker?
    var onOpen: (() -> Void)?
    var onHoverChanged: ((Bool) -> Void)?
    var onDismiss: (() -> Void)?

    @State private var copied = false
    @State private var copiedReset: Task<Void, Never>?
    @State private var ipa: String?
    @State private var isHovered = false

    private static let width: CGFloat = 440
    private static let corner: CGFloat = 20
    private static let glowOpacity = 0.14

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "translate")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.blue)
                Text("Translate", comment: "Translation HUD title")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                if copied {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.green)
                    Text("Copied")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                HStack(spacing: 2) {
                    if let onOpen {
                        HUDActionButton(symbol: "atom", label: "Split words", action: onOpen)
                    }
                    HUDActionButton(
                        symbol: copied ? "checkmark" : "doc.on.doc",
                        label: "Copy translation",
                        action: copyTranslation)
                    if let onDismiss {
                        HUDActionButton(symbol: "xmark", label: "Dismiss", action: onDismiss)
                    }
                }
                .opacity(isHovered ? 1 : 0.72)
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(source)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .truncationMode(.tail)
                    Spacer(minLength: 8)
                    if let speech {
                        Button {
                            speech.speak(source, language: TextTranslator.sourceLanguage(of: source))
                        } label: {
                            Image(systemName: "speaker.wave.2")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help(String(localized: "Speak source text"))
                        .accessibilityLabel(String(localized: "Speak source text"))
                    }
                }
                if let ipa, !ipa.isEmpty {
                    Text(ipa)
                        .font(.system(size: 12, design: .serif))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(translation)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Theme.Colors.textPrimary)
                        // No textSelection here so tapping the translation always copies it.
                        .lineLimit(12)
                        .help(String(localized: "Click translation to copy"))
                        .onTapGesture { copyTranslation() }
                    Spacer(minLength: 8)
                    if let speech {
                        Button {
                            speech.speak(
                                translation,
                                language: TextTranslator.sourceLanguage(of: translation))
                        } label: {
                            Image(systemName: "speaker.wave.2")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help(String(localized: "Speak translation"))
                        .accessibilityLabel(String(localized: "Speak translation"))
                    }
                }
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
        .contentShape(RoundedRectangle(cornerRadius: Self.corner, style: .continuous))
        .onTapGesture { onOpen?() }
        .onHover { hovering in
            isHovered = hovering
            onHoverChanged?(hovering)
        }
        .onDisappear { copiedReset?.cancel() }
        .task(id: source) {
            guard TextTranslator.isEnglishWord(source) else {
                ipa = nil
                return
            }
            let result = await phonetics?.phonetics(for: source)
            guard !Task.isCancelled else { return }
            ipa = result
        }
    }

    private func copyTranslation() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(translation, forType: .string)
        copied = true
        copiedReset?.cancel()
        copiedReset = Task {
            try? await Task.sleep(for: .seconds(Theme.Duration.copyFeedback))
            guard !Task.isCancelled else { return }
            copied = false
        }
    }

    private var glow: some View {
        RoundedRectangle(cornerRadius: Self.corner, style: .continuous).fill(
            LinearGradient(
                colors: [Color.blue.opacity(Self.glowOpacity), .clear],
                startPoint: .topLeading, endPoint: .bottom))
    }
}

private struct HUDActionButton: View {
    let symbol: String
    let label: LocalizedStringResource
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(hovered ? Theme.Colors.textPrimary : Theme.Colors.textSecondary)
                .frame(width: 22, height: 22)
                .background(Circle().fill(hovered ? Theme.Colors.controlHover : .clear))
        }
        .buttonStyle(.plain)
        .help(label.resolved())
        .accessibilityLabel(label.resolved())
        .onHover { hovered = $0 }
    }
}
