import AppKit
import SwiftUI

@MainActor
final class MessageHUDController {
    private let presenter: HUDPresenter
    private let settings: AppSettings
    private let phonetics: PhoneticsStore
    private let speech: SpeechSpeaker

    init(
        settings: AppSettings, phonetics: PhoneticsStore, speech: SpeechSpeaker,
        presenter: HUDPresenter
    ) {
        self.settings = settings
        self.phonetics = phonetics
        self.speech = speech
        self.presenter = presenter
    }

    func show(message: String, tone: DialogTone = .success) {
        presenter.show(
            MessageHUDView(message: message, accessory: .tone(tone)).environment(\.metrics, metrics))
    }

    /// A translation result with its source text; hovering pauses dismissal and actions open Big Bang.
    func showTranslation(
        source: String, translation: String, phonetics: PhoneticsStore, speech: SpeechSpeaker,
        onOpen: @escaping () -> Void
    ) {
        presenter.show(
            TranslationHUDView(
                source: source,
                translation: translation,
                phonetics: phonetics,
                speech: speech,
                onOpen: { [weak presenter] in
                    presenter?.dismiss()
                    onOpen()
                },
                onHoverChanged: { [weak presenter] hovered in
                    presenter?.setHovered(hovered)
                },
                onDismiss: { [weak presenter] in
                    presenter?.dismiss()
                }),
            dwells: true,
            dwell: Theme.Duration.translationHUD,
            interactive: true)
    }

    /// Stays up until the work it reports ends and something replaces it, or `dismiss()` runs.
    func showProgress(message: String, onCancel: (() -> Void)? = nil) {
        presenter.show(
            MessageHUDView(message: message, accessory: .progress, onCancel: onCancel)
                .environment(\.metrics, metrics),
            dwells: false,
            interactive: onCancel != nil)
    }

    func showTimerDone(
        item: CountdownItem,
        onStartBreak: (() -> Void)?,
        onExtend: @escaping () -> Void,
        onRestart: @escaping () -> Void
    ) {
        presenter.show(
            TimerDoneHUDView(
                item: item,
                onStartBreak: onStartBreak.map { action in
                    { [weak presenter] in
                        presenter?.dismiss()
                        action()
                    }
                },
                onExtend: { [weak presenter] in
                    presenter?.dismiss()
                    onExtend()
                },
                onRestart: { [weak presenter] in
                    presenter?.dismiss()
                    onRestart()
                },
                onDismiss: { [weak presenter] in
                    presenter?.dismiss()
                }),
            dwells: false,
            interactive: true)
    }

    func dismiss() {
        presenter.dismiss()
    }

    private var metrics: InterfaceMetrics { settings.interfaceSize.metrics }
}
