import AppKit
import PTZBotKit
import SwiftUI

/// Le champ du raccourci de « Recentrer » (Réglages › Général) : un clic, puis la frappe ; la croix l'efface. La règle et
/// les refus sont dans `RecenterShortcutModel`.
struct ShortcutField: View {
    let model: RecenterShortcutModel
    /// L'écoute des frappes de l'app, le temps de la saisie : elle passe avant les menus, donc avant ⌘Q ou ⌘W.
    @State private var monitor: Any?

    private var note: String {
        model.refusalText ?? (model.isRecording ? Labels.shortcutRecordingNote : Labels.shortcutNote)
    }

    private var title: String {
        if model.isRecording {
            return Labels.typeShortcut
        }
        return model.shortcut.map(model.label) ?? Labels.recordShortcut
    }

    var body: some View {
        LabeledContent(Labels.recenterShortcut) {
            HStack(spacing: 6) {
                Button {
                    // Un second clic pendant la saisie l'annule.
                    model.isRecording ? model.cancelRecording() : model.beginRecording()
                } label: {
                    Text(title)
                        .frame(minWidth: 130)
                }
                // Un contour, pas un texte coloré : illisible sur le gris du bouton en apparence sombre.
                .overlay {
                    if model.isRecording {
                        RoundedRectangle(cornerRadius: 6).stroke(.tint, lineWidth: 2)
                    }
                }
                if model.shortcut != nil, !model.isRecording {
                    Button {
                        model.clear()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help(Labels.clearShortcut)
                    .accessibilityLabel(Labels.clearShortcut)
                }
            }
        }
        .onChange(of: model.isRecording) { _, recording in
            recording ? listen() : stopListening()
        }
        // Fenêtre quittée, fermée, ou autre onglet : la saisie ne reste pas ouverte dans le dos de l'utilisateur.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            model.cancelRecording()
        }
        .onDisappear {
            model.cancelRecording()
            stopListening()
        }
        Text(note)
            .font(.caption)
            .foregroundStyle(model.refusal == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
            .fixedSize(horizontal: false, vertical: true)
    }

    private func listen() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let typed = KeyShortcut(event)
            let isRepeat = event.isARepeat
            MainActor.assumeIsolated {
                if !isRepeat {
                    model.typed(typed)
                }
            }
            return nil
        }
    }

    private func stopListening() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
    }
}

private extension KeyShortcut {
    init(_ event: NSEvent) {
        var modifiers: Modifiers = []
        for (flag, modifier) in [(NSEvent.ModifierFlags.control, Modifiers.control), (.option, .option), (.shift, .shift), (.command, .command)]
        where event.modifierFlags.contains(flag) {
            modifiers.insert(modifier)
        }
        self.init(keyCode: Int(event.keyCode), modifiers: modifiers)
    }
}
