import AppKit
import Carbon.HIToolbox
import NacelleProtocol
import Testing
@testable import PTZBotKit

/// Les raccourcis globaux simulés. `system` reprend des lignes relevées dans `CopySymbolicHotKeys` (macOS 27.2) ;
/// `register` accepte même un raccourci du système, comme le vrai.
@MainActor
final class FakeHotKeys: GlobalHotKeys {
    var refuses = false
    private(set) var registered: KeyShortcut?
    private var action: (@MainActor () -> Void)?
    var system: [SystemShortcut] = [
        SystemShortcut(keyCode: kVK_Space, modifiers: 0x900, isEnabled: true), // ⌥⌘Espace
        SystemShortcut(keyCode: kVK_ANSI_D, modifiers: 0x900, isEnabled: true), // ⌥⌘D
        SystemShortcut(keyCode: kVK_F5, modifiers: 0x20100, isEnabled: true), // ⌘F5, décrit avec fn
        SystemShortcut(keyCode: kVK_ANSI_R, modifiers: 0x21800, isEnabled: true), // 🌐⌃⌥R
        SystemShortcut(keyCode: kVK_ANSI_T, modifiers: 0x1900, isEnabled: false), // ⌃⌥⌘T, désactivé
    ]
    /// AZERTY : la touche physique Q donne « a ».
    var characters: [Int: String] = [kVK_ANSI_R: "r", kVK_ANSI_Q: "a", kVK_ANSI_D: "d", kVK_ANSI_T: "t"]

    func register(_ shortcut: KeyShortcut, action: @escaping @MainActor () -> Void) -> Bool {
        unregister()
        guard !refuses else { return false }
        registered = shortcut
        self.action = action
        return true
    }

    func unregister() {
        registered = nil
        action = nil
    }

    func systemShortcuts() -> [SystemShortcut] { system }
    func character(for keyCode: Int) -> String? { characters[keyCode] }

    func press() {
        action?()
    }
}

@MainActor
@Suite("Raccourci de Recentrer", .french)
struct RecenterShortcutTests {
    @MainActor
    final class Calls {
        var available = true
        var recentered = 0
        var alerts = 0
    }

    let settings = FakeSettings()
    let hotKeys = FakeHotKeys()
    let calls = Calls()
    let shortcut = KeyShortcut(keyCode: kVK_ANSI_R, modifiers: [.control, .option, .command])
    let other = KeyShortcut(keyCode: kVK_ANSI_Q, modifiers: [.control, .command])

    private func makeModel(saved: String? = nil) -> RecenterShortcutModel {
        if let saved { settings.strings[RecenterShortcutModel.key] = saved }
        let model = RecenterShortcutModel(settings: settings, hotKeys: hotKeys, canRecenter: { [calls] in calls.available },
                                          recenter: { [calls] in calls.recentered += 1 }, alert: { [calls] in calls.alerts += 1 })
        model.start()
        return model
    }

    @Test("Au départ, aucun raccourci : rien n'est enregistré ni affiché")
    func emptyAtFirst() {
        let model = makeModel()
        #expect(model.shortcut == nil)
        #expect(!model.isActive)
        #expect(model.activeLabel == nil)
        #expect(model.refusal == nil)
        #expect(hotKeys.registered == nil)
    }

    @Test("Saisi : enregistré, retenu, affiché ; un appui recentre une fois, et il revient au lancement suivant")
    func records() {
        let model = makeModel()
        model.beginRecording()
        model.typed(shortcut)
        #expect(!model.isRecording)
        #expect(hotKeys.registered == shortcut)
        #expect(settings.strings[RecenterShortcutModel.key] == "6400:15")
        #expect(model.activeLabel == "⌃⌥⌘R")
        hotKeys.press()
        #expect(calls.recentered == 1)
        #expect(calls.alerts == 0)
        hotKeys.unregister()
        let next = makeModel()
        #expect(next.activeLabel == "⌃⌥⌘R")
        #expect(hotKeys.registered == shortcut)
    }

    @Test("Recentrer impossible (vie privée, caméra absente, ptzd arrêté) : seulement le son d'alerte")
    func alertsWhenUnavailable() {
        let model = makeModel(saved: shortcut.stored)
        calls.available = false
        hotKeys.press()
        #expect(model.isActive)
        #expect(calls.recentered == 0)
        #expect(calls.alerts == 1)
    }

    @Test("Pendant la saisie, le raccourci en place est suspendu ; Échap le rend, tel quel")
    func suspendedWhileRecording() {
        let model = makeModel(saved: shortcut.stored)
        model.beginRecording()
        #expect(hotKeys.registered == nil)
        #expect(model.activeLabel == nil)
        model.typed(KeyShortcut(keyCode: kVK_Escape, modifiers: []))
        #expect(!model.isRecording)
        #expect(hotKeys.registered == shortcut)
        #expect(model.shortcut == shortcut)
        // Le même raccourci retapé est accepté.
        model.beginRecording()
        model.typed(shortcut)
        #expect(hotKeys.registered == shortcut)
        #expect(calls.recentered == 0)
    }

