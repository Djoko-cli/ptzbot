import Carbon.HIToolbox
import Foundation
import NacelleProtocol
import Observation

/// Le raccourci global de « Recentrer » (demande de Djoko, 30/12/2026) : choisi dans Réglages › Général, retenu dans les
/// préférences, actif dans toutes les apps tant que PTZBot est ouvert. Aucun au départ.
@MainActor
@Observable
public final class RecenterShortcutModel {
    public static let key = "recenterShortcut"

    /// Pourquoi un raccourci n'est pas accepté.
    public enum Refusal: Equatable, Sendable {
        /// Pas assez de touches de modification (`KeyShortcut.isAllowed`).
        case tooSimple
        /// macOS l'utilise déjà, ou presque toutes ses apps.
        case usedBySystem(KeyShortcut)
        /// macOS n'a pas voulu l'enregistrer.
        case unavailable(KeyShortcut)
    }

    /// Le raccourci choisi, même si macOS n'a pas voulu l'enregistrer (`refusal` le dit alors).
    public private(set) var shortcut: KeyShortcut?
    /// Le raccourci est enregistré : l'appui recentre la caméra.
    public private(set) var isActive = false
    /// Les Réglages attendent la frappe du nouveau raccourci.
    public private(set) var isRecording = false
    public private(set) var refusal: Refusal?

    @ObservationIgnored private let settings: any SettingsStore
    @ObservationIgnored private let hotKeys: any GlobalHotKeys
    @ObservationIgnored private let canRecenter: @MainActor () -> Bool
    @ObservationIgnored private let recenter: @MainActor () -> Void
    @ObservationIgnored private let alert: @MainActor () -> Void

    /// `canRecenter` : la règle du bouton du panneau ; `alert` : le son d'alerte, quand l'appui ne peut rien faire.
    public init(settings: any SettingsStore, hotKeys: any GlobalHotKeys, canRecenter: @escaping @MainActor () -> Bool,
                recenter: @escaping @MainActor () -> Void, alert: @escaping @MainActor () -> Void) {
        self.settings = settings
        self.hotKeys = hotKeys
        self.canRecenter = canRecenter
        self.recenter = recenter
        self.alert = alert
        shortcut = settings.string(forKey: Self.key).flatMap(KeyShortcut.init(stored:))
    }

    /// Au lancement de l'app : le raccourci retenu reprend du service.
    public func start() {
        activate()
    }

    /// « ⌃⌥⌘R », dans la disposition du clavier en cours.
    public func label(_ shortcut: KeyShortcut) -> String {
        shortcut.label(character: hotKeys.character(for:))
    }

    /// Le rappel à côté du bouton du panneau : seulement un raccourci qui marche.
    public var activeLabel: String? {
        guard isActive, let shortcut else { return nil }
        return label(shortcut)
    }

    /// Le message sous le champ, dans la langue de l'app.
    public var refusalText: String? {
        switch refusal {
        case nil: nil
        case .tooSimple: Localization.text("Utilisez au moins deux touches parmi ⌃, ⌥ et ⌘, ou une touche de fonction.")
        case let .usedBySystem(shortcut): Localization.text("macOS utilise déjà \(label(shortcut)) : choisissez un autre raccourci.")
        case let .unavailable(shortcut): Localization.text("macOS a refusé \(label(shortcut)) : choisissez un autre raccourci.")
        }
    }

    // MARK: - Saisie

    /// Le raccourci en place est suspendu le temps de la saisie : le retaper le choisit, sans recentrer la caméra.
    public func beginRecording() {
        guard !isRecording else { return }
        isRecording = true
        refusal = nil
        deactivate()
    }

    /// Échap, fenêtre quittée ou fermée : le raccourci d'avant reprend.
    public func cancelRecording() {
        guard isRecording else { return }
        isRecording = false
        activate()
    }

    /// Une frappe pendant la saisie. Échap seule annule, Effacement arrière seule retire le raccourci ; un raccourci refusé
    /// laisse la saisie ouverte, avec sa raison.
    public func typed(_ typed: KeyShortcut) {
        guard isRecording else { return }
        if typed.modifiers.isEmpty, typed.keyCode == kVK_Escape {
            cancelRecording()
        } else if typed.modifiers.isEmpty, typed.keyCode == kVK_Delete {
            clear()
        } else if !typed.isAllowed {
            refusal = .tooSimple
        } else if typed.isCommon(character: hotKeys.character(for:)) || hotKeys.systemShortcuts().contains(where: { $0.matches(typed) }) {
            refusal = .usedBySystem(typed)
        } else if !register(typed) {
            refusal = .unavailable(typed)
        } else {
            isRecording = false
            refusal = nil
            shortcut = typed
            settings.set(typed.stored, forKey: Self.key)
        }
    }

    /// Plus de raccourci.
    public func clear() {
        isRecording = false
        refusal = nil
        shortcut = nil
        settings.set(nil as String?, forKey: Self.key)
        deactivate()
    }

    // MARK: - Enregistrement

    private func activate() {
        refusal = nil
        guard let shortcut else { return }
        if !register(shortcut) {
            refusal = .unavailable(shortcut)
        }
    }

    private func register(_ shortcut: KeyShortcut) -> Bool {
        isActive = hotKeys.register(shortcut) { [weak self] in
            self?.pressed()
        }
        return isActive
    }

    private func deactivate() {
        hotKeys.unregister()
        isActive = false
    }

    private func pressed() {
        guard isActive else { return }
        if canRecenter() {
            recenter()
        } else {
            alert()
        }
    }
}

extension Labels {
    /// Le bouton du panneau et le raccourci suivent la même règle : service actif, caméra branchée, hors vie privée.
    public static func recenterAvailable(_ supervisor: ServiceSupervisor.State, connection: PanelModel.Service, legacy: Bool,
                                         camera: StateSnapshot?) -> Bool {
        controlsEnabled(supervisor, connection: connection, legacy: legacy) && recenterEnabled(camera)
    }

    public static var recenterShortcut: String { Localization.text("Recentrer la caméra") }
    public static var recordShortcut: String { Localization.text("Enregistrer un raccourci") }
    public static var typeShortcut: String { Localization.text("Tapez le raccourci…") }
    public static var clearShortcut: String { Localization.text("Effacer le raccourci") }
    public static var shortcutNote: String { Localization.text("Fonctionne depuis toutes les apps, tant que PTZBot est ouvert.") }
    public static var shortcutRecordingNote: String { Localization.text("Échap annule, ⌫ efface le raccourci.") }
}
