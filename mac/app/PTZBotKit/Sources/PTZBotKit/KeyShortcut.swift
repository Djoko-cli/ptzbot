import AppKit
import Carbon.HIToolbox

/// Un raccourci clavier global : une touche, désignée par son code physique (il ne dépend pas de la disposition du
/// clavier), et ses touches de modification. Le nom affiché, lui, suit la disposition en cours (`KeyNames`).
public struct KeyShortcut: Equatable, Sendable {
    public struct Modifiers: OptionSet, Sendable {
        public let rawValue: Int

        public init(rawValue: Int) {
            self.rawValue = rawValue
        }

        // Les valeurs de Carbon, que `RegisterEventHotKey` et `CopySymbolicHotKeys` emploient telles quelles.
        public static let command = Modifiers(rawValue: cmdKey)
        public static let shift = Modifiers(rawValue: shiftKey)
        public static let option = Modifiers(rawValue: optionKey)
        public static let control = Modifiers(rawValue: controlKey)
        static let all: Modifiers = [.command, .shift, .option, .control]
    }

    public let keyCode: Int
    public let modifiers: Modifiers

    public init(keyCode: Int, modifiers: Modifiers) {
        self.keyCode = keyCode
        self.modifiers = modifiers.intersection(.all)
    }

    /// Une frappe, telle qu'AppKit la livre.
    public init(keyCode: Int, flags: NSEvent.ModifierFlags) {
        var modifiers: Modifiers = []
        if flags.contains(.control) { modifiers.insert(.control) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.command) { modifiers.insert(.command) }
        self.init(keyCode: keyCode, modifiers: modifiers)
    }

    /// Au moins deux touches parmi ⌃, ⌥ et ⌘, ou une touche de fonction. Un raccourci global passe avant l'app au premier
    /// plan : ⌘C ou ⌃C seraient volés partout, et ⌥ seule, avec ou sans ⇧, sert à taper des caractères.
    public var isAllowed: Bool {
        guard Self.keyCodes.contains(keyCode) else { return false }
        return Self.functionKeys[keyCode] != nil || modifiers.subtracting(.shift).rawValue.nonzeroBitCount >= 2
    }

    /// Les raccourcis de menu que presque toutes les apps partagent, et le verrouillage de l'écran : `CopySymbolicHotKeys` ne
    /// les liste pas. Par le caractère de la touche, comme les menus : ils suivent la disposition du clavier.
    static let commonShortcuts: [(character: String, modifiers: Modifiers)] = [
        ("q", [.control, .command]), // verrouiller l'écran
        ("f", [.control, .command]), // plein écran
        ("h", [.option, .command]), // masquer les autres
        ("m", [.option, .command]), // tout réduire
        ("w", [.option, .command]), // tout fermer
        ("c", [.option, .command]), // copier le style, le chemin
        ("v", [.option, .command]), // coller le style, déplacer
        ("v", [.option, .shift, .command]), // coller sans la mise en forme
    ]

    func isCommon(character: (Int) -> String?) -> Bool {
        guard let typed = character(keyCode)?.lowercased() else { return false }
        return Self.commonShortcuts.contains { $0.character == typed && $0.modifiers == modifiers }
    }

    // MARK: - Préférences

    /// « modificateurs:touche », par exemple « 6400:15 ».
    public var stored: String {
        "\(modifiers.rawValue):\(keyCode)"
    }

    /// nil si le texte est illisible ou si le raccourci n'est pas permis : une préférence abîmée ne doit pas prendre une
    /// lettre du clavier à tout le Mac.
    public init?(stored: String) {
        let parts = stored.split(separator: ":", omittingEmptySubsequences: false).map { Int($0) }
        guard parts.count == 2, let modifiers = parts[0], let keyCode = parts[1],
              Modifiers.all.isSuperset(of: Modifiers(rawValue: modifiers)) else { return nil }
        self.init(keyCode: keyCode, modifiers: Modifiers(rawValue: modifiers))
        guard isAllowed else { return nil }
    }

    // MARK: - Touches

    static let keyCodes = 0..<128

    /// Les touches de fonction, F1 à F20.
    static let functionKeys: [Int: String] = [
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8",
        kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15",
        kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
    ]

    /// Les touches sans caractère, par leur symbole dans les menus de macOS.
    static let symbolKeys: [Int: String] = [
        kVK_Return: "↩", kVK_ANSI_KeypadEnter: "⌤", kVK_Tab: "⇥", kVK_Escape: "⎋", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
    ]

    /// Les touches que macOS décrit toujours avec « fn » (fonctions, flèches, début, fin, pages…), même quand on n'appuie pas
    /// dessus : relevé dans `CopySymbolicHotKeys` (macOS 27.2).
    var alwaysCarriesFn: Bool {
        Self.functionKeys[keyCode] != nil
            || [kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow, kVK_Home, kVK_End, kVK_PageUp, kVK_PageDown,
                kVK_ForwardDelete, kVK_Help].contains(keyCode)
    }

    /// « ⌃⌥⌘R » : les modificateurs dans l'ordre des menus de macOS, puis la touche. `character` donne le caractère d'une
    /// touche dans la disposition du clavier.
    public func label(character: (Int) -> String?) -> String {
        var text = ""
        for (modifier, symbol) in [(Modifiers.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        where modifiers.contains(modifier) {
            text += symbol
        }
        return text + keyName(character: character)
    }

    private func keyName(character: (Int) -> String?) -> String {
        if let name = Self.functionKeys[keyCode] ?? Self.symbolKeys[keyCode] {
            return name
        }
        if keyCode == kVK_Space {
            return Localization.text("Espace")
        }
        let typed = character(keyCode)?.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters)) ?? ""
        // Une touche que la disposition ne nomme pas : son numéro, plutôt qu'un raccourci affiché sans touche.
        return typed.isEmpty ? "#\(keyCode)" : typed.uppercased()
    }
}

/// Un raccourci du système (Réglages Système › Clavier › Raccourcis clavier), tel que `CopySymbolicHotKeys` le décrit.
public struct SystemShortcut: Equatable, Sendable {
    /// Le bit « fn » de Carbon (`kEventKeyModifierFnMask`).
    static let fnMask = 0x20000

    public let keyCode: Int
    public let modifiers: Int
    public let isEnabled: Bool

    public init(keyCode: Int, modifiers: Int, isEnabled: Bool) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.isEnabled = isEnabled
    }

    /// macOS réagit déjà à ce raccourci. « fn » distingue 🌐⌃R de ⌃R, sauf pour les touches qui le portent toujours.
    func matches(_ shortcut: KeyShortcut) -> Bool {
        isEnabled && keyCode == shortcut.keyCode
            && KeyShortcut.Modifiers(rawValue: modifiers).intersection(.all) == shortcut.modifiers
            && (shortcut.alwaysCarriesFn || modifiers & Self.fnMask == 0)
    }
}