    @Test("Remplacé, puis effacé par ⌫ ou par la croix : plus rien d'enregistré ni de retenu")
    func replacedThenCleared() {
        let model = makeModel(saved: shortcut.stored)
        model.beginRecording()
        model.typed(other)
        #expect(hotKeys.registered == other)
        #expect(model.activeLabel == "⌃⌘A")
        model.beginRecording()
        model.typed(KeyShortcut(keyCode: kVK_Delete, modifiers: []))
        #expect(!model.isRecording)
        #expect(model.shortcut == nil)
        #expect(hotKeys.registered == nil)
        #expect(settings.strings[RecenterShortcutModel.key] == nil)
        model.beginRecording()
        model.typed(shortcut)
        model.clear()
        #expect(hotKeys.registered == nil)
        #expect(!model.isActive)
        #expect(settings.strings[RecenterShortcutModel.key] == nil)
    }

    @Test("Refusé : la saisie reste ouverte avec sa raison ; annulée, le raccourci d'avant reprend")
    func refused() {
        let model = makeModel(saved: shortcut.stored)
        model.beginRecording()
        model.typed(KeyShortcut(keyCode: kVK_ANSI_R, modifiers: .command))
        #expect(model.isRecording)
        #expect(model.refusal == .tooSimple)
        #expect(model.refusalText == "Utilisez au moins deux touches parmi ⌃, ⌥ et ⌘, ou une touche de fonction.")
        model.typed(KeyShortcut(keyCode: kVK_Space, modifiers: [.option, .command]))
        #expect(model.isRecording)
        #expect(model.refusalText == "macOS utilise déjà ⌥⌘Espace : choisissez un autre raccourci.")
        hotKeys.refuses = true
        model.typed(other)
        #expect(model.isRecording)
        #expect(model.refusalText == "macOS a refusé ⌃⌘A : choisissez un autre raccourci.")
        #expect(settings.strings[RecenterShortcutModel.key] == shortcut.stored)
        hotKeys.refuses = false
        model.cancelRecording()
        #expect(model.refusal == nil)
        #expect(hotKeys.registered == shortcut)
    }

    @Test("Refusé au lancement : gardé et signalé dans les Réglages, pas annoncé dans le panneau")
    func refusedAtLaunch() {
        hotKeys.refuses = true
        let model = makeModel(saved: shortcut.stored)
        #expect(model.shortcut == shortcut)
        #expect(model.refusal == .unavailable(shortcut))
        #expect(model.activeLabel == nil)
        #expect(settings.strings[RecenterShortcutModel.key] == shortcut.stored)
    }

    @Test("Hors saisie, une frappe ou une annulation ne change rien")
    func ignoredOutsideRecording() {
        let model = makeModel(saved: shortcut.stored)
        model.typed(other)
        model.cancelRecording()
        #expect(model.shortcut == shortcut)
        #expect(hotKeys.registered == shortcut)
    }

    @Test("Deux touches parmi ⌃ ⌥ ⌘, ou une touche de fonction : rien qui vole une frappe ou un raccourci courant")
    func allowed() {
        func allowed(_ key: Int, _ modifiers: KeyShortcut.Modifiers) -> Bool {
            KeyShortcut(keyCode: key, modifiers: modifiers).isAllowed
        }
        #expect(allowed(kVK_ANSI_R, [.control, .option]))
        #expect(allowed(kVK_ANSI_R, [.option, .shift, .command]))
        #expect(allowed(kVK_F13, []))
        #expect(!allowed(kVK_ANSI_R, []))
        #expect(!allowed(kVK_ANSI_R, .shift))
        #expect(!allowed(kVK_ANSI_C, .command))
        #expect(!allowed(kVK_ANSI_C, .control))
        #expect(!allowed(kVK_ANSI_Z, [.shift, .command]))
        #expect(!allowed(kVK_ANSI_E, [.option, .shift]))
        #expect(!allowed(200, [.control, .option]))
    }

    @Test("Préférence illisible ou non permise : aucun raccourci, jamais une lettre seule prise à tout le Mac")
    func damagedPreference() {
        for text in ["", "abc", "15", "6400:", ":15", "0:15", "256:8", "6400:15:1", "6400:999", "6400:-1", "137472:15"] {
            #expect(KeyShortcut(stored: text) == nil, "\(text)")
        }
        #expect(KeyShortcut(stored: shortcut.stored) == shortcut)
        let model = makeModel(saved: "0:15")
        #expect(model.shortcut == nil)
        #expect(hotKeys.registered == nil)
    }

    @Test("Raccourcis de macOS : fn compte pour une lettre, pas pour une touche de fonction ; un raccourci désactivé est libre")
    func systemShortcuts() {
        func used(_ key: Int, _ modifiers: KeyShortcut.Modifiers) -> Bool {
            hotKeys.system.contains { $0.matches(KeyShortcut(keyCode: key, modifiers: modifiers)) }
        }
        #expect(used(kVK_ANSI_D, [.option, .command]))
        #expect(!used(kVK_ANSI_D, [.control, .option, .command]))
        #expect(!used(kVK_ANSI_Q, [.option, .command]))
        #expect(used(kVK_F5, .command))
        #expect(!used(kVK_ANSI_R, [.control, .option]))
        #expect(!used(kVK_ANSI_T, [.control, .option, .command]))
    }

    @Test("Raccourcis communs à toutes les apps (verrouiller, plein écran, masquer…) : refusés, d'après le caractère de la touche")
    func commonShortcuts() {
        // AZERTY : la touche physique A donne « q ».
        hotKeys.characters[kVK_ANSI_A] = "q"
        let model = makeModel()
        model.beginRecording()
        let lock = KeyShortcut(keyCode: kVK_ANSI_A, modifiers: [.control, .command])
        model.typed(lock)
        #expect(model.refusal == .usedBySystem(lock))
        #expect(model.refusalText == "macOS utilise déjà ⌃⌘Q : choisissez un autre raccourci.")
        // La touche physique Q donne « a » : libre, comme le même caractère avec d'autres modificateurs.
        #expect(!other.isCommon(character: hotKeys.character(for:)))
        #expect(!KeyShortcut(keyCode: kVK_ANSI_A, modifiers: [.control, .option]).isCommon(character: hotKeys.character(for:)))
        #expect(!lock.isCommon { _ in nil })
    }

    @Test("Une frappe d'AppKit : chaque touche de modification à sa place, le reste ignoré")
    func eventFlags() {
        func modifiers(_ flags: NSEvent.ModifierFlags) -> KeyShortcut.Modifiers { KeyShortcut(keyCode: 15, flags: flags).modifiers }
        #expect(modifiers(.control) == .control)
        #expect(modifiers(.option) == .option)
        #expect(modifiers(.shift) == .shift)
        #expect(modifiers(.command) == .command)
        #expect(modifiers([.function, .capsLock, .numericPad]) == [])
    }

    @Test("Noms : ordre des menus, disposition du clavier, touches spéciales ; en anglais aussi")
    func labels() {
        func label(_ key: Int, _ modifiers: KeyShortcut.Modifiers, _ character: String? = nil) -> String {
            KeyShortcut(keyCode: key, modifiers: modifiers).label { _ in character }
        }
        #expect(label(kVK_ANSI_Q, [.command, .shift, .option, .control], "a") == "⌃⌥⇧⌘A")
        #expect(label(kVK_F13, []) == "F13")
        #expect(label(kVK_LeftArrow, [.control, .option]) == "⌃⌥←")
        #expect(label(kVK_Space, [.control, .option], " ") == "⌃⌥Espace")
        #expect(Localization.$languageOverride.withValue("en") { label(kVK_Space, [.control, .option]) } == "⌃⌥Space")
        #expect(label(kVK_ANSI_KeypadClear, [.control, .option], "\u{1B}") == "⌃⌥#71")
        #expect(label(104, [.control, .option], nil) == "⌃⌥#104")
    }

    @Test("La règle du bouton et du raccourci : service actif, caméra branchée, hors vie privée")
    func available() {
        let awake = StateSnapshot(camera: .connected, control: .idle, privacy: false, pan: 0, tilt: 0, zoom: 0, moving: false)
        var hidden = awake
        hidden.privacy = true
        func available(_ state: ServiceSupervisor.State, _ connection: PanelModel.Service, _ camera: StateSnapshot?) -> Bool {
            Labels.recenterAvailable(state, connection: connection, legacy: false, camera: camera)
        }
        #expect(available(.running, .active, awake))
        #expect(!available(.running, .active, hidden))
        #expect(!available(.running, .active, nil))
        #expect(!available(.running, .unreachable, awake))
        #expect(!available(.stopped, .active, awake))
    }

    @Test("Le vrai macOS : la liste de ses raccourcis se lit, une touche a un nom, un raccourci s'enregistre et se retire")
    func realSystem() {
        let real = CarbonHotKeys()
        #expect(real.systemShortcuts().count > 20)
        #expect(real.character(for: kVK_ANSI_R)?.isEmpty == false)
        // F20 avec les quatre modificateurs : le temps d'un aller-retour, sans gêner personne.
        let rare = KeyShortcut(keyCode: kVK_F20, modifiers: [.control, .option, .shift, .command])
        #expect(real.register(rare) {})
        // Remplacer le même ne se heurte pas au précédent.
        #expect(real.register(rare) {})
        real.unregister()
    }
}
